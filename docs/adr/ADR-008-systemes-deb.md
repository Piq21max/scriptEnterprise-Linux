# ADR-008 : Debian et Ubuntu – un second script dans le même dépôt

**Statut :** Accepté (duplication du code commun remplacée par l'[ADR-009](ADR-009-suse-code-commun.md))
**Date :** 22/12/2026
**Décideurs :** Maxime Piquet (mainteneur)

## Contexte

Le besoin s'étend aux systèmes deb, y compris les versions maintenues seulement par abonnement. Assistant, proxy, journal et simulation sont communs ; paquets, dépôts, pare-feu et mises à jour automatiques diffèrent presque entièrement.

## Décision

Un second script autonome, `ConfigDEB.sh`, à côté de `ConfigEL.sh` dans `main`. Il est développé dans une branche temporaire. Les fonctions communes sont dupliquées, et un test impose qu'elles restent identiques.

## Options examinées

| Option | Complexité | Coût | Évolutivité | Familiarité |
|---|---|---|---|---|
| A. Deux scripts, un dépôt (retenue) | Moyenne | Duplication contrôlée par un test | Bonne | Élevée |
| B. Branche permanente pour les deb | Faible au départ | Corrections reportées à la main | Faible : les branches divergent | Moyenne |
| C. Un seul script pour tout | Élevée | Relecture de plus de 4 000 lignes | Faible | Moyenne |
| D. Deux dépôts | Faible | Tests et documentation en double | Moyenne | Élevée |

## Analyse des compromis

L'option A garde chaque script autonome ([ADR-001](ADR-001-script-unique.md)). Son défaut, le code en double, est rendu visible par un contrôle automatique (remplacé depuis par une source unique : [ADR-009](ADR-009-suse-code-commun.md)). L'option B n'a ni vérifications hebdomadaires (GitHub ne planifie que la branche par défaut) ni visibilité.

## Conséquences

- Plus simple : `ConfigEL.sh` ne change pas ; chaque famille évolue à son rythme.
- Plus difficile : une correction commune se fait deux fois (le test le rappelle).
- À revoir : les dates de `support_info` à chaque nouvelle version ; l'assemblage depuis des modules si une troisième famille s'ajoute.

## Actions

1. [x] `ConfigDEB.sh` 1.0, banc simulé, essais réels dans 13 images.
2. [ ] Essai en machine virtuelle (ufw, AppArmor, minuteurs, outils invité).
3. [ ] Essai du rattachement Ubuntu Pro avec un jeton réel.
