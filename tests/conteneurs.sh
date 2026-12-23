#!/usr/bin/env bash
# =============================================================================
#  tests/conteneurs.sh - Construit et éprouve un modèle de conteneurs/ (Docker requis)
#  Utilisation : conteneurs.sh alpine|debian|ubi
#  Contrôles : construction sans remarque, compte non root, démarrage avec toutes les
#  restrictions (lecture seule, sans privilège), réponse, santé, arrêt propre.
# =============================================================================
set -o pipefail
cd "$(dirname "$0")/../conteneurs" || exit 1
m=$1; img="modele-$m:essai"; c="essai-$m"; fail=0
[[ -f $m/Dockerfile ]] || { echo "Modèle inconnu : $m"; exit 1; }
t() { local d=$1; shift; if "$@"; then echo "  OK     $d"; else echo "  ÉCHEC  $d"; fail=1; fi; }
trap 'docker rm -f "$c" >/dev/null 2>&1' EXIT
t "analyse du Dockerfile" docker build --check -f "$m/Dockerfile" .
docker build --pull -q -f "$m/Dockerfile" -t "$img" . || exit 1
base=$(sed -n 's/^FROM //p' "$m/Dockerfile")
echo "  Base   $base -> $(docker buildx imagetools inspect "$base" --format '{{.Manifest.Digest}}')"
echo "  Taille $(( $(docker image inspect -f '{{.Size}}' "$img") / 1000000 )) Mo"
t "compte non root" test "$(docker run --rm "$img" id -u)" = 10001
docker run -d --name "$c" --read-only --tmpfs /tmp --cap-drop ALL --security-opt no-new-privileges \
  --memory 128m --pids-limit 100 --health-interval 1s -p 127.0.0.1:18080:8080 "$img" >/dev/null || exit 1
for _ in {1..20}; do [[ $(docker inspect -f '{{.State.Health.Status}}' "$c") == healthy ]] && break; sleep 1; done
t "contrôle de santé" test "$(docker inspect -f '{{.State.Health.Status}}' "$c")" = healthy
t "réponse web" test "$(curl -fsS http://127.0.0.1:18080/)" = Bonjour
t "application non modifiable" bash -c "! docker exec $c sh -c 'echo x >> /app/app.py' 2>/dev/null"
docker stop -t 10 "$c" >/dev/null
t "arrêt propre" test "$(docker inspect -f '{{.State.ExitCode}}' "$c")" = 0
docker logs "$c" 2>&1 | tail -n 3
exit "$fail"
