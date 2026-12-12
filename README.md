# ConfigEL – post-installation des distributions Red Hat

[![Tests](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/tests.yml/badge.svg)](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/tests.yml)
[![Systèmes réels](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/real-systems.yml/badge.svg)](https://github.com/Piq21max/scriptEnterprise-Linux/actions/workflows/real-systems.yml)

`ConfigEL.sh` configure une machine fraîchement installée de la famille Red Hat (Fedora et Enterprise Linux 7 à 10) : dépôts, proxy, mises à jour, applications, groupes de paquets, versions de logiciels, firmware, Cockpit, correctifs de sécurité automatiques et, sur Fedora, passage à la version suivante.

Il fonctionne avec un **assistant interactif** (6 étapes de questions) ou **sans question** (`--yes`) pour Ansible, un ordonnanceur ou un kickstart. Un **mode simulation** (`-n`) affiche tout ce qui serait fait, sans rien modifier.

> Version actuelle : **8.3** (décembre 2026) – licence [MIT](LICENSE)

## Systèmes pris en charge

| Famille | Versions | Gestionnaire de paquets |
|---|---|---|
| Fedora (et dérivés : Nobara…) | 22 et suivantes | dnf 4 jusqu'à la 40, dnf5 à partir de la 41 |
| RHEL | 7 à 10 | yum (7), dnf (8 à 10) |
| CentOS 7, CentOS Linux 8, CentOS Stream 8 / 9 / 10 | – | yum / dnf |
| AlmaLinux, Rocky Linux, Oracle Linux, Navy Linux… | 7 à 10 selon la distribution | yum / dnf |
| Scientific Linux | 7 | yum |
| Amazon Linux | 2 | yum |

Tout dérivé déclarant `ID_LIKE=rhel`, `centos` ou `fedora` dans `/etc/os-release` est reconnu.

**Refusés**, avec un message explicite : systèmes immuables (Silverblue, Kinoite, CoreOS, bootc), Fedora < 22, Amazon Linux 2023, EL6 et antérieurs, distributions non Red Hat.

**Systèmes en fin de vie** : les dépôts disparus des miroirs sont redirigés vers les archives (CentOS 7 / 8 / Stream 8 → `vault.centos.org`, Scientific Linux 7 → répertoire `obsolete`, EPEL 7 → `archives.fedoraproject.org`). Ces dépôts sont figés : prévoir la migration.

## Démarrage rapide

```bash
curl -O https://raw.githubusercontent.com/Piq21max/scriptEnterprise-Linux/main/ConfigEL.sh
chmod +x ConfigEL.sh

./ConfigEL.sh -n            # 1. simulation : rien n'est modifié (possible sans root)
sudo ./ConfigEL.sh          # 2. assistant interactif, puis exécution
```

Sans question, par exemple pour un serveur derrière un proxy :

```bash
sudo ./ConfigEL.sh --yes --profile server -p proxy.exemple.local:8080 \
     --apps admin,fail2ban --auto-security --no-reboot
```

Toujours essayer d'abord en simulation (`-n`), puis sur une machine virtuelle.

## Ce que fait le script

Dans l'ordre :

1. **Proxy** : test de l'accès direct, proxy avec ou sans identifiant, liste « sans proxy », proxy permanent facultatif, fichier PAC pour GNOME / KDE.
2. **Dépôts de la distribution** : CRB / PowerTools / optional, extras, dépôts étendus (HA, temps réel, SAP, SCL…) sur demande ; redirection des dépôts en fin de vie.
3. **EPEL** (EL) – sur Oracle Linux, EPEL de Fedora en plus de celui d'Oracle ; EPEL Next sur CentOS Stream 9.
4. **Dépôts tiers** : Remi, Microsoft, RPM Fusion.
5. **Mise à jour complète**, puis paquets de base (Cockpit, fwupd, Flatpak, codecs…).
6. **Groupes de paquets** (ex. `security-lab` sur Fedora, `development` sur EL).
7. **Multimédia Fedora** selon la procédure RPM Fusion (ffmpeg complet, accélération vidéo).
8. **Applications** au choix : `chrome edge brave vscode intune office remmina vlc keepassxc nvidia podman docker hashicorp grafana gh elrepo admin reseau fail2ban` (seules celles qui s'appliquent à la machine sont proposées).
9. **Versions** : PHP (Remi), Node.js, PostgreSQL (PGDG), Java (Temurin si absent), Python, noyau ELRepo, flux de modules, verrouillage de versions, nombre de noyaux conservés.
10. **Flatpak / Flathub** et applications Flatpak.
11. **Firmware** (fwupd) : lister ou appliquer.
12. **Cockpit** ouvert au pare-feu (tout le réseau ou un sous-réseau).
13. **Correctifs de sécurité automatiques** (dnf-automatic, dnf5 ou yum-cron).
14. **Fedora : passage à N+1 ou N+2** (`dnf system-upgrade`), installé au redémarrage.
15. **Bilan** : avertissements, contrôles (SELinux, pare-feu, heure), redémarrage si nécessaire.

Le script est **relançable** : ce qui est déjà en place est détecté et sauté.

## Options

`./ConfigEL.sh --help` donne la liste complète. Les principales :

| Option | Rôle |
|---|---|
| `-i` / `-y` / `-n` | assistant / sans question / simulation |
| `-p URL`, `--no-proxy`, `--proxy-user NOM`, `--no-proxy-for LISTE`, `--persist-proxy`, `--pac URL` | proxy |
| `--profile desktop\|server\|auto` | profil de la machine |
| `--firmware no\|check\|apply` | mises à jour firmware |
| `--fedora-upgrade next\|N\|0` | passage à une version supérieure de Fedora |
| `--apps LISTE`, `--flatpaks LISTE`, `--groups LISTE`, `--packages LISTE` | logiciels |
| `--php`, `--nodejs`, `--postgresql`, `--java`, `--python`, `--kernel`, `--modules`, `--versionlock` | versions |
| `--extra-repos`, `--no-remi`, `--no-microsoft`, `--no-multimedia`, `--no-flatpak`, `--no-cockpit` | dépôts et composants |
| `--auto-security`, `--reboot` / `--no-reboot` | correctifs automatiques, redémarrage final |

Le mot de passe du proxy ne passe jamais en option (il serait visible dans `ps`) : variable `PROXY_PASS` ou question de l'assistant. Il est masqué dans l'affichage et dans le journal.

## Configuration

En haut du script (section 1), les valeurs proposées par défaut, dont :

```bash
DEFAULT_PROXY=""   # ex. "http://proxy.exemple.local:8080" ; vide = aucun
DEFAULT_PAC=""     # fichier PAC proposé pour l'interface graphique ; vide = aucun
```

## Journal et codes retour

- Journal : `/var/log/configel/configel-AAAAMMJJ-HHMMSS.log` (droits 600).
- Codes retour : `0` = OK, `1` = erreur bloquante, `2` = terminé avec avertissements, `130` = interrompu (Ctrl+C).

## Tests

```bash
tests/run-tests.sh
```

Le banc de test lance le script en simulation sur une vingtaine de systèmes (Fedora 40 à 44, RHEL 7 / 9 / 10, Alma, Rocky, Oracle Linux, CentOS, Scientific Linux, Amazon Linux 2…), avec de fausses commandes `dnf`, `yum`, `rpm`, `curl`… Il vérifie aussi les refus, l'assistant et le masquage du mot de passe. Rien n'est installé ni modifié. Détails : [tests/README.md](tests/README.md).

Ils tournent automatiquement sur GitHub à chaque envoi (onglet **Actions**) : analyse ShellCheck, banc de test complet, et le même banc sous bash 4.2 (CentOS 7) pour garantir la compatibilité avec EL7.

**Systèmes réels** : un second workflow lance le script en simulation dans les images officielles de Rocky Linux 8 / 9 / 10, AlmaLinux 8 / 9 / 10 et Fedora 44 / 45, avec leurs vrais dépôts ([tests/real-system.sh](tests/real-system.sh)). Il vérifie la détection du système et du gestionnaire de paquets, l'absence d'erreur, la cohérence des dépôts (aucun dépôt déclaré absent alors que dnf le connaît), et publie pour chaque système un résumé (avertissements, dépôts demandés mais absents, remarques) et le journal complet. Il tourne quand le script change, et chaque lundi car les dépôts évoluent.

Tout cela reste de la simulation dans des conteneurs : un essai sur machine virtuelle reste nécessaire avant tout déploiement.

## Prérequis

- bash 4.2 ou plus récent (celui d'EL7 suffit), coreutils, util-linux (`flock`), curl.
- Droits root, sauf en simulation.

## Historique

- **8.3** – Correction trouvée par la vérification sur de vrais systèmes : `/etc/os-release` est désormais lu clé par clé au lieu d'être exécuté ; sa variable `VERSION` entrait en conflit avec celle du script et affichait une erreur à chaque lancement. Dépôts recherchés aussi dans `/usr/share/dnf5/repos.d` et `/etc/distro.repos.d` : depuis Fedora 45, les dépôts de Fedora n'y sont plus dans `/etc/yum.repos.d` (le dépôt openh264 était vu à tort comme absent). Identifiants des dépôts étendus d'EL8 (`ha`, `resilient-storage`). Verrou `flock` facultatif (absent de certains conteneurs).
- **8.2** – Deuxième relecture complète : EPEL 7 et Scientific Linux 7 redirigés vers les archives, note de fin de vie d'Amazon Linux 2, ancien proxy enregistré dans `dnf.conf` / `yum.conf` neutralisé, saisies contrôlées (liste « sans proxy », URL PAC), corrections diverses.
- **8.1** – Suppression de l'ancien proxy et du fichier PAC par défaut.
- **8.0** – Relecture complète et documentation de toutes les fonctions ; simulation sans root, gestion de Ctrl+C.
- **2.0 à 7.0** – Assistant interactif (proxy, firmware), prise en charge d'EL7 à EL10 et de Fedora, dépôts tiers (Chrome, Edge, VS Code, Docker…), passage à la version suivante de Fedora, groupes de paquets et choix des versions.

Les versions intermédiaires (2.0 à 8.2) sont conservées pour mémoire dans [historique/](historique/), avec le détail de chaque version.

## Sécurité

Les failles se signalent en privé (onglet **Security and quality** → **Report a vulnerability**), pas dans un ticket public. La politique complète, les précautions prises par le script et les contrôles automatiques du dépôt (ShellCheck dans Code scanning, CodeQL, Dependabot, détection de secrets) sont décrits dans [SECURITY.md](SECURITY.md).

## Licence

Distribué sous licence MIT : voir [LICENSE](LICENSE).
