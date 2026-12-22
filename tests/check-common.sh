#!/usr/bin/env bash
# Vérifie que les fonctions communes (tests/common-functions.txt) ont exactement le
# même code dans ConfigEL.sh et ConfigDEB.sh : une correction faite dans l'un doit
# être reportée dans l'autre. Code retour : 0 = identiques, 1 = écart.
cd "$(dirname "$0")/.." || exit 1
body() {   # body FICHIER FONCTION : code de la fonction, normalisé par bash (sans commentaires)
  bash --norc -c 'eval "$(awk -v f="$2()" '\''index($0, f) == 1 {on=1} on {print} on && (/^}/ || (/}[[:space:]]*(#.*)?$/ && index($0, f) == 1)) {exit}'\'' "$1")"; declare -f "$2"' _ "$1" "$2"
}
rc=0 n=0
while read -r f; do
  a=$(body ConfigEL.sh "$f") b=$(body ConfigDEB.sh "$f"); n=$((n + 1))
  if [[ -z $a || $a != "$b" ]]; then echo "  ÉCHEC  $f : code différent (ou absent)"; diff <(echo "$a") <(echo "$b") | head -n 10; rc=1; fi
done < tests/common-functions.txt
(( rc )) || echo "  OK     $n fonctions communes identiques"
exit "$rc"
