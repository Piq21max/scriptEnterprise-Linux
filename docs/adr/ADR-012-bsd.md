# ADR-012 : Un script séparé pour les BSD, en « sh »

**Statut :** Accepté
**Date :** 23/12/2026
**Décideurs :** Maxime Piquet (mainteneur)

## Contexte

Le dépôt couvre les Linux d'entreprise. Les BSD y ont aussi leur place : FreeBSD pour les serveurs et le stockage, OpenBSD pour les pare-feu, bastions et VPN, NetBSD dans des niches. Mais ce ne sont pas des Linux :

- pas de bash à l'installation, ni `/etc/os-release` partout, ni systemd, ni commandes GNU ;
- un gestionnaire de paquets, un outil de correctifs et un pare-feu différents sur chacun ;
- des boîtiers très répandus (OPNsense, pfSense, TrueNAS CORE) répondent « FreeBSD » alors que leur interface web régénère toute la configuration.

## Décision

- **Un seul script, `ConfigBSD.sh`, en `sh` standard**, pour FreeBSD 14 et 15, les deux dernières versions d'OpenBSD, NetBSD 10 et 11.
- **Pas de lanceur** : il n'y a pas de choix à faire. Le script est son propre point d'entrée, et son empreinte est dans le README, comme celle de `ConfigLinux.sh`.
- **Refusés** : boîtiers administrés par interface web, dérivés de FreeBSD, DragonFly BSD (paquets non signés, dernière version de mai 2025), versions de développement ou sans support.
- **La session SSH passe avant tout** : règles SSH sans état, contrôle avant chargement, retour automatique en mode assistant, configuration de sshd vérifiée avant tout redémarrage.

## Options examinées

| Option | Complexité | Coût | Évolutivité | Familiarité |
|---|---|---|---|---|
| A. Un script `sh` pour les trois BSD (retenue) | Moyenne | Fonctions réécrites, non partagées avec les scripts bash | Bonne | Moyenne |
| B. Installer bash, puis réutiliser le code commun | Faible | Un paquet à installer avant de pouvoir vérifier quoi que ce soit ; le code commun suppose systemd et GNU | Moyenne | Élevée |
| C. Un script par BSD | Moyenne | Trois scripts pour des publics réduits | Faible | Moyenne |
| D. Réécrire tout le dépôt en `sh` | Élevée | Perte des protections propres à bash (ADR-011), relecture complète | Bonne | Moyenne |
| E. Ne rien faire, renvoyer vers Ansible | Nulle | – | – | Moyenne |

## Analyse des compromis

A garde un fichier court et vérifiable avec les seuls outils du système de base. Le prix est la duplication d'une dizaine de petites fonctions (questions, journal, validation), acceptable car elles ne sont pas identiques : pas de tableaux, pas de `[[ ]]`.

Trois écarts d'OpenBSD ont dicté des règles d'écriture, vérifiées par le banc d'essai : `printf` y est un programme externe (un secret serait visible dans `ps`), un « here-document » passe par un fichier de `/tmp`, et `|` a un sens spécial dans les motifs.

### Pare-feu : pourquoi SSH « sans état »

Un filtre à états ne connaît pas les connexions ouvertes avant lui : activer pf depuis une session SSH la coupe. Deux règles sans état (entrée et sortie du port SSH) l'évitent. En contrepartie, ce port n'a pas de suivi de connexion.

### Ce que les vraies machines ont montré

Le banc simulé ne voyait pas ces défauts, trouvés dans six machines virtuelles et corrigés :

| Constat | Réponse |
|---|---|
| `freebsd-update` prend l'identifiant d'une adresse `http://nom:mdp@proxy` pour le nom du proxy ; la bibliothèque de NetBSD ne décode pas les `%XX` | identifiant transmis à part, dans `HTTP_PROXY_AUTH` |
| La même bibliothèque encode mal les caractères accentués sur Intel et AMD | message clair, compte sans accent conseillé |
| Certaines installations de NetBSD ont un dépôt en `http://` ou `ftp://`, sans paquets signés | HTTPS imposé au dépôt officiel |
| Session coupée pendant la confirmation du pare-feu : le retour automatique ne trouvait plus son fichier | il relit la configuration du système, pas encore remplacée |
| `npfctl start` échoue si npf est déjà actif : une relance croyait les règles refusées | état du filtre vérifié d'abord |

D'où la règle : aucun avertissement n'est admis dans ces essais.

## Autres systèmes examinés

| Système | Décision |
|---|---|
| Arch Linux | Pas de script : surtout des postes de développeurs, publication continue, non prise en charge par les outils d'entreprise consultés |
| Alpine en machine virtuelle | Pas de script : `cloud-init` rend le même service |
| Azure Linux 4, Photon OS, openEuler, Anolis, TencentOS, OpenCloudOS | Refusés : proches de Fedora ou de RHEL, mais avec leurs propres dépôts |
| TrueNAS, OpenMediaVault, Zentyal, Univention, NethServer | Refusés : leur interface écraserait ces réglages |
| Raspberry Pi OS, Armbian, DietPi, MX Linux | Acceptés par `ConfigDEB.sh`, dépôts et noyau conservés |
| Amazon Linux 2027 | À ajouter quand elle sortira de préversion |

## Conséquences

- Plus simple : une même démarche (assistant, simulation, options, codes retour) sur Linux et sur les BSD.
- Plus difficile : une correction de logique commune se reporte à la main entre bash et `sh`.
- À revoir : fin de FreeBSD 14.4 (31/12/2026), sortie d'OpenBSD 8.1 (la 7.9 s'arrêtera), `freebsd-update` abandonné à partir de FreeBSD 16.

## Actions

1. [x] `ConfigBSD.sh`, banc d'essai dans trois shells, essais dans de vraies machines virtuelles, redémarrage compris.
2. [ ] Essai sur une machine physique (microcode, ZFS) et sous VMware, Hyper-V et Proxmox.
