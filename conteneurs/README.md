# Modèles de conteneurs

Un conteneur ne se configure pas après coup : on décrit son contenu dans un `Dockerfile`, puis on le reconstruit à chaque mise à jour. Ces trois modèles remplacent donc un script de post-installation.

| Modèle | À choisir pour | Limite |
|---|---|---|
| [alpine](alpine/Dockerfile) | l'image la plus petite | bibliothèque C `musl` : certains logiciels compilés pour glibc n'y fonctionnent pas |
| [debian](debian/Dockerfile) | la plus large compatibilité | un peu plus grosse |
| [ubi](ubi/Dockerfile) | rester dans l'environnement Red Hat | catalogue de paquets réduit |

## Essayer

```bash
cd conteneurs
MODELE=alpine docker compose up --build     # ou debian, ubi ; podman-compose convient aussi
curl http://127.0.0.1:8080/                 # Bonjour
```

[commun/app.py](commun/app.py) est une application d'exemple : remplacez-la par la vôtre, puis adaptez `COPY`, `CMD` et le fichier `.dockerignore` (tout y est exclu sauf ce qui est cité).

## Ce que garantissent les modèles

- compte sans droits (10001), fichiers de l'application non modifiables ;
- image de base figée par version **et** empreinte ; Dependabot propose les suivantes ;
- contrôle de santé et arrêt propre ;
- lancement durci dans [compose.yaml](compose.yaml) : lecture seule, aucun privilège, mémoire et processus limités, journaux plafonnés.

Chaque envoi et chaque samedi, GitHub construit les trois images, les démarre avec ces restrictions, puis cherche les failles connues avec Grype. L'essai échoue pour une faille grave ou critique **dont le correctif existe**.

**À faire de votre côté** : reconstruire régulièrement vos images. Une image figée ne reçoit aucun correctif d'elle-même.
