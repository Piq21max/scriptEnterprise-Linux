# ADR-005 : Stratégie de test à trois niveaux

**Statut :** Accepté
**Date :** 12/12/2026
**Décideurs :** Maxime Piquet (mainteneur)

## Contexte

Le script vise plus de quinze distributions et versions, trois gestionnaires de paquets (yum, dnf 4, dnf5) et des dizaines de dépôts tiers qui évoluent sans prévenir. Une relecture, même complète, ne suffit pas : les versions 8.3 et 8.4 ont corrigé des défauts que seuls de vrais systèmes ont révélés (`VERSION: readonly variable`, dépôts de Fedora 45 déplacés, paquets disparus d'EL10).

## Décision

Trois niveaux complémentaires, tous automatisés dans GitHub Actions :

| Niveau | Outil | Ce qu'il vérifie | Quand |
|---|---|---|---|
| 1. Simulé | `tests/run-tests.sh` (faux `os-release`, fausses commandes) | Logique de chaque famille et version, refus, options, pare-feu en ligne / hors ligne, VM, conteneur ; ShellCheck ; bash 4.2 | Chaque envoi |
| 2. Système réel en simulation | `tests/real-system.sh simulation` dans les images officielles | Détection réelle, identifiants de dépôts réels, métadonnées réelles | Envoi qui modifie le script, chaque lundi |
| 3. Installation réelle | `tests/real-system.sh installation` dans des conteneurs jetables | Dépôts ajoutés, paquets réellement installés, scriptlets RPM | Envoi qui modifie le script, chaque dimanche |

Systèmes réels couverts : Rocky Linux, AlmaLinux et Oracle Linux 8 à 10, CentOS Stream 9 et 10, Fedora 44 et 45 ; CentOS 7 (EL7, yum, dépôts archivés) en installation.

## Options examinées

### Option A : trois niveaux (retenue)

| Dimension | Évaluation |
|---|---|
| Complexité | Moyenne |
| Coût | Minutes GitHub Actions gratuites (dépôt public) |
| Évolutivité | Bonne : une ligne de matrice par système |
| Familiarité | Élevée |

**Pour :** le niveau 1 est rapide et couvre ce que les conteneurs ne savent pas faire ; les niveaux 2 et 3 trouvent les écarts avec la réalité.
**Contre :** les conteneurs n'ont ni systemd, ni pare-feu, ni hyperviseur, et SELinux y est désactivé : ces parties ne sont vérifiées qu'au niveau 1.

### Option B : tests unitaires bats par fonction

| Dimension | Évaluation |
|---|---|
| Complexité | Moyenne |
| Coût | Outillage supplémentaire |
| Évolutivité | Bonne |
| Familiarité | Moyenne |

**Pour :** diagnostic précis.
**Contre :** ne détecte pas les écarts avec les vrais dépôts, cause principale des défauts constatés.

### Option C : VM complètes (Vagrant, libvirt, KVM)

| Dimension | Évaluation |
|---|---|
| Complexité | Élevée |
| Coût | Temps d'exécution, images à maintenir |
| Évolutivité | Moyenne |
| Familiarité | Moyenne |

**Pour :** systemd, firewalld, SELinux et outils invité réellement exercés.
**Contre :** lourd pour chaque envoi. Prévu en complément, pas en remplacement.

## Analyse des compromis

Le rapport coût / défauts trouvés est le meilleur avec l'option A. La limite connue (services, pare-feu, SELinux) justifie d'ajouter plus tard un quatrième niveau en VM, lancé chaque semaine plutôt qu'à chaque envoi.

## Conséquences

- Plus simple : détecter un dépôt tiers cassé avant un utilisateur ; vérifier une correction sur 14 systèmes en une exécution.
- Plus difficile : interpréter certains échecs dus au réseau ou aux miroirs (relancer le job concerné).
- À revoir : ajout d'EL11 et de chaque nouvelle Fedora dans les matrices ; retrait des systèmes sans images.

## Actions

1. [x] Niveaux 1 à 3 en place ; résumé par système sur la page de chaque exécution.
2. [x] Oracle Linux, CentOS Stream et CentOS 7 ajoutés aux matrices (8.5).
3. [ ] Niveau 4 : VM hebdomadaire (KVM disponible sur les runners Linux de GitHub) avec systemd, firewalld et SELinux en mode Enforcing.
4. [ ] Cas RHEL réel (VM avec abonnement développeur) avant chaque version majeure.
