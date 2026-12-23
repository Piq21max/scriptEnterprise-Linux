# Validation sur machine virtuelle

Les essais automatiques tournent dans des conteneurs. Cette liste couvre ce qu'ils ne voient pas : systemd, pare-feu, SELinux / AppArmor, outils invité, redémarrage. À dérouler avant de passer une préversion en version stable.

## Machines conseillées

| Priorité | Machine | Script |
|---|---|---|
| 1 | AlmaLinux ou Rocky 10 | `ConfigEL.sh` |
| 1 | Debian 13 | `ConfigDEB.sh` |
| 1 | Ubuntu 26.04 LTS | `ConfigDEB.sh` |
| 1 | openSUSE Leap 16.1 | `ConfigSUSE.sh` |
| 2 | Fedora 45 (poste de travail) | `ConfigEL.sh` |
| 2 | Proxmox VE 9 (dans une VM, **pas** un hyperviseur en service) | `ConfigDEB.sh` |
| 3 | Amazon Linux 2023, SLES 16.1 (version d'évaluation) | `ConfigEL.sh`, `ConfigSUSE.sh` |

## Déroulé, pour chaque machine

**Prendre un instantané**, puis télécharger le lanceur comme indiqué dans le [README](../README.md#démarrage-rapide) :

```bash
sudo bash ConfigLinux.sh --check                                     # 1. système reconnu, script vérifié
sudo bash ConfigLinux.sh -n --yes --apps admin,fail2ban,netdata      # 2. simulation
sudo bash ConfigLinux.sh --yes --profile server --apps admin,fail2ban,netdata \
     --admin-source 192.168.1.0/24 --auto-security --auto-time 03:30   # 3. exécution (adapter le réseau)
echo "code retour : $?"                                     # 0 attendu, 2 = avertissements à lire
```

Ajouter `--firewall enable` sur Debian, Ubuntu et SUSE (sauf Proxmox), **en gardant la console de la VM ouverte**.

## À contrôler

- [ ] Le lanceur a choisi le bon script, et `journalctl -t configlinux` montre son lancement.
- [ ] Une nouvelle connexion SSH fonctionne.
- [ ] Cockpit répond sur `https://ADRESSE:9090` depuis le réseau autorisé, pas depuis un autre.
- [ ] `systemctl --failed` ne liste rien.
- [ ] Le minuteur est programmé : `systemctl list-timers`.
- [ ] Aucun refus SELinux ou AppArmor au bilan.
- [ ] L'agent de l'hyperviseur est actif (`qemu-guest-agent` ou `vmtoolsd`).
- [ ] Après redémarrage, tout ce qui précède reste vrai.
- [ ] Une seconde exécution se termine sans rien réinstaller.
- [ ] L'assistant (`sudo bash ConfigLinux.sh`, sans option) est clair de bout en bout.

**Proxmox** : vérifier en plus que Cockpit, ufw et Docker ne sont **pas** installés, que `pveversion` répond et que les ponts réseau (`ip link show vmbr0`) sont intacts.

**Derrière le proxy de l'entreprise**, si possible : refaire l'essai sans accès direct ; le proxy ne doit être demandé qu'une fois.

En cas de problème, garder le journal (`/var/log/config*/`) : c'est lui qui permet de corriger.
