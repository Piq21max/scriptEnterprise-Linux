# ADR-013 : Les clés des éditeurs sont vérifiées avant d'être acceptées

**Statut :** Accepté – complète l'[ADR-003](ADR-003-sources-logicielles.md)
**Date :** 24/12/2026
**Décideurs :** Maxime Piquet (mainteneur)

## Contexte

Un gestionnaire de paquets refuse un paquet dont la signature ne correspond pas à une clé connue. Toute la sécurité repose donc sur la première acceptation de cette clé. Deux faiblesses ont été trouvées le 24/12/2026 :

- **La clé était crue sur parole.** Elle venait du site de l'éditeur, en HTTPS, sans autre contrôle. Un site ou un miroir modifié, ou un proxy d'entreprise qui déchiffre HTTPS, pouvait fournir une autre clé, puis des paquets signés avec elle.
- **Certains paquets n'étaient pas contrôlés du tout.** `dnf` et `yum` ne vérifient pas, par défaut, la signature d'un paquet donné par son adresse (`localpkg_gpgcheck` est désactivé). C'est ainsi que s'installent les paquets qui déclarent EPEL, Remi, RPM Fusion, ELRepo, PostgreSQL et Microsoft. Même défaut pour le paquet Microsoft de Debian et Ubuntu, installé par `dpkg`.

## Décision

1. **Les scripts contiennent la liste des empreintes attendues** (`key_prints`, dans `commun/fonctions.sh`), relevée auprès de deux sources indépendantes par clé.
2. **Une seule clé inconnue dans un fichier fait tout refuser.** Le dépôt n'est pas ajouté et le bilan l'explique. Seules les clés relues par `gpg` sont transmises au système, jamais le fichier reçu.
3. **`localpkg_gpgcheck` est activé** pour toutes les commandes du script. L'exception de RPM Fusion disparaît.
4. **Un essai compare deux fois par semaine** la liste à ce que publient les éditeurs (`outils/cles.sh`). C'est lui qui prévient d'un changement de clé, avant les utilisateurs.

### Après l'installation

| Famille | Changement de clé chez un éditeur, plus tard |
|---|---|
| Debian, Ubuntu | Le dépôt n'accepte que la clé contrôlée (`signed-by`). `apt` signale une erreur pour ce dépôt, les autres continuent. |
| SUSE, openSUSE | Seule la clé contrôlée est connue. `zypper` demande quoi faire. |
| Red Hat | Le fichier du dépôt garde l'adresse de la clé chez l'éditeur : `dnf upgrade` propose la nouvelle. D'ici là, `dnf-automatic` (dnf 4) s'arrête sans rien installer. |

Ce choix pour Red Hat est volontaire. Avec une clé figée, `dnf` abandonne **toute** la transaction au premier paquet signé par une clé inconnue : le changement de clé d'un éditeur bloquerait aussi les correctifs du système, sans autre issue que de modifier le dépôt à la main. Deux éditeurs ont changé de clé en septembre 2026.

## Options examinées

| Option | Complexité | Coût | Évolutivité | Protection |
|---|---|---|---|---|
| A. Empreintes dans les scripts (retenue) | Moyenne | Mise à jour à chaque changement de clé | Bonne | Site, miroir et proxy modifiés |
| B. Fichiers de clés dans le dépôt | Faible | Une quarantaine de clés à suivre et à relire | Moyenne | Identique |
| C. Paquet `distribution-gpg-keys` | Faible | Absent de Debian et de SLE ; se trouve dans EPEL, qu'il faudrait déjà avoir accepté | Moyenne | Partielle |
| D. HTTPS seul (avant) | Nulle | Nul | – | Faible |

## Conséquences

- Un éditeur qui change de clé rend son dépôt impossible à ajouter tant que la liste n'est pas à jour. Le message conseille une version plus récente du script.
- Ajouter une application demande de relever l'empreinte de sa clé, de deux sources ([CONTRIBUTING](../../CONTRIBUTING.md#ajouter-une-application-linux)).
- `gpg` devient nécessaire : il est installé s'il manque.
- Limite : une clé volée à un éditeur reste acceptée jusqu'à sa révocation. Aucun script ne peut l'éviter.

## Quand l'essai « Clés des éditeurs » échoue

1. Lire le message : adresse et empreinte nouvelles.
2. Chercher l'annonce de l'éditeur, sur un autre site que celui de la clé. **Sans annonce, ne rien changer** : c'est le cas que ce contrôle doit attraper.
3. Comparer avec une seconde source, par exemple [distribution-gpg-keys](https://github.com/rpm-software-management/distribution-gpg-keys).
4. Ajouter l'empreinte à `key_prints` en gardant l'ancienne pendant la transition, puis lancer `outils/commun.sh` et `outils/empreintes.sh`.
