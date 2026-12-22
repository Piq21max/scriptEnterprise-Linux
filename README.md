# ConfigEL, ConfigDEB et ConfigSUSE – post-installation de Linux

[![Tests](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/tests.yml/badge.svg)](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/tests.yml)
[![Systèmes réels](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/real-systems.yml/badge.svg)](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/real-systems.yml)
[![Installation réelle](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/real-install.yml/badge.svg)](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/real-install.yml)
[![Debian et Ubuntu](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/real-deb.yml/badge.svg)](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/real-deb.yml)
[![SUSE et openSUSE](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/real-suse.yml/badge.svg)](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/real-suse.yml)
[![Conteneurs](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/conteneurs.yml/badge.svg)](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/conteneurs.yml)

Trois scripts qui configurent une machine Linux fraîchement installée : dépôts, proxy, mises à jour (maintenant et automatiques ensuite), applications, versions de logiciels, firmware, Cockpit, services et pare-feu, outils d'intégration de l'hyperviseur.

| Script | Systèmes | Version |
|---|---|---|
| [`ConfigEL.sh`](ConfigEL.sh) | famille Red Hat (rpm) : Fedora, RHEL, AlmaLinux, Rocky, Oracle Linux, CentOS, Amazon Linux… | **8.8** |
| [`ConfigDEB.sh`](ConfigDEB.sh) | Debian, Ubuntu et dérivés (deb), support par abonnement compris ; Proxmox protégé | **1.1** |
| [`ConfigSUSE.sh`](ConfigSUSE.sh) | SUSE Linux Enterprise 15 et 16, openSUSE Leap 16 et Tumbleweed | **1.0** |

Pour les conteneurs (Alpine, Debian, UBI), des [modèles de Dockerfile](conteneurs/README.md) remplacent un script.

Tous fonctionnent avec un **assistant interactif** (7 étapes de questions) ou **sans question** (`--yes`) pour Ansible, un ordonnanceur, un kickstart ou un preseed. Un **mode simulation** (`-n`) affiche tout ce qui serait fait, sans rien modifier.

> Licence [MIT](LICENSE) – [nouveautés](CHANGELOG.md) – [architecture](docs/architecture.md) – détails : [ConfigDEB](docs/configdeb.md), [ConfigSUSE](docs/configsuse.md) – [validation sur VM](docs/validation-vm.md)

## Systèmes pris en charge

### ConfigEL.sh (rpm)

| Famille | Versions | Gestionnaire de paquets |
|---|---|---|
| Fedora (et dérivés : Nobara…) | 22 et suivantes | dnf 4 jusqu'à la 40, dnf5 à partir de la 41 |
| RHEL | 7 à 10 | yum (7), dnf (8 à 10) |
| CentOS 7, CentOS Linux 8, CentOS Stream 8 / 9 / 10 | – | yum / dnf |
| AlmaLinux, Rocky Linux, Oracle Linux, Navy Linux… | 7 à 10 selon la distribution | yum / dnf |
| Scientific Linux | 7 | yum |
| Amazon Linux | 2023 (jusqu'au 30/06/2029), 2 (fin de vie le 30/06/2026) | dnf / yum |

Tout dérivé déclarant `ID_LIKE=rhel`, `centos` ou `fedora` dans `/etc/os-release` est reconnu.

**Refusés**, avec un message explicite : systèmes immuables (Silverblue, Kinoite, CoreOS, bootc), Fedora < 22, EL6 et antérieurs, hyperviseurs XCP-ng / XenServer, distributions non Red Hat.

**Amazon Linux 2023** est un système serveur : pas d'applications de bureau ni de codecs, SPAL (hors support AWS) remplace EPEL, et PHP, Node.js, PostgreSQL et Java (Corretto) viennent d'AWS. Ses dépôts étant figés par version, le script vise la plus récente, sauf avec `--no-upgrade` ; les mises à jour automatiques rendent ce choix permanent.

**Systèmes en fin de vie** : les dépôts disparus des miroirs sont redirigés vers les archives (CentOS 7 / 8 / Stream 8 → `vault.centos.org`, Scientific Linux 7 → répertoire `obsolete`, EPEL 7 → `archives.fedoraproject.org`). Ces dépôts sont figés : prévoir la migration.

### ConfigDEB.sh (deb)

| Support en cours | Debian | Ubuntu |
|---|---|---|
| Gratuit | 12, 13 | 22.04, 24.04, 26.04 LTS et 26.10 |
| Par abonnement | 9, 10, 11 (ELTS de Freexian) | 18.04, 20.04 (Ubuntu Pro) ; 14.04, 16.04 (Ubuntu Pro + option Legacy) |

Le niveau de support est calculé à la date du jour ([dates de fin](docs/configdeb.md#versions-prises-en-charge)). L'abonnement n'est jamais activé sans demande (`--extended-support`). Les dérivés qui annoncent leur base (Linux Mint, LMDE, Pop!_OS…) sont acceptés mais non testés.

**Proxmox** (VE, Backup Server, Mail Gateway) est détecté : pare-feu, noyau, Cockpit, Docker et redémarrage automatique y sont écartés, même demandés ([détails](docs/configdeb.md#proxmox)).

**Refusés** : versions sans aucun support, Debian testing / unstable, Kali.

### ConfigSUSE.sh

| Support en cours | SUSE Linux Enterprise | openSUSE |
|---|---|---|
| Général | 15 SP7, 16.0, 16.1 | Leap 16.0 et 16.1, Tumbleweed |
| Par abonnement (LTSS) | 15 SP4 à SP6 | – |

Une SUSE Linux Enterprise doit être enregistrée auparavant (`SUSEConnect`). **Refusés** : versions sans support (Leap 15.6 compris), SLES 12, systèmes immuables. Détails : [docs/configsuse.md](docs/configsuse.md).

## Démarrage rapide

```bash
S=ConfigEL.sh               # Fedora, RHEL, Alma, Rocky, Oracle Linux, CentOS...
# S=ConfigDEB.sh            # Debian, Ubuntu
# S=ConfigSUSE.sh           # SUSE Linux Enterprise, openSUSE
curl -O "https://raw.githubusercontent.com/Piq21max/scriptEnterprise-Linux/main/$S"
chmod +x "$S"

./"$S" -n                   # 1. simulation : rien n'est modifié (possible sans root)
sudo ./"$S"                 # 2. assistant interactif, puis exécution
```

Sans question, par exemple pour un serveur derrière un proxy (mêmes options pour les trois scripts) :

```bash
sudo ./"$S" --yes --profile server -p proxy.exemple.local:8080 \
     --apps admin,fail2ban --upgrade security --auto-updates security \
     --auto-reboot when-needed --auto-time 03:30 --no-reboot
```

Toujours essayer d'abord en simulation (`-n`), puis sur une machine virtuelle.

## Ce que font les scripts

Pour `ConfigEL.sh`, dans l'ordre (les différences de `ConfigDEB.sh` suivent) :

1. **Proxy** : test de l'accès direct, proxy avec ou sans identifiant, liste « sans proxy », proxy permanent facultatif, fichier PAC pour GNOME / KDE.
2. **Dépôts de la distribution** : CRB / PowerTools / optional, extras, dépôts étendus (HA, temps réel, SAP, SCL…) sur demande ; redirection des dépôts en fin de vie.
3. **EPEL** (EL) – sur Oracle Linux, EPEL de Fedora en plus de celui d'Oracle ; EPEL Next sur CentOS Stream 9.
4. **Dépôts tiers** : Remi, Microsoft, RPM Fusion.
5. **Mise à jour du système** selon `--upgrade` (complète par défaut), puis paquets de base (Cockpit, fwupd, Flatpak, codecs…).
6. **Outils d'intégration de l'hyperviseur** (machine virtuelle détectée) : `qemu-guest-agent` (KVM, Proxmox, oVirt, OpenStack, Nutanix), `open-vm-tools` (VMware), `hyperv-daemons` (Hyper-V, Azure), `xe-guest-utilities-latest` (Xen, XCP-ng), additions VirtualBox (paquet sur Fedora, prérequis + CD sur EL) ; consigne pour Parallels.
7. **Groupes de paquets** (ex. `security-lab` sur Fedora, `development` sur EL).
8. **Multimédia Fedora** selon la procédure RPM Fusion (ffmpeg complet, accélération vidéo).
9. **Applications** au choix : `chrome edge brave vscode intune office remmina vlc keepassxc nvidia podman docker hashicorp grafana netdata gh elrepo admin reseau fail2ban` (seules celles qui s'appliquent à la machine sont proposées).
10. **Versions** : PHP (Remi), Node.js, PostgreSQL (PGDG), Java (Temurin si absent), Python, noyau ELRepo, flux de modules, verrouillage de versions, nombre de noyaux conservés.
11. **Flatpak / Flathub** et applications Flatpak.
12. **Firmware** (fwupd) : lister ou appliquer.
13. **Cockpit** (port 9090), comme **Netdata** (19999) et **Grafana** (3000) : services activés et ouverts au pare-feu, à toute la zone ou au seul réseau d'administration (`--admin-source`).
14. **Mises à jour automatiques** selon `--auto-updates` (dnf-automatic, dnf5-automatic ou yum-cron) : signaler, télécharger, ou installer la sécurité ou tout, avec redémarrage et heure au choix.
15. **Fedora : passage à N+1 ou N+2** (`dnf system-upgrade`), installé au redémarrage.
16. **Bilan** : avertissements, contrôles (SELinux, pare-feu, heure), refus SELinux survenus pendant l'exécution, redémarrage si nécessaire.

**Services, pare-feu et SELinux** : chaque service installé (Cockpit, Netdata, Grafana, Docker, Fail2ban, chrony, outils invité, mises à jour automatiques) est activé au démarrage. Sans systemd actif (chroot, `%post` de kickstart, conteneur), il est seulement activé et démarrera au prochain démarrage ; le pare-feu est alors réglé hors ligne (`firewall-offline-cmd`). SELinux reste en mode Enforcing : avec les ports standard, ces services n'ont besoin d'aucune règle supplémentaire, et le bilan signale tout refus (AVC) apparu pendant l'exécution, avec la commande de diagnostic.

Le script est **relançable** : ce qui est déjà en place est détecté et sauté.

**`ConfigDEB.sh` suit le même déroulement**, avec les outils de Debian et d'Ubuntu :

| Sujet | ConfigEL.sh | ConfigDEB.sh |
|---|---|---|
| Paquets | yum, dnf 4, dnf5 | apt |
| Dépôts de la distribution | CRB, extras, EPEL | `contrib` / `non-free`, `universe` / `multiverse`, backports |
| Dépôts tiers | Remi, RPM Fusion, Microsoft, éditeurs | Surý, NodeSource, PGDG, Microsoft, éditeurs ; une clé par dépôt |
| Système ancien | archives CentOS, EPEL 7, Scientific Linux | `archive.debian.org`, ELTS, Ubuntu Pro |
| Mises à jour automatiques | dnf-automatic, yum-cron | unattended-upgrades |
| Pare-feu | firewalld | ufw (`--firewall enable` l'active, SSH autorisé d'abord) |
| Contrôle d'accès | SELinux, jamais assoupli | AppArmor, jamais assoupli |
| Version suivante | Fedora (`--fedora-upgrade`) | non proposé |

`ConfigSUSE.sh` utilise zypper, firewalld et un minuteur systemd ; ses [particularités](docs/configsuse.md#particularités) sont décrites à part.

## Mises à jour

### ConfigEL.sh

| Quand | Option | Valeurs |
|---|---|---|
| Pendant l'exécution | `--upgrade MODE` (`--no-upgrade` = `none`) | `full` (défaut) : tous les paquets · `security` : correctifs de sécurité · `minimal` : versions les plus proches qui corrigent un avis publié · `sync` : `distro-sync` · `none` |
| | `--upgrade-exclude LISTE` | paquets tenus à l'écart de **cette** mise à jour, ex. `kernel*,nvidia*` (blocage durable : `--versionlock`) |
| Ensuite, chaque jour | `--auto-updates MODE` (`--auto-security` = `security`) | `no` (défaut ; donné explicitement, ou `--no-auto-updates`, il désactive celles déjà en place) · `check` : signaler (`journalctl`) · `download` : télécharger · `security` · `all` |
| | `--auto-reboot MODE` | `never` (défaut) · `when-needed` (noyau, systemd…) · `when-changed` ; dnf5 et dnf 4.16 et après (EL10, Fedora), pas EL8 / EL9 ni EL7 |
| | `--auto-time HH:MM` | heure fixe, sans délai aléatoire (défaut : vers 6 h) ; pas avec yum-cron (EL7) |

`dnf update -y && dnf upgrade -y` ne fait rien de plus que `dnf upgrade -y` : `update` est un alias d'`upgrade` (dnf 4 et dnf5), et sous yum les deux sont équivalents avec la configuration par défaut. CentOS Stream et CentOS 7 ne publient pas d'avis de sécurité : les modes `security` et `minimal` n'y installent rien (le script le signale). `--fedora-upgrade` impose une mise à jour complète préalable. Choix détaillés : [ADR-007](docs/adr/ADR-007-pilotage-mises-a-jour.md).

### ConfigDEB.sh

Mêmes options, avec ces différences :

- `--upgrade` : `full` (défaut, `dist-upgrade`) · `safe` (`upgrade`, sans ajout ni suppression de paquet) · `security` · `none` ;
- `--auto-updates` : si elles sont déjà actives (cas par défaut d'Ubuntu), elles sont conservées sauf demande contraire (`--no-auto-updates`) ;
- `--auto-reboot` : `never` (défaut) · `when-needed`.

### ConfigSUSE.sh

- `--upgrade` : `full` (défaut) · `patch` (correctifs publiés) · `security` · `none` ; Tumbleweed se met toujours à jour en entier ;
- `--auto-reboot` : `never` (défaut) · `when-needed`.

`apt update` ne fait que rafraîchir la liste des paquets ; c'est `apt upgrade` qui les installe.

## Options

`--help` donne la liste complète pour chaque script. Les principales de `ConfigEL.sh` :

| Option | Rôle |
|---|---|
| `-i` / `-y` / `-n` | assistant / sans question / simulation |
| `-p URL`, `--no-proxy`, `--proxy-user NOM`, `--no-proxy-for LISTE`, `--persist-proxy`, `--pac URL` | proxy |
| `--profile desktop\|server\|auto` | profil de la machine |
| `--firmware no\|check\|apply` | mises à jour firmware |
| `--guest-tools auto\|no`, `--no-guest-tools` | outils d'intégration de l'hyperviseur détecté (défaut : auto) |
| `--admin-source CIDR` | réseau autorisé pour Cockpit, Netdata et Grafana (défaut : toute la zone du pare-feu) |
| `--fedora-upgrade next\|N\|0` | passage à une version supérieure de Fedora |
| `--apps LISTE`, `--flatpaks LISTE`, `--groups LISTE`, `--packages LISTE` | logiciels |
| `--php`, `--nodejs`, `--postgresql`, `--java`, `--python`, `--kernel`, `--modules`, `--versionlock` | versions |
| `--extra-repos`, `--no-remi`, `--no-microsoft`, `--no-multimedia`, `--no-flatpak`, `--no-cockpit` | dépôts et composants |
| `--upgrade`, `--no-upgrade`, `--upgrade-exclude` | mise à jour pendant l'exécution (voir [Mises à jour](#mises-à-jour)) |
| `--auto-updates`, `--auto-security`, `--auto-reboot`, `--auto-time` | mises à jour automatiques ensuite |
| `--reboot` / `--no-reboot` | redémarrage final si nécessaire |

`ConfigDEB.sh` accepte les mêmes, sauf celles propres à Red Hat (`--fedora-upgrade`, `--extra-repos`, `--no-remi`, `--modules`, `--kernels`), et ajoute :

| Option | Rôle |
|---|---|
| `--extended-support` | Ubuntu Pro (jeton : variable `UBUNTU_PRO_TOKEN` ou question masquée) ou ELTS de Freexian |
| `--firewall keep\|enable` | laisser ufw dans son état, ou l'installer et l'activer |
| `--no-components`, `--backports` | composants complémentaires, dépôt backports de Debian |
| `--kernel hwe\|backports` | noyau récent (Ubuntu LTS, Debian) |
| `--hold LISTE` | paquets à figer (`--versionlock` accepté) |

`ConfigSUSE.sh` ajoute `--firewall keep|enable`, `--no-modules` (SLE) et `--lock LISTE` ; il n'a ni `--php`, ni `--kernel`, ni l'application HashiCorp.

Le mot de passe du proxy ne passe jamais en option (il serait visible dans `ps`) : variable `PROXY_PASS` ou question de l'assistant. Il est masqué dans l'affichage et dans le journal.

## Configuration

En haut de chaque script (section 1), les valeurs proposées par défaut, dont :

```bash
DEFAULT_PROXY=""   # ex. "http://proxy.exemple.local:8080" ; vide = aucun
DEFAULT_PAC=""     # fichier PAC proposé pour l'interface graphique ; vide = aucun
```

## Journal et codes retour

- Journal (droits 600) : `/var/log/configel/`, `/var/log/configdeb/` ou `/var/log/configsuse/`, un fichier par exécution.
- Codes retour : `0` = OK, `1` = erreur bloquante, `2` = terminé avec avertissements, `130` = interrompu (Ctrl+C).

## Tests

```bash
tests/run-tests.sh         # ConfigEL.sh
tests/run-tests-deb.sh     # ConfigDEB.sh, et code commun
tests/run-tests-suse.sh    # ConfigSUSE.sh
```

Le premier banc lance `ConfigEL.sh` en simulation sur une vingtaine de systèmes (Fedora 40 à 44, RHEL 7 / 9 / 10, Alma, Rocky, Oracle Linux, CentOS, Scientific Linux, Amazon Linux 2…), avec de fausses commandes `dnf`, `yum`, `rpm`, `curl`… Il vérifie aussi les refus, l'assistant et le masquage du mot de passe. Rien n'est installé ni modifié. Détails : [tests/README.md](tests/README.md).

Ils tournent automatiquement sur GitHub à chaque envoi (onglet **Actions**) : analyse ShellCheck, banc de test complet, et le même banc sous bash 4.2 (CentOS 7) pour garantir la compatibilité avec EL7.

**Systèmes réels** : un second workflow lance le script en simulation dans les images officielles de Rocky Linux, AlmaLinux et Oracle Linux 8 / 9 / 10, CentOS Stream 9 / 10 et Fedora 44 / 45, avec leurs vrais dépôts ([tests/real-system.sh](tests/real-system.sh)). Il vérifie la détection du système et du gestionnaire de paquets, l'absence d'erreur, la cohérence des dépôts (aucun dépôt déclaré absent alors que yum / dnf le connaît), et publie pour chaque système un résumé (avertissements, dépôts demandés mais absents, remarques) et le journal complet. Il tourne quand le script change, et chaque lundi car les dépôts évoluent.

**Installation réelle** : un troisième workflow ([real-install.yml](.github/workflows/real-install.yml)) lance le script **sans simulation** dans ces mêmes images, plus CentOS 7 (EL7, yum, dépôts redirigés vers les archives), puis détruit les conteneurs. Les dépôts sont vraiment ajoutés et les paquets vraiment installés : le résumé de chaque système liste les paquets introuvables et les étapes en échec. Il tourne quand le script change, chaque dimanche, ou à la demande.

**Debian et Ubuntu** : un workflow dédié ([real-deb.yml](.github/workflows/real-deb.yml)) lance `ConfigDEB.sh` dans les 13 images officielles : simulation, installation réelle, puis relance. Il tourne quand le script change, chaque samedi, ou à la demande. Ubuntu Pro n'est pas testé (il faudrait un jeton).

**SUSE et openSUSE** : même principe pour `ConfigSUSE.sh` ([real-suse.yml](.github/workflows/real-suse.yml)), dans six images officielles. **Amazon Linux 2023** fait partie des essais de `ConfigEL.sh`. Proxmox n'est vérifié qu'en simulation.

Limites : dans un conteneur, systemd ne tourne pas (les services sont seulement activés), il n'y a ni pare-feu, ni matériel, ni hyperviseur visible, et SELinux comme AppArmor sont inactifs. Ces parties sont vérifiées par le banc simulé ; un essai sur machine virtuelle reste nécessaire avant tout déploiement ([liste à suivre](docs/validation-vm.md)). Stratégie complète : [ADR-005](docs/adr/ADR-005-strategie-de-test.md).

## Prérequis

- bash 4.2 ou plus récent (celui d'EL7 ou d'Ubuntu 14.04 suffit), coreutils, util-linux (`flock`), curl (`ConfigDEB.sh` l'installe s'il manque).
- Droits root, sauf en simulation.

## Documentation

- [CHANGELOG.md](CHANGELOG.md) : nouveautés et corrections de chaque version.
- [docs/configdeb.md](docs/configdeb.md) : `ConfigDEB.sh` (Debian, Ubuntu), versions prises en charge et support par abonnement.
- [docs/configsuse.md](docs/configsuse.md) : `ConfigSUSE.sh` (SUSE Linux Enterprise, openSUSE).
- [docs/validation-vm.md](docs/validation-vm.md) : contrôles à faire sur machine virtuelle.
- [conteneurs/](conteneurs/README.md) : modèles Alpine, Debian et UBI.
- [docs/architecture.md](docs/architecture.md) : déroulement d'une exécution, structure du script, invariants, évaluation et limites connues.
- [docs/adr/](docs/adr/README.md) : décisions d'architecture (script unique, modèle d'exécution, sources logicielles, services / pare-feu / SELinux, tests, chaîne CI, mises à jour, systèmes deb, SUSE et code commun, périmètre).
- [CONTRIBUTING.md](CONTRIBUTING.md) : conventions, ajout d'une application ou d'un système, tests à lancer.

## Historique

### ConfigSUSE.sh

- **1.0** – Première version : SUSE Linux Enterprise 15 SP4 à 16.1, openSUSE Leap 16 et Tumbleweed ([ADR-009](docs/adr/ADR-009-suse-code-commun.md)).

### ConfigDEB.sh

- **1.1** – Détection et protection des systèmes Proxmox ([ADR-010](docs/adr/ADR-010-perimetre-des-systemes.md)).
- **1.0** – Première version : Debian 9 à 13 et Ubuntu 14.04 à 26.10, support par abonnement compris ([ADR-008](docs/adr/ADR-008-systemes-deb.md)).

### ConfigEL.sh

- **8.8** – Amazon Linux 2023 ; refus des hyperviseurs XCP-ng et XenServer, jusque-là pris pour des dérivés de CentOS.
- **8.7** – Relecture intégrale : identifiants d'un proxy déjà enregistré masqués dans l'affichage et le journal ; à la relance, les mises à jour automatiques déjà actives sont conservées, ou vraiment désactivées avec `--no-auto-updates` ; adresses IPv4 mieux contrôlées ; dépôts Microsoft (Fedora) et ELRepo vérifiés comme les autres.
- **8.6** – Pilotage complet des mises à jour : `--upgrade full|security|minimal|sync|none` (`--no-upgrade`), `--upgrade-exclude`, `--auto-updates no|check|download|security|all` (`--auto-security` conservée), `--auto-reboot`, `--auto-time` ; nouvelle étape « Mises à jour » dans l'assistant ([ADR-007](docs/adr/ADR-007-pilotage-mises-a-jour.md)).
- **8.5** – Relecture intégrale du dépôt : décisions d'architecture documentées (ADR), vérifications réelles étendues à Oracle Linux 8 / 9 / 10, CentOS Stream 9 / 10 et CentOS 7 (EL7, yum). Correction trouvée grâce à elles : un dépôt tiers injoignable ne bloque plus les installations suivantes (il est ignoré, puis désactivé s'il a été ajouté par le script) ; nouvel essai automatique d'une installation en échec. Dépôts propres à CentOS Stream et Oracle Linux corrigés ; PostgreSQL y vient du module de la distribution (PGDG ne les prend plus en charge). Détail : [CHANGELOG.md](CHANGELOG.md).
- **8.4** – Ouvertures nécessaires aux services installés : activation systemd (y compris sans systemd actif : chroot, kickstart, conteneur), pare-feu (en ligne ou hors ligne) limitable au réseau d'administration (`--admin-source`), contrôle des refus SELinux au bilan. Nouvelle application Netdata (dépôt officiel) ; Grafana démarré et ouvert. Outils d'intégration des hyperviseurs (KVM/QEMU, VMware, Hyper-V, VirtualBox, Xen, Parallels) détectés automatiquement (`--guest-tools`). Installation réelle vérifiée dans des conteneurs.
- **8.3** – Correction trouvée par la vérification sur de vrais systèmes : `/etc/os-release` est désormais lu clé par clé au lieu d'être exécuté ; sa variable `VERSION` entrait en conflit avec celle du script et affichait une erreur à chaque lancement. Dépôts recherchés aussi dans `/usr/share/dnf5/repos.d` et `/etc/distro.repos.d` : depuis Fedora 45, les dépôts de Fedora n'y sont plus dans `/etc/yum.repos.d` (le dépôt openh264 était vu à tort comme absent). Identifiants des dépôts étendus d'EL8 (`ha`, `resilient-storage`). Verrou `flock` facultatif (absent de certains conteneurs).
- **8.2** – Deuxième relecture complète : EPEL 7 et Scientific Linux 7 redirigés vers les archives, note de fin de vie d'Amazon Linux 2, ancien proxy enregistré dans `dnf.conf` / `yum.conf` neutralisé, saisies contrôlées (liste « sans proxy », URL PAC), corrections diverses.
- **8.1** – Suppression de l'ancien proxy et du fichier PAC par défaut.
- **8.0** – Relecture complète et documentation de toutes les fonctions ; simulation sans root, gestion de Ctrl+C.
- **2.0 à 7.0** – Assistant interactif (proxy, firmware), prise en charge d'EL7 à EL10 et de Fedora, dépôts tiers (Chrome, Edge, VS Code, Docker…), passage à la version suivante de Fedora, groupes de paquets et choix des versions.

Les versions intermédiaires (2.0 à 8.7) sont conservées pour mémoire dans [historique/](historique/), avec le détail de chaque version.

## Sécurité

Les failles se signalent en privé (onglet **Security and quality** → **Report a vulnerability**), pas dans un ticket public. La politique complète, les précautions prises par le script et les contrôles automatiques du dépôt (ShellCheck dans Code scanning, CodeQL, Dependabot, détection de secrets) sont décrits dans [SECURITY.md](SECURITY.md).

## Licence

Distribué sous licence MIT : voir [LICENSE](LICENSE).
