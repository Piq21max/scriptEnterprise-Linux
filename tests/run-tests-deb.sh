#!/usr/bin/env bash
# =============================================================================
#  tests/run-tests-deb.sh - Banc de test de ConfigDEB.sh, en simulation (-n)
#  Même principe que run-tests.sh : faux os-release, fausses commandes apt, dpkg...
#  Code retour : 0 si tous les cas donnent le résultat attendu, 1 sinon.
# =============================================================================
set -o pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$HERE/../ConfigDEB.sh"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/configdeb-tests.XXXXXX") || exit 1
trap 'rm -rf -- "$WORK"' EXIT
mkdir -p "$WORK/apt/sources.list.d"
PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); echo "  OK     $1"; }
ko() { FAIL=$((FAIL + 1)); echo "  ÉCHEC  $1"; }
# run NOM CODE OS_RELEASE [VAR=valeur...] -- options
run() {
  local name=$1 want=$2 osr=$3 envs=() rc; shift 3
  [[ $osr == /* ]] || osr="$HERE/os-release/$osr"
  while [[ $1 != -- ]]; do envs+=("$1"); shift; done; shift
  env -i HOME="${HOME:-/tmp}" TERM=dumb TMPDIR="$WORK" PATH="$HERE/stubs-deb:$HERE/stubs:/usr/bin:/bin" TODAY=2026-12-22 FIREWALLD=off \
    OS_RELEASE="$osr" MARKS="$WORK/absent" APT_DIR="$WORK/apt" SYSFS_PCI="$HERE/pci" SYSFS_DMI="$WORK/absent" CONTAINER_FLAGS="$WORK/absent" \
    "${envs[@]}" bash "$SCRIPT" -n --yes "$@" >"$WORK/$name.log" 2>&1 </dev/null; rc=$?
  if [[ $rc == "$want" ]] && ! grep -qE 'command not found|commande introuvable|syntax error|unbound variable|: (line|ligne) [0-9]+ ?:' "$WORK/$name.log"; then ok "$name (code $rc)"
  else ko "$name (code $rc, attendu $want)"; tail -n 5 "$WORK/$name.log"; fi
}
expect() {   # expect NOM MOTIF [absent]
  local found=""; grep -qE -- "$2" "$WORK/$1.log" && found=1
  if [[ -n $3 ]]; then if [[ -z $found ]]; then ok "$1 : sans « $2 »"; else ko "$1 : ne devrait pas contenir « $2 »"; fi
  elif [[ -n $found ]]; then ok "$1 : « $2 »"; else ko "$1 : devrait contenir « $2 »"; fi
}
FULL=(--apps "chrome,edge,brave,vscode,intune,office,remmina,vlc,keepassxc,nvidia,podman,docker,hashicorp,grafana,netdata,gh,admin,reseau,fail2ban"
      --groups "development,virtualization,security,server-tools" --php 8.3 --nodejs 22 --postgresql 17 --java "17,21" --python 3.12
      --packages "nginx,git" --hold nginx --firmware check --backports --auto-updates security --auto-reboot when-needed --auto-time 00:15
      --flatpaks slack --firewall enable --admin-source 10.0.0.0/8 --profile desktop --no-reboot)

# osr ID ID_LIKE VERSION_ID PLATFORM_ID [ligne...] : os-release fabriqué ; affiche son chemin.
# Valeurs relevées dans github.com/chef/os_release et phpsysinfo (décembre 2026).
osr() {
  local f="$WORK/osr-$1-$3"
  { echo "ID=\"$1\""; echo "NAME=\"$1\""; echo "PRETTY_NAME=\"$1 $3\""; echo "ID_LIKE=\"$2\""; echo "VERSION_ID=\"$3\""; [[ -z $4 ]] || echo "PLATFORM_ID=\"$4\""
    shift 4; printf '%s\n' "$@"; } > "$f"
  echo "$f"
}

echo "== Analyse statique et code commun"
if bash -n "$SCRIPT"; then ok "bash -n"; else ko "bash -n"; fi
if command -v shellcheck >/dev/null; then if shellcheck "$SCRIPT"; then ok shellcheck; else ko shellcheck; fi; fi
if "$HERE/../outils/commun.sh" --verifier; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); fi

echo "== Toutes les versions maintenues, toutes les options"
for v in deb9 deb10 deb11 deb12 deb13 ub1404 ub1604 ub1804 ub2004 ub2204 ub2404 ub2604 ub2610 mint22; do run "$v" 0 "$v" -- "${FULL[@]}"; done
expect deb13 'Debian 13.*support|support standard jusqu'
expect deb12 'Debian LTS \(gratuit\) jusqu.au 2028-06-30'
expect deb11 'ELTS de Freexian .*2031-06-30'
expect ub2004 'Ubuntu Pro / ESM .*2030-05-31'
expect ub1604 'option Legacy .*2031-05-31'
expect ub1604 'ne reçoit plus de correctifs gratuits'
expect ub1604 'apt-get .*google-chrome' absent
expect ub2404 'ufw allow from 10.0.0.0/8 to any port 9090 proto tcp'
expect ub2404 'ufw --force enable'
expect ub2404 'Intune'
expect mint22 'traité comme ubuntu 24.04'

echo "== Refus (code 1)"
for v in deb8 ub2510 debtesting kali alma9; do run "refus-$v" 1 "$v" -- --no-apps; done
expect refus-alma9 'ConfigEL.sh'
run refus-perime 1 deb9 TODAY=2027-07-01 -- --no-apps
run refus-app 1 deb13 -- --apps nimporte
run refus-jeton 1 ub2004 UBUNTU_PRO_TOKEN='abc;id' -- --no-apps

echo "== Systèmes qui s'annoncent comme une Debian ou une Ubuntu ordinaire"
run truenas 1 deb12 NOYAU=6.12.15-production+truenas -- --no-apps; expect truenas 'TrueNAS'
run omv 1 deb13 INSTALLED=openmediavault -- --no-apps;             expect omv 'OpenMediaVault'
run zentyal 1 ub2404 INSTALLED=zentyal-core -- --no-apps;          expect zentyal 'Zentyal'
mkdir -p "$WORK/rpi/etc" "$WORK/mx/etc" "$WORK/dietpi/boot/dietpi"
: > "$WORK/rpi/etc/rpi-issue"; echo 'DISTRIB_ID=MX' > "$WORK/mx/etc/lsb-release"; : > "$WORK/dietpi/boot/dietpi/.version"
run rpi 0 deb13 MARKS="$WORK/rpi" -- --apps docker,admin --kernel backports
expect rpi 'Raspberry Pi OS : dépôts et noyau'
expect rpi 'Noyau backports refusé'
expect rpi 'linux-image|configdeb-components' absent
run mx 0 deb12 MARKS="$WORK/mx" -- --no-apps;                      expect mx 'MX Linux : dépôts et noyau'
run dietpi 0 deb12 MARKS="$WORK/dietpi" -- --no-apps;              expect dietpi 'DietPi : dépôts'
run armbian 0 "$(osr debian '' 12 '' 'VERSION_CODENAME=bookworm' 'ARMBIAN_PRETTY_NAME="Armbian 26.11 bookworm"')" -- --no-apps; expect armbian 'Armbian : dépôts'
expect deb13 'dépôts et noyau de la distribution conservés' absent
run ucs 1 "$(osr ucs debian 5.2-8 '' 'VERSION_CODENAME=bookworm')" -- --no-apps;  expect ucs 'propre interface'
run truenas27 1 "$(osr truenas '' 27.0 '')" -- --no-apps
run devuan 1 "$(osr devuan debian 6 '')" -- --no-apps;             expect devuan 'systemd'
run raspbian 1 "$(osr raspbian debian 13 '')" -- --no-apps;        expect raspbian '64 bits'
run parrot 1 "$(osr parrot debian 7.4 '')" -- --no-apps;           expect parrot 'audit'
run tuxedo-debian 1 "$(osr tuxedo debian 1 '' 'DEBIAN_CODENAME=forky')" -- --no-apps

echo "== Proxmox"
run pve 0 deb13 INSTALLED="pve-manager proxmox-ve" -- --firewall enable --kernel backports --upgrade safe --auto-updates all \
  --auto-reboot when-needed --groups development,virtualization --apps docker,podman,grafana,admin --reboot
expect pve 'Proxmox VE détecté'
expect pve 'ufw --force enable|apt-get .* ufw' absent
expect pve 'install .*(cockpit|docker-ce|podman|libvirt|qemu-system|linux-image)' absent
expect pve 'dist-upgrade'
expect pve 'build-essential'
expect pve 'grafana'
expect pve 'origin=\*|shutdown -r \+1.*simulation|\[simulation\] shutdown' absent
expect deb13 'Proxmox' absent
# shellcheck disable=SC1090
got=$(source <(grep '^proxmox_removals()' "$SCRIPT"); proxmox_removals <<'L' | paste -sd' '
Remv proxmox-ve [9.0.0]
Remv libfoo1 [1.0]
Inst pve-manager [9.0] (9.1 Proxmox:stable [amd64])
Remv qemu-server [9.0]
L
)
if [[ $got == "proxmox-ve qemu-server" ]]; then ok "garde-fou Proxmox"; else ko "garde-fou Proxmox : $got"; fi
# Dépôt officiel reconnu parmi d'autres dont l'adresse contient « debian » : se tromper de clé bloque apt
D="$WORK/off/sources.list.d"; mkdir -p "$D"
officiel() {     # officiel LIBELLÉ ATTENDU : « adresse|clé|composants »
  local g
  # shellcheck disable=SC1090,SC2034  # fonction du script, qui lit ces deux variables
  g=$(APT_DIR="$WORK/off" CODENAME=trixie; . <(sed -n '/^official_src() {/,/^}/p' "$SCRIPT"); official_src; read -ra c <<<"$OFF_COMPS"; echo "$OFF_URI|$OFF_SIGNED|${c[*]}")
  if [[ $g == "$2" ]]; then ok "dépôt officiel : $1"; else ko "dépôt officiel : $1, obtenu $g"; fi
}
printf 'Types: deb deb-src\nURIs: mirror+file:///etc/apt/mirrors/debian.list\nSuites: trixie trixie-updates\nComponents: main\nSigned-By: /usr/share/keyrings/debian-archive-keyring.gpg\n' > "$D/debian.sources"
printf 'Types: deb\nURIs: http://download.proxmox.com/debian/pve\nSuites: trixie\nComponents: pve-no-subscription\nSigned-By: /usr/share/keyrings/proxmox-archive-keyring.gpg' > "$D/proxmox.sources"
echo 'deb [arch=amd64 signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/debian trixie stable' > "$D/docker.list"
officiel "Proxmox et Docker présents" "mirror+file:///etc/apt/mirrors/debian.list|/usr/share/keyrings/debian-archive-keyring.gpg|main"
printf 'Types: deb\nURIs: https://repo.exemple.local/debian\nSuites: trixie\nComponents: main\nSigned-By: /etc/apt/keyrings/autre.gpg\n' > "$D/aaa.sources"
officiel "autre éditeur avec un composant main, lu en premier" "mirror+file:///etc/apt/mirrors/debian.list|/usr/share/keyrings/debian-archive-keyring.gpg|main"
rm "$D"/*; echo 'deb [signed-by=/etc/apt/keyrings/interne.gpg] https://miroir.exemple.local/debian trixie main contrib' > "$WORK/off/sources.list"
officiel "miroir interne avec sa propre clé" "https://miroir.exemple.local/debian|/etc/apt/keyrings/interne.gpg|main contrib"
printf 'deb http://deb.debian.org/debian trixie main\ndeb http://deb.debian.org/debian/ trixie contrib non-free\n' > "$WORK/off/sources.list"
officiel "composants sur deux lignes" "http://deb.debian.org/debian||main contrib non-free"
printf 'Enabled: no\nTypes: deb\nURIs: http://deb.debian.org/debian\nSuites: trixie\nComponents: main non-free\n' > "$D/debian.sources"
officiel "dépôt désactivé ignoré" "http://deb.debian.org/debian||main contrib non-free"
rm -rf "$WORK/off"

echo "== Support étendu"
run elts 0 deb10 GONE="deb.debian.org/debian/dists/buster" -- --no-apps --extended-support
expect elts 'archive\.debian\.org'
expect elts 'deb.freexian.com/extended-lts/archive-key.gpg'
run sans-elts 0 deb10 -- --no-apps
expect sans-elts 'freexian.com/extended-lts' absent
run pro 0 ub1804 UBUNTU_PRO_TOKEN=C1234567890abcdefghijklmn -- --no-apps
expect pro 'pro attach --attach-config'
expect pro 'C1234567890abcdefghijklmn' absent
expect pro 'legacy' absent
run legacy 0 ub1604 UBUNTU_PRO_TOKEN=C1234567890abcdefghijklmn -- --no-apps
expect legacy 'enable esm-infra-legacy'
run pro-deja 0 ub2004 PRO=on -- --no-apps
expect pro-deja 'ne reçoit plus' absent
run pro-sans 2 ub2004 -- --no-apps --extended-support
expect pro-sans 'jeton absent'

echo "== Mises à jour"
run maj-non 0 deb13 -- --no-apps --no-upgrade
expect maj-non 'dist-upgrade' absent
run maj-safe 0 deb13 INSTALLED="linux-image-amd64 nginx" -- --no-apps --upgrade safe --upgrade-exclude 'linux-*'
expect maj-safe 'apt-mark hold linux-image-amd64$'
expect maj-safe 'apt-mark unhold linux-image-amd64|\[simulation\].* upgrade$'
run auto-garde 0 ub2404 AUTOUPD=on -- --no-apps
expect auto-garde 'déjà actives'
run auto-non 0 ub2404 AUTOUPD=on -- --no-apps --no-auto-updates
expect auto-non 'écriture de .*60configdeb-periodic'
run auto-seul 0 ub2404 -- --no-apps --auto-time 03:30
expect auto-seul 'préciser aussi --auto-updates'
# Filtre des correctifs de sécurité, sur des lignes réelles de « apt-get -s dist-upgrade »
# shellcheck disable=SC1090
got=$(source <(grep '^sec_filter()' "$SCRIPT"); sec_filter <<'L' | paste -sd' '
Inst openssl [3.0.2-0ubuntu1.18] (3.0.2-0ubuntu1.19 Ubuntu:22.04/jammy-updates, Ubuntu:22.04/jammy-security [amd64])
Inst tzdata [2025a] (2025b Ubuntu:22.04/jammy-updates [all])
Inst libc6 [2.36-9] (2.36-10 Debian-Security:12/oldstable-security [amd64])
Inst bash [5.2] (5.2-1 Debian:12.9/oldstable [amd64])
Inst curl [7.58] (7.58-esm1 UbuntuESM:18.04/bionic-infra-security [amd64])
Conf openssl (3.0.2-0ubuntu1.19 Ubuntu:22.04/jammy-security [amd64])
L
)
if [[ $got == "openssl libc6 curl" ]]; then ok "filtre de sécurité"; else ko "filtre de sécurité : $got"; fi

echo "== Proxy, éditeurs, conteneur, assistant"
run proxy-id 0 deb13 PROXY_PASS=Secret-2026 -- --no-apps -p proxy.exemple.local:3128 --proxy-user jdoe
expect proxy-id 'Secret-2026' absent
run proxy-vieux 0 deb13 APT_PROXY=http://jdoe:Secret-2026@vieux.exemple.local:3128 -- --no-apps --no-proxy
expect proxy-vieux 'Secret-2026' absent
expect proxy-vieux 'Acquire::http::Proxy=DIRECT'
run editeur-absent 0 ub2610 GONE=download.docker.com -- --apps docker
expect editeur-absent "docker : l'éditeur ne publie pas"
run conteneur 0 deb13 CONTAINER=1 VIRT=kvm -- --no-apps --firewall enable
expect conteneur 'ufw --force enable' absent
expect conteneur 'qemu-guest-agent' absent
run vm 0 ub2404 VIRT=vmware -- --no-apps
expect vm 'open-vm-tools'
for v in deb12 ub1804; do
  printf '\n%.0s' {1..90} | env -i HOME="${HOME:-/tmp}" TERM=dumb TMPDIR="$WORK" PATH="$HERE/stubs-deb:$HERE/stubs:/usr/bin:/bin" TODAY=2026-12-22 FIREWALLD=off \
    OS_RELEASE="$HERE/os-release/$v" APT_DIR="$WORK/apt" SYSFS_PCI="$HERE/pci" SYSFS_DMI="$WORK/absent" CONTAINER_FLAGS="$WORK/absent" \
    bash "$SCRIPT" -n -i >"$WORK/assistant-$v.log" 2>&1
  rc=$?; if (( rc == 0 )) && grep -q '7/7' "$WORK/assistant-$v.log"; then ok "assistant $v"; else ko "assistant $v (code $rc)"; tail -n 5 "$WORK/assistant-$v.log"; fi
done
mut=$(grep -hE 'STUB> (apt-get|apt-mark|dpkg|ufw|add-apt-repository|gpg|pro|systemctl (enable|disable|start|stop|daemon-reload)|flatpak (install|update|remote-(add|modify)))' "$WORK"/*.log | grep -vE 'ufw status|--help' | sort -u)
if [[ -z $mut ]]; then ok "simulation : aucun appel modifiant le système"; else ko "appels réels : $mut"; fi
if [[ -z $(ls -A "$WORK/apt/sources.list.d") ]]; then ok "simulation : aucun fichier écrit"; else ko "fichiers écrits en simulation"; fi
if "$HERE/cles_demandees.sh" "$WORK"; then ok "toute clé demandée a une empreinte connue"; else ko "clé sans empreinte"; fi
echo; echo "Résultat : $PASS réussi(s), $FAIL échec(s)."
(( FAIL == 0 ))
