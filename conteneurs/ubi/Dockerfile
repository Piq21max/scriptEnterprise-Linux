# syntax=docker/dockerfile:1
# Modèle de conteneur sur UBI 10 minimal (Red Hat, librement redistribuable)
# Construire depuis le dossier conteneurs/ :
#   docker build -f ubi/Dockerfile -t mon-app:1.0 .        (ou podman build)
# Image de base figée par version et par empreinte ; Dependabot propose les suivantes.
FROM registry.access.redhat.com/ubi10/ubi-minimal:10.2@sha256:f0c7b9ae9914fcf183e7c36fc46864903c2d2caf3af327421913ae54b3d29e94

# update : correctifs parus depuis la publication de l'image
RUN microdnf -y update && microdnf -y install --nodocs --setopt=install_weak_deps=0 python3 shadow-utils \
 && microdnf clean all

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
