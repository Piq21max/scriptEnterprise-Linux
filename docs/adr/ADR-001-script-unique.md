# ADR-001 : Un script bash unique et autonome

**Statut :** Accepté
**Date :** 12/12/2026
**Décideurs :** Maxime Piquet (mainteneur)

## Contexte

ConfigEL sert juste après l'installation d'un système, souvent avant que l'outillage habituel soit en place : poste neuf, VM de test, `%post` de kickstart, serveur sans Python ni accès à un dépôt Git. Il doit tourner sur des systèmes allant d'EL7 (bash 4.2, Python 2) à Fedora 45 (dnf5), en interactif comme sans question.

Le script a grossi au fil des versions (2 300 lignes en 8.5) : la question de son découpage se pose.

## Décision

Garder **un seul fichier bash autonome**, compatible bash 4.2, organisé en sections numérotées et en points d'extension réguliers (une fonction par application, par version, par étape). Réexaminer la décision au-delà d'environ 3 000 lignes.

## Options examinées

### Option A : script unique (retenue)

| Dimension | Évaluation |
|---|---|
| Complexité | Faible : un fichier, aucune construction |
| Coût | Nul : copie, `curl -O` ou clé USB |
| Évolutivité | Moyenne : la taille rend la relecture plus longue |
| Familiarité | Élevée pour un administrateur Linux |

**Pour :** utilisable partout tout de suite, y compris hors ligne ou en kickstart ; la version exécutée est exactement celle relue ; aucune dépendance à installer.
**Contre :** fichier long ; pas de modules réutilisables ailleurs ; tests par simulation de commandes plutôt que par fonction.

### Option B : modules + assemblage en un fichier

| Dimension | Évaluation |
|---|---|
| Complexité | Moyenne : étape de construction, deux formes du code |
| Coût | Faible |
| Évolutivité | Bonne |
| Familiarité | Moyenne |

**Pour :** fichiers courts, tests unitaires par module (bats).
**Contre :** le code relu n'est plus celui exécuté ; risque de publier un assemblage périmé ; contributeurs obligés d'installer l'outillage.

### Option C : rôle Ansible

| Dimension | Évaluation |
|---|---|
| Complexité | Moyenne à élevée |
| Coût | Ansible et Python sur la machine de pilotage |
| Évolutivité | Très bonne pour un parc |
| Familiarité | Variable selon les équipes |

**Pour :** idempotence native, inventaire, exécution sur un parc.
**Contre :** inadapté à un poste isolé ou à un kickstart ; Python 3 absent d'EL7 par défaut ; perte de l'assistant interactif.

## Analyse des compromis

Le besoin premier est d'être lancé **n'importe où, tout de suite**, par une seule personne. L'option A le sert le mieux ; ses défauts (taille, tests) sont compensés par la structure en sections et par trois niveaux de tests ([ADR-005](ADR-005-strategie-de-test.md)). Pour un parc, le script reste pilotable par Ansible (`--yes`, codes retour 0/1/2) sans être réécrit.

## Conséquences

- Plus simple : distribution, audit (le fichier relu est celui exécuté), usage en kickstart.
- Plus difficile : relire l'ensemble ; éviter les doublons entre sections.
- À revoir : au-delà de ~3 000 lignes, ou si plusieurs personnes contribuent en parallèle, envisager l'option B.

## Actions

1. [x] Sections numérotées et sommaire en tête de fichier.
2. [x] Points d'extension documentés ([architecture](../architecture.md#structure-du-fichier)).
3. [ ] Mesurer la taille à chaque version majeure ; rouvrir cette décision au seuil.
