# Validation sur machine virtuelle

Les essais automatiques tournent dans des conteneurs. Cette liste couvre ce qu'ils ne voient pas : systemd, pare-feu, SELinux / AppArmor, outils invité, redémarrage. À dérouler avant la fusion dans `main`.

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

**Prendre un instantané**, puis télécharger le script de la branche (exemple pour Debian) :

```bash
S=ConfigDEB.sh
curl -O "https://raw.githubusercontent.com/Piq21max/scriptEnterprise-Linux/version/deb-1.0/$S"
chmod +x "$S"
sudo ./"$S" -n --yes --apps admin,fail2ban,netdata          # 1. simulation
sudo ./"$S" --yes --profile server --apps admin,fail2ban,netdata \
     --admin-source 192.168.1.0/24 --auto-security --auto-time 03:30   # 2. exécution (adapter le réseau)
echo "code retour : $?"                                     # 0 attendu, 2 = avertissements à lire
```

Ajouter `--firewall enable` avec `ConfigDEB.sh` et `ConfigSUSE.sh` (sauf Proxmox), **en gardant la console de la VM ouverte**.

## À contrôler

- [ ] Une nouvelle connexion SSH fonctionne.
- [ ] Cockpit répond sur `https://ADRESSE:9090` depuis le réseau autorisé, pas depuis un autre.
- [ ] `systemctl --failed` ne liste rien.
- [ ] Le minuteur est programmé : `systemctl list-timers`.
- [ ] Aucun refus SELinux ou AppArmor au bilan.
- [ ] L'agent de l'hyperviseur est actif (`qemu-guest-agent` ou `vmtoolsd`).
- [ ] Après redémarrage, tout ce qui précède reste vrai.
- [ ] Une seconde exécution se termine sans rien réinstaller.
- [ ] L'assistant (`sudo ./"$S"`, sans option) est clair de bout en bout.

**Proxmox** : vérifier en plus que Cockpit, ufw et Docker ne sont **pas** installés, que `pveversion` répond et que les ponts réseau (`ip link show vmbr0`) sont intacts.

En cas de problème, garder le journal (`/var/log/config*/`) : c'est lui qui permet de corriger.
