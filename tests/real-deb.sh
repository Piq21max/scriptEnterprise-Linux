#!/usr/bin/env bash
# =============================================================================
#  tests/real-deb.sh - ConfigDEB.sh sur un VRAI système (conteneur jetable)
#  Lance le script en simulation, puis l'installe VRAIMENT, puis le relance : à ne
#  lancer que dans un conteneur jetable, en root.
#
#  Utilisation : real-deb.sh ATTENDU DOSSIER_SORTIE [options supplémentaires...]
#    ATTENDU : libellé attendu, ex. « Debian 13 » ou « Ubuntu 24.04 »
#  Contrôles : codes retour 0 ou 2, système reconnu, aucune erreur bash, apt sain
#  à la fin (update sans erreur, aucun paquet à moitié configuré), dépôts signés.
# =============================================================================
set -o pipefail
EXPECT=$1 OUT=$2; shift 2
SCRIPT="$(cd "$(dirname "$0")" && pwd)/../ConfigDEB.sh"
S="$OUT/summary.md"; mkdir -p "$OUT"
APPS=chrome,edge,brave,vscode,intune,office,remmina,vlc,keepassxc,podman,docker,hashicorp,grafana,netdata,gh,admin,reseau,fail2ban
# shellcheck disable=SC2054  # virgules voulues : listes passées au script
OPTS=(--apps "$APPS" --groups development --php 8.3 --nodejs 22 --postgresql 17 --java 21 --python 3.12
      --packages nginx,git --hold nginx --backports --upgrade-exclude 'linux-*' --auto-updates security --auto-reboot when-needed --auto-time 04:15
      --no-flatpak --profile desktop --no-reboot)
fail=()
bash "$SCRIPT" -n --yes "${OPTS[@]}" "$@" >"$OUT/simulation.log" 2>&1 </dev/null; r1=$?
bash "$SCRIPT" --yes "${OPTS[@]}" "$@" >"$OUT/installation.log" 2>&1 </dev/null; r2=$?
bash "$SCRIPT" --yes --no-upgrade --profile desktop --no-flatpak "$@" >"$OUT/relance.log" 2>&1 </dev/null; r3=$?
[[ $r1 == [02] && $r2 == [02] && $r3 == [02] ]] || fail+=("codes retour $r1 / $r2 / $r3 (0 ou 2 attendu)")
grep -q "^  Système .*($EXPECT, " "$OUT/installation.log" || fail+=("système attendu « $EXPECT » non reconnu")
errs=$(grep -hE 'ConfigDEB\.sh: (line|ligne) [0-9]+|unbound variable' "$OUT"/*.log | sort -u | head -n 10)
[[ -z $errs ]] || fail+=("erreurs bash : $errs")
# Clé d'éditeur refusée ou signature non reconnue : jamais admis, même en simple avertissement.
# Sauf HashiCorp pour Ubuntu 20.04 : dépôt encore signé avec une clé que l'éditeur ne publie plus.
cles=$(grep -hE 'Clé (refusée|introuvable)|sa clé n.a pas pu|GPG check FAILED|NO_PUBKEY|BADSIG|Signature verification failed|signature is not available' "$OUT"/*.log | grep -v 'hashicorp.com focal' | cut -c1-250 | sort -u | head -n 10)
[[ -z $cles ]] || fail+=("clé ou signature refusée : $cles")
upd=$(LC_ALL=C apt-get update 2>&1 | grep -E '^(E:|Err:|W: (Failed|GPG|An error|Target .* configured multiple))' | sort -u | head -n 8)
[[ -z $upd ]] || fail+=("apt update : $upd")
aud=$(dpkg --audit 2>&1 | head -n 12); [[ -z $aud ]] || fail+=("dpkg --audit : $aud")
bad=$(grep -HE '^deb ' /etc/apt/sources.list.d/*.list 2>/dev/null | grep -iE 'trusted=yes|allow-insecure=yes')
[[ -z $bad ]] || fail+=("dépôt sans signature : $bad")
[[ $(apt-config dump | grep -c '^APT::Periodic::Unattended-Upgrade "1"') == 1 ]] || fail+=("unattended-upgrades non activé")
if command -v unattended-upgrade >/dev/null; then
  unattended-upgrade --dry-run >"$OUT/unattended.log" 2>&1 || fail+=("unattended-upgrade --dry-run : $(tail -n 3 "$OUT/unattended.log")")
fi
apt-mark showhold | grep -qv '^nginx$' && fail+=("blocages temporaires restants : $(apt-mark showhold | paste -sd' ')")
list() { local f; f=$(grep -hE "$2" "$OUT/${3:-installation}.log" | sed -E 's/^[0-9:]{8} \[[A-Z]+\] +//' | sort -u | cut -c1-330); [[ -n $f ]] && { echo; echo "**$1**"; echo; while IFS= read -r l; do echo "- $l"; done <<<"$f"; }; }
{
  if (( ${#fail[@]} )); then echo "### ❌ $EXPECT"; else echo "### ✅ $EXPECT"; fi
  echo; echo "- codes retour : simulation $r1, installation $r2, relance $r3"
  for f in "${fail[@]}"; do echo "- **Échec : $f**"; done
  list "Avertissements" '\[AVERT\]'
  list "Avertissements à la relance" '\[AVERT\]' relance
  list "Paquets introuvables" 'Indisponibles pour'
  list "Remarques" 'Remarque :'
  e=$(grep -hE '^(E:|Err:|dpkg: error)|unmet|Depends: ' "$OUT/installation.log" | awk '!s[$0]++' | head -n 25)
  [[ -n $e ]] && { echo; echo "**Erreurs d'apt (extrait)**"; echo; echo '```'; echo "$e"; echo '```'; }
  if (( ${#fail[@]} || r2 == 2 )); then
    echo; echo "<details><summary>Contexte des erreurs</summary>"; echo; echo '```'
    grep -hE -B12 'dpkg: error processing' "$OUT/installation.log" | head -n 60
    grep -hE -A6 '^(Err:|W: Failed)' "$OUT/installation.log" | head -n 40
    echo '```'; echo "</details>"
  fi
  echo
} >"$S"
cat "$S"
(( ${#fail[@]} == 0 ))
