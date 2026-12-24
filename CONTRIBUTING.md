# Contribuer

Merci de votre intérêt. Ce guide résume les règles à respecter pour qu'une modification soit acceptée. Les raisons de ces règles sont détaillées dans [docs/adr/](docs/adr/README.md).

## Règles du script

Pour les scripts Linux, en bash. Celles de `ConfigBSD.sh` suivent.

- **Un seul fichier**, compatible **bash 4.2** (EL7) : pas de `set -u`, pas de `${var@Q}`, pas de tableaux associatifs déclarés implicitement, pas de `mapfile -d`.
- **Aucune commande de modification en direct** : passer par `run` (échec = avertissement), `try` (étape facultative) ou `write_file`. C'est ce qui garantit la simulation (`-n`).
- **Relançable** : détecter ce qui est déjà en place (`installed`, `known_repos`, fichier existant) avant d'agir.
- **Dépôts signés** : `gpgcheck=1`, URL HTTPS de l'éditeur, clé contrôlée par son empreinte ; jamais de `curl | bash` ni de binaire téléchargé.
- **Services et pare-feu** : `svc_enable` / `svc_start` et `fw_open` ; ne jamais modifier SELinux.
- **Secrets** : le mot de passe du proxy ne doit apparaître ni sur la ligne de commande de `dnf`, ni sur disque, ni dans le journal.
- **Langue** : messages et commentaires en français ; chaque fonction précédée d'un commentaire qui dit ce qu'elle fait.
- Indentation de 2 espaces, fins de ligne LF (voir `.editorconfig`).

### ConfigBSD.sh

Mêmes principes, mais en `sh` : bash n'est pas installé sur un BSD. Raisons : [ADR-012](docs/adr/ADR-012-bsd.md).

- Pas de tableaux ni de `[[ ]]` ; `local` avec une seule variable par ligne.
- Un secret passe par `emit`, jamais par `printf`, `echo` ou `<<` : sur OpenBSD, il serait visible dans `ps` ou écrit dans `/tmp`.
- Pas d'option propre à GNU ou à un seul BSD : `sed -i`, `stat`, `date -d`, `sha256 -c`.
- `|` entre guillemets dans un motif : `${x#*"|"}`.
- Aucune étape ne doit pouvoir couper la session SSH.

`commun/fonctions.sh` ne le concerne pas : une correction de logique commune est à reporter à la main.

## Ajouter une application (Linux)

1. Ajouter sa clé à `APP_KEYS` (section 2).
2. Compléter `app_label`, `app_ok` (systèmes concernés) et, si utile, `app_hint` (section 12).
3. Nouveau dépôt : relever l'empreinte de sa clé **auprès de deux sources indépendantes** (site de l'éditeur, et par exemple [distribution-gpg-keys](https://github.com/rpm-software-management/distribution-gpg-keys)), l'ajouter à `key_prints` dans `commun/fonctions.sh`, puis lancer `outils/cles.sh`. Raisons : [ADR-013](docs/adr/ADR-013-cles-des-editeurs.md).
4. Écrire `app_<clé>` : dépôt de l'éditeur avec `add_repo` ou `ensure_release` (le dépôt est alors vérifié, et désactivé avec un avertissement s'il ne répond pas pour cette version), installation avec `pkg_install`, puis `svc_enable` et `fw_open` si c'est un service réseau.
5. Ajouter l'application aux listes `FULL` de `tests/run-tests.sh` et `tests/real-system.sh` (et `REAL` si elle s'installe en conteneur).

## Code commun et empreintes

Les fonctions de `commun/fonctions.sh` ne se modifient **que là**. Lancer ensuite `outils/commun.sh`, qui les recopie dans les scripts ; `outils/commun.sh --verifier` contrôle les copies (lancé par les bancs de test).

Toute modification d'un script change son empreinte. Lancer donc, **dans cet ordre**, avant chaque envoi :

```bash
outils/commun.sh          # recopie le code commun
outils/empreintes.sh      # inscrit versions et empreintes dans ConfigLinux.sh et README.md
```

## Ajouter un système

- Un dérivé qui déclare `ID_LIKE=rhel`, `centos` ou `fedora` est en général reconnu sans modification.
- Sinon, adapter `detect_system` (section 10), ajouter un fichier `tests/os-release/<nom>` et un cas `run` dans `tests/run-tests.sh`.
- `ConfigDEB.sh` : ajouter la version et ses trois dates à `support_info`, le numéro à `base_version`, un fichier `tests/os-release/`, et une ligne à la matrice de `real-deb.yml`.
- `ConfigSUSE.sh` : ajouter la version et ses dates à `support_info`, un fichier `tests/os-release/`, et une ligne à la matrice de `real-suse.yml`.
- S'il existe une image officielle, l'ajouter aux matrices de `real-systems.yml` et `real-install.yml`.
- `ConfigBSD.sh` : ajouter la version et sa fin de support à `support_info`, puis une ligne à la matrice de `real-bsd.yml`.
- **Un système qui déclare une base sans utiliser ses paquets doit être refusé** : ajouter son `ID` à la liste des refus et un cas de test.

## Vérifier avant d'envoyer

```bash
bash -n ConfigEL.sh
outils/commun.sh --verifier && outils/empreintes.sh --verifier
shellcheck Config*.sh commun/*.sh outils/*.sh tests/*.sh tests/stubs*/*
tests/run-tests.sh
tests/run-tests-deb.sh
tests/run-tests-suse.sh
tests/run-tests-linux.sh
tests/run-tests-bsd.sh            # avec mksh ou oksh, et de préférence busybox
tests/run-tests-securite.sh       # attaques simulées, avec gpg
outils/liens.py                   # liens de la documentation
tests/conteneurs.sh alpine      # avec Docker
# facultatif, avec Docker ou Podman :
docker run --rm -v "$PWD:/src:ro" -v /tmp/out:/out rockylinux/rockylinux:9 \
  bash /src/tests/real-system.sh simulation EL9 dnf /out
```

Les mêmes contrôles, et l'installation réelle sur 34 systèmes, ainsi que le lanceur sur 10 systèmes et derrière un proxy, `ConfigBSD.sh` dans six machines virtuelles et les scripts Linux dans neuf, tournent sur GitHub (onglet **Actions**).

`main` n'accepte que des demandes de fusion dont les vérifications ont réussi ([ADR-014](docs/adr/ADR-014-securite-du-depot.md)) : travailler sur une branche `version/…`, où les essais réels tournent aussi.

## Publier une version

La version du dépôt est celle de `ConfigLinux.sh` : année, mois, numéro (`2026.12.1`). Une version publiée ne se modifie pas : pour corriger, en publier une autre.

1. Augmenter `SCRIPT_VERSION` dans `ConfigLinux.sh`, compléter `CHANGELOG.md`, lancer les deux outils ci-dessus, fusionner dans `main`.
2. Poser l'étiquette : `git tag v2026.12.1 && git push origin v2026.12.1`. Le workflow **Publication** refuse si une vérification de `main` a échoué, signe l'attestation, crée une préversion, puis la contrôle comme un utilisateur.
3. Dérouler la [validation sur machine virtuelle](docs/validation-vm.md), puis décocher « pre-release » sur la page de la version.

Entre l'étape 1 et l'étape 2, le lanceur de `main` ne peut pas encore télécharger ses scripts : c'est normal.

## Version d'un script et historique

Pour une nouvelle version de `ConfigEL.sh` : copier l'ancienne dans `historique/ConfigEL_vX.Y.sh`, compléter `historique/README.md`, puis mettre à jour `SCRIPT_VERSION` et l'en-tête du script, `CHANGELOG.md`, `historique/README.md` et les versions maintenues de `SECURITY.md`.

## Mettre à jour les outils de contrôle

Relever sur la page de version GitHub de ShellCheck la somme SHA-256 de `shellcheck-vX.Y.Z.linux.x86_64.tar.xz`, puis la reporter avec le numéro de version dans `.github/workflows/tests.yml` et `.github/workflows/code-scanning.yml`. Même chose pour actionlint, dans `tests.yml`. zizmor et les actions GitHub sont mis à jour par Dependabot.

## Sécurité

Une faille se signale en privé : voir [SECURITY.md](SECURITY.md).
