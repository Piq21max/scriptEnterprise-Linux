# Journal des modifications

Format inspiré de [Keep a Changelog](https://keepachangelog.com/fr/1.1.0/). Les versions antérieures restent consultables dans [historique/](historique/README.md).

## [2026.12.1] – 24/12/2026

Première version numérotée du dépôt. Elle réunit `ConfigLinux.sh` 2026.12.1, `ConfigEL.sh` 8.8, `ConfigDEB.sh` 1.1, `ConfigSUSE.sh` 1.0 et `ConfigBSD.sh` 1.0.

### Ajouté
- **`ConfigLinux.sh`** : lanceur unique. Il reconnaît le système, règle le proxy, vérifie l'empreinte du script adapté puis le lance ([documentation](docs/lanceur.md), [ADR-011](docs/adr/ADR-011-lanceur.md)).
- **`ConfigBSD.sh` 1.0** : FreeBSD 14 et 15, OpenBSD 7.9 et 8.0, NetBSD 10 et 11, en `sh` et sans lanceur ([documentation](docs/configbsd.md), [ADR-012](docs/adr/ADR-012-bsd.md)). Essayé dans six machines virtuelles.
- Raspberry Pi OS, Armbian, DietPi et MX Linux reconnus par `ConfigDEB.sh` : leurs dépôts et leur noyau sont conservés.
- Versions publiées avec sommes de contrôle et attestation signée.
- **`ConfigSUSE.sh` 1.0** : SUSE Linux Enterprise 15 SP4 à 16.1, openSUSE Leap 16.0 / 16.1 et Tumbleweed ([documentation](docs/configsuse.md), [ADR-009](docs/adr/ADR-009-suse-code-commun.md)).
- **`ConfigDEB.sh` 1.1** : Proxmox détecté ; pare-feu, noyau, Cockpit, conteneurs, libvirt et redémarrage automatique écartés ; mise à jour annulée si elle supprimait des paquets de Proxmox ([ADR-010](docs/adr/ADR-010-perimetre-des-systemes.md)).
- **`ConfigEL.sh` 8.8** : Amazon Linux 2023 (SPAL, versions d'AWS, `releasever=latest`).
- **Modèles de conteneurs** Alpine, Debian slim et UBI, avec lancement durci et recherche de failles ([conteneurs/](conteneurs/README.md)).
- Liste de contrôle pour la [validation sur machine virtuelle](docs/validation-vm.md).
- Essais automatiques dans neuf machines virtuelles Linux : pare-feu, SELinux ou AppArmor, agent de l'hyperviseur, attaque par force brute, redémarrage ([ADR-014](docs/adr/ADR-014-securite-du-depot.md)).
- Banc d'attaques simulées (`tests/run-tests-securite.sh`), contrôle des workflows, des dépendances et des versions publiées.
- Règles de protection du dépôt dans `.github/regles/`, appliquées par `outils/depot.sh`.

### Modifié
- README réécrit autour du lanceur ; détail de `ConfigEL.sh` déplacé dans [docs/configel.md](docs/configel.md).
- Code commun écrit une seule fois dans `commun/fonctions.sh` et recopié par `outils/commun.sh` ; `tests/check-common.sh` supprimé.
- Essais réels de `ConfigEL.sh` lancés aussi sur les branches `version/**`.

### Sécurité (scripts Linux)
- **Clés des éditeurs comparées à une empreinte connue** avant d'être acceptées. Elles étaient jusqu'ici crues sur parole ([ADR-013](docs/adr/ADR-013-cles-des-editeurs.md)).
- **Signature contrôlée pour les paquets donnés par adresse** : EPEL, Remi, RPM Fusion, ELRepo, PostgreSQL et Microsoft. `dnf` et `yum` ne le font pas par défaut, et `dpkg` jamais.
- **Fail2ban ne bloquait personne sur une Debian 13 minimale** : il annonçait des adresses bannies, mais la commande `nft` manquait. L'outil dont il a besoin est désormais installé, et le bilan signale désormais un fail2ban sans effet, quel que soit le système.
- Fail2ban protège le port réel de SSH, et plus seulement le port 22.
- Un retour à la ligne dans le mot de passe du proxy pouvait ajouter une option à la commande `curl`.
- `umask 022` imposé : les droits des fichiers et dossiers créés ne dépendent plus du réglage de root, souvent restrictif sur un serveur durci.
- Mot de passe du proxy reçu par variable : il n'est plus transmis aux programmes lancés.
- Simulation sans root : dossier de journal privé, au lieu d'un nom prévisible dans `/tmp`.
- Un script tronqué, ou modifié pendant son exécution, n'est plus exécuté en partie.

### Corrigé
- `ConfigDEB.sh` rendait `apt` inutilisable sur Proxmox VE 9 : la clé de Proxmox était prise pour celle de Debian. Une déclaration de dépôt qui bloque `apt` est maintenant retirée aussitôt.
- Cockpit ne démarrait pas sur Amazon Linux 2023 : le module `systemd` manquait dans `/etc/nsswitch.conf`. Le bilan signale désormais un Cockpit qui ne répond pas, quel que soit le système.
- Une relance ne réécrit plus les fichiers identiques et n'en garde plus de copie inutile.
- `/usr/sbin` et `/sbin` ajoutés au chemin : `su` sans tiret les oublie sur Debian.
- `ConfigEL.sh` acceptait XCP-ng et XenServer comme des dérivés de CentOS : désormais refusés.
- Systèmes acceptés à tort parce qu'ils déclarent une base Red Hat, Debian ou SUSE sans en utiliser les paquets, ou qu'une interface web les administre : désormais refusés avec une explication. Red Hat : Azure Linux, Photon OS, Virtuozzo, openEuler, Anolis, Alibaba Cloud Linux, TencentOS, OpenCloudOS, NethServer, ClearOS, Qubes OS, Mageia, OpenMandriva. Debian : TrueNAS, OpenMediaVault, Zentyal, Univention, Parrot, Devuan, VyOS, Cumulus Linux, Garden Linux, Ubuntu Core. SUSE : images immuables.
- openSUSE Leap 16.1 : fin de support corrigée (30/11/2028).
- Un `.curlrc` de root ne peut plus modifier les téléchargements.

## [ConfigDEB 1.0] – 22/12/2026

Nouveau script `ConfigDEB.sh` pour Debian et Ubuntu ([documentation](docs/configdeb.md), [ADR-008](docs/adr/ADR-008-systemes-deb.md)).

- Debian 9 à 13 et Ubuntu 14.04 à 26.10, support par abonnement compris : ELTS de Freexian, Ubuntu Pro (ESM) et option Legacy. Versions sans aucun support refusées.
- Mêmes fonctions que `ConfigEL.sh` : assistant, proxy, applications, versions, mises à jour pilotées, Cockpit, outils invité, firmware, Flatpak ; plus `--firewall enable` (ufw, SSH autorisé d'abord).
- 56 fonctions communes aux deux scripts, dont l'égalité est vérifiée à chaque envoi.
- Essais réels (simulation, installation, relance) dans les 13 images officielles.

## [8.7] – 22/12/2026

Relecture intégrale du script, des tests, des workflows et de la documentation.

### Sécurité
- Un proxy déjà enregistré avec identifiants dans `dnf.conf` / `yum.conf` était affiché en clair, mot de passe compris, à l'écran et dans le journal (droits 600). Les identifiants sont désormais masqués, y compris dans le message de refus de `--proxy`. Si ce cas vous concerne, supprimez les anciens journaux de `/var/log/configel/`.

### Corrigé
- Relance : les mises à jour automatiques déjà actives étaient annoncées « non » alors qu'elles restaient en place. Elles sont maintenant signalées et conservées ; `--auto-updates no` ou `--no-auto-updates` les désactive vraiment.
- Relance sans `--auto-time` : l'heure fixée par une exécution précédente restait en vigueur malgré le récapitulatif.
- `--auto-time` ou `--auto-reboot` sans `--auto-updates` : ignorés sans message, désormais signalés.
- `--admin-source` : adresses IPv4 et masques IPv6 impossibles (ex. `10.0.0.999`) refusés.
- Dépôts Microsoft sur Fedora et ELRepo : vérifiés après ajout, comme les autres dépôts tiers.
- Échec d'écriture dans un fichier de configuration (`ini_set`) signalé.
- Assistant : la question sur la mise à jour n'est plus posée quand un passage à la Fedora suivante est choisi (elle est alors toujours complète).
- Documentation : « 6 étapes » corrigé en 7, option `--no-auto-updates` documentée.

### Tests
- 15 contrôles ajoutés (113 au total) : proxy enregistré, IPv6, adresse invalide, relance des mises à jour automatiques.

## [8.6] – 12/12/2026

Pilotage complet des mises à jour ([ADR-007](docs/adr/ADR-007-pilotage-mises-a-jour.md)).

### Ajouté
- `--upgrade full|security|minimal|sync|none` (et `--no-upgrade`) : mise à jour pendant l'exécution, par `dnf upgrade`, `upgrade --security`, `upgrade-minimal`, `distro-sync` (équivalents yum sur EL7).
- `--upgrade-exclude LISTE` : paquets tenus à l'écart de cette mise à jour seulement.
- `--auto-updates no|check|download|security|all` : mises à jour automatiques quotidiennes par dnf-automatic, dnf5-automatic ou yum-cron (`--auto-security` reste un raccourci de `security`).
- `--auto-reboot never|when-needed|when-changed` (dnf5, et dnf 4.16 et après : EL10, Fedora ; support détecté dans le fichier livré) et `--auto-time HH:MM` (minuteur systemd à heure fixe, sans délai aléatoire).
- Assistant : nouvelle étape « 6/7 Mises à jour » ; récapitulatif « Mise à jour maintenant » et « Mises à jour auto. ».
- Banc de test : 27 contrôles sur les modes et les gestionnaires (vérifiés en échec sur la 8.5) ; essais réels avec `--upgrade-exclude`, `--auto-updates` et `--auto-time`.

### Modifié
- `--fedora-upgrade` impose une mise à jour complète préalable, comme le recommande dnf.
- Les remarques « pas d'avis de sécurité » (CentOS Stream, CentOS 7) s'affichent dès le récapitulatif.

## [8.5] – 12/12/2026

Relecture intégrale du dépôt et documentation de l'architecture.

### Ajouté
- Décisions d'architecture ([docs/adr/](docs/adr/README.md)) : script unique, modèle d'exécution, sources logicielles, services / pare-feu / SELinux, stratégie de test, chaîne CI.
- [docs/architecture.md](docs/architecture.md) : déroulement d'une exécution, points d'extension, invariants, évaluation et limites connues.
- [CONTRIBUTING.md](CONTRIBUTING.md), ce journal, `.editorconfig`.
- Vérifications sur de vrais systèmes étendues à Oracle Linux 8 / 9 / 10 et CentOS Stream 9 / 10 (simulation et installation), et à CentOS 7 (installation : EL7, yum, dépôts redirigés vers les archives).
- `tests/real-system.sh` accepte yum (EL7).
- Banc de test : contrôle qu'en simulation aucune commande modifiant le système n'est réellement appelée (toute modification doit passer par `run`, `try` ou `write_file`).

### Modifié
- Sans `systemctl`, les services à activer à la main sont regroupés en une seule remarque au bilan (au lieu d'une par service).
- En-tête du script : services, pare-feu, SELinux et outils invité décrits dans les principes ; renvoi aux ADR.
- Aide de `--guest-tools` : Parallels (consigne seule) et équivalence avec `--no-guest-tools`.
- Workflows de test : une nouvelle exécution annule celle devenue inutile sur la même branche.

### Corrigé (trouvé par les nouveaux essais réels)
- Un dépôt tiers injoignable (par exemple un éditeur qui ne publie plus pour EL7, ou une panne passagère) faisait échouer **toutes** les installations suivantes (CentOS 7, Oracle Linux 9 / 10, CentOS Stream 9 / 10). Désormais : les commandes du script ignorent un dépôt qui ne répond pas (`skip_if_unavailable`), chaque dépôt ajouté par le script est vérifié et désactivé avec un avertissement s'il est injoignable (sinon il casserait les prochaines mises à jour du système), et une installation qui échoue entièrement est retentée une fois avec des métadonnées rafraîchies.
- Correctifs automatiques : le minuteur n'est plus activé quand le paquet n'a pas pu être installé (avertissement explicite).
- PostgreSQL sur Oracle Linux et CentOS Stream : depuis septembre 2026, les dépôts PGDG suivent la version mineure de RHEL, que ces systèmes ne fournissent pas (adresse `rhel-9.-x86_64` introuvable) ; PGDG n'y est plus utilisé, le module PostgreSQL de la distribution est proposé à la place (EL8 / EL9), sinon une remarque explique pourquoi.
- Grafana sur Fedora 44 et suivantes : le dépôt citait `/etc/pki/tls/certs/ca-bundle.crt`, supprimé par Fedora 44 ; il était donc injoignable (Grafana venait en fait du paquet Fedora). Les certificats du système sont désormais utilisés.
- CentOS Stream 9 / 10 : dépôt `extras-common` (et non `extras`).
- Oracle Linux : dépôts étendus selon la version (`ol8_kvm_appstream`, `ol9_kvm_utils` / `ol10_kvm_utils`, `MODRHCK` en 8 et 9 seulement).
- Résumé des essais réels : extrait des messages d'erreur de yum / dnf pour diagnostiquer sans télécharger le journal.
- EL7 : KeePassXC (retiré de l'archive EPEL 7) et le dépôt HashiCorp (plus publié pour EL7) ne sont plus proposés ; `sl-extras` demandé seulement sur Scientific Linux.
- Dépôt injoignable : un second essai après 5 s (panne passagère) avant de le désactiver ; l'avertissement indique la cause (erreur HTTP, certificat, signature…) et la commande pour le réactiver.

### Vérifié (documentation officielle, décembre 2026)
- dnf5 : `skip_if_unavailable` (option générale ou par dépôt), `config-manager setopt` / `addrepo --from-repofile`, `system-upgrade download` + `offline reboot`, `versionlock add`, `needs-restarting` (option `-r` conservée sans effet), surcharges dans `/etc/dnf/automatic.conf`.
- firewalld : règles riches avec `family` obligatoire dès qu'une adresse source est donnée, `firewall-offline-cmd` quand le service est arrêté.
- Actions GitHub épinglées à jour (checkout 7.0.1, upload-artifact 7.0.2, codeql-action 4.39.6).

## [8.4] – 12/2026
- Services : activation systemd (y compris sans systemd actif), pare-feu en ligne ou hors ligne, accès aux consoles limitable (`--admin-source`), refus SELinux signalés au bilan.
- Netdata (dépôt officiel) ; Grafana démarré et ouvert.
- Outils d'intégration des hyperviseurs détectés automatiquement (`--guest-tools`).
- Installation réelle vérifiée dans des conteneurs (workflow « Systèmes réels (installation) »).

## [8.3] – 12/2026
- `/etc/os-release` lu clé par clé (corrige « VERSION: readonly variable »).
- Dépôts de Fedora 45 dans `/usr/share/dnf5/repos.d` ; identifiants des dépôts étendus d'EL8.

## [8.2] – 12/2026
- EPEL 7 et Scientific Linux 7 redirigés vers les archives ; fin de vie d'Amazon Linux 2 signalée ; ancien proxy enregistré neutralisé ; saisies contrôlées.

## [8.1] – 12/2026
- Suppression de l'ancien proxy d'entreprise et du fichier PAC proposés par défaut.

## [8.0] et antérieures
- Voir le tableau de [historique/README.md](historique/README.md) : assistant interactif, EL7 à EL10 et Fedora, dépôts tiers, mise à niveau de Fedora, groupes de paquets et versions.
