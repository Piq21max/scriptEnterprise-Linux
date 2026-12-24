# ADR-014 : Sécurité du dépôt et essais sur de vraies machines

**Statut :** Accepté – complète l'[ADR-005](ADR-005-strategie-de-test.md) et l'[ADR-006](ADR-006-chaine-ci.md)
**Date :** 24/12/2026
**Décideurs :** Maxime Piquet (mainteneur)

## Contexte

Ces scripts tournent en root sur des serveurs. Qui modifie `main` ou une version publiée agit donc sur ces machines. Or, au 24/12/2026 :

- `main` acceptait un envoi direct, une réécriture de l'historique et une suppression ;
- une étiquette ou une version publiée pouvait être remplacée ;
- les workflows étaient peu exposés (actions épinglées, jeton en lecture seule), mais rien n'empêchait un changement de l'affaiblir ;
- les scripts Linux n'étaient essayés que dans des conteneurs, sans systemd, pare-feu, SELinux ni redémarrage.

## Décision

### 1. Règles du dépôt, écrites dans le dépôt

[`.github/regles/`](../../.github/regles) contient deux règles que GitHub sait importer :

| Règle | Effet |
|---|---|
| Branche main | Demande de fusion obligatoire, commits signés, six vérifications réussies sur la version à jour, ni suppression ni réécriture |
| Étiquettes de version | Une étiquette `v…` ne peut être ni déplacée ni supprimée |

Personne n'en est dispensé, propriétaire compris. `outils/depot.sh` les applique avec les autres réglages (versions non modifiables, actions limitées à une liste et à des empreintes de commit), et vérifie plus tard que rien n'a changé.

### 2. Chaîne contrôlée comme le reste du code

| Outil | Ce qu'il refuse |
|---|---|
| `tests/run-tests-securite.sh` | Clé falsifiée acceptée, valeur hostile exécutée, contrôle de signature désactivé, fonction appelée mais absente |
| actionlint et zizmor | Workflow mal formé, action non épinglée ou au commit inconnu de son projet, droits excessifs, injection |
| dependency-review | Dépendance avec une faille connue |
| OpenSSF Scorecard | Recul d'un critère de sécurité du dépôt |
| `outils/verifications.sh` | Publication alors qu'une vérification a échoué, tourne encore ou manque |

Après publication, un job sans droit particulier télécharge la version comme un utilisateur, puis la compare au dépôt, à ses sommes et à son attestation.

### 3. Vraies machines virtuelles

`tests/vm.sh` démarre neuf images officielles avec KVM, sur les machines de GitHub. Chacune a **deux réseaux**. On vérifie ainsi de l'extérieur que Cockpit et Netdata répondent au réseau d'administration seulement, que SSH reste ouvert, et qu'une attaque par force brute est bloquée sans gêner l'administrateur. La simulation et la relance ne doivent rien changer au système, comparé fichier par fichier.

## Options examinées

| Option | Complexité | Coût | Évolutivité | Remarque |
|---|---|---|---|---|
| A. Règles dans le dépôt et outil d'application (retenue) | Moyenne | Un script court à maintenir | Bonne | Relisible, comparable, réapplicable |
| B. Réglages à la main dans GitHub | Faible | Une dizaine d'écrans | Faible | Un oubli ne se voit pas |
| C. Terraform | Élevée | Un état à garder en sécurité | Bonne | Démesuré pour un seul dépôt |

Pour les machines : une action tierce toute prête a été écartée (code de plus à croire), ainsi que Vagrant (images non publiées par les distributions). Ici, les images viennent des distributions et leur somme est vérifiée.

## Analyse des compromis

- **Relecture par une autre personne : non exigée.** Le projet n'a qu'un mainteneur, il se bloquerait lui-même. À activer dès qu'il y en a deux.
- **Exigence maximale de zizmor :** quelques commentaires et réglages de plus, contre des workflows sans exception à justifier.
- **Délai de sept jours sur Dependabot :** les nouvelles versions arrivent plus tard, mais une version piégée a le temps d'être retirée. Les correctifs de sécurité n'attendent pas.

## Conséquences

- Tout changement passe par une branche, y compris une correction d'une ligne.
- Renommer un job exigé impose de changer `.github/regles/main.json`, puis de relancer `outils/depot.sh --appliquer`.
- Une étiquette posée par erreur ne se retire plus : publier la version suivante.
- Limites : une session GitHub volée au propriétaire permet encore de désactiver ces règles, d'où la clé d'accès (passkey) sur le compte. RHEL et SLE ne sont pas essayés en machine virtuelle (abonnement).
- GitHub suspend les essais programmés après 60 jours sans activité sur un dépôt public. Un bouton les réactive, dans l'onglet Actions.
