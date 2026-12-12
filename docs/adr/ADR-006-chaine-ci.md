# ADR-006 : Chaîne d'intégration continue digne de confiance

**Statut :** Accepté
**Date :** 12/12/2026
**Décideurs :** Maxime Piquet (mainteneur)

## Contexte

Le dépôt est public et les workflows exécutent du code tiers (actions GitHub, ShellCheck, images de conteneurs). Une action compromise ou une étiquette déplacée pourrait modifier ce qui est testé, voire publier dans le dépôt. L'analyse de sécurité (« Security and quality ») doit couvrir le script bash, que CodeQL n'analyse pas.

## Décision

1. **Actions épinglées par empreinte de commit** (version en commentaire), mises à jour par Dependabot chaque semaine en une seule demande groupée.
2. **Permissions minimales** : `contents: read` par défaut ; `security-events: write` seulement pour l'envoi des résultats d'analyse ; `persist-credentials: false` à chaque extraction.
3. **Outils vérifiés** : ShellCheck téléchargé dans une version figée et contrôlé par la somme SHA-256 publiée par GitHub pour la pièce jointe de la version.
4. **Analyse de sécurité** : ShellCheck converti en SARIF (onglet *Code scanning*) et CodeQL en configuration avancée pour les workflows (`actions`, requêtes `security-and-quality`). La configuration CodeQL « par défaut » du dépôt doit rester désactivée (elle entrerait en conflit avec la configuration avancée).
5. **Images officielles** uniquement pour les systèmes réels ; le dépôt est monté en lecture seule dans les conteneurs.

## Options examinées

### Option A : épinglage + sommes + permissions minimales (retenue)

| Dimension | Évaluation |
|---|---|
| Complexité | Faible à moyenne |
| Coût | Une demande Dependabot par semaine à fusionner |
| Évolutivité | Bonne |
| Familiarité | Moyenne |

**Pour :** le code exécuté ne change qu'avec un commit visible ; jeton sans droit d'écriture.
**Contre :** mises à jour à fusionner ; la somme de ShellCheck doit être relevée à la main à chaque nouvelle version.

### Option B : étiquettes mobiles (`@v7`)

| Dimension | Évaluation |
|---|---|
| Complexité | Faible |
| Coût | Nul |
| Évolutivité | Bonne |
| Familiarité | Élevée |

**Pour :** à jour sans effort.
**Contre :** une étiquette déplacée ou compromise change le code exécuté sans trace dans le dépôt.

### Option C : paquet ShellCheck de la distribution du runner

| Dimension | Évaluation |
|---|---|
| Complexité | Faible |
| Coût | Nul |
| Évolutivité | Bonne |
| Familiarité | Élevée |

**Pour :** aucune somme à maintenir.
**Contre :** version imposée par l'image Ubuntu, qui change sans prévenir : un même commit peut passer puis échouer.

## Analyse des compromis

Le surcoût de l'option A se limite à fusionner les demandes Dependabot et à relever une somme de contrôle par version de ShellCheck. En échange, chaque exécution est reproductible et le jeton du workflow ne peut rien modifier.

## Conséquences

- Plus simple : savoir exactement quel code a tourné ; reproduire un résultat ancien.
- Plus difficile : monter de version ShellCheck (relever la somme sur la page de version, dans les deux workflows).
- À revoir : si GitHub propose la vérification d'attestations pour les pièces jointes de versions tierces.

## Actions

1. [x] Épinglage des actions, Dependabot groupé, `persist-credentials: false`.
2. [x] ShellCheck 0.11.0 vérifié par somme ; SARIF dans *Code scanning* ; CodeQL avancé pour les workflows.
3. [ ] Passer à ShellCheck 0.12.0 : relever la somme SHA-256 de `shellcheck-v0.12.0.linux.x86_64.tar.xz` affichée sur la page de version GitHub, la reporter dans `tests.yml` et `code-scanning.yml`, corriger les nouveaux avertissements éventuels.
4. [ ] Réglages du dépôt à faire par le propriétaire : alertes et mises à jour de sécurité Dependabot, signalement privé des vulnérabilités.
