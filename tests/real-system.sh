#!/usr/bin/env bash
# =============================================================================
#  tests/real-system.sh - ConfigEL.sh sur un VRAI système (conteneur jetable)
# -----------------------------------------------------------------------------
#  Lancé par les workflows « Systèmes réels » dans un conteneur officiel (Rocky,
#  Alma, Oracle Linux, CentOS, Fedora...), en root. Contrairement à run-tests.sh,
#  rien n'est simulé autour du script : vrai /etc/os-release, vrai rpm, vrais
#  fichiers de dépôts et vraies métadonnées téléchargées sur Internet (yum, dnf 4
#  ou dnf5 selon le système).
#    - mode simulation   : le script tourne avec -n, il n'installe rien ;
#    - mode installation : le script installe VRAIMENT dépôts et paquets (à ne
#      lancer que dans un conteneur jetable) ; le résumé liste les paquets
#      introuvables et les étapes en échec.
#
#  Utilisation : real-system.sh MODE ATTENDU GESTIONNAIRE DOSSIER_SORTIE [options...]
#    MODE         simulation | installation ;
#    ATTENDU      libellé du système attendu dans le récapitulatif (ex. « EL9 »,
#                 « Fedora 45 ») ;
#    GESTIONNAIRE outil attendu : yum, dnf ou dnf5 ;
#    DOSSIER_SORTIE reçoit le journal complet et un résumé (Markdown).
#  Contrôles : code retour 0 ou 2, système et gestionnaire détectés conformes,
#  aucune erreur bash, et aucun dépôt déclaré absent alors que yum / dnf le connaît.
#  Code retour : 0 si tout est conforme, 1 sinon.
# =============================================================================
set -o pipefail

MODE=$1 EXPECT=$2 PM=$3 OUT=$4; shift 4
case $MODE in simulation|installation) ;; *) echo "Mode inconnu : $MODE (simulation ou installation)"; exit 1 ;; esac
HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$HERE/../ConfigEL.sh"
LOG="$OUT/configel.log" SUMMARY="$OUT/summary.md"
mkdir -p "$OUT"

# Simulation : toutes les applications et versions, pour interroger un maximum de
# vrais dépôts. Pas de firmware (sans objet en conteneur).
# shellcheck disable=SC2054  # virgules voulues : ce sont des listes passées au script
FULL=(--apps chrome,edge,brave,vscode,intune,office,remmina,vlc,keepassxc,nvidia,podman,docker,hashicorp,grafana,netdata,gh,elrepo,admin,reseau,fail2ban
      --groups development --php 8.3 --nodejs 22 --postgresql 17 --java 17,21 --python 3.12
      --kernel lt --kernels 3 --packages nginx,git --versionlock nginx --firmware no
      --extra-repos --upgrade security --auto-updates all --flatpaks com.slack.Slack --profile desktop --no-reboot)
# Installation réelle : mêmes choix, sauf ce qui n'a pas de sens dans un conteneur
# (noyau ELRepo, Flatpak, pilote NVIDIA, Intune réservé à RHEL inscrite).
# shellcheck disable=SC2054
REAL=(--apps chrome,edge,brave,vscode,office,remmina,vlc,keepassxc,podman,docker,hashicorp,grafana,netdata,gh,elrepo,admin,reseau,fail2ban
      --groups development --php 8.3 --nodejs 22 --postgresql 17 --java 21 --python 3.12
      --kernels 3 --packages nginx,git --versionlock nginx --firmware no
      --upgrade-exclude 'kernel*' --auto-updates security --auto-time 04:15
      --no-flatpak --profile desktop --no-reboot)

# repo_ids : identifiants des dépôts définis (actifs ou non). yum (EL7) affiche
# « base/7/x86_64 », précédé de ! ou * selon l'état des métadonnées.
repo_ids() {
  if [[ $PM == yum ]]; then
    yum -q repolist all 2>/dev/null | awk '$1 != "repo" && $1 != "repolist:" { sub(/^[!*]/, "", $1); sub(/\/.*/, "", $1); print $1 }'
  else
    dnf -q repolist --all 2>/dev/null | awk '$1 != "repo" { print $1 }'
  fi
}
repo_table() { if [[ $PM == yum ]]; then yum -q repolist all 2>/dev/null; else dnf -q repolist --all 2>/dev/null; fi; }

# shellcheck source=/dev/null  # fichier du système testé
. /etc/os-release
echo "Système : $PRETTY_NAME"
if [[ $MODE == simulation ]]; then
  bash "$SCRIPT" -n --yes "${FULL[@]}" "$@" >"$LOG" 2>&1 </dev/null
else
  bash "$SCRIPT" --yes "${REAL[@]}" "$@" >"$LOG" 2>&1 </dev/null
fi
rc=$?

# ---- Contrôles ---------------------------------------------------------------
fail=()
case $rc in
  0|2) ;;                                     # 2 = avertissements : listés ci-dessous
  *)   fail+=("code retour $rc (0 ou 2 attendu)") ;;
esac
sys=$(grep -m1 '^  Système ' "$LOG" | sed 's/^  Système *//')
[[ $sys == *"($EXPECT,"* ]] || fail+=("système détecté « $sys », attendu « $EXPECT »")
[[ $sys == *", $PM)"* ]]    || fail+=("gestionnaire détecté « $sys », attendu « $PM »")
# Erreurs bash du script lui-même (pas celles des scriptlets des paquets installés,
# qui citent /var/tmp/rpm-tmp.* et dépendent du conteneur)
errs=$(grep -E 'ConfigEL\.sh: (line|ligne) [0-9]+|readonly variable|unbound variable' "$LOG")
[[ -z $errs ]] || fail+=("erreurs bash dans la sortie")
# Clé d'éditeur refusée ou signature non reconnue : jamais admis, même en simple avertissement
cles=$(grep -hE 'Clé (refusée|introuvable)|sa clé n.a pas pu|GPG check FAILED|not signed|NOKEY|NO_PUBKEY|BADSIG|Signature verification failed|signature is not available' "$LOG" | cut -c1-250 | sort -u | head -n 10)
[[ -z $cles ]] || fail+=("clé ou signature refusée : $cles")
# Cohérence : un dépôt que le script déclare absent ne doit pas être connu de yum / dnf
known=$(repo_ids)
while read -r -a absent; do
  for r in "${absent[@]}"; do
    grep -qxF -- "$r" <<<"$known" && fail+=("dépôt « $r » déclaré absent alors que $PM le connaît")
  done
done < <(grep -h 'Dépôts inexistants ici' "$LOG" | sed 's/.*(ignorés) : //')

# ---- Résumé pour la page du workflow -----------------------------------------
{
  if (( ${#fail[@]} )); then echo "### ❌ $PRETTY_NAME ($MODE)"; else echo "### ✅ $PRETTY_NAME ($MODE)"; fi
  echo
  echo "- Détecté : \`${sys:-?}\` – code retour $rc"
  for f in "${fail[@]}"; do echo "- **Échec : $f**"; done
  [[ -n $errs ]] && { echo; echo '```'; echo "$errs" | head -n 20; echo '```'; }
  lines() {   # lines TITRE MOTIF [PRÉFIXE] : lignes du journal en liste, préfixe retiré
    local found; found=$(grep -E "$2" "$LOG" | sed -E 's/^[0-9:]{8} \[[A-Z]+\] +//' | sed "s/^${3:-}//" | sort -u)   # 2e sed : préfixe littéral
    [[ -n $found ]] || return 0
    echo; echo "**$1**"; echo
    while IFS= read -r l; do echo "- $l"; done <<<"$found"
  }
  lines "Avertissements (étapes en échec)" '\[AVERT\]'
  lines "Paquets introuvables dans les dépôts" 'Indisponibles pour' 'Indisponibles pour [^:]* : '
  lines "Dépôts demandés mais absents de ce système" 'Dépôts inexistants ici' 'Dépôts inexistants ici (ignorés) : '
  lines "Remarques" 'Remarque :' 'Remarque : '
  # Messages d'erreur de yum / dnf (début seulement) : la cause d'un échec sans
  # avoir à télécharger le journal complet
  pmerr=$(grep -E '^(Error|Erreur|Errors during|Failed to download|Cannot download|Curl error|Problem [0-9]*:|Ignoring repositories)|GPG check FAILED|\[Errno [0-9]+\]|Status code: [45][0-9][0-9]' "$LOG" | awk '!seen[$0]++' | head -n 25)
  if [[ -n $pmerr ]]; then
    echo; echo "**Erreurs signalées par yum / dnf (extrait)**"; echo
    echo '```'; echo "$pmerr"; echo '```'
  fi
  # Dépôts définis dans l'image : utile pour corriger les identifiants demandés
  echo; echo "<details><summary>Dépôts définis sur ce système</summary>"; echo
  echo '```'
  repo_table | head -n 80
  echo '```'; echo "</details>"
  echo
} >"$SUMMARY"
cat "$SUMMARY"

(( ${#fail[@]} == 0 ))
