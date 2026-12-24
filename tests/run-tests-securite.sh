#!/usr/bin/env bash
# =============================================================================
#  tests/run-tests-securite.sh - Attaques simulées contre les cinq scripts
#   1. pratiques interdites dans le code (contrôle de signature désactivé, HTTP...)
#   2. clés d'éditeur falsifiées, avec de vraies clés gpg créées pour l'essai
#   3. valeurs hostiles pour chaque option et chaque variable : aucune ne doit être exécutée
#   4. fichiers système piégés (/etc/os-release)
#  Rien n'est installé : les scripts tournent en simulation, sous un compte sans droits.
#  Code retour : 0 si aucune attaque n'aboutit, 1 sinon.
# =============================================================================
# shellcheck disable=SC2016  # les charges hostiles sont du texte, à ne pas développer ici
set -o pipefail
HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$HERE/.." && pwd)
if (( EUID == 0 )); then                      # jamais en root : les charges tournent sous « nobody »
  t=$(mktemp -d); chmod 755 "$t"; cp -a "$ROOT" "$t/depot"; chown -R nobody "$t"
  setpriv --reuid=nobody --clear-groups env HOME="$t" TMPDIR="$t" bash "$t/depot/tests/run-tests-securite.sh"; rc=$?
  rm -rf "$t"; exit "$rc"
fi
WORK=$(mktemp -d "${TMPDIR:-/tmp}/securite.XXXXXX") || exit 1
trap 'rm -rf -- "$WORK"' EXIT
PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); echo "  OK     $1"; }
ko() { FAIL=$((FAIL + 1)); echo "  ÉCHEC  $1"; }
cd "$ROOT" || exit 1
SCRIPTS=(ConfigLinux.sh ConfigEL.sh ConfigDEB.sh ConfigSUSE.sh ConfigBSD.sh)

echo "== 1. Pratiques interdites"
interdit() {      # interdit LIBELLÉ MOTIF : absent du code (commentaires exclus)
  local l; l=$(grep -nE -- "$2" "${SCRIPTS[@]}" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#')
  if [[ -z $l ]]; then ok "$1"; else ko "$1"; printf '%s\n' "$l" | cut -c1-200 | sed 's/^/           /'; fi
}
interdit "aucun contrôle de signature désactivé" '--nogpgcheck|gpgcheck=0|--no-gpg-check|--gpg-auto-import-keys|--allow-unauthenticated|--allow-unsigned|\[trusted=yes|trusted=yes|--force-yes|-D unsigned'
interdit "aucun contrôle de certificat désactivé" 'curl [^|]*(-k|--insecure) |sslverify=(0|false)|--no-check-certificate|SSL_NO_VERIFY'
interdit "aucun téléchargement exécuté directement" '(curl|wget|fetch) +[^|;]*https?:[^|;]*\| *(ba|k|z)?sh'
# En « sh », les variables indirectes n'existent pas sans eval : trois fonctions d'une ligne, au nom fixé
l=$(grep -nE '(^|[;&|( ])eval ' "${SCRIPTS[@]}" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#|^ConfigBSD\.sh:[0-9]+:(get|setv|is_unset)\(\)')
if [[ -z $l ]]; then ok "aucun « eval » hors des trois accès indirects de ConfigBSD.sh"; else ko "eval : $l"; fi
# La simulation n'exécute pas tout : une fonction appelée mais absente du fichier passerait inaperçue
noms=$(sed -nE 's/^([a-z_0-9]+)\(\) .*/\1/p' ConfigEL.sh ConfigDEB.sh ConfigSUSE.sh commun/fonctions.sh | sort -u)
for f in ConfigLinux.sh ConfigEL.sh ConfigDEB.sh ConfigSUSE.sh; do
  l="" code=$(grep -vE '^[[:space:]]*#' "$f" | sed -E "s/'[^']*'//g; s/\(\([^)]*\)\)//g")      # sans commentaires, textes ni calculs
  for n in $noms; do
    grep -qE "^$n\(\)" "$f" && continue
    grep -qE "(^|[;&|({!]|then|else|do|if|run|try|while|until)[[:space:]]*$n([[:space:];)]|\$)" <<<"$code" && l+=" $n"
  done
  if [[ -z $l ]]; then ok "$f : toutes les fonctions appelées existent"; else ko "$f : fonctions absentes :$l"; fi
done
interdit "aucun assouplissement de SELinux ni d'AppArmor" 'setenforce|SELINUX=(permissive|disabled)|aa-(disable|complain)'
interdit "aucun droit d'écriture pour tous" 'chmod (-R )?(777|666|o\+w|a\+w)'
interdit "aucun fichier temporaire au nom prévisible" '> */tmp/[a-z]'
l=$(grep -hoE '(baseurl|gpgkey)=http://[^ "]+' ConfigEL.sh ConfigSUSE.sh)
if [[ -z $l ]]; then ok "dépôts et clés en HTTPS seulement"; else ko "adresse en clair : $l"; fi

echo "== 2. Clés d'éditeur falsifiées"
K="$WORK/cles"; mkdir -m 700 "$K" "$K/h"
cle() {           # cle NOM DURÉE : clé jetable ; affiche son empreinte
  gpg --batch --quiet --homedir "$K/h" --passphrase '' --quick-generate-key "$1 <$1@exemple.local>" ed25519 sign "$2" 2>/dev/null
  gpg --batch --homedir "$K/h" --with-colons --fingerprint "$1@exemple.local" 2>/dev/null | awk -F: '$1 == "fpr" { print $10; exit }'
}
exporte() { gpg --batch --homedir "$K/h" --armor --export "$@" 2>/dev/null; }
BON=$(cle editeur never); AUTRE=$(cle pirate never); VIEILLE=$(cle vieille seconds=1)
if [[ ${#BON} != 40 || ${#AUTRE} != 40 || ${#VIEILLE} != 40 ]]; then ko "création des clés d'essai"; else
  sleep 2
  exporte "$BON" > "$K/bonne"; exporte "$AUTRE" > "$K/pirate"; exporte "$BON" "$AUTRE" > "$K/deux"
  { exporte "$BON"; exporte "$AUTRE"; } > "$K/deux-blocs"; { exporte "$VIEILLE"; exporte "$BON"; } > "$K/avec-expiree"
  exporte "$VIEILLE" > "$K/expiree"; : > "$K/vide"; echo '<html>Page de connexion du proxy</html>' > "$K/html"
  # clé d'un format inconnu de gpg (version 6), collée à la bonne : rpm pourrait la lire, lui
  { gpg --batch --homedir "$K/h" --export "$BON"; printf '\306\052\006\0\0\0\0\033\0\0\0\040'; head -c 32 /dev/zero; } > "$K/format-inconnu"
  verifie() {     # verifie FICHIER ADRESSE : fonctions du script, liste remplacée par celle de l'essai
    bash -c '
      WARNINGS=(); warn() { echo "$*"; }
      . <(sed -n "/^key_read() /,/^}/p; /^key_verify() /,/^}/p" commun/fonctions.sh)
      key_prints() { [[ $1 == https://editeur.exemple.local/cle ]] && echo "$BONS"; }
      key_verify "$1" "$2" "$3" --armor' _ "$K/$1" "$2" "$K/sortie" > "$K/log" 2>&1
  }
  attaque() {     # attaque LIBELLÉ FICHIER [ADRESSE] : doit être refusée, sortie vide
    if verifie "$2" "${3:-https://editeur.exemple.local/cle}"; then ko "$1 : acceptée !"
    elif [[ -s $K/sortie ]]; then ko "$1 : refusée, mais un fichier de clé reste"
    elif ! grep -q 'refusée' "$K/log"; then ko "$1 : refusée sans explication"; else ok "$1 : refusée"; fi
  }
  empreintes() { mkdir -m 700 "$K/l"; gpg --batch --quiet --homedir "$K/l" --import "$K/sortie" 2>/dev/null; gpg --homedir "$K/l" --with-colons --fingerprint 2>/dev/null | awk -F: '$1 == "fpr" { printf "%s ", $10 }'; rm -rf "$K/l"; }
  export BONS=$BON
  if verifie bonne https://editeur.exemple.local/cle && [[ $(empreintes) == "$BON " ]]; then ok "clé attendue : acceptée"; else ko "clé attendue refusée"; cat "$K/log"; fi
  attaque "clé d'un pirate" pirate
  attaque "clé attendue et clé d'un pirate dans le même bloc" deux
  attaque "clé d'un pirate dans un second bloc" deux-blocs
  attaque "page web à la place de la clé" html
  attaque "fichier vide" vide
  attaque "adresse inconnue" bonne https://ailleurs.exemple.local/cle
  verifie format-inconnu https://editeur.exemple.local/cle
  if [[ ! -s $K/sortie || $(empreintes) == "$BON " ]] && ! cmp -s "$K/sortie" "$K/format-inconnu"; then ok "clé d'un format inconnu de gpg : jamais transmise à rpm"; else ko "clé d'un format inconnu transmise"; fi
  # Mêmes contrôles par le chemin complet de chaque script : téléchargement, contrôle, import
  charge() {      # charge SCRIPT FICHIER : import par les fonctions du script, sans lancer le script
    : > "$K/recues"
    bash -c '
      F=$2 K=$3; . <(sed "\$d; s/^readonly KEY_DIR=/KEY_DIR=/" "$1"); warn() { echo "$*"; }; info() { :; }; DRY_RUN=0; KEY_DIR="$K/kd"; PMC=(dnf)
      key_prints() { [[ $1 == https://editeur.exemple.local/cle ]] && echo "$BONS"; }
      curl() { local o; while (( $# )); do [[ $1 == -o ]] && o=$2; shift; done; cp "$F" "$o"; }
      rpm() { cat "$2" >> "$K/recues"; }
      rm -rf "$KEY_DIR"; rc=0; u=https://editeur.exemple.local/cle
      if declare -F import_key >/dev/null; then import_key "$u" || rc=1; fi
      if declare -F repo_key >/dev/null; then repo_key essai "$u" || rc=1; fi
      if ! declare -F import_key >/dev/null; then mktmp k && key_fetch "$u" "$k" --armor && cat "$k" >> "$K/recues" || rc=1; fi
      cleanup; exit $rc' _ "$1" "$K/$2" "$K" > "$K/log" 2>&1
  }
  for f in ConfigEL.sh ConfigDEB.sh ConfigSUSE.sh; do
    if [[ $(tail -n 1 "$f") != '{ main "$@"; exit $?; }'* ]]; then ko "$f : la dernière ligne n'est pas « main »"; continue; fi
    if charge "$f" bonne && [[ -s $K/recues && ! $(<"$K/log") =~ (command not found|introuvable) ]]; then ok "$f : clé attendue importée"; else ko "$f : clé attendue non importée"; cat "$K/log"; fi
    if charge "$f" pirate || [[ -s $K/recues ]]; then ko "$f : clé d'un pirate importée"; elif grep -q 'refusée' "$K/log"; then ok "$f : clé d'un pirate refusée"; else ko "$f : refus pour une autre raison"; cat "$K/log"; fi
  done
  export BONS="$BON $VIEILLE"
  attaque "clé expirée seule" expiree
  if verifie avec-expiree https://editeur.exemple.local/cle && [[ $(empreintes) == "$BON " ]]; then ok "clé expirée à côté d'une valable : laissée de côté"; else ko "clé expirée : $(cat "$K/log")"; fi
fi

echo "== 3. Valeurs hostiles"
# Chaque charge crée un fichier témoin si elle est exécutée, par le shell ou par un calcul (( )).
mkdir "$WORK/temoins" "$WORK/logs"
T="$WORK/temoins/x"
CHARGES=("\$(touch $T)" "\`touch $T\`" "a[\$(touch $T)]" "1;touch $T;" "x' ; touch $T ; '" "x\" ; touch $T ; \"" "1
touch $T" "--help;\$(touch $T)" "../../../..$T" "%s%n\$(touch $T)")
lance() {         # lance SCRIPT OS_RELEASE [VAR=valeur...] -- options
  local s=$1 o=$2 e=(); shift 2
  while [[ $1 != -- ]]; do e+=("$1"); shift; done; shift
  case $s in
    ConfigBSD.sh) o="$HERE/os-release-bsd/freebsd"; env -i HOME="$WORK" TERM=dumb TMPDIR="$WORK" PATH="$WORK/bsd:/usr/bin:/bin" OS_RELEASE="$o" MARKS="$WORK/absent" TODAY=20261223 "${e[@]}" sh "$s" -n --yes "$@" ;;
    ConfigLinux.sh) env -i HOME="$WORK" TERM=dumb TMPDIR="$WORK" PATH="$HERE/stubs:/usr/bin:/bin" OS_RELEASE="$o" "${e[@]}" bash "$s" -n --yes --offline "$@" ;;
    *) env -i HOME="$WORK" TERM=dumb TMPDIR="$WORK" PATH="$P:/usr/bin:/bin" OS_RELEASE="$o" MARKS="$WORK/absent" APT_DIR="$WORK/absent" ZYPP_DIR="$WORK/absent" SYSFS_PCI="$HERE/pci" SYSFS_DMI="$WORK/absent" CONTAINER_FLAGS="$WORK/absent" FIREWALLD=off "${e[@]}" bash "$s" -n --yes "$@" ;;
  esac </dev/null
}
# Fausses commandes BSD : réglages inscrits dedans, car le script vide l'environnement
mkdir "$WORK/bsd"
for c in uname freebsd-version sysctl pkg fetch sshd sysrc service crontab pfctl bectl zpool kldload shutdown freebsd-update; do
  { printf '#!/bin/sh\nJOURNAL="%s" FAKE_OS=FreeBSD FAKE_REL=15.2-RELEASE\n' "$WORK/logs/appels"; cat "$HERE/stubs-bsd/commande"; } > "$WORK/bsd/$c"; chmod +x "$WORK/bsd/$c"
done
essai=0
examine() {       # examine SCRIPT OS_RELEASE [VAR=valeur...] -- options : affiche ce qui cloche, sinon rien
  local s=$1 log rc
  essai=$((essai + 1)); log="$WORK/logs/$essai"
  lance "$@" > "$log" 2>&1; rc=$?
  if [[ -n $(ls -A "$WORK/temoins") ]]; then echo "CHARGE EXÉCUTÉE"; rm -f "$WORK"/temoins/*
  elif (( rc > 3 )) || grep -qE "syntax error|erreur de syntaxe|unbound variable|${s##*/}: (line|ligne) [0-9]+:|arithmetic|arithmétique" "$log"; then
    echo "erreur du shell (code $rc) : $(grep -m1 -E "syntax|line|ligne|arith" "$log" | cut -c1-180)"
  fi
}
hostile() {       # hostile SCRIPT OS_RELEASE LIBELLÉ [VAR=valeur...] -- options
  local s=$1 o=$2 n=$3 pb; shift 3
  essai=$((essai + 1)); pb=$(examine "$s" "$o" "$@")
  [[ -z $pb ]] || { ko "$s $n : $pb"; return 1; }
}
# Témoins : le banc voit-il une charge exécutée ? Un lancement normal va-t-il au bout ?
P="$HERE/stubs"
printf '%s\n' '(( y = $4 )); echo "$y"' > "$WORK/vulnerable.sh"
if [[ $(examine "$WORK/vulnerable.sh" x -- --kernels "${CHARGES[2]}") == "CHARGE EXÉCUTÉE" ]]; then ok "témoin : un calcul sur une valeur non contrôlée est détecté"; else ko "témoin : injection non détectée"; fi
printf '%s\n' 'bash -c "echo $4"' > "$WORK/vulnerable.sh"
if [[ $(examine "$WORK/vulnerable.sh" x -- --apps "${CHARGES[0]}") == "CHARGE EXÉCUTÉE" ]]; then ok "témoin : une valeur passée au shell est détectée"; else ko "témoin : injection non détectée"; fi
options() {       # options à valeur du script, lues dans son code
  case $1 in
    ConfigBSD.sh) sed -n '/^parse_args() /,/^}/p' "$1" | grep -oE '^ +--[a-z|-]+\) +[A-Z_]+=\$v' | grep -oE '^ +--[a-z-]+' | tr -d ' ' | sort -u ;;
    *) grep -oE '^ +-[-a-zA-Z|]+\) *need_arg' "$1" | grep -oE -- '--[a-z-]+' | sort -u ;;
  esac
}
for s in "${SCRIPTS[@]}"; do
  case $s in ConfigDEB.sh) o=deb13 P="$HERE/stubs-deb:$HERE/stubs" ;; ConfigSUSE.sh) o=leap161 P="$HERE/stubs-suse:$HERE/stubs" ;; *) o=alma9 P="$HERE/stubs" ;; esac
  mapfile -t opts < <(options "$s"); echecs=0; n=0
  lance "$s" "$HERE/os-release/$o" -- > "$WORK/logs/normal-$s" 2>&1; rc=$?
  if (( rc == 0 )); then ok "$s : lancement normal réussi, les essais vont jusqu'au bout"; else ko "$s : lancement normal en échec (code $rc)"; tail -n 5 "$WORK/logs/normal-$s"; fi
  (( ${#opts[@]} >= 3 )) || ko "$s : options non trouvées dans le code"
  for opt in "${opts[@]}"; do
    for c in "${CHARGES[@]}"; do n=$((n + 1)); hostile "$s" "$HERE/os-release/$o" "$opt" -- "$opt" "$c" || echecs=$((echecs + 1)); done
  done
  for v in http_proxy HTTPS_PROXY no_proxy PROXY_USER PROXY_PASS UBUNTU_PRO_TOKEN TODAY; do
    for c in "${CHARGES[@]}"; do n=$((n + 1)); hostile "$s" "$HERE/os-release/$o" "variable $v" "$v=$c" -- || echecs=$((echecs + 1)); done
  done
  if (( echecs == 0 )); then ok "$s : $n valeurs hostiles sur ${#opts[@]} options et 7 variables, aucune exécutée"; fi
done

echo "== 4. Fichiers système piégés"
for s in ConfigLinux.sh ConfigEL.sh ConfigDEB.sh ConfigSUSE.sh; do
  case $s in ConfigDEB.sh) o=deb13 P="$HERE/stubs-deb:$HERE/stubs" ;; ConfigSUSE.sh) o=leap161 P="$HERE/stubs-suse:$HERE/stubs" ;; *) o=alma9 P="$HERE/stubs" ;; esac
  echecs=0; n=0
  for k in ID ID_LIKE VERSION_ID VERSION_CODENAME PRETTY_NAME PLATFORM_ID NAME VARIANT_ID SUPPORT_END; do
    for c in "${CHARGES[@]}"; do
      n=$((n + 1)); { grep -v "^$k=" "$HERE/os-release/$o"; printf '%s="%s"\n' "$k" "$c"; } > "$WORK/osr"
      hostile "$s" "$WORK/osr" "os-release $k" -- || echecs=$((echecs + 1))
    done
  done
  if (( echecs == 0 )); then ok "$s : $n versions piégées de /etc/os-release, aucune exécutée"; fi
done
echo; echo "Résultat : $PASS réussi(s), $FAIL échec(s)."
(( FAIL == 0 ))
