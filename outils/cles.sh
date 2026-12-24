#!/usr/bin/env bash
# =============================================================================
#  outils/cles.sh - Compare les clés publiées par les éditeurs à la liste des scripts
#  La liste (key_prints, dans commun/fonctions.sh) fixe les clés que les scripts acceptent.
#    outils/cles.sh            code 1 si une adresse et la liste diffèrent
#    outils/cles.sh --lister   affiche seulement ce qui est publié aujourd'hui
#  Lancé chaque semaine par le workflow « Clés des éditeurs » : un changement de clé
#  se voit ici avant de bloquer une installation. Ne modifie rien.
#  Avant d'ajouter une empreinte : la retrouver dans l'annonce de l'éditeur ET dans une
#  seconde source (docs/adr/ADR-013-cles-des-editeurs.md).
# =============================================================================
set -o pipefail
cd "$(dirname "$0")/.." || exit 1
# shellcheck source=/dev/null  # seulement les deux fonctions utiles
. <(sed -n '/^key_prints() /,/^}/p; /^key_read() /,/^}/p' commun/fonctions.sh)
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
rc=0 n=0
while read -r u; do
  u=${u/\*/openSUSE_Tumbleweed}; n=$((n + 1))                    # Packman : une adresse par version
  rm -rf "$t/h"; mkdir -m 700 "$t/h"
  if ! curl -q -fsSL --proto '=https' --retry 3 --max-time 60 -o "$t/cle" "$u"; then echo "  ÉCHEC  $u : téléchargement impossible"; rc=1; continue; fi
  if [[ $u == *.flatpakrepo ]]; then sed -n 's/^GPGKey=//p' "$t/cle" | base64 -d > "$t/k"; mv "$t/k" "$t/cle"; fi
  key_read "$t/cle" "$t/h" | sort > "$t/publie"
  if [[ $1 == --lister ]]; then echo "$u"; sed 's/^/    /' "$t/publie"; continue; fi
  key_prints "$u" | tr ' ' '\n' | sort > "$t/liste"
  if [[ -s $t/publie ]] && cmp -s "$t/liste" <(cut -d' ' -f1 "$t/publie"); then
    if grep -q valable "$t/publie"; then echo "  OK     $u"; else echo "  ÉCHEC  $u : toutes les clés sont expirées"; rc=1; fi
  else
    echo "  ÉCHEC  $u"; rc=1
    diff "$t/liste" <(cut -d' ' -f1 "$t/publie") | sed -n 's/^</    dans la liste, plus publiée :/p; s/^>/    publiée, absente de la liste :/p'
  fi
done < <(sed -n '/^key_prints() /,/^}/p' commun/fonctions.sh | grep -oE "https://[^ |)']+" | sort -u)
echo "$n adresses."
exit "$rc"
