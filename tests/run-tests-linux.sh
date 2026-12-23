#!/usr/bin/env bash
# =============================================================================
#  tests/run-tests-linux.sh - Banc de test du lanceur ConfigLinux.sh
#  Sans root : reconnaissance, intégrité, réseau (faux curl, faux wget), environnement.
#  En root (directement, ou par sudo sans mot de passe) : mêmes garanties avec un faux
#  script enfant inoffensif. Rien n'est installé ni modifié.
# =============================================================================
# shellcheck disable=SC2015,SC2016,SC2329  # ok et ko réussissent toujours ; texte littéral voulu
set -o pipefail
HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$HERE/.." && pwd)
if (( EUID == 0 )) && [[ $1 != --root ]]; then      # la partie sans root tourne sous « nobody »
  t=$(mktemp -d); chmod 755 "$t"; cp -a "$ROOT" "$t/depot"; chown -R nobody "$t"
  setpriv --reuid=nobody --clear-groups env HOME="$t" TMPDIR="$t" SANS_SUDO=1 bash "$t/depot/tests/run-tests-linux.sh"; r1=$?
  rm -rf "$t"; bash "$0" --root; r2=$?
  exit $(( r1 || r2 ))
fi
WORK=$(mktemp -d "${TMPDIR:-/tmp}/configlinux-tests.XXXXXX") || exit 1
trap 'rm -rf "$WORK"' EXIT
PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); echo "  OK     $1"; }
ko() { FAIL=$((FAIL + 1)); echo "  ÉCHEC  $1"; }
# t LIBELLÉ CODE MOTIF -- COMMANDE : code retour et texte attendus (motif « ! x » = x absent)
t() {
  local label=$1 code=$2 re=$3 rc out; shift 4
  out=$("$@" 2>&1 </dev/null); rc=$?; printf '%s\n' "$out" > "$WORK/dernier.log"
  if (( rc != code )); then ko "$label (code $rc au lieu de $code)"; tail -n 6 "$WORK/dernier.log"; return; fi
  if [[ $re == "! "* ]]; then grep -qE -- "${re#! }" "$WORK/dernier.log" && { ko "$label (« ${re#! } » présent)"; return; }
  elif [[ -n $re ]] && ! grep -qE -- "$re" "$WORK/dernier.log"; then ko "$label (« $re » absent)"; tail -n 6 "$WORK/dernier.log"; return; fi
  ok "$label"
}
sha() { sha256sum < "$1" | cut -d' ' -f1; }

# Faux script enfant : décrit ce qu'il a reçu
fake() {
  cat > "$1" <<'F'
#!/usr/bin/env bash
echo "ENFANT $0"; printf 'ARG<%s>\n' "$@"; echo "UMASK $(umask)"
echo "DROITS $(stat -c '%a %u' "$0") $(stat -c '%a %u' "$(dirname "$0")")"
while IFS= read -r -d '' e; do echo "ENV ${e%%=*}"; done < /proc/$$/environ
echo "PASS<$PROXY_PASS> URL<$PROXY_URL> USER<$PROXY_USER>"
type piege >/dev/null 2>&1 && echo "FONCTION IMPORTEE"
for f in /proc/[0-9]*/cmdline; do tr '\0' ' ' < "$f" 2>/dev/null; echo; done | grep -c -- "${PROXY_PASS:-aucun-secret}" | sed 's/^/SECRETS VISIBLES /'
case $1 in --code) exit "$2" ;; esac
F
  chmod 755 "$1"
}
KEEP=" PATH HOME TERM LANG LANGUAGE LC_ALL LC_CTYPE LC_MESSAGES TZ USER LOGNAME SHELL SSH_CONNECTION SUDO_USER SUDO_UID SUDO_GID PROXY_URL PROXY_USER PROXY_PASS UBUNTU_PRO_TOKEN http_proxy https_proxy no_proxy HTTP_PROXY HTTPS_PROXY NO_PROXY OS_RELEASE TMPDIR PWD SHLVL OLDPWD _ "
env_ok() {        # env_ok LIBELLÉ : aucune variable hors liste dans l'environnement reçu
  local v bad=""
  while read -r _ v; do [[ $KEEP == *" $v "* ]] || bad+=" $v"; done < <(grep '^ENV ' "$WORK/dernier.log")
  if [[ -z $bad ]] && grep -q '^ENV PATH' "$WORK/dernier.log"; then ok "$1"; else ko "$1 : ${bad:-aucune variable reçue}"; fi
}
secret='p@ss "w\rd é$HOME `id` ='

if [[ $1 != --root ]]; then
L=$ROOT/ConfigLinux.sh
echo "== Analyse statique et empreintes"
if bash -n "$L"; then ok "bash -n"; else ko "bash -n"; fi
if command -v shellcheck >/dev/null; then if shellcheck "$L"; then ok shellcheck; else ko shellcheck; fi; fi
if "$ROOT/outils/commun.sh" --verifier; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); fi
if "$ROOT/outils/empreintes.sh" --verifier; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); fi

echo "== Reconnaissance du système"
mkdir "$WORK/bsd"; printf '#!/bin/sh\necho FreeBSD\n' > "$WORK/bsd/uname"; chmod +x "$WORK/bsd/uname"
for f in "$HERE"/os-release/*; do
  n=${f##*/}
  case $n in
    deb*|ubuntu*|ub*|mint*|lmde*|kali*|pop*) want=ConfigDEB; p=$HERE/stubs-deb ;;
    sles*|leap*|tumbleweed|slmicro) want=ConfigSUSE; p=$HERE/stubs-suse ;;
    *) want=ConfigEL; p=$HERE/stubs ;;
  esac
  t "$n -> $want" 0 "$want.sh est vérifié" -- env PATH="$p:/usr/bin:/bin" OS_RELEASE="$f" "$L" --check --offline
done
t "FreeBSD (bash installé) : renvoi vers ConfigBSD.sh" 1 'ConfigBSD.sh' -- env PATH="$WORK/bsd:/usr/bin:/bin" "$L" --check --offline
printf 'ID=arch\nPRETTY_NAME="Arch Linux"\n' > "$WORK/arch"; t "Arch refusée" 1 'non prise en charge' -- env OS_RELEASE="$WORK/arch" "$L" --check --offline
printf 'ID=alpine\nPRETTY_NAME="Alpine"\n' > "$WORK/alpine"; t "Alpine : renvoi vers les modèles" 1 'conteneurs/' -- env OS_RELEASE="$WORK/alpine" "$L" --check --offline
printf 'ID=debian\nPRETTY_NAME="$(touch %s/piege)"\n' "$WORK" > "$WORK/hostile"
t "os-release hostile : lu, jamais exécuté" 0 '' -- env PATH="$HERE/stubs-deb:/usr/bin:/bin" OS_RELEASE="$WORK/hostile" "$L" --check --offline
if [[ -e $WORK/piege ]]; then ko "commande d'os-release exécutée"; else ok "aucune commande d'os-release exécutée"; fi

D=$WORK/d; mkdir "$D"; cp "$L" "$D/"; fake "$D/ConfigDEB.sh"; H=$(sha "$D/ConfigDEB.sh")
deb=(env PATH="$HERE/stubs-deb:/usr/bin:/bin" OS_RELEASE="$HERE/os-release/deb13")

echo "== Intégrité"
t "script modifié refusé (code 3)" 3 'Empreinte incorrecte' -- "${deb[@]}" "$D/ConfigLinux.sh" -n --yes
if grep -q '^ENFANT' "$WORK/dernier.log"; then ko "le script modifié a été lancé"; else ok "le script modifié n'a pas été lancé"; fi
t "--sha256 : script modifié assumé" 0 '^ENFANT' -- "${deb[@]}" "$D/ConfigLinux.sh" -n --yes --sha256 "$H"
t "--sha256 : mauvaise empreinte refusée" 3 'Empreinte incorrecte' -- "${deb[@]}" "$D/ConfigLinux.sh" -n --yes --sha256 "$(sha "$L")"
t "--sha256 : format contrôlé" 1 '64 caractères' -- "${deb[@]}" "$D/ConfigLinux.sh" -n --yes --sha256 abc
t "--ref : chemin contrôlé" 1 'Référence invalide' -- "${deb[@]}" "$D/ConfigLinux.sh" --check --ref ../../autre
mkdir "$WORK/vide"; cp "$L" "$WORK/vide/"
t "--offline sans script" 1 'absent de' -- "${deb[@]}" "$WORK/vide/ConfigLinux.sh" --check --offline
sed 's/^readonly SUM_ConfigDEB=.*/readonly SUM_ConfigDEB=""/' "$L" > "$WORK/vide/Sans.sh"
t "empreinte de référence absente : refus" 3 'absente ou mal formée' -- "${deb[@]}" bash "$WORK/vide/Sans.sh" --check --offline
t "lecture depuis un tube refusée" 3 'curl \| bash' -- bash -c "cat '$L' | bash"
t "lecture par substitution refusée" 3 'curl \| bash' -- bash -c "bash <(cat '$L') --check"
bad=0 n=$(LC_ALL=C sed 's/^\({ main .* }\) .*/\1/' "$L" | wc -c); n=$((n - 1))   # fin de la dernière commande
for c in $(seq 500 1499 "$n") $(seq $((n - 40)) $((n - 1))); do                 # partout, puis octet par octet
  head -c "$c" "$L" > "$D/Coupe.sh"
  out=$("${deb[@]}" bash "$D/Coupe.sh" -n --yes --offline --sha256 "$H" 2>&1 </dev/null)
  [[ $out == *ENFANT* || $out == *"= ConfigLinux 20"* ]] && bad=$c
done
if (( ! bad )); then ok "lanceur tronqué : rien n'est lancé"; else ko "lanceur tronqué à $bad octets sur $n : quelque chose a été lancé"; fi
head -c "$n" "$L" > "$D/Coupe.sh"               # témoin : l'essai voit bien un lancement
out=$("${deb[@]}" bash "$D/Coupe.sh" -n --yes --offline --sha256 "$H" 2>&1 </dev/null)
if [[ $out == *ENFANT* ]]; then ok "témoin : lanceur entier lancé"; else ko "témoin de l'essai de coupure"; fi
t "sans root et sans -n : refus" 1 'root' -- "${deb[@]}" "$D/ConfigLinux.sh" --yes

echo "== Transmission au script lancé"
t "options transmises telles quelles" 0 '^ARG<\$\(touch x\) ; a  b>$' -- "${deb[@]}" "$D/ConfigLinux.sh" -n --yes --sha256 "$H" --packages '$(touch x) ; a  b'
t "options du lanceur non transmises" 0 '! ^ARG<(--sha256|--offline)' -- "${deb[@]}" "$D/ConfigLinux.sh" -n --yes --offline --sha256 "$H"
for c in 0 1 2 130; do t "code retour $c conservé" "$c" '' -- "${deb[@]}" "$D/ConfigLinux.sh" --code "$c" -n --yes --offline --sha256 "$H"; done
piege() { :; }; export -f piege; echo "touch $WORK/bashenv" > "$WORK/be"
hostile=(env BASH_ENV="$WORK/be" ENV="$WORK/be" LD_LIBRARY_PATH=/nulle/part PYTHONPATH=/x CURL_HOME="$WORK" PERL5LIB=/x CDPATH=/ SHELLOPTS=xtrace IFS=x
  PROXY_URL=proxy.exemple.local:3128 PROXY_USER=jdoe PROXY_PASS="$secret" PATH="$HERE/stubs-deb:/usr/bin:/bin" OS_RELEASE="$HERE/os-release/deb13")
t "environnement hostile" 0 '^ENFANT' -- "${hostile[@]}" "$D/ConfigLinux.sh" -n --yes --offline --sha256 "$H"
env_ok "environnement : seules les variables prévues passent"
if [[ -e $WORK/bashenv ]]; then ko "BASH_ENV exécuté"; else ok "BASH_ENV ignoré"; fi
if grep -q 'FONCTION IMPORTEE' "$WORK/dernier.log"; then ko "fonction héritée importée"; else ok "fonctions héritées ignorées"; fi
if grep -qF "PASS<$secret> URL<http://proxy.exemple.local:3128> USER<jdoe>" "$WORK/dernier.log"; then ok "proxy et mot de passe transmis intacts"; else ko "proxy mal transmis"; grep PASS "$WORK/dernier.log"; fi
if grep -q '^SECRETS VISIBLES 0' "$WORK/dernier.log"; then ok "mot de passe absent de la liste des processus"; else ko "mot de passe visible"; fi
if [[ $(grep -cF "$secret" "$WORK/dernier.log") == 1 ]]; then ok "mot de passe jamais affiché par le lanceur"; else ko "mot de passe affiché"; fi
t "lancé par « bash fichier » : même protection" 0 '! FONCTION IMPORTEE' -- "${hostile[@]}" BASH_ENV= bash "$D/ConfigLinux.sh" -n --yes --offline --sha256 "$H"
grep -q '^UMASK 0022' "$WORK/dernier.log" && ok "umask 022 pour le script lancé" || ko "umask"
grep -q "^DROITS 500 $EUID 700 $EUID" "$WORK/dernier.log" && ok "copie privée (500, dossier 700)" || ko "droits de la copie"
p=$(sed -n 's/^ENFANT //p' "$WORK/dernier.log")
if [[ $p != "$D/"* && ! -e $p ]]; then ok "copie exécutée, puis supprimée"; else ko "copie : $p"; fi

echo "== Téléchargement (faux curl)"
N=$WORK/net; mkdir "$N"; cp "$HERE"/stubs-deb/* "$N/"; rm -f "$N/curl"
cat > "$N/curl" <<F
#!/bin/bash
# Faux curl : note ses arguments ; répond selon les fichiers de $N
printf '%s\n' "\$*" >> "$N/appels"; out=/dev/null px=""
while (( \$# )); do case \$1 in -o) out=\$2; shift ;; --proxy) px=\$2; shift ;; -K) cat >> "$N/stdin" ;; esac; last=\$1; shift; done
if [[ \$out == /dev/null ]]; then if [[ -n \$px ? -e $N/proxy_ok : -e $N/direct_ok ]]; then :; fi; fi
if [[ -n \$px ]]; then ok=$N/proxy_ok; else ok=$N/direct_ok; fi
if [[ \$out == /dev/null ]]; then [[ -e \$ok ]] && printf 301 || printf 000; exit 0; fi
[[ -e \$ok ]] || { echo "curl: (7) connexion impossible" >&2; exit 7; }
[[ -e $N/code ]] && exit "\$(<"$N/code")"
cat "$N/reponse" > "\$out"
F
sed -i '/? -e/d' "$N/curl"; chmod +x "$N/curl"
net=(env PATH="$N:/usr/bin:/bin" OS_RELEASE="$HERE/os-release/deb13"); V=$WORK/vide/ConfigLinux.sh
touch "$N/direct_ok"; cp "$ROOT/ConfigDEB.sh" "$N/reponse"
t "script téléchargé et vérifié" 0 'est vérifié et prêt' -- "${net[@]}" "$V" --check
a=$(grep -- '-o /run\|-o /tmp\|configlinux\.' "$N/appels" | tail -n 1)
if [[ $a == "-q --proto =https --tlsv1.2 "* && $a == *"--max-redirs 0 --max-filesize"* && $a == *"/v$(sed -n 's/^readonly SCRIPT_VERSION="\(.*\)".*/\1/p' "$L" | cut -d'"' -f1)/ConfigDEB.sh" ]]; then ok "curl : HTTPS strict, version figée"; else ko "arguments de curl : $a"; fi
if grep -qE -- '(^| )(-k|--insecure)( |$)' "$N/appels"; then ko "certificat non contrôlé"; else ok "certificat toujours contrôlé"; fi
echo '# ajout' >> "$N/reponse"; t "réponse altérée refusée" 3 'Empreinte incorrecte' -- "${net[@]}" "$V" -n --yes
echo '<html>Page du proxy</html>' > "$N/reponse"; t "page d'erreur refusée" 3 'Empreinte incorrecte' -- "${net[@]}" "$V" -n --yes
: > "$N/reponse"; t "réponse vide refusée" 3 'Empreinte incorrecte' -- "${net[@]}" "$V" -n --yes
head -c 5000000 /dev/zero > "$N/reponse"; t "fichier trop gros arrêté" 1 "n'a pas pu être téléchargé" -- "${net[@]}" "$V" -n --yes
echo 22 > "$N/code"; t "404 : message clair" 1 'refusé par le serveur' -- "${net[@]}" "$V" -n --yes
echo 60 > "$N/code"; t "certificat refusé : message clair" 1 'certificat racine' -- "${net[@]}" "$V" -n --yes; rm "$N/code" "$N/direct_ok"
t "pas d'Internet : message clair" 1 '--proxy' -- "${net[@]}" "$V" -n --yes
cp "$ROOT/ConfigDEB.sh" "$N/reponse"; touch "$N/proxy_ok"
t "proxy déjà connu utilisé (--yes)" 0 'par le proxy http://px.exemple.local:3128' -- "${net[@]}" https_proxy=http://a:b@px.exemple.local:3128 "$V" --check
: > "$N/appels"; : > "$N/stdin"
t "proxy avec identifiant" 0 'est vérifié' -- "${net[@]}" PROXY_PASS="$secret" "$V" --check -p px.exemple.local:3128 --proxy-user jdoe
if grep -qF 'p@ss' "$N/appels"; then ko "mot de passe dans les arguments de curl"; else ok "mot de passe absent des arguments de curl"; fi
if grep -qF 'jdoe:p@ss' "$N/stdin"; then ok "mot de passe donné à curl par l'entrée standard"; else ko "mot de passe non transmis à curl"; fi
t "identifiant dans l'adresse refusé et masqué" 1 '! motdepasse' -- "${net[@]}" "$V" --check -p http://moi:motdepasse@px.exemple.local:3128
t "retour à la ligne dans le mot de passe refusé" 3 'caractère de contrôle' -- "${net[@]}" PROXY_PASS=$'x"\noutput = "/tmp/piege' "$V" --check -p px.exemple.local:3128 --proxy-user jdoe
fake "$WORK/vide/ConfigDEB.sh"
printf '%s\n' o px.exemple.local:3128 o jdoe "$secret" | "${net[@]}" "$V" -n -i --sha256 "$(sha "$WORK/vide/ConfigDEB.sh")" > "$WORK/dernier.log" 2>&1
if grep -qF "PASS<$secret> URL<http://px.exemple.local:3128> USER<jdoe>" "$WORK/dernier.log" && grep -q '^ARG<-i>' "$WORK/dernier.log"; then ok "assistant : proxy saisi puis transmis"; else ko "assistant"; tail -n 8 "$WORK/dernier.log"; fi
rm "$WORK/vide/ConfigDEB.sh"

echo "== Téléchargement sans curl (faux wget)"
W=$WORK/wget; mkdir "$W"; cp "$HERE"/stubs-deb/* "$W/"; rm -f "$W/curl"
for c in bash sed sha256sum mktemp chmod cp rm cat head uname dirname env grep tr stat; do ln -s "$(command -v $c)" "$W/$c" 2>/dev/null; done
printf '#!/bin/bash\nprintf "%%s\\n" "$*" >> %s/appels; echo "PX=$https_proxy" >> %s/proxy_vu\nwhile (( $# )); do [[ $1 == -O ]] && out=$2; shift; done\n[[ -z $out ]] || cat %s/reponse > "$out"\n' "$W" "$W" "$N" > "$W/wget"; chmod +x "$W/wget"
t "wget en secours" 0 'est vérifié' -- env PATH="$W" OS_RELEASE="$HERE/os-release/deb13" PROXY_PASS="$secret" "$V" --check -p px.exemple.local:3128 --proxy-user jdoe
if grep -q -- '--no-config .*--max-redirect=0' "$W/appels" && ! grep -qF 'p@ss' "$W/appels"; then ok "wget : HTTPS strict, mot de passe hors arguments"; else ko "arguments de wget"; cat "$W/appels"; fi
if grep -q 'PX=http://jdoe:p%40ss%20%22' "$W/proxy_vu"; then ok "wget : identifiant encodé, par l'environnement"; else ko "proxy de wget"; fi
rm "$W/wget"; t "ni curl ni wget : message clair" 1 'installer l.un des deux' -- env PATH="$W" OS_RELEASE="$HERE/os-release/deb13" "$V" --check

echo "== De bout en bout, avec les vrais scripts (simulation)"
for x in "deb13 stubs-deb ConfigDEB" "leap161 stubs-suse ConfigSUSE" "alma9 stubs ConfigEL"; do
  read -r o s c <<<"$x"; [[ -f $HERE/os-release/$o ]] || { ko "fichier de test absent : $o"; continue; }
  t "$c en simulation ($o)" 0 'Terminé|Bilan' -- env PATH="$HERE/$s:$HERE/stubs:/usr/sbin:/usr/bin:/bin" OS_RELEASE="$HERE/os-release/$o" "$L" -n --yes --no-proxy --no-apps
done
t "--script-help : aide du script adapté" 0 'extended-support' -- "${deb[@]}" "$L" --script-help
t "--version" 0 "ConfigSUSE.sh +[0-9.]+ +sha256 $(sha "$ROOT/ConfigSUSE.sh")" -- "$L" --version
if [[ -z $(find "${TMPDIR:-/tmp}" -maxdepth 1 -name 'configlinux.*' -user "$EUID") ]]; then ok "aucun dossier de travail oublié"; else ko "dossiers de travail oubliés"; fi
if [[ -z $SANS_SUDO ]] && sudo -n true 2>/dev/null; then sudo -n bash "$HERE/run-tests-linux.sh" --root || FAIL=$((FAIL + 1)); fi

else  # ------------------------------ partie root ------------------------------
echo "== En root"
case " $(sed -n 's/^ID\(_LIKE\)\{0,1\}=//p' /etc/os-release | tr -d '"' | tr '\n' ' ')" in
  *" debian "*|*" ubuntu "*) c=ConfigDEB ;; *" suse "*|*opensuse*) c=ConfigSUSE ;; *) c=ConfigEL ;; esac
D=$WORK/d; mkdir "$D"; cp "$ROOT/ConfigLinux.sh" "$D/"; chmod 755 "$D/ConfigLinux.sh"; fake "$D/$c.sh"; H=$(sha "$D/$c.sh"); L=$D/ConfigLinux.sh
mkdir "$WORK/faux"; printf '#!/bin/bash\ntouch %s/detourne; exec /usr/bin/sha256sum\n' "$WORK" > "$WORK/faux/sha256sum"; chmod +x "$WORK/faux/sha256sum"
piege() { :; }; export -f piege; echo "touch $WORK/bashenv" > "$WORK/be"
t "script lancé ($c)" 0 '^ENFANT /run/configlinux\.' -- env BASH_ENV="$WORK/be" LD_LIBRARY_PATH=/x TMPDIR="$WORK" OS_RELEASE=/dev/null PROXY_PASS="$secret" PROXY_USER=jdoe PATH="$WORK/faux:$PATH" "$L" --yes --offline -p 127.0.0.1:9 --sha256 "$H"
env_ok "environnement nettoyé"
if grep -qE '^ENV (OS_RELEASE|TMPDIR|LD_)' "$WORK/dernier.log"; then ko "surcharge de test acceptée en root"; else ok "surcharges de test ignorées en root"; fi
if [[ -e $WORK/detourne ]]; then ko "programme détourné par PATH"; else ok "PATH imposé"; fi
if [[ -e $WORK/bashenv ]] || grep -q 'FONCTION IMPORTEE' "$WORK/dernier.log"; then ko "BASH_ENV ou fonction héritée"; else ok "BASH_ENV et fonctions ignorés"; fi
grep -q '^DROITS 500 0 700 0' "$WORK/dernier.log" && ok "copie privée appartenant à root" || ko "droits de la copie"
if grep -qF "PASS<$secret>" "$WORK/dernier.log" && grep -q '^SECRETS VISIBLES 0' "$WORK/dernier.log"; then ok "mot de passe transmis, invisible dans ps"; else ko "mot de passe"; fi
t "script modifié refusé" 3 'Empreinte incorrecte' -- "$L" --yes --offline -p 127.0.0.1:9
eval "$(sed -n '/^open_to_all()/p' "$L")"; stat() { return 127; }
if open_to_all "$L"; then ok "contrôle impossible (stat absent) : refus"; else ko "contrôle impossible accepté"; fi; unset -f stat
chmod o+w "$L"; t "lanceur modifiable par tous refusé" 3 'modifiable par tous' -- "$L" --yes --offline
if compgen -G '/run/configlinux.*' >/dev/null; then ko "dossier de travail oublié dans /run"; else ok "dossier de travail supprimé"; fi
fi
echo; echo "Résultat : $PASS réussi(s), $FAIL échec(s)."
(( FAIL == 0 ))
