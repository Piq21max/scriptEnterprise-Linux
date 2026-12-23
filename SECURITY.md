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

Utilisez le signalement privé de GitHub : onglet **Security and quality** du dépôt, puis **Report a vulnerability**. Le signalement n'est visible que par le mainteneur. Indiquez si possible :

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
- Les dépôts ajoutés sont signés (clé GPG importée depuis le site de l'éditeur, en HTTPS) et la vérification des signatures reste active.
  Exception, conforme à la documentation de RPM Fusion : sur Enterprise Linux, le paquet qui *déclare* les dépôts RPM Fusion est installé sans vérification de signature ; les paquets installés ensuite depuis ces dépôts sont, eux, vérifiés.
- Le mot de passe du proxy n'est jamais accepté en option de `ConfigEL.sh` (il serait visible dans `ps`), n'est jamais écrit sur disque et est masqué dans l'affichage et le journal (droits 600). Les identifiants d'un proxy déjà enregistré dans `dnf.conf` / `yum.conf` sont masqués aussi (depuis la 8.7 ; les journaux des versions antérieures peuvent les contenir). Limite connue : sur RHEL, `subscription-manager` le reçoit en option, donc il reste visible dans `ps` pendant ces commandes.
- Consoles web : Cockpit demande un compte du système ; **Netdata n'a pas d'authentification** et Grafana démarre avec le compte `admin` / `admin` (changement imposé à la première connexion). Sans `--admin-source`, elles sont ouvertes à toute la zone du pare-feu : limitez-les au réseau d'administration.
- SELinux n'est jamais désactivé ni assoupli (ni mode, ni booléen, ni module) : les refus survenus pendant l'exécution sont seulement signalés, avec la commande de diagnostic. Justification : [ADR-004](docs/adr/ADR-004-services-pare-feu-selinux.md).
- `ConfigDEB.sh` : le jeton Ubuntu Pro n'est accepté que par la variable `UBUNTU_PRO_TOKEN` ou la question masquée ; il est transmis au client par un fichier temporaire (droits 600) supprimé aussitôt, jamais en argument. Chaque dépôt tiers a sa propre clé (`signed-by`) ; l'empreinte de celle de Freexian est contrôlée.
- `ConfigSUSE.sh` : la clé de chaque éditeur est importée avant l'ajout de son dépôt, jamais acceptée automatiquement par zypper ; le code d'enregistrement SUSE n'est jamais demandé.
- `ConfigBSD.sh` ne passe pas par le lanceur : **c'est à vous de comparer son empreinte** avant de l'exécuter ([démarrage rapide](README.md#freebsd-openbsd-netbsd)).
- NetBSD ne signe pas ses paquets : seul HTTPS les protège. Le script l'impose au dépôt officiel et signale tout autre dépôt en clair.
- Pare-feu des BSD : les règles SSH acceptent toutes les adresses, sans suivi de connexion, pour ne jamais couper l'administrateur. Pour restreindre SSH à un réseau, modifier ensuite `/etc/pf.conf` ou `/etc/npf.conf`.
- Les saisies écrites dans des fichiers système (liste « sans proxy », URL du fichier PAC, listes de paquets) sont contrôlées.

## Contrôles automatiques du dépôt

- **ShellCheck** à chaque envoi, résultats suivis dans Code scanning ;
- **CodeQL** (sécurité et qualité) sur les workflows GitHub Actions ;
- **Dependabot** : alertes et mises à jour des actions GitHub utilisées, épinglées par empreinte de commit (une étiquette déplacée ne peut pas changer le code exécuté) ;
- **Grype** : failles connues des modèles de conteneurs, chaque semaine ;
- **Secret scanning** avec protection à l'envoi (push protection) ;
- **workflows** à permissions minimales (lecture seule, jeton non conservé après l'extraction), ShellCheck vérifié par somme SHA-256. Justification : [ADR-006](docs/adr/ADR-006-chaine-ci.md).
