#!/usr/bin/env bash
# =============================================================================
#  tests/run-tests.sh - Banc de test de ConfigEL.sh, en simulation (-n)
# -----------------------------------------------------------------------------
#  Fait croire au script qu'il tourne sur chaque distribution prise en charge
#  (faux /etc/os-release, fausses commandes dnf, yum, rpm, curl...) et vérifie :
#    - le code retour attendu (0 = OK, 2 = avertissements, 1 = refus) ;
#    - l'absence d'erreur bash dans la sortie (commande introuvable, syntaxe...).
#  Aucun paquet n'est installé, aucun fichier système n'est modifié.
#
#  Utilisation : tests/run-tests.sh            (de préférence sans root :
#                tests/run-tests.sh -v          le journal va alors dans /tmp)
#    -v : affiche le chemin des journaux de chaque cas.
#  Prérequis : bash 4.2+, coreutils ; shellcheck facultatif.
#  Code retour : 0 si tous les cas donnent le résultat attendu, 1 sinon.
# =============================================================================
set -o pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$HERE/../ConfigEL.sh"
VERBOSE=0; [[ $1 == -v ]] && VERBOSE=1

WORK=$(mktemp -d "${TMPDIR:-/tmp}/configel-tests.XXXXXX") || exit 1
trap 'rm -rf -- "$WORK"' EXIT
# dnf5 est reconnu au lien dnf -> dnf5 : on le recrée ici (Git sous Windows
# ne conserve pas toujours les liens symboliques).
mkdir -p "$WORK/dnf5bin"
cp "$HERE/stubs-dnf5/dnf5" "$WORK/dnf5bin/dnf5"
ln -s dnf5 "$WORK/dnf5bin/dnf"
DNF4_PATH="$HERE/stubs:/usr/bin:/bin"
DNF5_PATH="$WORK/dnf5bin:$HERE/stubs:/usr/bin:/bin"

# Toutes les applications et options, pour parcourir le maximum de code
# shellcheck disable=SC2054  # virgules voulues : ce sont des listes passées au script
FULL=(--apps chrome,edge,brave,vscode,intune,office,remmina,vlc,keepassxc,nvidia,podman,docker,hashicorp,grafana,netdata,gh,elrepo,admin,reseau,fail2ban
      --groups development --php 8.3 --nodejs 22 --postgresql 17 --java 17,21 --python 3.12
      --kernel lt --kernels 3 --packages nginx,git --versionlock nginx --firmware check
      --extra-repos --auto-security --flatpaks com.slack.Slack --profile desktop --no-reboot)

PASS=0; FAIL=0

# check NOM RC_ATTENDU RC_OBTENU JOURNAL : compare et affiche une ligne de résultat
check() {
  local name=$1 want=$2 got=$3 log=$4 errs
  errs=$(grep -c -E 'command not found|commande introuvable|syntax error|erreur de syntaxe|unbound variable|: ligne [0-9]+ ?:|: line [0-9]+:' "$log")
  if [[ $got == "$want" && $errs == 0 ]]; then
    PASS=$((PASS + 1)); printf '  OK     %-14s code %s\n' "$name" "$got"
  else
    FAIL=$((FAIL + 1)); printf '  ÉCHEC  %-14s code %s (attendu %s), erreurs bash : %s\n' "$name" "$got" "$want" "$errs"
  fi
  (( VERBOSE )) && printf '         %s\n' "$log"
}

# expect NOM MOTIF [absent] : le journal du cas NOM contient (ou ne contient pas) MOTIF
expect() {
  local name=$1 re=$2 neg=${3:-} log="$WORK/$1.log"
  if grep -qE -- "$re" "$log"; then
    [[ -z $neg ]] && { PASS=$((PASS + 1)); printf '  OK     %-14s contient « %s »\n' "$name" "$re"; return; }
    FAIL=$((FAIL + 1)); printf '  ÉCHEC  %-14s ne devrait pas contenir « %s »\n' "$name" "$re"
  else
    [[ -n $neg ]] && { PASS=$((PASS + 1)); printf '  OK     %-14s sans « %s »\n' "$name" "$re"; return; }
    FAIL=$((FAIL + 1)); printf '  ÉCHEC  %-14s devrait contenir « %s »\n' "$name" "$re"
  fi
}

# run NOM RC_ATTENDU FICHIER_OS_RELEASE [VAR=valeur...] -- options du script
run() {
  local name=$1 want=$2 osr=$3; shift 3
  [[ $osr == /* ]] || osr="$HERE/os-release/$osr"
  local envs=(); while [[ $1 != -- ]]; do envs+=("$1"); shift; done; shift
  local log="$WORK/$name.log"
  env -i HOME="${HOME:-/tmp}" TERM=dumb TMPDIR="$WORK" PATH="$DNF4_PATH" \
      OS_RELEASE="$osr" SYSFS_PCI="$HERE/pci" SYSFS_DMI="$WORK/absent" CONTAINER_FLAGS="$WORK/absent" \
      OSTREE_FLAG="$WORK/absent" CURL_DIRECT=ok "${envs[@]}" bash "$SCRIPT" -n --yes "$@" >"$log" 2>&1 </dev/null
  check "$name" "$want" $? "$log"
}

# osr ID ID_LIKE VERSION_ID PLATFORM_ID [ligne...] : os-release fabriqué ; affiche son chemin.
# Valeurs relevées dans github.com/chef/os_release et phpsysinfo (décembre 2026).
osr() {
  local f="$WORK/osr-$1-$3"
  { echo "ID=\"$1\""; echo "NAME=\"$1\""; echo "PRETTY_NAME=\"$1 $3\""; echo "ID_LIKE=\"$2\""; echo "VERSION_ID=\"$3\""; [[ -z $4 ]] || echo "PLATFORM_ID=\"$4\""
    shift 4; printf '%s\n' "$@"; } > "$f"
  echo "$f"
}

echo "== Analyse statique"
if bash -n "$SCRIPT"; then echo "  OK     bash -n"; else echo "  ÉCHEC  bash -n"; FAIL=$((FAIL + 1)); fi
if command -v shellcheck >/dev/null; then
  if shellcheck "$SCRIPT"; then echo "  OK     shellcheck"; else echo "  ÉCHEC  shellcheck"; FAIL=$((FAIL + 1)); fi
else
  echo "  (shellcheck absent : analyse sautée)"
fi

echo "== Fedora"
run fedora44  0 fedora44 PATH="$DNF5_PATH" RPM_FEDORA=44 FEDORA_RELEASED=45 -- "${FULL[@]}" --fedora-upgrade next
run fedora43  0 fedora   PATH="$DNF5_PATH" RPM_FEDORA=43 -- "${FULL[@]}"
run fedora40  0 fedora40 RPM_FEDORA=40 FEDORA_RELEASED="41 42" -- "${FULL[@]}" --fedora-upgrade 42
run nobara    0 nobara   PATH="$DNF5_PATH" RPM_FEDORA=43 -- "${FULL[@]}"

echo "== Enterprise Linux"
run rhel7     0 rhel7    RPM_RHEL=7  -- "${FULL[@]}"
run rhel9     0 rhel9    RPM_RHEL=9  -- "${FULL[@]}" -p proxy.exemple.local:3128 --persist-proxy
run rhel10    0 rhel10   RPM_RHEL=10 -- "${FULL[@]}"
run alma9     0 alma9    RPM_RHEL=9  -- "${FULL[@]}"
run rocky8    0 rocky8   RPM_RHEL=8  -- "${FULL[@]}"
run ol7       0 ol7      RPM_RHEL=7  -- "${FULL[@]}"
run ol9       0 ol9      RPM_RHEL=9  -- "${FULL[@]}"
run centos7   0 centos7  RPM_RHEL=7  -- "${FULL[@]}"
run centos8   0 centos8  RPM_RHEL=8  -- "${FULL[@]}"
run stream8   0 stream8  RPM_RHEL=8  -- "${FULL[@]}"
run stream9   0 stream9  RPM_RHEL=9  -- "${FULL[@]}"
run sl7       0 sl7      RPM_RHEL=7  -- "${FULL[@]}"
run navy9     0 navy9    RPM_RHEL=9  -- "${FULL[@]}"
run amzn2     0 amzn2    RPM_RHEL=7  -- "${FULL[@]}"

echo "== Cas particuliers"
run serveur   0 alma9    RPM_RHEL=9 TARGET=multi-user.target -- --profile server --no-apps
run sans-net  0 alma9    RPM_RHEL=9 CURL_DIRECT=fail -- --no-apps
run php-switch 0 alma9   RPM_RHEL=9 INSTALLED="php-common nodejs" -- --no-apps --php 8.4 --nodejs 22
# PGDG ne publie plus pour Oracle Linux ni CentOS Stream : module de la distribution
run pg-oracle  0 ol9     RPM_RHEL=9 -- --no-apps --postgresql 16
expect pg-oracle 'module enable postgresql:16'
expect pg-oracle 'pgdg-redhat-repo' absent
run pg-rocky   0 rocky8  RPM_RHEL=8 -- --no-apps --postgresql 17
expect pg-rocky 'pgdg-redhat-repo-latest'
# Proxy avec identifiant + correctifs automatiques : 1 avertissement attendu (code 2)
run proxy-id  2 rhel9    RPM_RHEL=9 PROXY_PASS='Exemple-2026' -- -p proxy.exemple.local:3128 --proxy-user jdoe --auto-security --no-apps
if grep -q 'Exemple-2026' "$WORK/proxy-id.log"; then
  FAIL=$((FAIL + 1)); echo "  ÉCHEC  proxy-id     le mot de passe apparaît dans la sortie"
else
  PASS=$((PASS + 1)); echo "  OK     masquage     mot de passe absent de la sortie"
fi
# Proxy déjà enregistré AVEC identifiants dans dnf.conf : jamais affichés
printf '[main]\nproxy=http://jdoe:Secret-2026@ancien.exemple.local:3128\n' >"$WORK/dnf.conf"
run proxy-enreg 0 rhel9  RPM_RHEL=9 PM_CONF_FILES="$WORK/dnf.conf" -- --no-apps --no-proxy
expect proxy-enreg 'Proxy http://\*\*\*@ancien\.exemple\.local:3128 enregistré'
expect proxy-enreg 'Secret-2026' absent
run proxy-refus 1 rhel9  RPM_RHEL=9 -- --no-apps -p 'http://jdoe:Secret-2026@proxy.exemple.local:3128'
expect proxy-refus 'Secret-2026' absent

echo "== Virtualisation : outils d'intégration"
run vm-kvm      0 rocky8   RPM_RHEL=8 VIRT=kvm TARGET=multi-user.target -- --no-apps
expect vm-kvm 'install .*qemu-guest-agent'
expect vm-kvm 'systemctl start qemu-guest-agent'
run vm-vmware   0 fedora44 PATH="$DNF5_PATH" RPM_FEDORA=44 VIRT=vmware -- --no-apps
expect vm-vmware 'install .*open-vm-tools open-vm-tools-desktop'
expect vm-vmware 'systemctl enable --now vmtoolsd'
run vm-hyperv   0 rhel9    RPM_RHEL=9 VIRT=microsoft -- --no-apps
expect vm-hyperv 'install .*hyperv-daemons'
expect vm-hyperv 'systemctl start hypervkvpd'
run vm-vbox-el  0 alma9    RPM_RHEL=9 VIRT=oracle -- --no-apps
expect vm-vbox-el 'VBoxLinuxAdditions'
run vm-vbox-fc  0 fedora44 PATH="$DNF5_PATH" RPM_FEDORA=44 VIRT=oracle -- --no-apps
expect vm-vbox-fc 'enable --now vboxservice'
run vm-xen      0 ol9      RPM_RHEL=9 VIRT=xen -- --no-apps
expect vm-xen 'enable --now xe-linux-distribution'
run vm-parallels 0 rhel10  RPM_RHEL=10 VIRT=parallels -- --no-apps
expect vm-parallels 'Parallels Tools'
run vm-refus    0 rocky8   RPM_RHEL=8 VIRT=kvm -- --no-apps --no-guest-tools
expect vm-refus 'qemu-guest-agent' absent
run conteneur   0 alma9    RPM_RHEL=9 VIRT=kvm CONTAINER=1 -- --no-apps
expect conteneur 'Conteneur détecté'
expect conteneur 'qemu-guest-agent' absent

echo "== Consoles web, pare-feu"
run consoles    0 alma9    RPM_RHEL=9 -- --apps netdata,grafana --admin-source 10.0.0.0/8 --no-reboot
expect consoles 'source address=\\?"?10\.0\.0\.0/8\\?"? port port=\\?"?19999'
expect consoles 'enable --now grafana-server'
expect consoles 'service name=\\?"?cockpit'
run consoles6   0 alma9    RPM_RHEL=9 -- --no-apps --admin-source 2001:db8::/32
expect consoles6 'family=\\?"?ipv6\\?"? source address=\\?"?2001:db8::/32'
run cidr-faux   1 alma9    RPM_RHEL=9 -- --no-apps --admin-source 10.0.0.999/8
run fw-horsligne 0 alma9   RPM_RHEL=9 FIREWALLD=off -- --apps netdata
expect fw-horsligne 'firewall-offline-cmd --zone=public --add-port=19999/tcp'
expect fw-horsligne 'firewall-cmd --reload' absent

echo "== Refus attendus (code 1)"
run liste-invalide 1 alma9 RPM_RHEL=9 -- --packages 'nginx;id'
run fedora21  1 fedora21 RPM_FEDORA=21 -- --no-apps
run amzn2023  0 amzn2023 -- --apps chrome,docker,podman,hashicorp,grafana,netdata,gh,elrepo,admin,reseau,fail2ban --php 8.4 \
  --nodejs 22 --postgresql 17 --java 21 --python 3.12 --kernel lt --modules ruby:3.3 --auto-updates security --auto-time 04:15 --profile desktop
expect amzn2023 'install .*spal-release'
expect amzn2023 'releasever=latest.* upgrade'
expect amzn2023 'écriture de /etc/dnf/vars/releasever'
expect amzn2023 'epel-release|remirepo|rpmfusion|download.docker.com|google-chrome|module enable|elrepo-release|flathub' absent
expect amzn2023 'java-21-amazon-corretto'
run al2023-fige 0 amzn2023 -- --no-apps --no-upgrade
expect al2023-fige 'releasever=latest ' absent
run xcpng     1 xcpng    -- --no-apps
run debian    1 debian   -- --no-apps
run immuable  1 fedora44 RPM_FEDORA=44 OSTREE_FLAG="$HERE/os-release/fedora44" -- --no-apps

echo "== Systèmes qui se disent proches de Red Hat ou de Fedora"
run azure4      1 "$(osr azurelinux fedora 4.0 '')" RPM_FEDORA=43 -- --no-apps;               expect azure4 'ses propres dépôts'
run mariner2    1 "$(osr mariner '' 2.0 '')" -- --no-apps
run qubes       1 "$(osr qubes '' 4.3 '')" RPM_FEDORA=41 -- --no-apps;                        expect qubes 'hyperviseur'
run virtuozzo8  1 "$(osr virtuozzo 'rhel fedora' 8 platform:el8)" RPM_RHEL=8 -- --no-apps;    expect virtuozzo8 'hyperviseur'
run xcp-maj     1 "$(osr XCP-ng 'centos rhel fedora' 7.4.1 '')" RPM_RHEL=7 -- --no-apps;      expect xcp-maj 'hyperviseur'
run anolis8     1 "$(osr anolis 'rhel fedora centos' 8.8 platform:an8)" RPM_RHEL=8 -- --no-apps
run opencloudos 1 "$(osr OpenCloudOS 'rhel fedora' 8.6 platform:oc8)" RPM_RHEL=8 -- --no-apps
run tencent3    1 "$(osr tencentos 'rhel fedora centos' 3.1 platform:el8)" RPM_RHEL=8 -- --no-apps
run alinux3     1 "$(osr alinux 'rhel fedora centos anolis' 3 platform:al8)" RPM_RHEL=8 -- --no-apps
run nethserver  1 "$(osr nethserver 'rhel fedora' 7 '')" RPM_RHEL=7 -- --no-apps;             expect nethserver 'propre interface'
run mageia      1 "$(osr mageia 'mandriva fedora' 9 '')" -- --no-apps;                        expect mageia 'ni de Fedora ni de RHEL'
run amzn2027    1 "$(osr amzn fedora 2027 platform:al2027)" -- --no-apps
run faux-clone  1 "$(osr inconnu 'rhel fedora' 9.1 platform:xx9)" RPM_RHEL=9 -- --no-apps;    expect faux-clone 'annonce « platform:xx9 »'
run cloudlinux  0 "$(osr cloudlinux 'rhel centos fedora' 9.8 platform:el9)" RPM_RHEL=9 -- --apps elrepo,admin --kernel lt
expect cloudlinux 'CloudLinux fournit le sien'
expect cloudlinux 'elrepo-release|kernel-lt$' absent
run kitten      0 "$(osr almalinux 'rhel centos fedora' 10 platform:el10 'NAME="AlmaLinux Kitten"')" RPM_RHEL=10 -- --no-apps
expect kitten 'préversion'
run eurolinux   0 "$(osr eurolinux 'rhel fedora centos' 9.4 platform:el9)" RPM_RHEL=9 -- --no-apps;  expect eurolinux "plus maintenue"
run nobara-nu   0 "$(osr nobara 'rhel centos fedora' 43 platform:f43)" PATH="$DNF5_PATH" -- --no-apps; expect nobara-nu 'Fedora 43'

echo "== Pilotage des mises à jour"
# Pendant l'exécution : un mode par gestionnaire de paquets, exclusions ponctuelles
run upd-secu   0 alma9    RPM_RHEL=9 -- --no-apps --upgrade security --upgrade-exclude 'kernel*,nvidia*'
expect upd-secu 'upgrade --security --refresh --exclude=kernel\* --exclude=nvidia\*'
run upd-min    0 fedora44 PATH="$DNF5_PATH" RPM_FEDORA=44 -- --no-apps --upgrade minimal
expect upd-min 'upgrade-minimal --refresh'
run upd-yum    0 rhel7    RPM_RHEL=7 -- --no-apps --upgrade security
expect upd-yum 'yum -y .* update --security'
run upd-sync   0 rocky8   RPM_RHEL=8 -- --no-apps --upgrade sync
expect upd-sync 'distro-sync --refresh'
run upd-none   0 alma9    RPM_RHEL=9 -- --no-apps --no-upgrade
expect upd-none 'non demandée'
expect upd-none ' (upgrade|upgrade-minimal|distro-sync) --refresh' absent
run upd-stream 0 stream9  RPM_RHEL=9 -- --no-apps --upgrade security
expect upd-stream "ne publie pas d'avis de sécurité"
run upd-fedup  0 fedora44 PATH="$DNF5_PATH" RPM_FEDORA=44 FEDORA_RELEASED=45 -- --no-apps --no-upgrade --fedora-upgrade next
expect upd-fedup ' upgrade --refresh'
run upd-bad    1 alma9    RPM_RHEL=9 -- --upgrade tout
# Ensuite : dnf-automatic, dnf5-automatic, yum-cron
run auto-check 0 fedora44 PATH="$DNF5_PATH" RPM_FEDORA=44 -- --no-apps --auto-updates check
expect auto-check 'download_updates = no'
expect auto-check 'enable --now dnf5-automatic.timer'
run auto-all   0 rhel10   RPM_RHEL=10 -- --no-apps --auto-updates all --auto-reboot when-needed --auto-time 03:30
expect auto-all 'upgrade_type = default'
expect auto-all 'apply_updates = yes'
expect auto-all 'reboot = when-needed'
expect auto-all 'dnf-automatic.timer.d/configel.conf'
run auto-el9   2 alma9    RPM_RHEL=9 -- --no-apps --auto-updates all --auto-reboot when-needed
expect auto-el9 'auto-reboot non pris en charge'
expect auto-el9 'reboot = ' absent
run auto-secu  0 rhel7    RPM_RHEL=7 -- --no-apps --auto-security
expect auto-secu 'yum-cron.conf : \[commands\] update_cmd = security'
expect auto-secu 'enable --now yum-cron'
run auto-dl    0 rocky8   RPM_RHEL=8 -- --no-apps --auto-updates download --auto-reboot when-needed
expect auto-dl 'apply_updates = no'
expect auto-dl '--auto-reboot ignoré'
run auto-time  1 alma9    RPM_RHEL=9 -- --auto-updates all --auto-time 25:00
# Relance : déjà actives -> inchangées par défaut, désactivées si « no » est explicite
run auto-garde 0 alma9    RPM_RHEL=9 AUTOUPD=on -- --no-apps
expect auto-garde 'déjà actives'
expect auto-garde 'dnf-automatic.timer$' absent
run auto-stop  0 alma9    RPM_RHEL=9 AUTOUPD=on -- --no-apps --no-auto-updates
expect auto-stop 'systemctl disable --now dnf-automatic.timer'
run auto-seul  0 alma9    RPM_RHEL=9 -- --no-apps --auto-time 03:30
expect auto-seul 'préciser aussi --auto-updates'

echo "== Assistant interactif"
log="$WORK/assistant.log"
printf '\n%.0s' {1..80} | env -i HOME="${HOME:-/tmp}" TERM=dumb TMPDIR="$WORK" PATH="$DNF4_PATH" \
  OS_RELEASE="$HERE/os-release/rocky8" RPM_RHEL=8 SYSFS_PCI="$HERE/pci" SYSFS_DMI="$WORK/absent" \
  CONTAINER_FLAGS="$WORK/absent" OSTREE_FLAG="$WORK/absent" \
  CURL_DIRECT=ok bash "$SCRIPT" -n -i >"$log" 2>&1
check assistant 0 $? "$log"

# En simulation, les fausses commandes ne doivent recevoir aucun appel qui
# modifierait un vrai système : tout doit passer par run / try / write_file.
echo "== Aucune modification en simulation"
MUTATING='^(dnf|dnf5|yum) .*\b(install|upgrade|update|remove|erase|reinstall|downgrade|distro-sync|swap|config-manager|versionlock (add|delete)|module (enable|disable|reset)|system-upgrade (download|reboot)|offline reboot)\b'
MUTATING+='|^systemctl (enable|disable|start|stop|restart|reload|daemon-reload|mask)\b|^firewall-(cmd|offline-cmd) .*--(add|remove|set|reload)'
MUTATING+='|^(shutdown|reboot)\b|^subscription-manager (repos|config|register|attach)\b|^flatpak (install|update|uninstall|remote-add|remote-modify)\b'
MUTATING+='|^fwupdmgr (update|refresh|install)\b|^dconf update|^fedora-third-party enable|^amazon-linux-extras install|^yum-config-manager'
mut=$(grep -h 'STUB> ' "$WORK"/*.log | sed 's/^ *STUB> //' | grep -E "$MUTATING" | sort -u)
if [[ -z $mut ]]; then
  PASS=$((PASS + 1)); echo "  OK     simulation   aucun appel modifiant le système"
else
  FAIL=$((FAIL + 1)); echo "  ÉCHEC  simulation   appels réels détectés :"; printf '           %s\n' "${mut%%$'\n'*}"
  (( VERBOSE )) && printf '%s\n' "$mut"
fi
if "$HERE/cles_demandees.sh" "$WORK"; then PASS=$((PASS + 1)); echo "  OK     clés         toute clé demandée a une empreinte connue"
else FAIL=$((FAIL + 1)); echo "  ÉCHEC  clés         clé sans empreinte"; fi

echo
echo "Résultat : $PASS réussi(s), $FAIL échec(s)."
(( FAIL == 0 ))
