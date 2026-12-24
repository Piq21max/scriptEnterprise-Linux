# Validation sur machine virtuelle

Neuf machines virtuelles Linux et six BSD sont essayées automatiquement : installation, relance, pare-feu vu de l'extérieur, SELinux ou AppArmor, agent QEMU, force brute sur SSH, redémarrage. Voir l'onglet **Actions**, workflow « Systèmes réels (machines virtuelles) ».

Il reste ce qu'un essai automatique ne juge pas : l'assistant, un poste de travail avec bureau, votre hyperviseur, votre proxy et les systèmes sous abonnement. À dérouler avant de passer une préversion en version stable.

## Machines conseillées

| Priorité | Machine | Script |
|---|---|---|
| 1 | Celle que vous utilisez le plus, sur votre hyperviseur | selon le système |
| 1 | Fedora 45 ou Ubuntu 26.04 LTS, **avec bureau** | `ConfigEL.sh`, `ConfigDEB.sh` |
| 2 | RHEL 10 et SLES 16.1 (abonnement gratuit ou évaluation) | `ConfigEL.sh`, `ConfigSUSE.sh` |
| 2 | FreeBSD 15.2 et OpenBSD 8.0 | `ConfigBSD.sh` ([déroulé](#bsd)) |
| 3 | Proxmox VE 9 (dans une VM, **pas** un hyperviseur en service) | `ConfigDEB.sh` |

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

## BSD

Le système, le pare-feu, le proxy et le redémarrage sont déjà essayés automatiquement dans des machines virtuelles. Il reste à voir ce qui dépend de votre hyperviseur et de l'assistant. **Prendre un instantané et garder la console ouverte.**

```sh
sh ConfigBSD.sh -n --yes --apps admin,prometheus --firewall enable     # 1. simulation
sh ConfigBSD.sh                                                        # 2. assistant, avec le pare-feu
```

- [ ] À la question sur la seconde connexion SSH, **ne pas répondre** : après 3 minutes, l'état d'avant est rétabli.
- [ ] Relancer, ouvrir la seconde connexion, répondre oui : les règles restent après redémarrage.
- [ ] L'agent de l'hyperviseur répond (adresse IP visible dans Proxmox ou VMware).
- [ ] FreeBSD sur ZFS : `bectl list` montre un environnement `configbsd-…`.
- [ ] Le lendemain, root a reçu le compte rendu des mises à jour automatiques.

En cas de problème, garder le journal (`/var/log/config*/`) : c'est lui qui permet de corriger.
