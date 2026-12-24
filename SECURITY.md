# Politique de sécurité

## Versions maintenues

| Version | Maintenue |
|---|---|
| 2026.12.1 (`ConfigLinux.sh` à la racine) | oui |
| 8.8 (`ConfigEL.sh` à la racine) | oui |
| 1.1 (`ConfigDEB.sh` à la racine) | oui |
| 1.0 (`ConfigSUSE.sh` à la racine) | oui |
| 1.0 (`ConfigBSD.sh` à la racine) | oui |
| 8.7 et antérieures (`historique/`) | non – conservées pour mémoire |

## Signaler une vulnérabilité

Merci de **ne pas ouvrir de ticket public** pour une faille de sécurité.

Utilisez le [signalement privé de GitHub](https://github.com/Piq21max/scriptEnterprise-Linux/security/advisories/new) (onglet **Security and quality** du dépôt, puis **Report a vulnerability**). Le signalement n'est visible que par le mainteneur. Indiquez si possible :

- la version du script (`./ConfigEL.sh --help` ou l'en-tête du fichier) ;
- la distribution et sa version ;
- les options utilisées et la partie utile du journal (`/var/log/configel/`), **mot de passe retiré** ;
- l'impact constaté et, si vous en avez une, une piste de correction.

Il s'agit d'un projet personnel : chaque signalement est examiné dans les meilleurs délais, sans engagement de délai. Une fois corrigée, la faille est décrite dans un avis de sécurité du dépôt.

## Périmètre

Concerné : les scripts `ConfigLinux.sh`, `ConfigEL.sh`, `ConfigDEB.sh`, `ConfigSUSE.sh` et `ConfigBSD.sh` (ce qu'ils exécutent en root, les fichiers qu'ils écrivent, la façon dont ils traitent le proxy et ses identifiants).

Non concerné : les logiciels et dépôts tiers qu'il installe ou configure (EPEL, Remi, RPM Fusion, Microsoft, Google, Docker…). Signalez leurs failles à leurs éditeurs.

## Le lanceur

`ConfigLinux.sh` n'exécute un script que si son empreinte SHA-256 est celle qu'il contient. Il travaille sur une copie privée, avec un environnement remis à zéro. Menaces couvertes et raisons : [ADR-011](docs/adr/ADR-011-lanceur.md).

**Limite :** ces empreintes sont dans le même dépôt que les scripts. Elles ne protègent pas d'une prise de contrôle du compte GitHub. Pour un parc de machines : relire une version, contrôler son attestation (`gh attestation verify`), garder les fichiers et leurs empreintes sur un serveur interne, et ne déployer que ceux-là.

## Précautions prises par les scripts

- Il s'exécute en root : à lancer d'abord en simulation (`-n`), puis sur une machine virtuelle.
- **Clés des éditeurs** : chaque clé téléchargée est comparée à une empreinte contenue dans le script. Si une seule est inconnue, le dépôt n'est pas ajouté. La signature des paquets donnés par adresse (EPEL, Remi, RPM Fusion, Microsoft…) est contrôlée aussi, ce que `dnf` ne fait pas par défaut. Limite : sur Red Hat, si un éditeur change de clé après l'installation, `dnf` propose la nouvelle depuis son site ; la comparer avant d'accepter. Détail : [ADR-013](docs/adr/ADR-013-cles-des-editeurs.md).
- Le mot de passe du proxy n'est jamais accepté en option de `ConfigEL.sh` (il serait visible dans `ps`), n'est jamais écrit sur disque et est masqué dans l'affichage et le journal (droits 600). Les identifiants d'un proxy déjà enregistré dans `dnf.conf` / `yum.conf` sont masqués aussi (depuis la 8.7 ; les journaux des versions antérieures peuvent les contenir). Limite connue : sur RHEL, `subscription-manager` le reçoit en option, donc il reste visible dans `ps` pendant ces commandes.
- Consoles web : Cockpit demande un compte du système ; **Netdata n'a pas d'authentification** et Grafana démarre avec le compte `admin` / `admin` (changement imposé à la première connexion). Sans `--admin-source`, elles sont ouvertes à toute la zone du pare-feu : limitez-les au réseau d'administration.
- SELinux n'est jamais désactivé ni assoupli (ni mode, ni booléen, ni module) : les refus survenus pendant l'exécution sont seulement signalés, avec la commande de diagnostic. Justification : [ADR-004](docs/adr/ADR-004-services-pare-feu-selinux.md).
- `ConfigDEB.sh` : le jeton Ubuntu Pro n'est accepté que par la variable `UBUNTU_PRO_TOKEN` ou la question masquée ; il est transmis au client par un fichier temporaire (droits 600) supprimé aussitôt, jamais en argument. Chaque dépôt tiers a sa propre clé (`signed-by`). Les PPA suivent la même règle.
- `ConfigSUSE.sh` : la clé de chaque éditeur est importée avant l'ajout de son dépôt, jamais acceptée automatiquement par zypper ; le code d'enregistrement SUSE n'est jamais demandé.
- `ConfigBSD.sh` ne passe pas par le lanceur : **c'est à vous de comparer son empreinte** avant de l'exécuter ([démarrage rapide](README.md#freebsd-openbsd-netbsd)).
- NetBSD ne signe pas ses paquets : seul HTTPS les protège. Le script l'impose au dépôt officiel et signale tout autre dépôt en clair.
- Pare-feu des BSD : les règles SSH acceptent toutes les adresses, sans suivi de connexion, pour ne jamais couper l'administrateur. Pour restreindre SSH à un réseau, modifier ensuite `/etc/pf.conf` ou `/etc/npf.conf`.
- Les saisies écrites dans des fichiers système (liste « sans proxy », URL du fichier PAC, listes de paquets) sont contrôlées.

## Contrôles automatiques du dépôt

| Quand | Contrôle |
|---|---|
| À chaque envoi | ShellCheck ; bancs simulés ; **attaques simulées** (clés falsifiées, valeurs hostiles) ; actionlint et zizmor sur les workflows |
| À chaque demande de fusion | CodeQL sur les workflows ; dépendances sans faille connue |
| Quand un script change, et chaque semaine | installation réelle dans 34 conteneurs, neuf machines virtuelles Linux et six BSD |
| Deux fois par semaine | clés publiées par les éditeurs, comparées à la liste des scripts |
| Chaque semaine | failles des modèles de conteneurs (Grype) ; note de sécurité du dépôt (OpenSSF Scorecard) ; mises à jour (Dependabot) |
| Avant une publication | toutes les vérifications ci-dessus réussies |
| Après une publication | fichiers téléchargés comme un utilisateur, comparés au dépôt, aux sommes et à l'attestation |

S'y ajoutent la détection de secrets avec blocage à l'envoi, et les règles qui protègent `main` et les étiquettes. Les workflows ont un jeton en lecture seule et des actions épinglées par empreinte de commit. Raisons : [ADR-006](docs/adr/ADR-006-chaine-ci.md) et [ADR-014](docs/adr/ADR-014-securite-du-depot.md).

### Réglages du dépôt (propriétaire)

Avec [GitHub CLI](https://cli.github.com) connecté au compte propriétaire :

```bash
outils/depot.sh               # compare les réglages, ne change rien
outils/depot.sh --appliquer   # les règle, après confirmation
```
