# ADR-009 : SUSE – un troisième script et une source unique pour le code commun

**Statut :** Accepté (complété par l'[ADR-011](ADR-011-lanceur.md) : le lanceur partage la même source de fonctions)
**Date :** 22/12/2026
**Décideurs :** Maxime Piquet (mainteneur)

## Contexte

SUSE Linux Enterprise est la seule grande famille d'entreprise non couverte. Elle utilise des paquets rpm, mais `zypper`, ses propres noms de paquets, un enregistrement et des modules. L'[ADR-008](ADR-008-systemes-deb.md) prévoyait de revoir la duplication du code commun si une troisième famille s'ajoutait.

## Décision

Un script autonome `ConfigSUSE.sh`. Les fonctions communes (61, dont 56 aux trois scripts) sont écrites une seule fois dans `commun/fonctions.sh` ; `outils/commun.sh` les recopie dans chaque script. L'intégration continue refuse une copie qui a divergé.

## Options examinées

| Option | Complexité | Coût | Évolutivité | Familiarité |
|---|---|---|---|---|
| A. Source unique recopiée (retenue) | Moyenne | Un outil de 40 lignes | Bonne | Élevée |
| B. Trois copies comparées par un test | Faible | Chaque correction faite trois fois | Faible | Élevée |
| C. Bibliothèque chargée à l'exécution | Faible | Deux fichiers à copier, téléchargement en root | Bonne | Moyenne |
| D. SUSE ajouté à `ConfigEL.sh` | Élevée | Script de plus de 4 000 lignes | Faible | Moyenne |

## Analyse des compromis

A garde l'avantage de l'[ADR-001](ADR-001-script-unique.md) : un fichier à télécharger, lisible en entier. C le perdrait et ferait dépendre l'exécution en root d'un second téléchargement. Dans A, modifier une fonction commune directement dans un script est une erreur : le contrôle la signale.

Mises à jour automatiques : SUSE n'a pas d'outil commun à SLE 15, 16 et openSUSE. Un programme court et un minuteur systemd, générés par le script, sont préférés à trois mécanismes différents.

## Conséquences

- Plus simple : une correction commune se fait une fois.
- Plus difficile : ne pas oublier `outils/commun.sh` avant l'envoi (l'intégration continue le rappelle).
- À revoir : les dates de `support_info` chaque automne (nouvelle version 16.x).

## Actions

1. [x] `ConfigSUSE.sh` 1.0, banc simulé, essais réels dans six images.
2. [ ] Essai sur VM ([validation-vm.md](../validation-vm.md)).
3. [ ] Essai sur une SLE enregistrée (version d'évaluation).
