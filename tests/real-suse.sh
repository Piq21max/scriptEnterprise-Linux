#!/usr/bin/env bash
# =============================================================================
#  tests/real-suse.sh - ConfigSUSE.sh sur un VRAI système (conteneur jetable)
#  Simulation, installation RÉELLE, puis relance : seulement en conteneur, en root.
#
#  Utilisation : real-suse.sh ATTENDU DOSSIER_SORTIE [options supplémentaires...]
#    ATTENDU : libellé attendu, ex. « Leap 16.0 » ou « SLE 15.7 »
#  Contrôles : codes retour 0 ou 2, système reconnu, aucune erreur bash, dépôts sains,
#  signatures contrôlées, verrous temporaires retirés, programme quotidien exécutable.
# =============================================================================
set -o pipefail
EXPECT=$1 OUT=$2; shift 2
SCRIPT="$(cd "$(dirname "$0")" && pwd)/../ConfigSUSE.sh"
S="$OUT/summary.md"; mkdir -p "$OUT"
# shellcheck disable=SC2054  # virgules voulues : listes passées au script
OPTS=(--apps chrome,edge,brave,vscode,office,remmina,vlc,keepassxc,podman,docker,grafana,netdata,gh,admin,reseau,fail2ban
      --groups development,security --nodejs 22 --postgresql 17 --java 21 --python 3.12
      --packages nginx,git --lock nginx --upgrade-exclude 'kernel-*' --auto-updates security --auto-reboot when-needed --auto-time 04:15
      --no-flatpak --profile desktop --no-reboot)
fail=()
# Les images officielles contiennent des outils BusyBox réduits, qui entrent en conflit
# avec les vrais ; une installation normale ne les a pas.
if rpm -q busybox-gawk >/dev/null 2>&1; then
  zypper --non-interactive refresh >"$OUT/preparation.log" 2>&1
  { rpm -e --nodeps busybox-gawk && zypper --non-interactive install gawk; } >>"$OUT/preparation.log" 2>&1 || tail -n 5 "$OUT/preparation.log"
fi
bash "$SCRIPT" -n --yes "${OPTS[@]}" "$@" >"$OUT/simulation.log" 2>&1 </dev/null; r1=$?
bash "$SCRIPT" --yes "${OPTS[@]}" "$@" >"$OUT/installation.log" 2>&1 </dev/null; r2=$?
bash "$SCRIPT" --yes --no-upgrade --profile desktop --no-flatpak "$@" >"$OUT/relance.log" 2>&1 </dev/null; r3=$?
[[ $r1 == [02] && $r2 == [02] && $r3 == [02] ]] || fail+=("codes retour $r1 / $r2 / $r3 (0 ou 2 attendu)")
grep -q "^  Système .*($EXPECT, " "$OUT/installation.log" || fail+=("système attendu « $EXPECT » non reconnu")
errs=$(grep -hE 'ConfigSUSE\.sh: (line|ligne) [0-9]+|unbound variable' "$OUT"/*.log | sort -u | head -n 10)
[[ -z $errs ]] || fail+=("erreurs bash : $errs")
ref=$(zypper --non-interactive refresh 2>&1) || fail+=("zypper refresh : $(tail -n 4 <<<"$ref" | tr '\n' ' ')")
bad=$(grep -lE '^gpgcheck *= *0' /etc/zypp/repos.d/{grafana,netdata,vscode,google-chrome,microsoft-edge,brave-browser,packman,gh-cli}.repo 2>/dev/null)
[[ -z $bad ]] || fail+=("dépôt sans contrôle de signature : $bad")
zypper --non-interactive locks 2>/dev/null | grep -q 'kernel-\*' && fail+=("verrou temporaire restant")
if [[ -x /usr/local/sbin/configsuse-update ]]; then
  /usr/local/sbin/configsuse-update >"$OUT/quotidien.log" 2>&1 || fail+=("programme quotidien : $(tail -n 3 "$OUT/quotidien.log" | tr '\n' ' ')")
else fail+=("programme de mise à jour quotidienne absent"); fi
if command -v systemd-analyze >/dev/null; then
  v=$(systemd-analyze verify /etc/systemd/system/configsuse-update.timer 2>&1 | grep configsuse); [[ -z $v ]] || fail+=("minuteur : $v")
fi
list() { local f; f=$(grep -hE "$2" "$OUT/${3:-installation}.log" | sed -E 's/^[0-9:]{8} \[[A-Z]+\] +//' | sort -u | cut -c1-330); [[ -n $f ]] && { echo; echo "**$1**"; echo; while IFS= read -r l; do echo "- $l"; done <<<"$f"; }; }
{
  if (( ${#fail[@]} )); then echo "### ❌ $EXPECT"; else echo "### ✅ $EXPECT"; fi
  echo; echo "- codes retour : simulation $r1, installation $r2, relance $r3"
  for f in "${fail[@]}"; do echo "- **Échec : $f**"; done
  list "Avertissements" '\[AVERT\]'
  list "Avertissements à la relance" '\[AVERT\]' relance
  list "Paquets introuvables" 'Indisponibles pour'
  list "Remarques" 'Remarque :'
  e=$(grep -hE -A7 '^Problem' "$OUT/installation.log" | awk '!s[$0]++' | cut -c1-300 | head -n 45)
  [[ -n $e ]] && { echo; echo "**Conflits de dépendances (extrait)**"; echo; echo '```'; echo "$e"; echo '```'; }
  e=$(grep -hE '^ ?(|Error|error:|File |Signature)|nothing provides|scriptlet failed|not found in|Abort' "$OUT/installation.log" | awk '!s[$0]++' | cut -c1-300 | head -n 30)
  [[ -n $e ]] && { echo; echo "**Erreurs de zypper (extrait)**"; echo; echo '```'; echo "$e"; echo '```'; }
  echo; echo '```'; zypper --non-interactive repos -u 2>/dev/null | cut -c1-220; echo '```'; echo
} >"$S"
cat "$S"
(( ${#fail[@]} == 0 ))
