# ConfigDEB.sh – Debian et Ubuntu

Pendant de `ConfigEL.sh` pour les systèmes à paquets deb : assistant interactif en 7 étapes, mode sans question (`--yes`), simulation (`-n`), journal et codes retour identiques.

Il est lancé par [`ConfigLinux.sh`](lanceur.md) (voir le [démarrage rapide](../README.md#démarrage-rapide)) et s'utilise aussi seul : `sudo bash ConfigDEB.sh`.

## Versions prises en charge

Dates relevées en décembre 2026 (debian.org, Freexian, ubuntu.com). Le script calcule le niveau de support à la date du jour et refuse une version qui n'en a plus aucun.

| Version | Support gratuit jusqu'au | Par abonnement jusqu'au |
|---|---|---|
| Debian 13 | 30/06/2030 (LTS) | 30/06/2035 (ELTS) |
| Debian 12 | 30/06/2028 (LTS) | 30/06/2033 (ELTS) |
| Debian 11 | terminé (31/08/2026) | 30/06/2031 (ELTS) |
| Debian 10 | terminé | 30/06/2029 (ELTS) |
| Debian 9 | terminé | 30/06/2027 (ELTS) |
| Ubuntu 26.10 | 07/2027 | – |
| Ubuntu 26.04 LTS | 05/2031 | 05/2036 (Pro), 05/2041 (Legacy) |
| Ubuntu 24.04 LTS | 05/2029 | 05/2034 (Pro), 05/2039 (Legacy) |
| Ubuntu 22.04 LTS | 05/2027 | 05/2032 (Pro), 05/2037 (Legacy) |
| Ubuntu 20.04 LTS | terminé | 05/2030 (Pro), 05/2035 (Legacy) |
| Ubuntu 18.04 LTS | terminé | 05/2028 (Pro), 05/2033 (Legacy) |
| Ubuntu 16.04 LTS | terminé | 05/2031 (Legacy) |
| Ubuntu 14.04 LTS | terminé | 05/2029 (Legacy) |

Les dérivés qui annoncent leur base (Linux Mint, LMDE, Pop!_OS…) sont acceptés mais non testés. Sur **Raspberry Pi OS, Armbian, DietPi et MX Linux**, les dépôts et le noyau de la distribution sont conservés.

**Refusés**, avec un message explicite :

- Debian testing / unstable et versions sans support ;
- systèmes administrés par leur interface : TrueNAS, OpenMediaVault, Zentyal, Univention, VyOS ;
- dérivés trop différents : Kali, Parrot, Devuan, Raspberry Pi OS 32 bits, Cumulus Linux, Garden Linux, Ubuntu Core.

## Support étendu

Rien n'est activé sans demande : `--extended-support`, ou la question de l'assistant. Sinon, une remarque rappelle que la version ne reçoit plus de correctifs.

- **Ubuntu Pro** : `sudo UBUNTU_PRO_TOKEN=… ./ConfigDEB.sh --yes`. Préférer l'assistant, qui demande le jeton sans l'afficher : une variable tapée au clavier reste dans l'historique du terminal. Le jeton n'est jamais passé en argument ni écrit dans le journal.
- **Option Legacy** (16.04) : activée si l'abonnement la comprend, sinon signalée. Sur **14.04**, le rattachement reste manuel (`ua attach`), son client n'acceptant le jeton qu'en argument.
- **Debian ELTS** : dépôt de Freexian ajouté, empreinte de sa clé contrôlée. C'est une offre commerciale : voir [freexian.com/lts/extended](https://www.freexian.com/lts/extended/). Les dépôts Debian partis des miroirs sont redirigés vers `archive.debian.org`.

## Proxmox

Proxmox VE, Backup Server, Mail Gateway et Datacenter Manager s'annoncent comme une Debian ordinaire ; le script les reconnaît à leurs paquets et écarte ce qui pourrait les endommager, **même si une option le demande** :

| Écarté | Raison |
|---|---|
| ufw | conflit avec le pare-feu de Proxmox |
| Cockpit | il s'appuie sur NetworkManager, qui peut prendre la main sur les ponts réseau |
| Docker, Podman | leurs règles réseau gênent celles des machines virtuelles : les installer dans une VM |
| groupe `virtualization`, noyau de backports | ils remplaceraient les paquets de Proxmox |
| redémarrage automatique | il arrêterait les machines virtuelles |
| `--upgrade safe` | Proxmox demande `dist-upgrade` ; mise à jour annulée si elle supprimait un paquet de Proxmox |

Les mises à jour automatiques se limitent aux correctifs de sécurité de Debian. Sans abonnement Proxmox, configurer d'abord le dépôt `pve-no-subscription` : le script le signale mais ne change pas vos dépôts. Vérifié en simulation seulement, pas encore sur un vrai hyperviseur.

## Différences avec ConfigEL.sh

| Sujet | ConfigDEB.sh |
|---|---|
| Dépôts complémentaires | `contrib` / `non-free` (Debian), `universe` / `multiverse` (Ubuntu), `--backports` |
| Mise à jour | `--upgrade full` (dist-upgrade), `safe` (upgrade), `security`, `none` |
| Mises à jour automatiques | `unattended-upgrades` ; actives d'office sur Ubuntu, donc conservées sauf demande contraire ; `--auto-reboot never\|when-needed` |
| Pare-feu | `ufw` : ports ajoutés à ses règles ; `--firewall enable` l'installe et l'active, SSH autorisé d'abord |
| Contrôle d'accès | AppArmor, jamais assoupli, refus signalés au bilan |
| Versions | PHP (Surý / PPA Ondřej), Node.js (NodeSource), PostgreSQL (PGDG), Python (deadsnakes), noyau `hwe` ou `backports` |
| Blocage de paquets | `--hold` (`apt-mark hold`) |
| Passage à la version suivante | non proposé : `do-release-upgrade` (Ubuntu) ou procédure des notes de publication (Debian) |

Un éditeur qui ne publie pas pour la version du système est signalé et ignoré. C'est fréquent sur les versions anciennes, où l'essentiel est la maintenance : applications de bureau et consoles récentes demandent Debian 11 ou Ubuntu 20.04 au minimum.

## Vérifications

Chaque envoi lance le banc simulé (`tests/run-tests-deb.sh`) et, dans les 13 images officielles, une simulation, une installation réelle et une relance.

**Non vérifié en réel** : le rattachement à Ubuntu Pro et l'option Legacy (il faut un jeton), l'activation du pare-feu, AppArmor, le déclenchement quotidien, les outils invité, Intune et l'architecture arm64. À essayer sur une machine virtuelle avant tout déploiement.
