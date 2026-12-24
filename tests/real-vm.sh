#!/usr/bin/env bash
# =============================================================================
#  tests/real-vm.sh - Lanceur et scripts Linux dans une VRAIE machine virtuelle, en root
#  Utilisation : real-vm.sh proxmox|avant|apres RÉFÉRENCE   (lancé par tests/vm.sh)
#    proxmox : installe Proxmox VE sur Debian, avant l'essai
#    avant   : vérification, simulation (qui ne doit rien changer), installation, relance
#    apres   : contrôles après redémarrage
#  MODIFIE LE SYSTÈME : machine jetable seulement. Aucun avertissement n'est admis.
# =============================================================================
set -o pipefail
STAGE=$1 REF=$2 D=$(cd "$(dirname "$0")/.." && pwd) OUT=/var/tmp/essai fail=0
mkdir -p "$OUT"; cd "$D" || exit 1
# shellcheck source=/dev/null
. /etc/os-release
ok() { echo "  OK     $1"; }
ko() { echo "  ÉCHEC  $1"; fail=1; }
t() { if (( $2 == 0 )); then ok "$1"; else ko "$1"; fi; }
pve() { [[ -e /etc/pve ]]; }
APPS=admin,fail2ban,netdata; pve && APPS=admin,fail2ban
OPT=(--yes --profile server --apps "$APPS" --admin-source 10.0.2.0/24 --auto-security --auto-time 03:30 --no-reboot)
case $ID in debian|ubuntu|opensuse-leap|sles) pve || OPT+=(--firewall enable) ;; esac

# etat FICHIER : tout ce qu'une relance inutile ne doit pas changer (le minuteur d'apt-listchanges
# se désactive tout seul, une fois sa base remplie)
etat() {
  { if command -v rpm >/dev/null; then rpm -qa | sort; else dpkg-query -W -f='${Package} ${Version}\n' | sort; fi
    find /etc -xdev -type f ! -name '*.lock' ! -name '*~' ! -path '*/pki/ca-trust/extracted/*' ! -name ld.so.cache ! -name adjtime ! -name resolv.conf \
      ! -name .updated ! -path '/etc/cups/*' ! -path '/etc/lvm/*' ! -path '/etc/pve/*' -exec sha256sum {} + | sort -k2
    systemctl list-unit-files --no-legend --no-pager | awk '$2 != "transient" && $1 != "apt-listchanges.timer" { print $1, $2 }' | sort; } > "$1"
}
# lance NOM options : le script va au bout, sans avertissement ni erreur du shell
lance() {
  local n=$1 rc; shift
  bash ConfigLinux.sh --ref "$REF" "$@" > "$OUT/$n.log" 2>&1 </dev/null; rc=$?
  if (( rc == 0 )); then ok "$n : code 0"; else ko "$n : code $rc"; grep -E 'AVERT|ERREUR' "$OUT/$n.log" | sort -u; fi
  if grep -nE 'Config[A-Z][A-Za-z]*\.sh: (line|ligne) [0-9]+' "$OUT/$n.log"; then ko "$n : erreur du shell"; fi
}
protection() {      # SELinux ou AppArmor : toujours actif, aucun refus
  if command -v getenforce >/dev/null; then
    getenforce | cmp -s - "$OUT/selinux"; t "SELinux : mode inchangé ($(getenforce))" $?
    a=$(ausearch -m AVC,USER_AVC -ts boot 2>/dev/null | grep -E 'denied' | grep -oE 'comm="[^"]*"|scontext=[^ ]*' | sort | uniq -c)
    if [[ -z $a ]]; then ok "SELinux : aucun refus"; else ko "SELinux : refus"; ausearch -m AVC,USER_AVC -ts boot 2>/dev/null | grep denied | cut -c1-300 | sort -u | head -n 10; fi
  elif [[ -d /sys/kernel/security/apparmor ]]; then
    a=$(journalctl -k -b --no-pager | grep 'apparmor="DENIED"' | grep -v 'snap\|lxc' | cut -c1-260)
    # Défauts connus de profils fournis par la distribution, sans lien avec les scripts
    [[ $ID == ubuntu ]] && a=$(grep -vE ' profile="(who|systemd-detect-virt)"' <<<"$a")
    pve && a=$(grep -vE 'profile="/usr/sbin/chronyd" name="/run/systemd/resolve/' <<<"$a")
    if [[ -z $a ]]; then ok "AppArmor : actif, aucun refus"; else ko "AppArmor : refus"; grep -oE 'operation="[^"]*"|profile="[^"]*"|name="[^"]*"|comm="[^"]*"' <<<"$a" | paste -d' ' - - - - | sort | uniq -c | sort -rn | head -n 20; fi
  fi
}
services() {
  local u l=(fail2ban qemu-guest-agent); pve || l+=(netdata cockpit.socket)
  for u in "${l[@]}"; do systemctl is-active -q "$u"; t "service $u actif" $?; done
  if pve; then for u in pve-cluster pvedaemon pveproxy; do systemctl is-active -q "$u"; t "service $u actif" $?; done
    for u in cockpit ufw docker-ce; do ! dpkg-query -W -f='${Status}' "$u" 2>/dev/null | grep -q 'install ok installed'; t "Proxmox : $u non installé" $?; done
    pveversion; ip -br link show type bridge
  elif command -v firewall-cmd >/dev/null; then firewall-cmd --state 2>&1 | grep -qx running; t "pare-feu firewalld actif" $?; firewall-cmd --list-all
  else ufw status | grep -q '^Status: active'; t "pare-feu ufw actif" $?; ufw status; fi
  u=$(systemctl list-timers --all --no-legend --no-pager | grep -E 'dnf|apt-daily|unattended|zypper|config' ); echo "$u"
  grep -q . <<<"$u"; t "mises à jour automatiques programmées" $?
  # Pendant une grosse mise à jour, les paquets relancent parfois un service trop vite pour systemd :
  # sans gravité avant le redémarrage, refusé après
  if [[ $STAGE == avant ]]; then for u in $(systemctl --failed --no-legend --plain --no-pager | awk '{ print $1 }'); do
    [[ $(systemctl show -p Result --value "$u") == start-limit-hit ]] && { echo "  Note   $u relancé trop souvent par les paquets"; systemctl reset-failed "$u"; }; done; fi
  u=$(systemctl --failed --no-legend --plain --no-pager); if [[ -z $u ]]; then ok "aucun service en échec"; else ko "service en échec"; echo "$u"; awk '{ print $1 }' <<<"$u" | xargs systemctl status --no-pager -n 15; fi
  echo "Ports ouverts à toutes les adresses :"
  ss -Htlnp | awk '$4 !~ /^(127\.|\[::1\]|\[::ffff:127)/ { print "    " $4, $6 }' | sort -u
}

case $STAGE in
  proxmox)
    export DEBIAN_FRONTEND=noninteractive
    ip=$(ip -4 -o addr show | awk '$4 ~ /^10\.0\.2\./ { sub(/\/.*/, "", $4); print $4 }')
    sed -i '/machine-essai/d' /etc/hosts; echo "$ip machine-essai.exemple.local machine-essai" >> /etc/hosts
    [[ -d /etc/cloud ]] && echo 'manage_etc_hosts: false' > /etc/cloud/cloud.cfg.d/99-hosts.cfg
    curl -fsSL -o /usr/share/keyrings/proxmox-archive-keyring.gpg https://enterprise.proxmox.com/debian/proxmox-archive-keyring-trixie.gpg
    echo 'grub-pc grub-pc/install_devices multiselect /dev/vda' | debconf-set-selections      # l'image vient d'un autre disque
    printf 'Types: deb\nURIs: http://download.proxmox.com/debian/pve\nSuites: trixie\nComponents: pve-no-subscription\nSigned-By: /usr/share/keyrings/proxmox-archive-keyring.gpg\n' > /etc/apt/sources.list.d/proxmox.sources
    { apt-get update && apt-get -y full-upgrade && apt-get -y install proxmox-default-kernel && apt-get -y install proxmox-ve postfix open-iscsi chrony; } > "$OUT/proxmox.log" 2>&1
    t "Proxmox VE installé" $?; tail -n 3 "$OUT/proxmox.log"; pveversion || { grep -B3 -A12 -m1 'error processing' "$OUT/proxmox.log"; fail=1; }
    rm -f /etc/apt/sources.list.d/pve-enterprise.* /etc/apt/sources.list.d/ceph.* ;;          # dépôts sur abonnement
  avant)
    command -v getenforce >/dev/null && getenforce > "$OUT/selinux"
    # Les images « cloud » d'Enterprise Linux n'ont pas toutes firewalld, présent sur une installation normale
    if command -v dnf >/dev/null && ! command -v firewall-cmd >/dev/null; then dnf -y -q install firewalld >/dev/null 2>&1; fi
    if command -v firewall-cmd >/dev/null; then systemctl enable -q --now firewalld; fi
    lance verification --check
    etat "$OUT/etat0"; lance simulation -n "${OPT[@]}"; etat "$OUT/etat1"
    if cmp -s "$OUT/etat0" "$OUT/etat1"; then ok "la simulation n'a rien changé au système"; else ko "la simulation a modifié le système"; diff "$OUT/etat0" "$OUT/etat1" | head -n 20; fi
    lance installation "${OPT[@]}"; sed -n '/===== Bilan/,$p' "$OUT/installation.log"
    grep -E 'Clé refusée|GPG check FAILED|non ajouté' "$OUT/installation.log" && ko "clé ou signature refusée"
    services; protection
    etat "$OUT/etat2"; lance relance "${OPT[@]}"; etat "$OUT/etat3"
    if cmp -s "$OUT/etat2" "$OUT/etat3"; then ok "une relance ne change rien"; else ko "la relance a modifié le système"; diff "$OUT/etat2" "$OUT/etat3" | head -n 30
      diff "$OUT/etat2" "$OUT/etat3" | awk '/^> .* \/etc\// { print $3 }' | head -n 5 | xargs -r tail -n 20; fi
    droits=$(stat -c '%a' /var/log/config*/* 2>/dev/null | sort -u | tr '\n' ' ')
    if [[ $droits == "600 " ]]; then ok "journaux lisibles par root seulement"; else ko "droits des journaux : $droits"; fi ;;
  apres)
    timeout 240 systemctl is-system-running --wait >/dev/null      # SSH répond avant la fin du démarrage
    services; protection
    journalctl -t configlinux --no-pager 2>/dev/null | grep -q .; t "lancement tracé dans le journal du système" $? ;;
  *) echo "étape inconnue : $STAGE"; exit 1 ;;
esac
exit "$fail"
