#!/usr/bin/env bash
# =============================================================================
#  tests/real-linux.sh - ConfigLinux.sh sur un VRAI système (conteneur jetable, en root)
#  Utilisation : real-linux.sh SCRIPT_ATTENDU RÉFÉRENCE [ADRESSE_PROXY]
#    SCRIPT_ATTENDU : ConfigEL, ConfigDEB ou ConfigSUSE ; RÉFÉRENCE : commit à télécharger
#    ADRESSE_PROXY  : le conteneur n'a pas d'accès direct ; identifiant essai, mot de passe
#                     dans PROXY_PASS
#  Le téléchargement est réel ; le script lancé reste en simulation (-n).
# =============================================================================
set -o pipefail
WANT=$1 REF=$2 PX=$3 SRC=$(cd "$(dirname "$0")/.." && pwd) fail=0
D=$(mktemp -d /root/essai.XXXXXX); cp "$SRC/ConfigLinux.sh" "$D/"; L=$D/ConfigLinux.sh
t() {   # t LIBELLÉ CODES MOTIF COMMANDE...
  local d=$1 codes=$2 re=$3 out rc; shift 3
  out=$("$@" 2>&1 </dev/null); rc=$?
  if [[ " $codes " == *" $rc "* ]] && grep -qE -- "$re" <<<"$out"; then echo "  OK     $d"
  else echo "  ÉCHEC  $d (code $rc)"; tail -n 15 <<<"$out"; fail=1; fi
}
echo "== $(sed -n 's/^PRETTY_NAME=//p' /etc/os-release) : bash ${BASH_VERSION}, $( (curl --version || wget --version) 2>/dev/null | head -n 1)"
net=(); [[ -n $PX ]] && net=(--proxy "$PX" --proxy-user essai)
t "téléchargement et vérification ($WANT)" 0 "$WANT.sh est vérifié" bash "$L" --check --ref "$REF" "${net[@]}"
if [[ -n $PX ]]; then
  t "sans proxy : échec expliqué" 1 'préciser --proxy' env -u PROXY_PASS bash "$L" --check --ref "$REF"
  t "mauvais mot de passe : échec" 1 "n'a pas pu être téléchargé" env PROXY_PASS=faux bash "$L" --check --ref "$REF" "${net[@]}"
else
  t "simulation complète par le lanceur" "0 2" 'Bilan' bash "$L" -n --yes --ref "$REF" --no-apps
  t "version inexistante : échec expliqué" 1 "n'a pas pu être téléchargé" bash "$L" --check --ref v0.0.0
  cp "$SRC/$WANT.sh" "$D/"; t "script local vérifié (--offline)" 0 "$WANT.sh est vérifié" bash "$L" --check --offline
  echo "# modifié" >> "$D/$WANT.sh"; t "script local modifié : refus" 3 'Empreinte incorrecte' bash "$L" --yes --offline --no-proxy
  bash "$SRC/tests/run-tests-linux.sh" --root || fail=1
fi
rm -rf "$D"
exit "$fail"
