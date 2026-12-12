# ADR-003 : Sources logicielles – dépôts officiels signés

**Statut :** Accepté
**Date :** 12/12/2026
**Décideurs :** Maxime Piquet (mainteneur)

## Contexte

Le script installe des logiciels absents des distributions (Chrome, Edge, VS Code, Docker CE, Grafana, Netdata, PHP de Remi, PostgreSQL du PGDG…) et maintient l'accès aux dépôts de systèmes en fin de vie (CentOS 7, Scientific Linux 7, EPEL 7). Chaque source est un point d'entrée sur des machines souvent administrées en root.

## Décision

1. Utiliser **le dépôt officiel de l'éditeur** (ou le paquet `*-release` qu'il publie), jamais un binaire téléchargé ni un `curl | bash`.
2. **Signature GPG obligatoire** (`gpgcheck=1`, et `repo_gpgcheck=1` quand l'éditeur signe ses métadonnées : Grafana, Netdata).
3. Préférer le paquet de la distribution quand il existe et suit l'éditeur ; sinon le dépôt de l'éditeur (ex. Netdata : les paquets Fedora et EPEL ne sont plus suivis).
4. Systèmes en fin de vie : rediriger vers les **archives officielles** (vault.centos.org, archives.fedoraproject.org, répertoire `obsolete` de Scientific Linux) et le signaler comme tel.
5. Ne jamais désactiver une vérification pour contourner une erreur. Seule exception documentée : le paquet `rpmfusion-*-release` d'EL, installé avec `--nogpgcheck` comme l'indique RPM Fusion, la clé étant ensuite importée par ce paquet.

## Options examinées

### Option A : dépôts officiels signés (retenue)

| Dimension | Évaluation |
|---|---|
| Complexité | Moyenne : une URL et une clé par éditeur et par famille |
| Coût | Nul |
| Évolutivité | Bonne : mises à jour par `dnf upgrade` |
| Familiarité | Élevée |

**Pour :** mises à jour automatiques et signées ; traçabilité ; rien d'exécuté hors RPM.
**Contre :** URL et clés propres à chaque éditeur, qui changent parfois (ex. clé Microsoft de RHEL 10).

### Option B : Flatpak / Flathub pour les applications de bureau

| Dimension | Évaluation |
|---|---|
| Complexité | Faible |
| Coût | Espace disque plus important |
| Évolutivité | Bonne |
| Familiarité | Moyenne |

**Pour :** indépendant de la version de la distribution.
**Contre :** inadapté aux serveurs et aux outils système ; isolation qui gêne certains usages (Intune, pilotes). Retenu seulement en complément (choix de l'utilisateur, ou LibreOffice quand la distribution ne le fournit plus).

### Option C : binaires ou scripts d'installation des éditeurs

| Dimension | Évaluation |
|---|---|
| Complexité | Faible au départ |
| Coût | Mises à jour manuelles |
| Évolutivité | Faible |
| Familiarité | Élevée |

**Pour :** toujours la dernière version.
**Contre :** exécution de code non signé en root ; pas de mises à jour ; incompatible avec la simulation.

## Analyse des compromis

L'option A est la seule qui concilie sécurité (signature vérifiée par RPM) et maintenance (mises à jour par le gestionnaire de paquets). Son coût, suivre les URL et les clés, est couvert par les exécutions hebdomadaires sur de vrais systèmes, qui détectent un dépôt cassé avant l'utilisateur.

## Conséquences

- Plus simple : mettre à jour le poste ensuite ; auditer les sources (`dnf repolist`).
- Plus difficile : suivre les changements d'URL ou de clé des éditeurs. Atténué depuis 8.5 : un dépôt d'éditeur qui ne répond pas pour la version du système (pas encore publiée, ou abandonnée comme souvent pour EL7) est désactivé automatiquement et signalé, au lieu de bloquer les mises à jour suivantes.
- À revoir : chaque nouvelle version majeure de distribution (EL11, Fedora 46…), et le périmètre de chaque éditeur : PGDG, par exemple, ne prend plus en charge Oracle Linux ni CentOS Stream depuis septembre 2026 (dépôts liés à la version mineure de RHEL) ; le script se rabat alors sur la version de la distribution.

## Actions

1. [x] `gpgcheck=1` partout ; `repo_gpgcheck=1` pour Grafana et Netdata.
2. [x] Exécutions hebdomadaires en simulation et en installation réelle.
3. [ ] Ajouter au banc réel un contrôle « aucun dépôt sans `gpgcheck=1` » après installation.
