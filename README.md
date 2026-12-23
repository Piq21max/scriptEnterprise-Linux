# Préparer un Linux d'entreprise

[![Tests](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/tests.yml/badge.svg)](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/tests.yml)
[![Lanceur](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/real-linux.yml/badge.svg)](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/real-linux.yml)
[![Red Hat](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/real-install.yml/badge.svg)](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/real-install.yml)
[![Debian et Ubuntu](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/real-deb.yml/badge.svg)](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/real-deb.yml)
[![SUSE et openSUSE](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/real-suse.yml/badge.svg)](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/real-suse.yml)
[![Conteneurs](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/conteneurs.yml/badge.svg)](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/conteneurs.yml)

**Une seule commande** pour configurer une machine Linux fraîchement installée, quelle que soit sa distribution : proxy, dépôts, mises à jour, applications, versions de logiciels, pare-feu, Cockpit, firmware, outils de l'hyperviseur.

`ConfigLinux.sh` reconnaît le système, prépare le réseau, vérifie le script adapté, puis le lance.

```mermaid
flowchart LR
    L[ConfigLinux.sh<br/>système, proxy, vérification] --> E[ConfigEL.sh<br/>famille Red Hat]
    L --> D[ConfigDEB.sh<br/>Debian, Ubuntu]
    L --> S[ConfigSUSE.sh<br/>SUSE, openSUSE]
```

## Démarrage rapide

```bash
V=v2026.12.1
S=570a9df7d4e6a865c20b60c1244637fb41d9bbb77a2676fc7d4c4f4e0f5fcec9
curl -fO "https://raw.githubusercontent.com/Piq21max/scriptEnterprise-Linux/$V/ConfigLinux.sh"
echo "$S  ConfigLinux.sh" | sha256sum -c -       # doit répondre « OK » (ou « Réussi »)

bash ConfigLinux.sh -n                           # 1. simulation : rien n'est modifié
sudo bash ConfigLinux.sh                         # 2. assistant, puis exécution
```

Derrière un proxy, ajouter `-x http://proxy.exemple.local:8080` à `curl` ; le lanceur demande ensuite le proxy et le transmet. Sans `curl`, `wget` convient.

**Toujours essayer en simulation, puis sur une machine virtuelle.** Rien n'est modifié avant la confirmation de l'assistant.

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
| **SUSE Linux Enterprise** | 15 SP7, 16.0, 16.1 | 15 SP4 à SP6 (LTSS) |
| **openSUSE** | Leap 16.0 et 16.1, Tumbleweed | |

Les dérivés qui déclarent leur base (Linux Mint, Nobara, Navy…) sont acceptés mais non testés. Sont refusés, avec une explication : versions sans aucun support, systèmes immuables, XCP-ng, Kali, et toute distribution hors de ces familles.

Pour **Alpine et les conteneurs**, des [modèles de Dockerfile](conteneurs/README.md) remplacent un script.

## Les scripts

| Script | Rôle | Version |
|---|---|---|
| [`ConfigLinux.sh`](ConfigLinux.sh) | point d'entrée – [documentation](docs/lanceur.md) | **2026.12.1** |
| [`ConfigEL.sh`](ConfigEL.sh) | famille Red Hat – [documentation](docs/configel.md) | **8.8** |
| [`ConfigDEB.sh`](ConfigDEB.sh) | Debian, Ubuntu, Proxmox – [documentation](docs/configdeb.md) | **1.1** |
| [`ConfigSUSE.sh`](ConfigSUSE.sh) | SUSE et openSUSE – [documentation](docs/configsuse.md) | **1.0** |

Chaque script est un fichier autonome et reste utilisable seul. Tous sont relançables : ce qui est déjà en place est détecté et sauté.

## Options les plus utiles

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

Aide du lanceur : `--help`. Aide complète du script adapté à la machine : `--script-help`.

**Codes retour** : `0` OK, `1` erreur bloquante, `2` terminé avec avertissements, `3` vérification de sécurité refusée, `130` interrompu.

## Sécurité

- Aucun script n'est lancé si son empreinte SHA-256 n'est pas celle inscrite dans le lanceur, qu'il vienne d'Internet ou d'une clé USB.
- Il est vérifié puis exécuté depuis un dossier privé, avec un environnement remis à zéro.
- Les téléchargements se font en HTTPS, certificat contrôlé ; les dépôts ajoutés sont signés.
- Le mot de passe du proxy n'est jamais écrit sur disque, affiché, ni visible dans la liste des processus. Exception, sur RHEL seulement : voir [SECURITY.md](SECURITY.md).
- SELinux et AppArmor ne sont jamais assouplis.

**Ce que cela ne couvre pas** : quelqu'un qui prendrait le contrôle du dépôt pourrait publier un lanceur et des scripts piégés, avec des empreintes cohérentes. Pour un parc de machines, relire une version, garder son empreinte hors de GitHub et ne déployer que celle-là. Détails : [SECURITY.md](SECURITY.md) et [ADR-011](docs/adr/ADR-011-lanceur.md).

## Vérifications

À chaque modification, GitHub analyse les scripts (ShellCheck), déroule plus de 400 contrôles simulés, puis lance les scripts dans les images officielles des distributions : téléchargement réel, réseau isolé derrière un proxy avec identifiant, installation réelle des paquets.

Un conteneur n'a ni systemd actif, ni pare-feu, ni SELinux : ces points restent à **[valider sur machine virtuelle](docs/validation-vm.md)** avant tout déploiement.

## Documentation

| Pour… | Lire |
|---|---|
| comprendre le lanceur, le proxy, le mode hors ligne | [docs/lanceur.md](docs/lanceur.md) |
| le détail par famille | [ConfigEL](docs/configel.md), [ConfigDEB](docs/configdeb.md), [ConfigSUSE](docs/configsuse.md) |
| valider avant de déployer | [docs/validation-vm.md](docs/validation-vm.md) |
| connaître l'architecture et ses raisons | [docs/architecture.md](docs/architecture.md), [décisions (ADR)](docs/adr/README.md) |
| modifier les scripts, publier une version | [CONTRIBUTING.md](CONTRIBUTING.md), [tests/README.md](tests/README.md) |
| suivre les versions | [CHANGELOG.md](CHANGELOG.md), [historique/](historique/README.md) |
| signaler une faille | [SECURITY.md](SECURITY.md) |

## Licence

[MIT](LICENSE).
