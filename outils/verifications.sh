#!/usr/bin/env bash
# =============================================================================
#  outils/verifications.sh - Peut-on publier ce commit ?
#  Utilisation : outils/verifications.sh PROPRIÉTAIRE/DÉPÔT COMMIT   (GitHub CLI connecté)
#   1. les vérifications exigées pour main (.github/regles/main.json) ont réussi sur ce commit ;
#   2. le dernier passage sur main de chaque workflow a réussi : les vraies installations et
#      machines virtuelles ne tournent que si les scripts changent, et chaque semaine.
#  Code 1 si une vérification a échoué, tourne encore ou manque. Utilisé avant publication.
# =============================================================================
set -euo pipefail
cd "$(dirname "$0")/.."
rc=0
juge() { if [[ $2 == success ]]; then echo "  OK     $1"; else echo "::error::$1 : ${2:-absente}"; rc=1; fi; }

echo "Vérifications exigées, commit ${2:0:7}"
faites=$(gh api --paginate "repos/$1/commits/$2/check-runs?per_page=100" --jq '.check_runs[] | [.name, .started_at, .conclusion // .status] | @tsv' | sort -t$'\t' -k1,1 -k2,2)
while read -r nom; do
  [[ $nom != "Dépendances" ]] || continue            # seulement sur les demandes de fusion, donc avant main
  juge "$nom" "$(awk -F'\t' -v n="$nom" '$1 == n { r = $3 } END { print r }' <<<"$faites")"
done < <(sed -n 's/.*"context": "\([^"]*\)".*/\1/p' .github/regles/main.json)

echo "Dernier passage de chaque workflow sur main"
while IFS=$'\t' read -r id nom chemin; do
  case $chemin in .github/workflows/publication.yml|.github/workflows/dependances.yml|dynamic/*) continue ;; esac
  juge "$nom" "$(gh api "repos/$1/actions/workflows/$id/runs?branch=main&per_page=1" --jq '.workflow_runs[0] | .conclusion // .status // ""')"
done < <(gh api --paginate "repos/$1/actions/workflows?per_page=100" --jq '.workflows[] | select(.state == "active") | [.id, .name, .path] | @tsv')
if [[ $rc == 0 ]]; then echo "Tout a réussi : publication possible."; else echo "Publication refusée."; fi
exit "$rc"
