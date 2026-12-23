# ADR-010 : Périmètre – hyperviseurs, systèmes cloud et conteneurs

**Statut :** Accepté
**Date :** 22/12/2026
**Décideurs :** Maxime Piquet (mainteneur)

## Contexte

Trois demandes dépassent la machine classique : Proxmox (une Debian en apparence), Amazon Linux 2023 (proche d'EL9, mais avec ses propres dépôts) et Alpine, surtout utilisée comme image de conteneur.

## Décision

- **Proxmox** : accepté par `ConfigDEB.sh`, avec des protections prioritaires sur les options. Pare-feu, noyau, Cockpit, Docker / Podman et libvirt sont écartés ; aucune mise à jour qui supprimerait un paquet Proxmox ; pas de redémarrage automatique.
- **XCP-ng / XenServer** : refusés par `ConfigEL.sh`. Ils se déclarent dérivés de CentOS et étaient acceptés à tort.
- **Amazon Linux 2023** : famille à part dans `ConfigEL.sh`. SPAL remplace EPEL ; versions logicielles d'AWS.
- **Alpine et les conteneurs** : des modèles de `Dockerfile`, pas de script.

## Options examinées

| Sujet | Option écartée | Raison |
|---|---|---|
| Proxmox | Refuser | Les outils courants et le proxy y restent utiles |
| Proxmox | Avertir seulement | Un oubli couperait le réseau des machines virtuelles |
| Amazon Linux 2023 | La traiter comme EL9 | EPEL 9 et les dépôts EL9 des éditeurs n'y sont pas prévus |
| Alpine | Un `ConfigALPINE.sh` | Un conteneur se reconstruit ; services, pare-feu et firmware n'y existent pas |

## Analyse des compromis

Les protections de Proxmox passent avant les options données : la règle « l'option l'emporte » cède devant le risque d'arrêter un hyperviseur, et chaque refus est expliqué au bilan. Les dépôts d'Amazon Linux 2023 sont figés par version : les mises à jour automatiques imposent donc `releasever=latest`, ce qui est signalé.

## Conséquences

- Plus simple : aucun réglage dangereux par inadvertance sur un hyperviseur.
- Plus difficile : une nouvelle version d'image à suivre (Dependabot s'en charge).
- Azure Linux 4 : examinée depuis, refusée ([ADR-012](ADR-012-bsd.md)).

## Actions

1. [x] Protections, Amazon Linux 2023 et modèles, vérifiés par les essais automatiques (Proxmox : en simulation seulement).
2. [ ] Essai sur un vrai Proxmox VE dans une VM.
