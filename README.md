# Préparer un Linux d'entreprise ou un BSD

[![Tests](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/tests.yml/badge.svg)](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/tests.yml)
[![Lanceur](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/real-linux.yml/badge.svg)](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/real-linux.yml)
[![Red Hat](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/real-install.yml/badge.svg)](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/real-install.yml)
[![Debian et Ubuntu](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/real-deb.yml/badge.svg)](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/real-deb.yml)
[![SUSE et openSUSE](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/real-suse.yml/badge.svg)](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/real-suse.yml)
[![BSD](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/real-bsd.yml/badge.svg)](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/real-bsd.yml)
[![Machines virtuelles](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/real-vm.yml/badge.svg)](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/real-vm.yml)
[![Conteneurs](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/conteneurs.yml/badge.svg)](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/conteneurs.yml)

Configurer une machine fraîchement installée, quel que soit son système : proxy, dépôts, mises à jour, applications, versions de logiciels, pare-feu, firmware, outils de l'hyperviseur.

- **Linux** : `ConfigLinux.sh` reconnaît le système, prépare le réseau, vérifie le script adapté, puis le lance.
- **BSD** : `ConfigBSD.sh` fait tout lui-même, sans avoir besoin de bash.

```mermaid
flowchart LR
    L[ConfigLinux.sh<br/>système, proxy, vérification] --> E[ConfigEL.sh<br/>famille Red Hat]
    L --> D[ConfigDEB.sh<br/>Debian, Ubuntu]
    L --> S[ConfigSUSE.sh<br/>SUSE, openSUSE]
    B[ConfigBSD.sh<br/>FreeBSD, OpenBSD, NetBSD]
```

## Démarrage rapide

### Linux

```bash
V=v2026.12.1
S=b79a7066bfd957066fbae6c2055c7e6a439b37afdd9d53a75a591dd835461212
curl -fO "https://raw.githubusercontent.com/Piq21max/scriptEnterprise-Linux/$V/ConfigLinux.sh"
echo "$S  ConfigLinux.sh" | sha256sum -c -       # doit répondre « OK » (ou « Réussi »)

bash ConfigLinux.sh -n                           # 1. simulation : rien n'est modifié
sudo bash ConfigLinux.sh                         # 2. assistant, puis exécution
```

Derrière un proxy, ajouter `-x http://proxy.exemple.local:8080` à `curl` ; le lanceur demande ensuite le proxy et le transmet. Sans `curl`, `wget` convient.

**Toujours essayer en simulation, puis sur une machine virtuelle.** Rien n'est modifié avant la confirmation de l'assistant.

### FreeBSD, OpenBSD, NetBSD

En root :

```sh
V=v2026.12.1
B=98e32895d0b2263ee9207951e76712e3842992e3bba30a66dec2a0ebf9ed98df
U="https://raw.githubusercontent.com/Piq21max/scriptEnterprise-Linux/$V/ConfigBSD.sh"
fetch "$U"                                       # FreeBSD
ftp "$U"                                         # OpenBSD, NetBSD
[ "$(sha256 -q ConfigBSD.sh)" = "$B" ] && echo OK     # sans « OK », ne pas continuer

sh ConfigBSD.sh -n                               # 1. simulation
sh ConfigBSD.sh                                  # 2. assistant, puis exécution
```

### Sans question (Ansible, kickstart, preseed)

```bash
sudo bash ConfigLinux.sh --yes --profile server --proxy proxy.exemple.local:8080 \
     --apps admin,fail2ban --upgrade security --auto-security --auto-time 03:30 --no-reboot
```

### Sans accès à GitHub

Copier `ConfigLinux.sh` et le script adapté dans le même dossier (clé USB, partage interne), puis lancer `sudo bash ConfigLinux.sh --offline`. L'empreinte est vérifiée de la même façon.

## Systèmes pris en charge

| Famille | Versions | Par abonnement seulement |
|---|---|---|
| **Fedora** | 22 et suivantes | |
| **RHEL**, AlmaLinux, Rocky, Oracle Linux, CentOS Stream | 7 à 10 | |
| **Amazon Linux** | 2023, 2 | |
| **Debian** | 12, 13 | 9 à 11 (ELTS) |
| **Ubuntu** | 22.04, 24.04, 26.04, 26.10 | 14.04 à 20.04 (Ubuntu Pro) |
| **Proxmox** VE, Backup Server, Mail Gateway | avec protections | |
| **SUSE Linux Enterprise** | 15 SP7, 16.0, 16.1 | 15 SP5 et SP6 (LTSS) ; SP4 jusqu'au 31/12/2026 |
| **openSUSE** | Leap 16.0 et 16.1, Tumbleweed | |
| **FreeBSD** | 14, 15 | |
| **OpenBSD** | 7.9, 8.0 | |
| **NetBSD** | 10, 11 | |

**Acceptés, non testés** : les dérivés qui déclarent leur base, comme Linux Mint, Raspberry Pi OS ou Nobara.

**Refusés, avec une explication** :

- versions sans aucun support et systèmes immuables ;
- boîtiers administrés par une interface web, qui écraserait ces réglages : TrueNAS, OpenMediaVault, OPNsense, pfSense, Zentyal, XCP-ng ;
- distributions proches mais avec leurs propres dépôts : Kali, Azure Linux, openEuler, Photon OS…

[Systèmes examinés et raisons](docs/adr/ADR-012-bsd.md#autres-systèmes-examinés).

Pour **Alpine et les conteneurs**, des [modèles de Dockerfile](conteneurs/README.md) remplacent un script.

## Les scripts

| Script | Rôle | Version |
|---|---|---|
| [`ConfigLinux.sh`](ConfigLinux.sh) | point d'entrée – [documentation](docs/lanceur.md) | **2026.12.1** |
| [`ConfigEL.sh`](ConfigEL.sh) | famille Red Hat – [documentation](docs/configel.md) | **8.8** |
| [`ConfigDEB.sh`](ConfigDEB.sh) | Debian, Ubuntu, Proxmox – [documentation](docs/configdeb.md) | **1.1** |
| [`ConfigSUSE.sh`](ConfigSUSE.sh) | SUSE et openSUSE – [documentation](docs/configsuse.md) | **1.0** |
| [`ConfigBSD.sh`](ConfigBSD.sh) | FreeBSD, OpenBSD, NetBSD – [documentation](docs/configbsd.md) | **1.0** |

Chaque script est un fichier autonome et reste utilisable seul. Tous sont relançables : ce qui est déjà en place est détecté et sauté.

## Options les plus utiles (Linux)

| Option | Rôle |
|---|---|
| `-n` | simulation, possible sans root |
| `-y` / `-i` | sans question / assistant |
| `--check` | trouve et vérifie le script adapté, sans le lancer |
| `--offline` | n'utilise que le script placé à côté du lanceur |
| `-p URL`, `--no-proxy`, `--proxy-user NOM` | proxy ; mot de passe par la variable `PROXY_PASS` ou la question, jamais en option |
| `--profile desktop\|server\|auto` | profil de la machine |
| `--apps LISTE`, `--groups LISTE`, `--packages LISTE` | logiciels |
| `--upgrade MODE`, `--auto-updates MODE`, `--auto-security` | mises à jour, maintenant et ensuite |
| `--admin-source CIDR` | réseau autorisé pour Cockpit, Netdata et Grafana |
| `--reboot` / `--no-reboot` | redémarrage final |

Aide du lanceur : `--help`. Aide complète du script adapté à la machine : `--script-help`. Options des BSD : [docs/configbsd.md](docs/configbsd.md#options).

**Codes retour** : `0` OK, `1` erreur bloquante, `2` terminé avec avertissements, `3` vérification de sécurité refusée, `130` interrompu.

## Sécurité

- Sur Linux, aucun script n'est lancé si son empreinte SHA-256 n'est pas celle inscrite dans le lanceur, qu'il vienne d'Internet ou d'une clé USB. Sur BSD, vous comparez vous-même l'empreinte (démarrage rapide).
- Il est vérifié puis exécuté depuis un dossier privé, avec un environnement remis à zéro.
- Les téléchargements se font en HTTPS, certificat contrôlé ; les dépôts ajoutés sont signés, et la clé de chaque éditeur est comparée à une empreinte connue. Exception : NetBSD ne signe pas ses paquets, HTTPS est alors imposé.
- Le mot de passe du proxy n'est jamais écrit sur disque, affiché, ni visible dans la liste des processus. Exception, sur RHEL seulement : voir [SECURITY.md](SECURITY.md).
- SELinux et AppArmor ne sont jamais assouplis.

**Ce que cela ne couvre pas** : quelqu'un qui prendrait le contrôle du dépôt pourrait publier un lanceur et des scripts piégés, avec des empreintes cohérentes. Pour un parc de machines, relire une version, garder son empreinte hors de GitHub et ne déployer que celle-là. Détails : [SECURITY.md](SECURITY.md) et [ADR-011](docs/adr/ADR-011-lanceur.md).

## Vérifications

À chaque modification, GitHub analyse les scripts (ShellCheck), déroule plus de 700 contrôles simulés, attaques comprises, puis fait des essais réels :

- **Linux** : installation dans 34 conteneurs officiels, et dans neuf machines virtuelles avec pare-feu, SELinux ou AppArmor, attaque sur SSH et redémarrage ;
- **BSD** : installation dans six machines virtuelles, pare-feu et redémarrage compris ;
- **clés des éditeurs** : comparées deux fois par semaine à celles que les scripts acceptent.

L'assistant, les postes avec bureau et votre propre hyperviseur restent à **[valider à la main](docs/validation-vm.md)** avant tout déploiement.

## Documentation

| Pour… | Lire |
|---|---|
| comprendre le lanceur, le proxy, le mode hors ligne | [docs/lanceur.md](docs/lanceur.md) |
| le détail par famille | [ConfigEL](docs/configel.md), [ConfigDEB](docs/configdeb.md), [ConfigSUSE](docs/configsuse.md), [ConfigBSD](docs/configbsd.md) |
| valider avant de déployer | [docs/validation-vm.md](docs/validation-vm.md) |
| connaître l'architecture et ses raisons | [docs/architecture.md](docs/architecture.md), [décisions (ADR)](docs/adr/README.md) |
| modifier les scripts, publier une version | [CONTRIBUTING.md](CONTRIBUTING.md), [tests/README.md](tests/README.md) |
| suivre les versions | [CHANGELOG.md](CHANGELOG.md), [historique/](historique/README.md) |
| signaler une faille | [SECURITY.md](SECURITY.md) |

## Licence

[MIT](LICENSE).
