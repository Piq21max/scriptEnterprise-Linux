#!/usr/bin/env bash
# tests/image.sh IMAGE - Télécharge une image de conteneur, en insistant : une panne d'un
# registre pendant quelques secondes ne doit pas compter comme un échec des scripts.
for i in 1 2 3 4; do
  docker pull -q "$1" && exit 0
  echo "Registre indisponible (essai $i) : $1"; sleep $((i * 15))
done
exit 1
