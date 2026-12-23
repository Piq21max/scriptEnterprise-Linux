#!/usr/bin/env bash
# =============================================================================
#  tests/run-tests-bsd.sh - Banc de test de ConfigBSD.sh, en simulation (-n)
#  Une seule fausse commande (stubs-bsd/commande) joue tous les outils des BSD. Chaque cas
#  passe dans plusieurs shells, proches de ceux des BSD : dash, busybox ash et mksh ou oksh
#  (ksh, obligatoire pour OpenBSD : printf y est externe, comme sur le vrai système).
#  « -u » : toute variable non définie est une erreur, seulement dans ces essais.
#  A lancer sans root. Code retour : 0 si tous les cas donnent le résultat attendu, 1 sinon.
# =============================================================================
set -o pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$HERE/../ConfigBSD.sh"
if (( EUID == 0 )); then              # en root, le script ignore volontairement les variables de test
  exec setpriv --reuid=65534 --regid=65534 --clear-groups env -i PATH="$PATH" TERM=dumb OKSH="$OKSH" GARDER="$GARDER" bash "$0"
fi
WORK=$(mktemp -d "${TMPDIR:-/tmp}/configbsd-tests.XXXXXX") || exit 1
trap '[[ -n $GARDER ]] || rm -rf -- "$WORK"' EXIT
mkdir -p "$WORK/bin" "$WORK/bin-ksh" "$WORK/vide"
for c in uname freebsd-version sysctl pkg pkg_add pkg_info pkgin pkg_admin fetch ftp sshd sysrc service rcctl crontab syspatch fw_update \
         pfctl npfctl bectl zpool kldload shutdown freebsd-update install logger; do cp "$HERE/stubs-bsd/commande" "$WORK/bin/$c"; done
cp "$HERE/stubs-bsd/commande" "$WORK/bin-ksh/printf"
PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); echo "  OK     $1"; }
ko() { FAIL=$((FAIL + 1)); echo "  ÉCHEC  $1"; }
KSH=""; for k in "$OKSH" oksh mksh; do [[ -n $k ]] && command -v "$k" >/dev/null && { KSH=$k; break; }; done
[[ -n $KSH ]] || { echo "oksh ou mksh est nécessaire pour simuler OpenBSD."; exit 1; }
SHELLS=(dash); command -v busybox >/dev/null && SHELLS+=("busybox ash")

# run NOM CODE SYSTÈME VERSION [VAR=valeur...] -- options
run() {
  local name=$1 want=$2 os=$3 rel=$4 envs=() rc sh list path osr; shift 4
  while [[ $1 != -- ]]; do envs+=("$1"); shift; done; shift
  osr="$WORK/absent"; [[ $os == FreeBSD ]] && osr="$HERE/os-release-bsd/freebsd"
  list=("${SHELLS[@]}"); path="$WORK/bin:/usr/bin:/bin"
  if [[ $os == OpenBSD ]]; then list=("$KSH"); path="$WORK/bin-ksh:$path"; fi
  for sh in "${list[@]}"; do
    : > "$WORK/$name.appels"; : > "$WORK/$name.appels.proxy"
    # shellcheck disable=SC2086  # « busybox ash » : deux mots
    env -i HOME=/tmp TERM=dumb TMPDIR="$WORK" PATH="$path" TODAY=20261223 JOURNAL="$WORK/$name.appels" FAKE_OS="$os" FAKE_REL="$rel" \
      OS_RELEASE="$osr" MARKS="$WORK/vide" "${envs[@]}" "$WORK/garde" $sh -u "$SCRIPT" "${MODE:---yes}" -n "$@" >"$WORK/$name.log" 2>&1 <"${IN:-/dev/null}"; rc=$?
    if [[ $rc == "$want" ]] && ! grep -qiE 'not found|introuvable$|syntax error|unbound|parameter not set|unexpected' "$WORK/$name.log"; then ok "$name [$sh] (code $rc)"
    else ko "$name [$sh] (code $rc, attendu $want)"; grep -niE 'not found|introuvable$|syntax error|unbound|parameter not set|unexpected|ERREUR|line [0-9]+' "$WORK/$name.log" | head -n 4; fi
  done
}
# Le script efface les variables inconnues ; en simulation sans root, celles des fausses
# commandes doivent survivre : la « garde » les fige dans un fichier relu par chaque appel.
cat > "$WORK/garde" <<'G'
#!/bin/sh
export -p | grep -E '^(export|declare -x) (FAKE_|JOURNAL)' > "$TMPDIR/variables"
exec "$@"
G
chmod +x "$WORK/garde"
for c in "$WORK/bin"/* "$WORK/bin-ksh"/*; do sed -i "2i . $WORK/variables" "$c"; done

expect() {   # expect NOM MOTIF [absent]
  local found=""; grep -qE -- "$2" "$WORK/$1.log" && found=1
  if [[ -n $3 ]]; then if [[ -z $found ]]; then ok "$1 : sans « $2 »"; else ko "$1 : ne devrait pas contenir « $2 »"; fi
  elif [[ -n $found ]]; then ok "$1 : « $2 »"; else ko "$1 : devrait contenir « $2 »"; fi
}
# shellcheck disable=SC2054  # virgules voulues : listes passées au script
FULL=(--apps admin,reseau,sudo,prometheus,netdata,nginx,bruteforce --groups development,security,server-tools --php 8.4 --nodejs 24 --postgresql 18
      --java 21 --python 3.13 --packages nginx,git --upgrade security --auto-updates security --auto-reboot when-needed --auto-time 03:05
      --firewall enable --open 80,443 --admin-source 10.0.0.0/8 --hardening --firmware apply --reboot)

echo "== Analyse statique"
for s in dash "$KSH" "bash --posix"; do $s -n "$SCRIPT" && ok "syntaxe $s"; done
if command -v shellcheck >/dev/null; then if shellcheck "$SCRIPT"; then ok shellcheck; else ko shellcheck; fi; fi
# Ce que ShellCheck ne voit pas : options propres à GNU ou à un seul BSD, interdits d'écriture
if grep -nE "^[^#]*([= (][$]'|sed -i|stat -[cf]|grep -P|date -d|mktemp -[pt]|sha256 -c|read -s)" "$SCRIPT"; then ko "option non portable"; else ok "aucune option non portable"; fi
if grep -nE '\$\{[A-Za-z_]+(#|%)+[^}"]*\|' "$SCRIPT"; then ko "« | » sans guillemets dans un motif : autre sens dans le ksh d'OpenBSD"; else ok "motifs avec « | » entre guillemets"; fi
if grep -nE '^[^#]*printf[^|]*PROXY_PASS|echo[^|]*PROXY_PASS|<<.*PROXY_PASS' "$SCRIPT"; then ko "secret passé à printf ou echo"; else ok "secret jamais passé à printf ou echo"; fi

echo "== Toutes les versions maintenues, toutes les options"
run f15 0 FreeBSD 15.2-RELEASE FAKE_PKGBASE=1 FAKE_ZFS=zroot -- "${FULL[@]}"
run f14 0 FreeBSD 14.5-RELEASE-p5 -- "${FULL[@]}"
run o80 0 OpenBSD 8.0 -- "${FULL[@]}"
run o79 0 OpenBSD 7.9 -- "${FULL[@]}"
run n11 0 NetBSD 11.1 -- "${FULL[@]}"
run n10 0 NetBSD 10.2_STABLE -- "${FULL[@]}"
expect f15 'pkg upgrade -y -r FreeBSD-base'
expect f15 'pkg upgrade -y -v -r FreeBSD-ports'
expect f15 'freebsd-update' absent
expect f15 'bectl create configbsd-'
expect f14 'freebsd-update --not-running-from-cron fetch install'
expect f14 'pkg upgrade -y -v -r FreeBSD-ports|r FreeBSD-base' absent
expect f14 'pkg upgrade -y -v -r FreeBSD$'
expect f15 'pass in quick proto tcp from <admin> to any port \{ 22 \} no state'
expect f15 'overload <bruteforce>'
expect f15 'pass in proto tcp to any port \{ 80, 443 \}'
expect f15 'pass in proto tcp from <admin> to any port 9100'
expect f15 'écriture de /etc/sysctl.conf'
expect f15 'cron de root : 05 03 \* \* \* /usr/local/sbin/configbsd-update'
expect f15 'sysrc ntpd_enable=YES'
expect f15 'service ntpd start'
expect f15 'écriture de /etc/periodic.conf'
expect f14 'periodic.conf' absent
expect o80 'rcctl enable node_exporter'
expect f15 'pkg install -y node24 npm-node24'
expect o80 '\[simulation\] syspatch'
expect o80 'pkg_add -Iu'
expect o80 'pkg_add -I bash vim-- git'
expect o80 'pkg_add -I jdk%21'
expect o80 'pkg_add -I python%3$'
expect o80 "netdata.*n'existe pas|Netdata.*n'existe pas"
expect o80 'écriture de /etc/sysctl.conf' absent
expect o79 'plus ceux des paquets'
expect n11 'pass in final proto tcp to any port 22'
expect n11 'pkgin -y install nodejs>=24<25'
expect n11 'ne signe pas ses paquets'
expect n10 'NetBSD 10.2 '

echo "== Refus (code 1)"
run vieux-f 1 FreeBSD 13.5-RELEASE -- --no-apps;            expect vieux-f 'migrer vers FreeBSD 14 ou 15'
run dev-f 1 FreeBSD 16.0-CURRENT -- --no-apps;              expect dev-f 'version de développement'
run vieux-o 1 OpenBSD 7.8 -- --no-apps;                     expect vieux-o 'deux dernières versions'
run dev-o 1 OpenBSD 8.0 FAKE_STATE=-current -- --no-apps
run vieux-n 1 NetBSD 9.5 -- --no-apps
run dragonfly 1 DragonFly 6.4-RELEASE -- --no-apps;         expect dragonfly 'non signés'
run linux 1 Linux 6.8.0 -- --no-apps;                       expect linux 'ConfigLinux.sh'
for t in "usr/local/opnsense/version/core|OPNsense" "etc/pfSense-rc|pfSense" "data/freenas-v1.db|TrueNAS" "conf/config.xml|interface web"; do
  d="$WORK/marque"; rm -rf "$d"; mkdir -p "$d/$(dirname "${t%%|*}")"; : > "$d/${t%%|*}"
  run "refus-${t#*|}" 1 FreeBSD 15.1-RELEASE MARKS="$d" -- --no-apps; expect "refus-${t#*|}" "${t#*|}"
done
run ghost 1 FreeBSD 15.2-RELEASE OS_RELEASE="$HERE/os-release-bsd/ghostbsd" -- --no-apps; expect ghost 'dérivé de FreeBSD'
run opt-app 1 FreeBSD 15.2-RELEASE -- --apps nimporte
run opt-paquet 1 FreeBSD 15.2-RELEASE -- --packages 'nginx;id'
run opt-cidr 1 FreeBSD 15.2-RELEASE -- --admin-source 10.0.0.999/8
run opt-ports 1 FreeBSD 15.2-RELEASE -- --open '80 ; id'
run opt-ligne 1 FreeBSD 15.2-RELEASE -- --packages $'nginx\nid;'
run opt-seule 1 FreeBSD 15.2-RELEASE -- --upgrade
run mdp-ligne 1 FreeBSD 15.2-RELEASE PROXY_PASS=$'a\nb' -- -p proxy.exemple.local:3128 --proxy-user jdoe

echo "== Cas particuliers"
run f144 0 FreeBSD 14.4-RELEASE TODAY=20270102 -- --no-apps; expect f144 'ne reçoit plus de correctifs'
run branche 1 FreeBSD 14.9-RELEASE TODAY=20290101 -- --no-apps
run jail 0 FreeBSD 15.2-RELEASE FAKE_JAIL=1 OS_RELEASE="$WORK/absent" -- --no-apps --firewall enable --hardening
expect jail 'firewall enable ignoré'
expect jail 'ntpd|pf_enable|freebsd-update --not' absent
run stable-o 0 OpenBSD 8.0 FAKE_STATE=-stable -- --no-apps; expect stable-o '\[simulation\] syspatch' absent
run riscv 0 OpenBSD 8.0 FAKE_ARCH=riscv64 -- --no-apps;     expect riscv 'pas de correctifs binaires pour riscv64'
run vm-kvm 0 OpenBSD 8.0 FAKE_VM=QEMU -- --no-apps;         expect vm-kvm 'ISA'
run vm-esx 0 FreeBSD 15.2-RELEASE FAKE_VM=vmware -- --no-apps; expect vm-esx 'open-vm-tools-nox11'
d="$WORK/depot"; mkdir -p "$d/usr/pkg/etc/pkgin"; f="$d/usr/pkg/etc/pkgin/repositories.conf"
for u in ftp://ftp.NetBSD.org/pub/x/All http://cdn.NetBSD.org/pub/x/All; do
  echo "$u" > "$f"; run "depot-${u%%:*}" 0 NetBSD 11.1 MARKS="$d" -- --no-apps; expect "depot-${u%%:*}" 'passage en HTTPS'
done
echo "https://cdn.NetBSD.org/pub/x/All" > "$f"; run depot-https 0 NetBSD 11.1 MARKS="$d" -- --no-apps; expect depot-https 'passage en HTTPS|en clair' absent
echo "http://miroir.exemple.local/All" > "$f"; run depot-autre 2 NetBSD 11.1 MARKS="$d" -- --no-apps; expect depot-autre 'en clair'
run rien 0 FreeBSD 15.2-RELEASE -- --no-apps --no-upgrade
expect rien 'freebsd-update|pkg upgrade|écriture de|shutdown' absent
run ssh-port 0 FreeBSD 15.2-RELEASE FAKE_SSH=2222 SSH_CONNECTION='192.0.2.1 5000 192.0.2.2 2022' -- --no-apps --firewall enable
expect ssh-port 'port \{ 2022, 2222 \} no state'
run reveil 0 NetBSD 11.1 -- --no-apps --auto-updates all --auto-reboot when-needed; expect reveil 'sans effet'
run desactive 0 FreeBSD 15.2-RELEASE -- --no-apps --no-auto-updates; expect desactive 'ligne configbsd retirée'

echo "== Proxy et secret"
MDP="S€cret/2026:@#\\\"'%n"
for s in "FreeBSD 15.2-RELEASE" "OpenBSD 8.0" "NetBSD 11.1"; do
  n="proxy-${s%% *}"
  # shellcheck disable=SC2086  # système et version : deux mots
  run "$n" 0 $s FAKE_NET=proxy PROXY_PASS="$MDP" -- --no-apps -p proxy.exemple.local:3128 --proxy-user jdoe --persist-proxy
  if grep -qF -- "$MDP" "$WORK/$n.log" "$WORK/$n.appels" || grep -q '%53%e2%82%ac' "$WORK/$n.log" "$WORK/$n.appels"; then ko "$n : secret visible dans la sortie ou les arguments"
  else ok "$n : secret absent de la sortie et des arguments"; fi
  expect "$n" "rien n'est rendu permanent"
done
# Identifiant : à part (HTTP_PROXY_AUTH) pour libfetch et freebsd-update, dans l'adresse pour ftp
P=p.exemple.local:3128 C=%6a%64%6f%65:%61%3a%62%40%63%2f%25
for s in "FreeBSD 15.2-RELEASE|http://$P http://$P basic:*:jdoe:a:b@c/%" "NetBSD 11.1|http://$C@$P http://$P basic:*:jdoe:a:b@c/%" "OpenBSD 8.0|http://$C@$P  "; do
  n="identifiant-${s%% *}"; v=${s%%|*}
  # shellcheck disable=SC2086
  run "$n" 0 $v FAKE_NET=proxy http_proxy=http://p.exemple.local:3128 PROXY_USER=jdoe PROXY_PASS='a:b@c/%' -- --no-apps
  if [[ $(tail -n 1 "$WORK/$n.appels.proxy") == "${s#*|}" ]]; then ok "$n : transmis comme prévu"; else ko "$n : transmis « $(tail -n 1 "$WORK/$n.appels.proxy") »"; fi
  expect "$n" 'accent' absent
done
expect proxy-FreeBSD 'accent'; expect proxy-NetBSD 'accent'; expect proxy-OpenBSD 'accent' absent
run proxy-auto 0 FreeBSD 15.2-RELEASE FAKE_NET=proxy http_proxy=http://jdoe:Secret-2026@vieux.exemple.local:3128 -- --no-apps
expect proxy-auto 'Proxy : http://vieux.exemple.local:3128'
expect proxy-auto 'Secret-2026' absent
run proxy-refus 1 FreeBSD 15.2-RELEASE -- --no-apps -p 'http://jdoe:Secret-2026@proxy.exemple.local:3128'; expect proxy-refus 'Secret-2026' absent
printf '\n%.0s' {1..120} > "$WORK/entrees"        # « Entrée » à chaque question
IN="$WORK/entrees" MODE=-i run questions 0 OpenBSD 8.0 FAKE_NET=proxy PROXY_PASS="$MDP" -- -p proxy.exemple.local:3128 --proxy-user jdoe
expect questions 'Mises à jour auto. +inchangées'

echo "== Assistant"
for s in "FreeBSD 15.2-RELEASE" "OpenBSD 8.0" "NetBSD 11.1"; do
  # shellcheck disable=SC2086
  IN="$WORK/entrees" MODE=-i run "assistant-${s%% *}" 0 $s --; expect "assistant-${s%% *}" 'Mise à jour maintenant +full'
done

echo "== Fichier tronqué, simulation sans effet"
n=$(LC_ALL=C sed 's/^\({ main .* }\) .*/\1/' "$SCRIPT" | wc -c); bad=0
for c in $(seq 700 2999 "$n") $(seq $((n - 40)) $((n - 2))); do
  head -c "$c" "$SCRIPT" > "$WORK/coupe.sh"
  out=$(env -i PATH="$WORK/bin:/usr/bin:/bin" TMPDIR="$WORK" dash "$WORK/coupe.sh" --version 2>/dev/null)
  [[ $out == *ConfigBSD* ]] && bad=$c
done
if (( ! bad )) && [[ $(dash "$SCRIPT" --version) == "ConfigBSD.sh "* ]]; then ok "script tronqué : rien n'est lancé"; else ko "script tronqué à $bad octets"; fi
mut=$(cat "$WORK"/*.appels | grep -vE '^(uname|sysctl -n|freebsd-version|pkg (-N|which|info|audit -q)|pkg_info|fetch|ftp|sshd|printf|crontab -l|zpool list|bectl check|sysrc -[nc]|rcctl (get|check)|service [a-z_-]+ status|pfctl -s|npfctl show)' | sort -u)
if [[ -z $mut ]]; then ok "simulation : aucun appel modifiant le système"; else ko "appels réels : $mut"; fi
echo; echo "Résultat : $PASS réussi(s), $FAIL échec(s)."
(( FAIL == 0 ))
