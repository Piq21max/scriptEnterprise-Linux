# ConfigBSD.sh – FreeBSD, OpenBSD et NetBSD

Le pendant des scripts Linux pour les BSD : même assistant, même simulation (`-n`), même mode sans question (`--yes`), mêmes codes retour.

Il ne passe pas par `ConfigLinux.sh` : les BSD n'ont pas bash à l'installation. `ConfigBSD.sh` est écrit en `sh` standard, s'utilise seul et se vérifie avec l'empreinte `B` du [README](../README.md#freebsd-openbsd-netbsd). Pourquoi : [ADR-012](adr/ADR-012-bsd.md).

## Versions prises en charge

Dates relevées en décembre 2026 (freebsd.org, openbsd.org, netbsd.org).

| Système | Versions | Support jusqu'au |
|---|---|---|
| FreeBSD | 15.2 · 15.1 | 30/09/2027 · 31/03/2027 |
| FreeBSD | 14.5 · 14.4 | 30/06/2027 · 31/12/2026 |
| OpenBSD | 8.0, 7.9 | jusqu'à la version suivante ; sur la 7.9, les paquets ne sont plus corrigés |
| NetBSD | 11, 10 | pas de date publiée |

**Refusés**, avec une explication :

- OPNsense, pfSense, TrueNAS CORE et autres boîtiers : leur interface web écraserait ces réglages ;
- dérivés de FreeBSD (GhostBSD…) et DragonFly BSD ;
- versions de développement (`-CURRENT`, `-current`, bêta) et versions sans support.

## Ce qu'il fait

1. **Proxy**, avec ou sans identifiant.
2. **Mise à jour**, sans jamais changer de version : `freebsd-update` ou paquets de base (FreeBSD), `syspatch` et `fw_update` (OpenBSD), paquets seulement (NetBSD).
3. **Heure**, **agent de l'hyperviseur**, **microcode** (machine physique, sur demande).
4. **Applications**, groupes et versions de logiciels.
5. **Durcissement** et **mises à jour automatiques**, sur demande.
6. **Pare-feu**, sur demande : pf, ou npf sur NetBSD.
7. **Bilan** : avertissements, services, redémarrage si nécessaire.

## Options

`sh ConfigBSD.sh --help` donne la liste complète.

| Option | Rôle |
|---|---|
| `--upgrade full\|security\|none` | mise à jour immédiate ; `security` ne trie les paquets que sur FreeBSD |
| `--auto-updates check\|security\|all\|no` | chaque jour, par la table cron de root |
| `--auto-reboot when-needed`, `--auto-time HH:MM` | redémarrage si le noyau a changé, heure |
| `--firewall enable` | écrit et active les règles ; sinon le pare-feu n'est pas touché |
| `--open 80,443` | ports ouverts à tous |
| `--admin-source CIDR` | réseau autorisé pour la supervision ; SSH reste ouvert |
| `--hardening` | réglages publiés par le projet (FreeBSD, NetBSD ; OpenBSD l'est d'origine) |
| `--apps LISTE` | `admin`, `reseau`, `sudo`, `prometheus`, `netdata`, `nginx`, `bruteforce` |
| `--groups LISTE` | `development`, `security`, `server-tools` |
| `--php`, `--nodejs`, `--postgresql`, `--java`, `--python` | versions de logiciels |
| `--no-zfs` | FreeBSD : sans vérification périodique des pools ZFS |

Exemple sans question :

```sh
sh ConfigBSD.sh --yes --apps admin,prometheus --firewall enable --admin-source 192.168.1.0/24 \
   --auto-updates security --auto-time 03:30 --no-reboot
```

## Votre session SSH d'abord

- Les règles du port SSH sont **sans état** : elles ne coupent pas une connexion déjà ouverte.
- Les règles sont contrôlées avant d'être chargées, puis seulement après rendues permanentes.
- En mode assistant, il faut confirmer depuis une seconde connexion. Sans réponse en 3 minutes, ou si la session est coupée, l'état d'avant est rétabli.
- Un `pf.conf` ou un `npf.conf` que vous avez écrit n'est **jamais** remplacé.
- Après une mise à jour, `sshd -t` est vérifié. S'il échoue, le redémarrage est suspendu.

`bruteforce` bloque une heure une adresse qui ouvre plus de 10 connexions SSH par minute (FreeBSD, OpenBSD). Le réseau de `--admin-source` n'est jamais bloqué.

## Proxy avec identifiant

Comme sur Linux, le mot de passe passe par la question masquée ou la variable `PROXY_PASS`, jamais par une option.

- **Pas d'accent dans l'identifiant sur FreeBSD et NetBSD** (processeurs Intel et AMD) : `pkg` et `pkgin` l'encodent mal, et le proxy refuse un mot de passe pourtant juste. Le script prévient.
- **Rien n'est rendu permanent** avec un identifiant : les mises à jour automatiques ne passeront pas par ce proxy. Il faut une règle sans identifiant pour la machine.
- OpenBSD ignore les exceptions (`--no-proxy-for`).

## Particularités

| Sujet | FreeBSD | OpenBSD | NetBSD |
|---|---|---|---|
| Correctifs du système | oui | oui (amd64, arm64, i386) | non publiés entre deux versions |
| Paquets signés | oui | oui | **non** : HTTPS imposé au dépôt officiel, dépôt en clair signalé |
| Retour arrière | environnement de démarrage ZFS créé avant la mise à jour | – | – |
| Netdata | oui | n'existe pas | n'existe pas |
| Node.js, PostgreSQL, Python | version au choix | une seule version, celle du système | version au choix |
| `sudo` | paquet | `doas`, déjà présent | paquet |
| Agent QEMU | oui | oui ; dans Proxmox, régler le type de l'agent sur ISA | dans le noyau |

Un paquet absent d'un système est signalé et ignoré.

## Vérifications

**Banc simulé** (`tests/run-tests-bsd.sh`) dans trois shells proches de ceux des BSD.

**Essais réels** dans six machines virtuelles : FreeBSD 15.2 et 14.5, OpenBSD 8.0 et 7.9, NetBSD 11.1 et 10.2. À chaque fois : simulation, installation, activation du pare-feu par une session SSH, retour automatique si cette session est coupée, relance, installation et mise à jour par un proxy avec identifiant, puis redémarrage.

**Non vérifié en réel** : machine physique (microcode, Wi-Fi), ZFS, FreeBSD installé avec la base en paquets, jail, arm64, VMware, Hyper-V, Xen, VirtualBox et Proxmox, assistant de bout en bout. Voir la [validation sur machine virtuelle](validation-vm.md).
