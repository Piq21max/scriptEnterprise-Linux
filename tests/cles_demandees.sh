#!/usr/bin/env bash
# tests/cles_demandees.sh DOSSIER : toute clé demandée dans les journaux des bancs est-elle
# dans la liste des clés connues ? Une adresse oubliée serait refusée en exécution réelle,
# alors que la simulation, qui ne télécharge rien, ne le verrait pas.
set -o pipefail
# shellcheck source=/dev/null  # seulement la liste
. <(sed -n '/^key_prints() /,/^}/p' "$(dirname "$0")/../commun/fonctions.sh")
rc=0 n=0
while read -r u; do
  n=$((n + 1)); [[ -n $(key_prints "$u") ]] || { echo "         clé sans empreinte connue : $u"; rc=1; }
done < <(grep -ohE '\[simulation\] clé contrôlée puis [a-zé]+ : https?://[^ ]+' "$1"/*.log | sed 's/.* : //' | sort -u)
(( n > 0 )) || { echo "         aucune clé dans les journaux"; rc=1; }
exit "$rc"
