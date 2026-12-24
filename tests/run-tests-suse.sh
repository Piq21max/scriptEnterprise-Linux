#!/usr/bin/env bash
# =============================================================================
#  tests/run-tests-suse.sh - Banc de test de ConfigSUSE.sh, en simulation (-n)
#  Même principe que run-tests.sh : faux os-release, fausses commandes zypper, rpm...
#  Code retour : 0 si tous les cas donnent le résultat attendu, 1 sinon.
# =============================================================================
set -o pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$HERE/../ConfigSUSE.sh"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/configsuse-tests.XXXXXX") || exit 1
trap 'rm -rf -- "$WORK"' EXIT
mkdir -p "$WORK/repos.d"
PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); echo "  OK     $1"; }
ko() { FAIL=$((FAIL + 1)); echo "  ÉCHEC  $1"; }
# run NOM CODE OS_RELEASE [VAR=valeur...] -- options
run() {
  local name=$1 want=$2 osr=$3 envs=() rc; shift 3
  [[ $osr == /* ]] || osr="$HERE/os-release/$osr"
  while [[ $1 != -- ]]; do envs+=("$1"); shift; done; shift
  env -i HOME="${HOME:-/tmp}" TERM=dumb TMPDIR="$WORK" PATH="$HERE/stubs-suse:$HERE/stubs:/usr/bin:/bin" TODAY=2026-12-22 FIREWALLD=off \
    OS_RELEASE="$osr" ZYPP_DIR="$WORK/repos.d" ROOT_OPTS=rw SYSFS_PCI="$HERE/pci" SYSFS_DMI="$WORK/absent" CONTAINER_FLAGS="$WORK/absent" \
    "${envs[@]}" bash "$SCRIPT" -n --yes "$@" >"$WORK/$name.log" 2>&1 </dev/null; rc=$?
  if [[ $rc == "$want" ]] && ! grep -qE 'command not found|commande introuvable|syntax error|unbound variable|: (line|ligne) [0-9]+ ?:' "$WORK/$name.log"; then ok "$name (code $rc)"
  else ko "$name (code $rc, attendu $want)"; tail -n 5 "$WORK/$name.log"; fi
}
expect() {   # expect NOM MOTIF [absent]
  local found=""; grep -qE -- "$2" "$WORK/$1.log" && found=1
  if [[ -n $3 ]]; then if [[ -z $found ]]; then ok "$1 : sans « $2 »"; else ko "$1 : ne devrait pas contenir « $2 »"; fi
  elif [[ -n $found ]]; then ok "$1 : « $2 »"; else ko "$1 : devrait contenir « $2 »"; fi
}
FULL=(--apps "chrome,edge,brave,vscode,office,remmina,vlc,keepassxc,nvidia,podman,docker,grafana,netdata,gh,admin,reseau,fail2ban"
      --groups "development,virtualization,security,server-tools" --nodejs 22 --postgresql 17 --java "17,21" --python 3.12
      --packages "nginx,git" --lock nginx --firmware check --upgrade-exclude 'kernel-*' --auto-updates security --auto-reboot when-needed --auto-time 00:15
      --flatpaks slack --firewall enable --admin-source 10.0.0.0/8 --profile desktop --no-reboot)
touch "$WORK/scc"; echo inscrit > "$WORK/scc"; REG="SCC_FILE=$WORK/scc"

echo "== Analyse statique et code commun"
if bash -n "$SCRIPT"; then ok "bash -n"; else ko "bash -n"; fi
if command -v shellcheck >/dev/null; then if shellcheck "$SCRIPT"; then ok shellcheck; else ko shellcheck; fi; fi
if "$HERE/../outils/commun.sh" --verifier; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); fi

echo "== Toutes les versions maintenues, toutes les options"
for v in sles154 sles156 sles157 sles160 sles161 leap160 leap161 tumbleweed; do run "$v" 0 "$v" "$REG" -- "${FULL[@]}"; done
expect sles154 'LTSS \(abonnement\) jusqu.au 2026-12-31'
expect sles157 'support général jusqu.au 2031-07-31'
expect sles157 'SUSEConnect -p sle-module-containers/15.7/x86_64'
expect sles157 'SUSEConnect -p PackageHub/15.7/x86_64'
expect sles161 'SUSEConnect -p PackageHub/16.1/x86_64'
expect sles161 'sle-module|packman' absent
expect sles157 'contrôlée puis importée : https://packages.microsoft.com/keys/microsoft.asc'
expect leap161 'contrôlée puis importée : https://packages.microsoft.com/keys/microsoft-2025.asc'
expect leap161 'écriture de .*packman.repo'
expect leap161 'patch --with-interactive --category security|update --auto-agree'
expect leap161 'addlock kernel-\*'
expect leap161 'python312-pip'
expect leap161 'firewall-offline-cmd --add-port=22/tcp'
expect leap161 'source address="10.0.0.0/8"'
expect leap161 'SUSEConnect' absent
expect tumbleweed 'zyp dist-upgrade --auto-agree'
expect tumbleweed 'limitées au téléchargement'

echo "== Refus (code 1)"
for v in sles153 leap156 slmicro alma9 deb13; do run "refus-$v" 1 "$v" -- --no-apps; done
expect refus-alma9 'ConfigEL.sh'
expect refus-deb13 'ConfigDEB.sh'
expect refus-slmicro 'immuable'
run refus-immuable 1 leap161 ROOT_OPTS=ro,relatime -- --no-apps
{ cat "$HERE/os-release/sles161"; echo 'VARIANT_ID="server-sap-transactional"'; } > "$WORK/transactionnel"
run refus-transactionnel 1 "$WORK/transactionnel" -- --no-apps; expect refus-transactionnel 'mode immuable'
run refus-perime 1 sles154 TODAY=2027-01-01 -- --no-apps
run refus-app 1 leap161 -- --apps hashicorp
run refus-option 1 leap161 -- --php 8.3

echo "== Enregistrement, mises à jour, pare-feu"
run non-inscrite 0 sles157 -- --no-apps
expect non-inscrite 'Machine non enregistrée'
expect non-inscrite '\] SUSEConnect' absent
run maj-non 0 leap161 -- --no-apps --no-upgrade
expect maj-non 'zyp (update|patch|dist-upgrade --auto)' absent
run maj-secu 0 leap161 -- --no-apps --upgrade security
expect maj-secu 'zyp patch --with-interactive --category security'
run tw-secu 0 tumbleweed -- --no-apps --upgrade security
expect tw-secu 'remplacé par full'
run auto-garde 0 leap161 AUTOUPD=on -- --no-apps
expect auto-garde 'déjà actives'
run auto-non 0 leap161 AUTOUPD=on -- --no-apps --no-auto-updates
expect auto-non 'systemctl disable .*configsuse-update.timer'
run conteneur 0 leap161 CONTAINER=1 VIRT=kvm -- --no-apps --firewall enable
expect conteneur 'enable .*firewalld|qemu-guest-agent' absent
run vm 0 leap161 VIRT=vmware -- --no-apps
expect vm 'open-vm-tools'

echo "== Proxy, assistant, simulation"
run proxy-id 0 leap161 PROXY_PASS=Secret-2026 -- --no-apps -p proxy.exemple.local:3128 --proxy-user jdoe --persist-proxy
expect proxy-id 'Secret-2026' absent
expect proxy-id "rien n'est rendu permanent"
run proxy-perm 0 leap161 -- --no-apps -p proxy.exemple.local:3128 --persist-proxy
expect proxy-perm 'HTTP_PROXY="http://proxy.exemple.local:3128"'
run editeur-absent 0 leap161 GONE=netdata.cloud -- --apps netdata
expect editeur-absent "netdata : l'éditeur ne publie pas"
for v in sles157 leap161; do
  printf '\n%.0s' {1..90} | env -i HOME="${HOME:-/tmp}" TERM=dumb TMPDIR="$WORK" PATH="$HERE/stubs-suse:$HERE/stubs:/usr/bin:/bin" TODAY=2026-12-22 FIREWALLD=off \
    OS_RELEASE="$HERE/os-release/$v" ZYPP_DIR="$WORK/repos.d" ROOT_OPTS=rw SYSFS_PCI="$HERE/pci" SYSFS_DMI="$WORK/absent" CONTAINER_FLAGS="$WORK/absent" \
    bash "$SCRIPT" -n -i >"$WORK/assistant-$v.log" 2>&1
  rc=$?; if (( rc == 0 )) && grep -q '7/7' "$WORK/assistant-$v.log"; then ok "assistant $v"; else ko "assistant $v (code $rc)"; tail -n 5 "$WORK/assistant-$v.log"; fi
done
# Le programme de mise à jour quotidienne, tel qu'il serait écrit
gen() { bash -c 'eval "$(sed -n "/^do_autoupdates()/,/^}/p" "$1")"; DRY_RUN=1; AUTO_UPDATES=$2; AUTO_REBOOT=$3; AUTO_TIME=""; FAMILY=leap; UPDATER=/u
  write_file() { [[ $1 == /u ]] && printf "%s\n" "$2"; return 0; }; step() { :; }; info() { :; }; run() { :; }; svc_enable() { :; }; auto_label() { :; }; do_autoupdates' _ "$SCRIPT" "$1" "$2"; }
for m in "check never" "download never" "security when-needed" "all never"; do
  # shellcheck disable=SC2086  # deux mots voulus
  gen $m > "$WORK/maj"; if bash -n "$WORK/maj" && grep -q '^z refresh' "$WORK/maj"; then ok "programme quotidien ($m)"; else ko "programme quotidien ($m)"; cat "$WORK/maj"; fi
done
gen security when-needed > "$WORK/maj"
if [[ $(grep -c 'category security' "$WORK/maj") == 2 ]] && grep -q 'shutdown -r' "$WORK/maj"; then ok "correctifs en deux passages, redémarrage si nécessaire"; else ko "programme quotidien incomplet"; cat "$WORK/maj"; fi
mut=$(grep -hE 'STUB> (zypper|SUSEConnect|systemctl|firewall-(offline-)?cmd|flatpak (install|update|remote-(add|modify)))' "$WORK"/*.log | grep -vE -- '--help|--get-default-zone' | sort -u)
if [[ -z $mut ]]; then ok "simulation : aucun appel modifiant le système"; else ko "appels réels : $mut"; fi
if [[ -z $(ls -A "$WORK/repos.d") ]]; then ok "simulation : aucun fichier écrit"; else ko "fichiers écrits en simulation"; fi
if "$HERE/cles_demandees.sh" "$WORK"; then ok "toute clé demandée a une empreinte connue"; else ko "clé sans empreinte"; fi
echo; echo "Résultat : $PASS réussi(s), $FAIL échec(s)."
(( FAIL == 0 ))
