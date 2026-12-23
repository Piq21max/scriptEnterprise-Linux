# syntax=docker/dockerfile:1
# Modèle de conteneur sur Debian slim (la plus compatible ; bibliothèque C glibc)
# Construire depuis le dossier conteneurs/ :
#   docker build -f debian/Dockerfile -t mon-app:1.0 .        (ou podman build)
# Image de base figée par version et par empreinte ; Dependabot propose les suivantes.
FROM debian:13-slim@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979

# upgrade : correctifs parus depuis la publication de l'image
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get upgrade -y \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends python3 \
 && rm -rf /var/lib/apt/lists/*

# Compte sans droits : numéro fixe, utilisable par Kubernetes (runAsNonRoot)
RUN groupadd -g 10001 app && useradd -u 10001 -g app -M -d /app -s /usr/sbin/nologin app

WORKDIR /app
# Fichiers appartenant à root : l'application ne peut pas se modifier elle-même
COPY --chmod=0555 commun/app.py ./

ENV PORT=8080 PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
EXPOSE 8080
USER 10001:10001
HEALTHCHECK --interval=30s --timeout=3s --start-period=5s CMD ["python3", "-c", "import os,urllib.request as u; u.urlopen(\"http://127.0.0.1:%s/sante\" % os.environ[\"PORT\"], timeout=2)"]
# Forme tableau : le programme reçoit directement le signal d'arrêt
CMD ["python3", "app.py"]
