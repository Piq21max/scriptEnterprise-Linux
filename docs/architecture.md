# Architecture

Sur Linux, un lanceur choisit, vérifie et exécute l'un de trois scripts autonomes. Sur les BSD, un script `sh` séparé fait tout ([plus bas](#configbsdsh)). Les choix structurants sont justifiés dans les [décisions d'architecture (ADR)](adr/README.md).

```mermaid
flowchart TD
    A[ConfigLinux.sh] --> B[environnement nettoyé]
    B --> C[système reconnu<br/>os-release lu, jamais exécuté]
    C --> D[réseau : accès direct ou proxy]
    D --> E{script à côté ?}
    E -- oui --> F[copie privée]
    E -- non --> G[téléchargement HTTPS] --> F
    F --> H{empreinte SHA-256<br/>conforme ?}
    H -- non --> X[refus, code 3]
    H -- oui --> I[ConfigEL, ConfigDEB ou ConfigSUSE<br/>options et proxy transmis]
```

| Élément | Rôle |
|---|---|
| `ConfigLinux.sh` | point d'entrée ; ne modifie rien ([ADR-011](adr/ADR-011-lanceur.md)) |
| `ConfigEL.sh`, `ConfigDEB.sh`, `ConfigSUSE.sh` | font le travail, chacun pour sa famille ([ADR-008](adr/ADR-008-systemes-deb.md), [ADR-009](adr/ADR-009-suse-code-commun.md)) |
| `ConfigBSD.sh` | FreeBSD, OpenBSD, NetBSD ; son propre point d'entrée ([ADR-012](adr/ADR-012-bsd.md)) |
| `commun/fonctions.sh` | source unique des fonctions partagées, recopiées par `outils/commun.sh` |
| `outils/empreintes.sh` | inscrit versions et empreintes dans le lanceur et le README |
| `conteneurs/` | modèles de Dockerfile ([ADR-010](adr/ADR-010-perimetre-des-systemes.md)) |

## Différences entre les scripts Linux

| Sujet | ConfigEL.sh | ConfigDEB.sh | ConfigSUSE.sh |
|---|---|---|---|
| Paquets | yum, dnf 4, dnf5 | apt | zypper |
| Dépôts de la distribution | CRB, extras, EPEL | `contrib` / `non-free`, `universe` / `multiverse`, backports | Package Hub et modules (SLE) |
| Dépôts tiers | Remi, RPM Fusion, Microsoft, éditeurs | Surý, NodeSource, PGDG, Microsoft, éditeurs ; une clé par dépôt | Packman, Microsoft, éditeurs |
| Système ancien | archives CentOS, EPEL 7, Scientific Linux | `archive.debian.org`, ELTS, Ubuntu Pro | LTSS |
| Mises à jour automatiques | dnf-automatic, yum-cron | unattended-upgrades | minuteur systemd |
| Pare-feu | firewalld | ufw (`--firewall enable` l'active, SSH autorisé d'abord) | firewalld (`--firewall enable` l'active) |
| Contrôle d'accès | SELinux, jamais assoupli | AppArmor, jamais assoupli | SELinux (16) ou AppArmor (15), jamais assouplis |
| Version suivante | Fedora (`--fedora-upgrade`) | non proposé | non proposé |

## ConfigBSD.sh

Mêmes étapes et mêmes invariants que les scripts Linux, réécrits en `sh` : bash, systemd et les commandes GNU n'existent pas sur un BSD.

| Sujet | FreeBSD | OpenBSD | NetBSD |
|---|---|---|---|
| Correctifs du système | `freebsd-update`, ou `pkg` si la base est en paquets | `syspatch`, `fw_update` | aucun entre deux versions |
| Paquets | `pkg` | `pkg_add` | `pkgin` |
| Pare-feu | pf | pf | npf |
| Services | `sysrc`, `service` | `rcctl` | `/etc/rc.conf.d`, `service` |
| Identifiant du proxy | `HTTP_PROXY_AUTH` | dans `http_proxy` | les deux, selon l'outil |

Le risque principal est de couper la session SSH de l'administrateur en activant le pare-feu. Trois protections : règles SSH sans état, contrôle avant chargement, retour automatique en mode assistant.

La suite prend `ConfigEL.sh` pour exemple ; les deux autres scripts Linux sont construits de la même façon.

## ConfigEL.sh en détail

Cette partie décrit comment le script est construit, ce qu'il garantit et où il est fragile.

`ConfigEL.sh` est un script bash unique, sans dépendance, qui amène une installation fraîche d'une distribution de la famille Red Hat (Fedora, RHEL et ses dérivés, EL7 à EL10) à un état « prêt à l'emploi » : dépôts, mises à jour, applications, services, pare-feu, outils d'intégration de l'hyperviseur.

| Propriété | Comment elle est obtenue |
|---|---|
| Un seul fichier à copier | Aucune bibliothèque externe ; bash 4.2 et coreutils suffisent ([ADR-001](adr/ADR-001-script-unique.md)) |
| Sans danger à relancer | Chaque étape détecte ce qui est déjà en place et le saute |
| Simulation fidèle | Toute modification passe par `run`, `try` ou `write_file`, qui respectent `-n` ([ADR-002](adr/ADR-002-modele-execution.md)) |
| Sources de confiance | Dépôts officiels des éditeurs, signature GPG obligatoire ([ADR-003](adr/ADR-003-sources-logicielles.md)) |
| Sécurité par défaut | Services activés, consoles limitées au réseau d'administration, SELinux jamais assoupli ([ADR-004](adr/ADR-004-services-pare-feu-selinux.md)) |
| Vérifié sur de vrais systèmes | Trois niveaux de tests, dont l'installation réelle en conteneurs ([ADR-005](adr/ADR-005-strategie-de-test.md)) |
| Chaîne CI digne de confiance | Actions épinglées, outils vérifiés par somme de contrôle ([ADR-006](adr/ADR-006-chaine-ci.md)) |

## Déroulement d'une exécution

```mermaid
flowchart TD
    A[parse_args : options] --> B{root ou -n ?}
    B -- non --> X[arrêt, code 1]
    B -- oui --> C[detect_system : famille, version, architecture,<br/>VM / conteneur, profil]
    C --> D[pm_init : yum, dnf 4 ou dnf5]
    D --> E[verrou flock]
    E --> F{terminal ?}
    F -- oui --> G[assistant : 7 étapes de questions]
    F -- non / --yes --> H[apply_defaults]
    G --> H
    H --> I[journal 600 + récapitulatif]
    I --> J[étapes do_* dans l'ordre]
    J --> K[do_summary : contrôles, remarques,<br/>avertissements, redémarrage]
    K --> L[code 0, 2 ou 130]
```

Ordre des étapes : proxy → dépôts archivés → configuration du gestionnaire → dépôts de la distribution → EPEL → dépôts tiers → mise à jour (selon `--upgrade`) → paquets de base → outils invité → groupes → multimédia (Fedora) → applications → versions → Flatpak → firmware → Cockpit → mises à jour automatiques (selon `--auto-updates`) → PAC → mise à niveau Fedora → bilan.

L'ordre compte : les dépôts sont prêts avant toute installation, la mise à jour précède les installations (une seule base cohérente), le verrouillage des versions vient après leur installation, et le redémarrage éventuel est la toute dernière action.

## Structure du fichier

Le script est découpé en seize sections numérotées, annoncées en tête de fichier. Les points d'extension sont regroupés :

| Pour ajouter… | Modifier |
|---|---|
| une application | `APP_KEYS` (section 2), `app_label`, `app_ok`, `app_hint` facultatif, et une fonction `app_<clé>` (section 12) ; un test dans `tests/run-tests.sh` |
| un dépôt de distribution | `do_distro_repos` (section 14) ; le banc réel signale les identifiants inexistants |
| une version de logiciel | `wizard_versions`, `apply_defaults`, `versions_summary`, une fonction `ver_<nom>` et `do_versions` |
| un hyperviseur | `detect_virt` (section 10), `guest_label`, `do_guest_tools` |
| une distribution dérivée | en général rien : `ID_LIKE` et les macros rpm suffisent ; sinon `detect_system` |

## Invariants

1. Un réglage vaut `__unset__` tant qu'il n'est pas choisi ; la priorité est toujours option > réponse > valeur par défaut.
2. Aucune commande qui modifie le système n'est appelée directement : `run` (échec = avertissement), `try` (étape facultative), `write_file` (copie `.configel.bak` à la première modification).
3. Le mot de passe du proxy n'est jamais écrit sur disque ni passé à `dnf` ; il est masqué dans le journal, comme les identifiants d'un proxy déjà enregistré.
4. Une étape qui ne s'applique pas ne fait rien et le dit ; elle n'arrête jamais le script.
5. Le code retour résume l'exécution : 0 (OK), 1 (refus ou erreur bloquante), 2 (terminé avec avertissements), 130 (interruption).
6. Tout le code est dans des fonctions, appelées par une dernière ligne indivisible : un fichier coupé n'exécute rien.
7. `umask 022` est imposé, et le mot de passe du proxy n'est pas transmis aux programmes lancés.
8. Un dépôt injoignable ne bloque jamais la suite : ignoré pendant l'exécution, et désactivé s'il a été ajouté par le script ([ADR-002](adr/ADR-002-modele-execution.md)).

## Évaluation (relecture de décembre 2026, versions 8.5 à 8.8)

**Points forts**

- Couverture large et vérifiée : 15 systèmes réels en CI (Amazon Linux 2023, Rocky, Alma, Oracle Linux 8 à 10, CentOS Stream 9 et 10, CentOS 7, Fedora 44 et 45), plus 121 contrôles simulés (dont l'absence de toute modification en mode `-n`).
- Comportement prévisible : simulation sans root, relance sans effet de bord, code retour exploitable par Ansible ou un ordonnanceur.
- Sécurité : aucune réduction de SELinux, pas de `curl | bash`, dépôts signés et clés contrôlées ([ADR-013](adr/ADR-013-cles-des-editeurs.md)), consoles web restreintes par `--admin-source`, journal en `600`.

**Risques et limites**

| Risque | Impact | Atténuation actuelle | Piste |
|---|---|---|---|
| Fichier d'environ 2 700 lignes | Relecture longue, conflits de fusion | Sections numérotées, une fonction par application, tests | Découpage seulement si le script dépasse ~3 000 lignes ([ADR-001](adr/ADR-001-script-unique.md)) |
| Conteneurs sans systemd, pare-feu ni hyperviseur | Services, ports et outils invité non vus dans ces essais | Neuf machines virtuelles, dont quatre de la famille Red Hat ([ADR-014](adr/ADR-014-securite-du-depot.md)) | Poste de travail avec bureau |
| RHEL non testable en CI | Chemins `subscription-manager` vérifiés seulement en simulation | Cas simulés RHEL 7 à 10 | Test sur une VM RHEL de développement (abonnement gratuit) |
| Dérive des dépôts tiers (URL, clés) | Échec d'une application | Exécutions hebdomadaires sur systèmes réels ; clés comparées deux fois par semaine ; dépôt injoignable désactivé automatiquement | — |
| Mot de passe du proxy visible dans `ps` pour `subscription-manager` | Exposition locale, RHEL derrière un proxy authentifié seulement | Documenté (README, SECURITY) | Suivre l'évolution de `subscription-manager` |
| ShellCheck 0.11 alors que la 0.12 est publiée | Nouvelles règles non appliquées | Version figée et vérifiée | Passer à 0.12 en relevant sa somme publiée ([ADR-006](adr/ADR-006-chaine-ci.md)) |
