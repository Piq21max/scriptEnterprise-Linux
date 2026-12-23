# ADR-011 : Un lanceur unique, vérifié par empreinte

**Statut :** Accepté
**Date :** 23/12/2026
**Décideurs :** Maxime Piquet (mainteneur)

## Contexte

Trois scripts autonomes obligent à savoir lequel prendre et à régler le proxy avant même de le télécharger. Un point d'entrée unique simplifie l'usage, mais il télécharge un programme puis l'exécute en root : c'est un point d'attaque. Il doit tourner juste après l'installation, avec bash 4.2, coreutils, et curl ou wget, sans outil supplémentaire.

Deux incidents ont pesé dans la réflexion. Codecov (2021) : le script servi a été modifié pendant environ deux mois, et c'est un client comparant les empreintes qui l'a découvert. Trivy (mars 2026) : des étiquettes de version ont été déplacées vers du code malveillant ; les versions immuables ont tenu.

## Décision

`ConfigLinux.sh` reconnaît la famille du système, règle le proxy, vérifie puis lance l'un des trois scripts. Il ne modifie rien sur le système. Les scripts restent autonomes.

L'empreinte SHA-256 de chaque script est **inscrite dans le lanceur**. La provenance du fichier n'a donc pas à être fiable, et une même règle vaut pour Internet, un partage ou une clé USB.

## Menaces et parades

| Menace | Parade |
|---|---|
| Fichier altéré, tronqué, page d'erreur du proxy | empreinte exigée ; aucune option pour s'en passer (`--sha256` en exige une autre) |
| Fichier remplacé entre contrôle et exécution | copie dans un dossier privé de root sous `/run` ; c'est la copie qui est vérifiée et lancée |
| Environnement piégé (`BASH_ENV`, `LD_PRELOAD`, `PATH`, fonctions, `.curlrc`) | `bash -p`, liste fermée de variables, `env -i` pour le script lancé, `curl -q` |
| Interception réseau | HTTPS seul, sans redirection, certificat toujours contrôlé, taille limitée |
| Vol du mot de passe du proxy | transmis par descripteur de fichier : ni argument, ni disque, ni affichage |
| Injection par le mot de passe | caractères de contrôle refusés ; échappement dans la configuration de curl |
| Lanceur coupé ou lu depuis un tube | code entièrement dans des fonctions ; dernière ligne indivisible ; tube refusé |
| `os-release` piégé | lu ligne par ligne, jamais exécuté ; choix parmi trois noms fixes |
| Contrôle impossible (commande absente) | refus : un contrôle qui n'a pas pu se faire n'est pas un contrôle réussi |

## Options examinées

| Option | Complexité | Coût | Évolutivité | Familiarité |
|---|---|---|---|---|
| A. Lanceur avec empreintes inscrites (retenue) | Moyenne | Empreintes à régénérer, par un outil | Bonne | Élevée |
| B. Lanceur et liste `SHA256SUMS` téléchargée | Faible | Nul | Bonne | Élevée |
| C. Signature vérifiée par le lanceur (GPG, minisign, OpenSSH) | Élevée | Clé à garder, renouveler, révoquer ; outil absent de certains systèmes | Bonne | Moyenne |
| D. Un seul fichier contenant les trois scripts | Faible | Plus de 6 000 lignes à relire | Faible | Moyenne |
| E. Pas de lanceur | Nulle | Choix et proxy à la charge de l'utilisateur | – | Élevée |

## Analyse des compromis

- **B** protège des erreurs, pas d'une source compromise : la liste et le fichier viennent du même endroit.
- **C** protégerait même d'un compte GitHub volé, à condition que la clé soit ailleurs. C'est la suite logique si le projet prend de l'ampleur ; pour une personne seule, le risque de mal gérer la clé l'emporte aujourd'hui.
- **D** perd ce qui fait la valeur du projet : des fichiers courts, relus séparément.
- L'[ADR-009](ADR-009-suse-code-commun.md) écartait un second téléchargement en root ; l'empreinte lève cette objection.

À la publication, GitHub ajoute une attestation signée (quel commit, quel workflow). Elle se vérifie depuis un poste d'administration avec `gh attestation verify`, pas sur chaque serveur.

## Limite assumée

Qui prend le contrôle du compte GitHub peut publier un lanceur et des scripts piégés avec des empreintes cohérentes. Protections, par ordre d'importance : clé d'accès (passkey) sur le compte, versions immuables, empreinte du lanceur conservée hors de GitHub, règles sur `main` et les étiquettes.

## Conséquences

- Plus simple : une commande pour tous les systèmes, un proxy demandé une seule fois.
- Plus difficile : toute modification d'un script impose `outils/empreintes.sh` ; un script personnalisé demande `--sha256`.
- À revoir : signature avec une clé hors de GitHub.

## Actions

1. [x] `ConfigLinux.sh`, banc d'essai (attaques rejouées), essais réels dans 10 images et derrière un proxy avec identifiant.
2. [x] Publication avec sommes de contrôle et attestation.
3. [ ] Activer les versions immuables dans les réglages du dépôt, avant la première version stable.
4. [ ] [Validation sur machine virtuelle](../validation-vm.md), puis passage de la préversion en version stable.
