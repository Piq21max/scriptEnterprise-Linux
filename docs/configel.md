# ConfigEL.sh – famille Red Hat

Script lancé par [`ConfigLinux.sh`](../README.md) sur les systèmes à paquets rpm de la famille Red Hat. Il s'utilise aussi seul, avec les mêmes options : `sudo bash ConfigEL.sh`.

## Systèmes pris en charge

| Famille | Versions | Gestionnaire de paquets |
|---|---|---|
| Fedora (et dérivés : Nobara…) | 22 et suivantes | dnf 4 jusqu'à la 40, dnf5 à partir de la 41 |
| RHEL | 7 à 10 | yum (7), dnf (8 à 10) |
| CentOS 7, CentOS Linux 8, CentOS Stream 8 / 9 / 10 | – | yum / dnf |
| AlmaLinux, Rocky Linux, Oracle Linux, CloudLinux… | 7 à 10 selon la distribution | yum / dnf |
| Scientific Linux | 7 | yum |
| Amazon Linux | 2023 (jusqu'au 30/06/2029), 2 (fin de vie le 30/06/2026) | dnf / yum |

Tout dérivé déclarant `ID_LIKE=rhel`, `centos` ou `fedora` dans `/etc/os-release` est reconnu, à condition d'utiliser vraiment les paquets de cette base.

**Refusés**, avec un message explicite :

- systèmes immuables (Silverblue, Kinoite, CoreOS, bootc), Fedora < 22, EL6 et antérieurs ;
- hyperviseurs et systèmes administrés autrement : XCP-ng, XenServer, Virtuozzo, Qubes OS, NethServer, ClearOS ;
- distributions proches mais avec leurs propres dépôts : Azure Linux, Photon OS, openEuler, Anolis, Alibaba Cloud Linux, TencentOS, OpenCloudOS, Mageia, OpenMandriva ;
- distributions non Red Hat.

**CloudLinux** garde son noyau : `--kernel` et ELRepo y sont écartés. **AlmaLinux Kitten** est une préversion : à réserver aux essais.

**Amazon Linux 2023** est un système serveur : pas d'applications de bureau ni de codecs, SPAL (hors support AWS) remplace EPEL, et PHP, Node.js, PostgreSQL et Java (Corretto) viennent d'AWS. Ses dépôts étant figés par version, le script vise la plus récente, sauf avec `--no-upgrade` ; les mises à jour automatiques rendent ce choix permanent.

**Systèmes en fin de vie** : les dépôts disparus des miroirs sont redirigés vers les archives (CentOS 7 / 8 / Stream 8 → `vault.centos.org`, Scientific Linux 7 → répertoire `obsolete`, EPEL 7 → `archives.fedoraproject.org`). Ces dépôts sont figés : prévoir la migration.

## Ce que fait le script

Dans l'ordre :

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

## Mises à jour

| Quand | Option | Valeurs |
|---|---|---|
| Pendant l'exécution | `--upgrade MODE` (`--no-upgrade` = `none`) | `full` (défaut) : tous les paquets · `security` : correctifs de sécurité · `minimal` : versions les plus proches qui corrigent un avis publié · `sync` : `distro-sync` · `none` |
| | `--upgrade-exclude LISTE` | paquets tenus à l'écart de **cette** mise à jour, ex. `kernel*,nvidia*` (blocage durable : `--versionlock`) |
| Ensuite, chaque jour | `--auto-updates MODE` (`--auto-security` = `security`) | `no` (défaut ; donné explicitement, ou `--no-auto-updates`, il désactive celles déjà en place) · `check` : signaler (`journalctl`) · `download` : télécharger · `security` · `all` |
| | `--auto-reboot MODE` | `never` (défaut) · `when-needed` (noyau, systemd…) · `when-changed` ; dnf5 et dnf 4.16 et après (EL10, Fedora), pas EL8 / EL9 ni EL7 |
| | `--auto-time HH:MM` | heure fixe, sans délai aléatoire (défaut : vers 6 h) ; pas avec yum-cron (EL7) |

`dnf update -y && dnf upgrade -y` ne fait rien de plus que `dnf upgrade -y` : `update` est un alias d'`upgrade` (dnf 4 et dnf5), et sous yum les deux sont équivalents avec la configuration par défaut. CentOS Stream et CentOS 7 ne publient pas d'avis de sécurité : les modes `security` et `minimal` n'y installent rien (le script le signale). `--fedora-upgrade` impose une mise à jour complète préalable. Choix détaillés : [ADR-007](adr/ADR-007-pilotage-mises-a-jour.md).

## Options

`--help` donne la liste complète. Les principales :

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

Le mot de passe du proxy ne passe jamais en option (il serait visible dans `ps`) : variable `PROXY_PASS` ou question de l'assistant.

## Configuration, journal

- En haut du script (section 1), les valeurs proposées par défaut : proxy, fichier PAC, paquets supplémentaires. Un script modifié n'a plus l'empreinte attendue par le lanceur : voir [Script modifié par vos soins](lanceur.md#script-modifié-par-vos-soins).
- Journal (droits 600) : `/var/log/configel/`, un fichier par exécution.

## Vérifications

Banc simulé (`tests/run-tests.sh`), simulation et installation réelle dans les images officielles de Rocky, Alma et Oracle Linux 8 à 10, CentOS 7, CentOS Stream 9 et 10, Fedora 44 et 45, Amazon Linux 2023. Non testés en réel : RHEL (abonnement), Amazon Linux 2, dérivés.
