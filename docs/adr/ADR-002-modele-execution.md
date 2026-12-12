# ADR-002 : Modèle d'exécution – simulation, tolérance aux échecs et relance

**Statut :** Accepté
**Date :** 12/12/2026
**Décideurs :** Maxime Piquet (mainteneur)

## Contexte

Le script enchaîne une vingtaine d'étapes sur des systèmes très différents. Un dépôt tiers indisponible, un paquet absent d'une version ou un service sans objet dans un conteneur ne doivent pas laisser la machine à moitié configurée sans explication. L'utilisateur doit aussi pouvoir voir ce qui sera fait avant de le faire, et relancer après une coupure.

## Décision

1. **Enveloppes obligatoires** : toute modification passe par `run` (échec = avertissement listé dans le bilan), `try` (étape facultative, simple information) ou `write_file` (sauvegarde `.configel.bak` à la première modification). Les trois respectent la simulation (`-n`).
2. **Pas d'arrêt sur erreur** : ni `set -e` ni `set -u` (bash 4.2 d'EL7) ; seulement `set -o pipefail`. Seules les conditions préalables (root, système non pris en charge, verrou) arrêtent le script, avant toute modification.
3. **Réglages à trois sources** : chaque réglage vaut `__unset__` jusqu'à ce qu'une option, une réponse ou `apply_defaults` le fixe, dans cet ordre de priorité.
4. **Relance sans effet de bord** : chaque étape détecte l'état existant (paquet installé, dépôt présent, fichier déjà redirigé) et le saute.
5. **Code retour unique** : 0, 1, 2 (avertissements) ou 130 (interruption), produit par le bilan.
6. **Dépôt injoignable** (ajouté en 8.5, après les premiers essais sur Oracle Linux, CentOS Stream et CentOS 7) : pendant l'exécution, les commandes du script ignorent un dépôt qui ne répond pas (`skip_if_unavailable`) au lieu de faire échouer toutes les installations suivantes ; un dépôt tiers ajouté par le script et injoignable pour cette version est **désactivé** avec un avertissement, pour ne pas casser les prochaines mises à jour du système ; une installation qui échoue entièrement est retentée une fois, métadonnées rafraîchies.

## Options examinées

### Option A : enveloppes + bilan (retenue)

| Dimension | Évaluation |
|---|---|
| Complexité | Moyenne : discipline à respecter dans tout le code |
| Coût | Nul |
| Évolutivité | Bonne : une nouvelle étape hérite du comportement |
| Familiarité | Élevée |

**Pour :** simulation fidèle ; un échec isolé n'empêche pas le reste ; bilan exploitable.
**Contre :** une commande appelée sans enveloppe échapperait à la simulation ; le banc de test le détecte (aucun appel modifiant ne doit atteindre les fausses commandes en mode `-n`).

### Option B : `set -euo pipefail` et arrêt au premier échec

| Dimension | Évaluation |
|---|---|
| Complexité | Faible |
| Coût | Nul |
| Évolutivité | Faible : chaque cas toléré demande une exception |
| Familiarité | Élevée |

**Pour :** échec bruyant, rien de masqué.
**Contre :** un dépôt tiers en panne bloque toute la configuration ; `set -u` est peu fiable avec les tableaux vides de bash 4.2 ; comportement différent selon le contexte d'appel.

### Option C : transaction complète puis retour arrière

| Dimension | Évaluation |
|---|---|
| Complexité | Élevée |
| Coût | Instantanés (LVM, Btrfs, Snapper) pas toujours disponibles |
| Évolutivité | Faible |
| Familiarité | Faible |

**Pour :** tout ou rien.
**Contre :** irréaliste sur la variété de systèmes visés ; `dnf history undo` ne couvre ni les fichiers ni les services.

## Analyse des compromis

Le script configure ; il ne déploie pas une application critique. Un poste avec 18 étapes réussies sur 19 et un avertissement clair vaut mieux qu'un poste bloqué à la troisième. L'option A donne ce résultat tout en gardant la simulation exacte, au prix d'une règle stricte : aucune commande de modification hors des enveloppes.

## Conséquences

- Plus simple : prévisualiser (`-n`, même sans root), relancer, piloter depuis Ansible grâce au code 2.
- Plus difficile : repérer un oubli d'enveloppe à la relecture.
- À revoir : si un outil de retour arrière fiable devient commun aux distributions visées.

## Actions

1. [x] `run`, `try`, `write_file` et masquage du mot de passe dans le journal (`shown`).
2. [x] Banc de test : toutes les distributions en simulation, sans root, sans modification réelle.
3. [x] Le banc vérifie qu'en mode `-n` aucune commande modifiant le système (`dnf install`, `systemctl enable`, `firewall-cmd --add-…`…) n'atteint les fausses commandes (8.5).
