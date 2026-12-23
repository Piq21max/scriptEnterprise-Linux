# ConfigSUSE.sh – SUSE Linux Enterprise et openSUSE

Pendant de `ConfigEL.sh` et de `ConfigDEB.sh` pour les systèmes SUSE : même assistant en 7 étapes, même mode sans question (`--yes`), même simulation (`-n`), mêmes codes retour. Il est lancé par [`ConfigLinux.sh`](lanceur.md) (voir le [démarrage rapide](../README.md#démarrage-rapide)) et s'utilise aussi seul : `sudo bash ConfigSUSE.sh`.

## Versions prises en charge

Dates relevées en décembre 2026 (suse.com/lifecycle, en.opensuse.org/Lifetime). Le script calcule le niveau de support à la date du jour.

| Version | Support général | Par abonnement jusqu'au |
|---|---|---|
| SLE 16.1 | 30/11/2028 | 30/11/2031 (LTSS) |
| SLE 16.0 | 30/11/2027 | 30/11/2030 (LTSS) |
| SLE 15 SP7 | 31/07/2031 | 31/07/2034 (LTSS), 12/2037 (LTSS Core) |
| SLE 15 SP6 | terminé | 31/12/2028 (LTSS) |
| SLE 15 SP5 | terminé | 31/12/2027 (LTSS) |
| SLE 15 SP4 | terminé | 31/12/2026 (LTSS) |
| openSUSE Leap 16.1 | 10/2028 (estimée : 24 mois après sa sortie) | – |
| openSUSE Leap 16.0 | 10/2027 | – |
| openSUSE Tumbleweed | publication continue | – |

**Refusés** : Leap 15.6 et antérieures, SLE 15 SP3 et antérieures, SLES 12, et les systèmes immuables (SL Micro, MicroOS, Leap 16.1 en mode immuable), où les paquets s'ajoutent avec `transactional-update`.

## SUSE Linux Enterprise : enregistrer d'abord

Sans enregistrement, SLE n'a ni mises à jour ni dépôts complets : `SUSEConnect -r CODE` (ou un serveur RMT), puis lancer le script. Il active alors Package Hub et, sur SLE 15, les modules utiles (conteneurs, développement, bureau, serveur, Python 3). `--no-modules` l'évite. Le script ne demande jamais le code d'enregistrement.

## Particularités

| Sujet | ConfigSUSE.sh |
|---|---|
| Mise à jour | `--upgrade full` (`zypper update`, ou `dup` sur Tumbleweed), `patch`, `security`, `none` |
| Mises à jour automatiques | minuteur `configsuse-update.timer` et programme `/usr/local/sbin/configsuse-update` |
| Pare-feu | firewalld ; `--firewall enable` l'installe et l'active, SSH autorisé d'abord |
| Contrôle d'accès | SELinux (16) ou AppArmor (15), jamais assouplis |
| Codecs | dépôt Packman Essentials, openSUSE seulement |
| Docker | paquets de SUSE (Docker Inc. ne publie pas pour SUSE) |
| Versions | paquets de la distribution : Node.js, PostgreSQL, Java, Python ; pas de `--php` ni de `--kernel` |
| Blocage de paquets | `--lock` (`zypper addlock`) |
| Retour arrière | sur Btrfs, instantanés de snapper rappelés au bilan |

Un paquet absent de la version est signalé et ignoré. Un conflit de dépendances est contourné en installant les paquets un par un.

## Vérifications

Banc simulé (`tests/run-tests-suse.sh`) et essais réels dans six images officielles : Leap 16.0 et 16.1, Tumbleweed, SLE 15.7, 16.0 et 16.1.

**Non vérifié en réel** : une SLE enregistrée (Package Hub, modules, LTSS), SLE 15 SP4 à SP6, le pare-feu, SELinux, AppArmor, snapper, le minuteur, les outils invité, le pilote NVIDIA et l'architecture arm64. Les images SLE d'essai n'ont qu'un dépôt réduit : les applications de bureau n'y sont pas installables.
