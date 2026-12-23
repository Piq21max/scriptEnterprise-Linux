#!/usr/bin/env bash
# =============================================================================
#  outils/empreintes.sh - Inscrit dans ConfigLinux.sh la version et l'empreinte SHA-256
#  de chaque script Linux, et dans README.md celles de ConfigLinux.sh et de ConfigBSD.sh.
#    outils/empreintes.sh              met à jour (après outils/commun.sh, avant l'envoi)
#    outils/empreintes.sh --verifier   ne change rien ; code 1 si une empreinte est périmée
#  Lancé par les bancs de test et par la publication d'une version.
# =============================================================================
set -eo pipefail
cd "$(dirname "$0")/.."
[[ -z $1 || $1 == --verifier ]] || { echo "Usage : $0 [--verifier]"; exit 1; }
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
version() { sed -n 's/^\(readonly \)\{0,1\}SCRIPT_VERSION="\([0-9.]*\)".*/\2/p' "$1"; }
sha() { sha256sum < "$1" | cut -d' ' -f1; }
cp -p ConfigLinux.sh README.md "$t"
for n in ConfigEL ConfigDEB ConfigSUSE; do
  sed -i "s/^readonly SUM_$n=\".*\"\$/readonly SUM_$n=\"$(version "$n.sh") $(sha "$n.sh")\"/" "$t/ConfigLinux.sh"
done
v=$(version ConfigLinux.sh)
# README : lignes « V=v... » des démarrages rapides, « S=... » (ConfigLinux.sh) et « B=... »
# (ConfigBSD.sh), tableau des versions
sed -i -e "s/^V=v[0-9.]*\( .*\)\{0,1\}\$/V=v$v\1/" -e "s/^S=[0-9a-f]\{64\}\( .*\)\{0,1\}\$/S=$(sha "$t/ConfigLinux.sh")\1/" \
  -e "s/^B=[0-9a-f]\{64\}\( .*\)\{0,1\}\$/B=$(sha ConfigBSD.sh)\1/" "$t/README.md"
for n in ConfigLinux ConfigEL ConfigDEB ConfigSUSE ConfigBSD; do
  sed -i "/^| \[\`$n.sh\`\]/s/\*\*[0-9.]*\*\*/**$(version "$n.sh")**/" "$t/README.md"
done
rc=0
for f in ConfigLinux.sh README.md; do
  if cmp -s "$f" "$t/$f"; then echo "  OK     $f : versions et empreintes à jour"
  elif [[ $1 == --verifier ]]; then echo "  ÉCHEC  $f : lancer outils/empreintes.sh"; diff "$f" "$t/$f" | head -n 8; rc=1
  else cat "$t/$f" > "$f"; echo "  MODIF  $f"; fi
done
exit "$rc"
