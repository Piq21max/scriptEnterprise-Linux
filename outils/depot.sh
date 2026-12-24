#!/usr/bin/env bash
# =============================================================================
#  outils/depot.sh - Réglages de sécurité du dépôt GitHub
#  Utilisation : outils/depot.sh               compare les réglages, ne change rien
#                outils/depot.sh --appliquer   les règle, après confirmation
#  Réservé au propriétaire, avec GitHub CLI connecté à son compte (gh auth login). Sur Mac :
#  brew install gh. Écrit pour bash 3.2 (macOS). Pourquoi ces réglages : docs/adr/ADR-014.
#  Les règles de .github/regles/ s'importent aussi à la main : Settings > Rules > Rulesets >
#  New ruleset > Import a ruleset.
# =============================================================================
set -u -o pipefail
cd "$(dirname "$0")/.." || exit 1
R=${DEPOT:-Piq21max/scriptEnterprise-Linux} ecarts=0 mode=${1:-}
case $mode in ''|--appliquer) ;; *) sed -n '4,5p' "$0" >&2; exit 2 ;; esac
command -v gh >/dev/null || { echo "GitHub CLI absent : https://cli.github.com (Mac : brew install gh)" >&2; exit 1; }
nom() { sed -n 's/^  "name": "\(.*\)",$/\1/p' "$1"; }
numero() { gh api "repos/$R/rulesets?per_page=100" --jq ".[] | select(.name == \"$1\") | .id" 2>/dev/null | head -n 1; }

# reglage LIBELLÉ CHEMIN CONDITION : la condition (jq) doit être vraie
reglage() {
  local lu; lu=$(gh api "repos/$R$2" --jq "$3" 2>/dev/null)
  case $lu in
    true) echo "  OK       $1" ;;
    false) echo "  À FAIRE  $1"; ecarts=$((ecarts + 1)) ;;
    *) echo "  ILLISIBLE $1 (droits d'administration nécessaires)"; ecarts=$((ecarts + 1)) ;;
  esac
}
comparer() {
  local f id
  echo "Dépôt $R"
  for f in .github/regles/*.json; do
    id=$(numero "$(nom "$f")")
    if [ -z "$id" ]; then echo "  À FAIRE  règle « $(nom "$f") » absente"; ecarts=$((ecarts + 1)); continue; fi
    # Le contenu voulu est comparé ; GitHub ajoute d'autres champs, ignorés, sauf les exceptions
    reglage "règle « $(nom "$f") »" "/rulesets/$id" "((.bypass_actors // []) == []) and contains($(cat "$f"))"
  done
  reglage "versions publiées non modifiables" /immutable-releases '.enabled'
  reglage "actions : empreinte de commit exigée, liste fermée" /actions/permissions '.sha_pinning_required == true and .allowed_actions == "selected"'
  reglage "actions : jeton en lecture seule par défaut" /actions/permissions/workflow '.default_workflow_permissions == "read" and .can_approve_pull_request_reviews == false'
  reglage "actions : accord exigé pour tout contributeur extérieur" /actions/permissions/fork-pr-contributor-approval '.approval_policy == "all_external_contributors"'
  reglage "branches supprimées après fusion" "" '.delete_branch_on_merge'
  reglage "secrets : détection et blocage à l'envoi" "" '.security_and_analysis | .secret_scanning.status == "enabled" and .secret_scanning_push_protection.status == "enabled"'
  reglage "correctifs de sécurité proposés par Dependabot" "" '.security_and_analysis.dependabot_security_updates.status == "enabled"'
  reglage "signalement privé des failles" /private-vulnerability-reporting '.enabled'
}
comparer
if [ "$ecarts" -eq 0 ]; then echo "Tout est en place."; exit 0; fi
if [ "$mode" != --appliquer ]; then echo "$ecarts réglage(s) à faire : outils/depot.sh --appliquer"; exit 1; fi

echo; printf 'Appliquer ces réglages au dépôt %s ? [o/N] ' "$R"; read -r reponse
case $reponse in o|O|oui) ;; *) echo "Rien n'a été modifié."; exit 1 ;; esac
envoi() { local l=$1; shift; if gh api --silent "$@"; then echo "  fait     $l"; else echo "  ÉCHEC    $l"; fi; }
for f in .github/regles/*.json; do
  id=$(numero "$(nom "$f")")
  if [ -n "$id" ]; then envoi "règle « $(nom "$f") »" -X PUT "repos/$R/rulesets/$id" --input "$f"
  else envoi "règle « $(nom "$f") »" -X POST "repos/$R/rulesets" --input "$f"; fi
done
envoi "versions non modifiables" -X PUT "repos/$R/immutable-releases"
envoi "actions : empreinte exigée" -X PUT "repos/$R/actions/permissions" -F enabled=true -f allowed_actions=selected -F sha_pinning_required=true
envoi "actions : liste fermée" -X PUT "repos/$R/actions/permissions/selected-actions" -F github_owned_allowed=true -F verified_allowed=false \
  -f 'patterns_allowed[]=cross-platform-actions/action@*' -f 'patterns_allowed[]=ossf/scorecard-action@*'
envoi "actions : jeton en lecture" -X PUT "repos/$R/actions/permissions/workflow" -f default_workflow_permissions=read -F can_approve_pull_request_reviews=false
envoi "actions : contributeurs extérieurs" -X PUT "repos/$R/actions/permissions/fork-pr-contributor-approval" -f approval_policy=all_external_contributors
envoi "branches, secrets et Dependabot" -X PATCH "repos/$R" -F delete_branch_on_merge=true \
  -f 'security_and_analysis[secret_scanning][status]=enabled' -f 'security_and_analysis[secret_scanning_push_protection][status]=enabled' \
  -f 'security_and_analysis[dependabot_security_updates][status]=enabled'
envoi "signalement privé des failles" -X PUT "repos/$R/private-vulnerability-reporting"
echo; ecarts=0; comparer
[ "$ecarts" -eq 0 ]
