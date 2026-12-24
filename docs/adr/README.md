# Décisions d'architecture (ADR)

Chaque fichier consigne une décision structurante : son contexte, les options examinées, les compromis et les actions qui en découlent. Une décision n'est jamais réécrite : si elle change, une nouvelle ADR la remplace et l'ancienne passe au statut « Remplacée ».

| N° | Décision | Statut |
|---|---|---|
| [001](ADR-001-script-unique.md) | Un script bash unique et autonome | Accepté |
| [002](ADR-002-modele-execution.md) | Modèle d'exécution : simulation, tolérance aux échecs, relance | Accepté |
| [003](ADR-003-sources-logicielles.md) | Sources logicielles : dépôts officiels signés | Accepté |
| [004](ADR-004-services-pare-feu-selinux.md) | Services, pare-feu et SELinux | Accepté |
| [005](ADR-005-strategie-de-test.md) | Stratégie de test à trois niveaux | Accepté |
| [006](ADR-006-chaine-ci.md) | Chaîne d'intégration continue digne de confiance | Accepté |
| [007](ADR-007-pilotage-mises-a-jour.md) | Pilotage des mises à jour | Accepté |
| [008](ADR-008-systemes-deb.md) | Debian et Ubuntu : un second script dans le même dépôt | Accepté |
| [009](ADR-009-suse-code-commun.md) | SUSE : un troisième script, et une source unique pour le code commun | Accepté |
| [010](ADR-010-perimetre-des-systemes.md) | Périmètre : hyperviseurs, systèmes cloud et conteneurs | Accepté |
| [011](ADR-011-lanceur.md) | Un lanceur unique, vérifié par empreinte | Accepté |
| [012](ADR-012-bsd.md) | Un script séparé pour les BSD, en « sh » | Accepté |
| [013](ADR-013-cles-des-editeurs.md) | Les clés des éditeurs sont vérifiées avant d'être acceptées | Accepté |
| [014](ADR-014-securite-du-depot.md) | Sécurité du dépôt et essais sur de vraies machines | Accepté |

Vue d'ensemble et évaluation : [architecture.md](../architecture.md).

## Modèle

```markdown
# ADR-NNN : Titre

**Statut :** Proposé | Accepté | Obsolète | Remplacée par ADR-NNN
**Date :** JJ/MM/AAAA
**Décideurs :** …

## Contexte
## Décision
## Options examinées
### Option A : …
| Dimension | Évaluation |
|---|---|
| Complexité | … |
| Coût | … |
| Évolutivité | … |
| Familiarité | … |
**Pour :** … **Contre :** …
## Analyse des compromis
## Conséquences
## Actions
```
