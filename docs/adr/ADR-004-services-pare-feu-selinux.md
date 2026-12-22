# ADR-004 : Services, pare-feu et SELinux

**Statut :** Accepté
**Date :** 12/12/2026
**Décideurs :** Maxime Piquet (mainteneur)

## Contexte

Installer un logiciel ne suffit pas : Cockpit, Netdata, Grafana, Docker, Fail2ban ou les agents d'hyperviseur doivent être activés, les consoles web joignables, et le tout doit rester compatible avec SELinux en mode `Enforcing`. Le script tourne aussi là où systemd ou firewalld ne sont pas actifs (chroot, `%post` de kickstart, conteneur).

## Décision

1. **Services** : `systemctl enable --now` si systemd tourne ; sinon activation seule, signalée dans le bilan. Les agents « statiques » (QEMU, Hyper-V), lancés par udev, sont seulement démarrés.
2. **Pare-feu** : `firewall-cmd --permanent` puis `--reload` si firewalld tourne ; `firewall-offline-cmd` s'il est installé mais arrêté ; rien (avec information) s'il est absent. Ouverture dans la zone par défaut.
3. **Accès restreint** : avec `--admin-source CIDR`, chaque console (Cockpit 9090, Netdata 19999, Grafana 3000) est ouverte par une règle riche limitée à ce réseau (famille IPv4 ou IPv6 déduite de l'adresse), et l'ouverture large éventuelle est retirée.
4. **SELinux n'est jamais assoupli** : ni `setenforce`, ni booléen, ni module, ni `semanage port`. Les fichiers sont écrits en place et gardent le contexte de leur dossier. Les refus (AVC) apparus pendant l'exécution sont comptés dans le journal d'audit et signalés dans le bilan, avec la commande de diagnostic.

## Options examinées

### Option A : activation + ouverture ciblée + SELinux intact (retenue)

| Dimension | Évaluation |
|---|---|
| Complexité | Moyenne : trois modes de pare-feu, deux de systemd |
| Coût | Nul |
| Évolutivité | Bonne : `svc_enable` et `fw_open` pour toute nouvelle application |
| Familiarité | Élevée |

**Pour :** services utilisables dès la fin du script ; exposition minimale ; politique SELinux de la distribution conservée.
**Contre :** un logiciel tiers mal étiqueté sera bloqué par SELinux (signalé, non corrigé automatiquement).

### Option B : installer seulement, configuration laissée à l'administrateur

| Dimension | Évaluation |
|---|---|
| Complexité | Faible |
| Coût | Temps d'administration après chaque installation |
| Évolutivité | Faible |
| Familiarité | Élevée |

**Pour :** aucune surprise réseau.
**Contre :** résultat inutilisable tel quel ; oublis fréquents (port fermé, service arrêté).

### Option C : corriger automatiquement SELinux (audit2allow, booléens)

| Dimension | Évaluation |
|---|---|
| Complexité | Élevée |
| Coût | Risque de sécurité |
| Évolutivité | Faible |
| Familiarité | Faible |

**Pour :** moins de blocages visibles.
**Contre :** génère des autorisations larges à partir de refus parfois légitimes ; masque les vrais problèmes ; contraire aux recommandations de Red Hat.

## Analyse des compromis

L'option A rend les services utilisables tout en gardant l'exposition sous contrôle de l'administrateur (`--admin-source`). Pour SELinux, signaler plutôt que corriger est le seul choix sûr : un refus peut révéler un défaut du logiciel tiers, qu'il ne faut pas masquer.

## Conséquences

- Plus simple : consoles joignables sans manipulation ; fonctionnement en kickstart (règles hors ligne, services activés).
- Plus difficile : sur Fedora Workstation, la zone par défaut ouvre déjà les ports 1025-65535 : la restriction ne protège que Cockpit (signalé par le script).
- À revoir : si une application nécessite une règle SELinux documentée par son éditeur (alors l'appliquer explicitement, pas par audit2allow).

## Actions

1. [x] `svc_enable`, `svc_start`, `fw_open`, `fw_apply`, rapport AVC dans `do_checks`.
2. [x] Banc simulé : pare-feu en ligne et hors ligne ; règles IPv4 et IPv6 (8.7). Pare-feu absent : cas des conteneurs réels.
3. [ ] Vérifier ces chemins dans une vraie VM avec systemd, firewalld et SELinux actifs ([ADR-005](ADR-005-strategie-de-test.md)).
