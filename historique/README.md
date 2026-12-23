# Historique des versions de ConfigEL.sh

Ce dossier conserve les versions intermédiaires du script, **pour mémoire uniquement**. La version à utiliser est toujours [`ConfigEL.sh`](../ConfigEL.sh), à la racine du dépôt : les versions ci-dessous ne reçoivent plus de corrections et ne sont pas vérifiées par les tests automatiques.

Défaut connu des versions 3.0 à 8.2, corrigé en 8.3 : sur un vrai système, elles affichent au démarrage l'erreur « VERSION: readonly variable » (conflit avec une variable de `/etc/os-release`).

Seule modification apportée à ces copies : l'adresse de l'ancien proxy d'entreprise et de son fichier PAC (qui n'existent plus) a été retirée des valeurs par défaut et des exemples (remplacée par une valeur vide ou par `proxy.exemple.local:8080`).

| Version | Fichier | Principaux apports |
|---|---|---|
| 2.0 | [ConfigEL_v2.0.sh](ConfigEL_v2.0.sh) | Réécriture du script d'origine : Enterprise Linux 8 à 10 (RHEL, Alma, Rocky, Oracle Linux, CentOS Stream), options de ligne de commande, simulation, journal, codes retour, installation en une seule transaction, proxy des outils en ligne de commande, Remi, Microsoft, Cockpit, firmware, correctifs automatiques. |
| 3.0 | [ConfigEL_v3.0.sh](ConfigEL_v3.0.sh) | Assistant interactif (proxy testé, firmware…) ; prise en charge d'EL7 à EL10 (CentOS 7 / 8 / Stream, Scientific Linux, Amazon Linux 2, dérivés) ; EPEL de Fedora en plus de celui d'Oracle Linux ; RPM Fusion et Flatpak / Flathub ; fichier PAC pour GNOME / KDE. |
| 4.0 | [ConfigEL_v4.0.sh](ConfigEL_v4.0.sh) | Prise en charge de Fedora (dnf 4 et dnf5), avec la procédure multimédia RPM Fusion propre à Fedora. |
| 5.0 | [ConfigEL_v5.0.sh](ConfigEL_v5.0.sh) | Dépôts et applications tiers : Chrome, Edge, VS Code, Intune, pilote NVIDIA, Docker CE, HashiCorp, GitHub CLI, ELRepo, outils d'administration, Fail2ban. |
| 6.0 | [ConfigEL_v6.0.sh](ConfigEL_v6.0.sh) | Fedora : passage à la version suivante (`dnf system-upgrade`). |
| 7.0 | [ConfigEL_v7.0.sh](ConfigEL_v7.0.sh) | Groupes de paquets (ex. `security-lab`) ; choix des versions (PHP, Node.js, PostgreSQL, Java, Python, noyau, flux de modules, verrouillage) ; nouvelles applications (Brave, LibreOffice, Remmina, VLC, KeePassXC, Podman, Grafana, outils réseau) et applications Flatpak. |
| 8.0 | [ConfigEL_v8.0.sh](ConfigEL_v8.0.sh) | Relecture complète pour tous les systèmes et documentation de chaque fonction ; simulation possible sans root ; gestion de Ctrl+C ; contrôle réel des paquets installés ; nombreuses corrections. |
| 8.1 | [ConfigEL_v8.1.sh](ConfigEL_v8.1.sh) | Suppression de l'ancien proxy et du fichier PAC proposés par défaut. |
| 8.2 | [ConfigEL_v8.2.sh](ConfigEL_v8.2.sh) | Deuxième relecture complète : EPEL 7 et Scientific Linux 7 redirigés vers les archives, fin de vie d'Amazon Linux 2, ancien proxy enregistré neutralisé, saisies contrôlées. |
| 8.3 | [ConfigEL_v8.3.sh](ConfigEL_v8.3.sh) | Corrections trouvées sur de vrais systèmes : lecture sûre de `/etc/os-release`, dépôts de Fedora 45 dans `/usr/share/dnf5/repos.d`, identifiants des dépôts étendus d'EL8. |
| 8.4 | [ConfigEL_v8.4.sh](ConfigEL_v8.4.sh) | Services, pare-feu et SELinux (Cockpit, Netdata, Grafana, accès limité à un réseau) ; outils d'intégration des hyperviseurs (KVM, VMware, Hyper-V, VirtualBox, Xen) ; installation réelle vérifiée en CI. |
| 8.5 | [ConfigEL_v8.5.sh](ConfigEL_v8.5.sh) | Relecture intégrale, décisions d'architecture (ADR), essais réels étendus à Oracle Linux, CentOS Stream et CentOS 7 ; un dépôt tiers injoignable ne bloque plus la suite ; PostgreSQL sur Oracle Linux et Stream ; dépôt Grafana corrigé pour Fedora 44. |
| 8.6 | [ConfigEL_v8.6.sh](ConfigEL_v8.6.sh) | Pilotage complet des mises à jour (`--upgrade`, `--auto-updates`, `--auto-reboot`, `--auto-time`). |
| 8.7 | [ConfigEL_v8.7.sh](ConfigEL_v8.7.sh) | Relecture intégrale : identifiants d'un proxy enregistré masqués, relance des mises à jour automatiques corrigée, adresses mieux contrôlées. |
| 8.8 | [../ConfigEL.sh](../ConfigEL.sh) | Version actuelle – voir le [journal des modifications](../CHANGELOG.md). |
