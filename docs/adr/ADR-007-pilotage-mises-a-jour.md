# ADR-007 : Pilotage des mises à jour

**Statut :** Accepté
**Date :** 12/12/2026
**Décideurs :** Maxime Piquet (mainteneur)

## Contexte

Jusqu'à la version 8.5, le script faisait toujours une mise à jour complète (`dnf upgrade --refresh`), sans moyen de la limiter ni de la sauter, et ne proposait qu'un mode de mises à jour automatiques : les correctifs de sécurité appliqués chaque jour (`--auto-security`).

Les besoins réels sont plus variés :

- un serveur en production où l'on veut seulement les correctifs de sécurité, ou rien pendant une fenêtre de gel ;
- un paquet à tenir à l'écart d'une mise à jour (noyau, pilote) sans le figer définitivement ;
- un parc qui doit seulement **signaler** les mises à jour disponibles, ou les télécharger pour une installation planifiée ;
- un redémarrage automatique, et à heure fixe, quand le noyau change.

Une remarque fréquente : `dnf update -y && dnf upgrade -y` ne fait pas deux choses différentes. Dans dnf 4 et dnf5, `update` est un alias de `upgrade` ; sous yum (EL7), `upgrade` équivaut à `update --obsoletes`, et `obsoletes=1` est déjà la valeur par défaut. Enchaîner les deux ne fait que relancer une seconde fois la même transaction.

Contraintes vérifiées dans la documentation et le code de dnf :

| Fonction | dnf5 (Fedora ≥ 41) | dnf 4 (EL8 à EL10) | yum (EL7) |
|---|---|---|---|
| Correctifs de sécurité seulement | `upgrade --security` | `upgrade --security` | `update --security` |
| Mise à jour minimale | `upgrade --minimal` (alias `upgrade-minimal`) | `upgrade-minimal` | `update-minimal` |
| Synchronisation | `distro-sync` | `distro-sync` | `distro-sync` |
| Automatique : vérifier / télécharger / appliquer | `download_updates`, `apply_updates` | idem | idem (`yum-cron`) |
| Automatique : sécurité seulement | `upgrade_type = security` | idem | `update_cmd = security` |
| Automatique : redémarrage | `reboot = never / when-changed / when-needed` | présent en dnf 4.16 et après (EL10, Fedora) ; absent d'EL8 (4.7) et d'EL9 (4.14) | absent |
| Heure | minuteur systemd `dnf5-automatic.timer` | `dnf-automatic.timer` (06:00 + délai aléatoire d'au plus 1 h) | `cron.daily` (anacron) |

CentOS Stream et CentOS 7 ne publient pas d'avis de sécurité : un mode « sécurité » ou « minimal » n'y installe rien.

## Décision

Deux réglages à valeurs nommées, plus trois réglages d'appoint :

| Option | Valeurs | Défaut |
|---|---|---|
| `--upgrade MODE` (`--no-upgrade` = `none`) | `full`, `security`, `minimal`, `sync`, `none` | `full` |
| `--upgrade-exclude LISTE` | paquets exclus de **cette** mise à jour seulement | aucun |
| `--auto-updates MODE` (`--auto-security` = `security`) | `no`, `check`, `download`, `security`, `all` | `no` |
| `--auto-reboot MODE` | `never`, `when-needed`, `when-changed` | `never` |
| `--auto-time HH:MM` | heure fixe du minuteur, sans délai aléatoire | heure de la distribution |

Règles :

1. Les anciennes options restent valables (`--auto-security`).
2. `--fedora-upgrade` impose `--upgrade full`, comme le recommande dnf avant `system-upgrade`.
3. Un mode « sécurité » ou « minimal » sur CentOS (Stream ou 7) est appliqué tel quel, avec une remarque : le script ne remplace pas un choix prudent par une mise à jour complète.
4. Un redémarrage automatique que l'outil ne sait pas faire (dnf 4.14 et moins, yum-cron) est signalé, jamais simulé par une tâche maison.
5. Les questions sur les mises à jour sont posées à chaque passage dans l'assistant (étape dédiée), pas seulement en mode « personnaliser ».

6. À la relance (8.7), des mises à jour automatiques déjà actives ne sont pas modifiées si rien n'est demandé ; `--auto-updates no` donné explicitement les désactive.

## Options examinées

### Option A : réglages à valeurs nommées (retenue)

| Dimension | Évaluation |
|---|---|
| Complexité | Moyenne : une table de correspondance par gestionnaire |
| Coût | Nul |
| Évolutivité | Bonne : un nouveau mode = une ligne |
| Familiarité | Élevée : mêmes mots que dnf (`security`, `minimal`, `distro-sync`) |

**Pour :** combinaisons impossibles écartées d'office ; récapitulatif lisible ; un seul endroit à tester par mode.
**Contre :** deux options de plus à documenter.

### Option B : un drapeau par comportement (`--no-upgrade`, `--security-only`, `--minimal`…)

| Dimension | Évaluation |
|---|---|
| Complexité | Faible au départ, élevée ensuite |
| Coût | Nul |
| Évolutivité | Faible |
| Familiarité | Élevée |

**Pour :** chaque option est simple.
**Contre :** combinaisons contradictoires (`--security-only --minimal --no-upgrade`) à arbitrer ; aide et récapitulatif qui grossissent.

### Option C : laisser les mises à jour à un outil externe (Satellite, Insights, Ansible, Intune)

| Dimension | Évaluation |
|---|---|
| Complexité | Élevée |
| Coût | Licences ou infrastructure |
| Évolutivité | Très bonne pour un parc |
| Familiarité | Variable |

**Pour :** politique centrale, rapports.
**Contre :** inutile pour un poste isolé ; le script doit de toute façon savoir ne **pas** mettre à jour (`--upgrade none`) pour s'y intégrer. L'option A le permet.

## Analyse des compromis

L'option A couvre tous les cas du contexte avec deux options principales, garde la syntaxe de dnf et reste compatible avec les scripts existants. Elle permet aussi l'option C : un parc piloté ailleurs lance le script avec `--upgrade none --auto-updates no`.

## Conséquences

- Plus simple : geler un serveur, n'appliquer que la sécurité, préparer une installation planifiée (`download`), surveiller sans toucher (`check`, rapport dans `journalctl`).
- Plus difficile : tester toutes les combinaisons ; le banc simulé couvre chaque mode et chaque gestionnaire.
- À revoir : le redémarrage automatique sur EL9 si Red Hat rétroporte l'option `reboot` dans dnf-automatic (le script la détecte dans `/etc/dnf/automatic.conf`, sans dépendre du numéro de version).

## Actions

1. [x] Options, assistant (étape « Mises à jour »), récapitulatif, aide.
2. [x] Configuration de dnf-automatic, dnf5-automatic et yum-cron ; minuteur à heure fixe par fichier complémentaire systemd.
3. [x] Cas du banc simulé pour chaque mode.
4. [ ] Vérifier le redémarrage automatique dans une vraie VM ([ADR-005](ADR-005-strategie-de-test.md), niveau 4).
