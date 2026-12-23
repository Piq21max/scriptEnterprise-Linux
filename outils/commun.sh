#!/usr/bin/env bash
# =============================================================================
#  outils/commun.sh - Recopie le code commun dans les quatre scripts
#  Chaque script reste un fichier unique, téléchargeable seul. Leurs fonctions communes
#  n'existent pourtant qu'à un endroit : commun/fonctions.sh. Les modifier là, puis :
#    outils/commun.sh              met à jour les quatre scripts (puis : outils/empreintes.sh)
#    outils/commun.sh --verifier   ne change rien ; code 1 si une copie a divergé
#  Une fonction n'est remplacée que dans les scripts qui la définissent déjà.
# =============================================================================
set -eo pipefail
cd "$(dirname "$0")/.."
src=commun/fonctions.sh check=0 rc=0
[[ $1 == --verifier ]] && check=1
bash -n "$src"
t=$(mktemp); trap 'rm -f "$t"' EXIT
for f in ConfigLinux.sh ConfigEL.sh ConfigDEB.sh ConfigSUSE.sh; do
  # Une fonction va de « nom() » en début de ligne à la première accolade fermante en
  # début de ligne, ou tient sur une seule ligne.
  LC_ALL=C awk '
    function oneline(l) { return l ~ /\}[[:space:]]*(#.*)?$/ }
    /^[a-z_0-9]+\(\) / { name = $1 }
    FNR == NR {
      if (/^[a-z_0-9]+\(\) /) { body[name] = $0; on = !oneline($0); next }
      if (on) { body[name] = body[name] "\n" $0; if (/^\}/) on = 0 }
      next
    }
    skip { if (/^\}/) skip = 0; next }
    /^[a-z_0-9]+\(\) / && (name in body) { print body[name]; n++; skip = !oneline($0); next }
    { print }
    END { print n > "/dev/stderr" }
  ' "$src" "$f" > "$t" 2>"$t.n"
  n=$(<"$t.n"); rm -f "$t.n"
  if cmp -s "$t" "$f"; then echo "  OK     $f : $n fonctions communes à jour"
  elif (( check )); then echo "  ÉCHEC  $f : code commun différent (lancer outils/commun.sh)"; diff "$f" "$t" | head -n 20; rc=1
  else cat "$t" > "$f"; echo "  MODIF  $f : $n fonctions communes recopiées"; fi
done
exit "$rc"
