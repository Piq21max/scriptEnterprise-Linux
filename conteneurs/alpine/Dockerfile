# syntax=docker/dockerfile:1
# Modèle de conteneur sur Alpine Linux (la plus petite ; bibliothèque C musl)
# Construire depuis le dossier conteneurs/ :
#   docker build -f alpine/Dockerfile -t mon-app:1.0 .        (ou podman build)
# Image de base figée par version et par empreinte ; Dependabot propose les suivantes.
FROM alpine:3.24@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf

# upgrade : correctifs parus depuis la publication de l'image
RUN apk upgrade --no-cache && apk add --no-cache python3

# Compte sans droits : numéro fixe, utilisable par Kubernetes (runAsNonRoot)
RUN addgroup -g 10001 app && adduser -u 10001 -G app -D -H -h /app -s /sbin/nologin app

WORKDIR /app
# Fichiers appartenant à root : l'application ne peut pas se modifier elle-même
COPY --chmod=0555 commun/app.py ./

ENV PORT=8080 PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
EXPOSE 8080
USER 10001:10001
HEALTHCHECK --interval=30s --timeout=3s --start-period=5s CMD ["python3", "-c", "import os,urllib.request as u; u.urlopen(\"http://127.0.0.1:%s/sante\" % os.environ[\"PORT\"], timeout=2)"]
# Forme tableau : le programme reçoit directement le signal d'arrêt
CMD ["python3", "app.py"]
