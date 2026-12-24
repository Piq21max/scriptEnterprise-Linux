# Tests

| Script | Banc simulé | Essai sur vrai système |
|---|---|---|
| `ConfigLinux.sh` | `run-tests-linux.sh` | `real-linux.sh` |
| `ConfigEL.sh` | `run-tests.sh` | `real-system.sh` |
| `ConfigDEB.sh` | `run-tests-deb.sh` | `real-deb.sh` |
| `ConfigSUSE.sh` | `run-tests-suse.sh` | `real-suse.sh` |
| `ConfigBSD.sh` | `run-tests-bsd.sh` | `real-bsd.sh` |
| les quatre scripts Linux | `run-tests-securite.sh` (cinq scripts) | `vm.sh`, qui lance `real-vm.sh` |
| `conteneurs/` | – | `conteneurs.sh` |

## ConfigLinux.sh (lanceur)

- `run-tests-linux.sh` rejoue les attaques contre lesquelles le lanceur se défend : script modifié, page d'erreur, fichier trop gros ou coupé, environnement piégé, `os-release` hostile, mot de passe visible. Il a une partie sans root et une partie en root (`--root`), avec un faux script enfant inoffensif.
- `real-linux.sh` : téléchargement réel depuis GitHub dans un conteneur, y compris sur un réseau isolé derrière un proxy avec identifiant (`proxy_essai.py`, qui sert aussi aux BSD).

En root, le lanceur ignore les variables de test (`OS_RELEASE`, `PATH`, `TMPDIR`).

## Attaques simulées

`run-tests-securite.sh` joue l'attaquant contre les cinq scripts :

1. **code** : contrôle de signature ou de certificat désactivé, `curl | bash`, droits trop larges, fonction appelée mais absente du fichier ;
2. **clés falsifiées** : de vraies clés gpg sont créées pour l'essai, puis présentées seules, mêlées à la bonne, expirées ou illisibles ;
3. **valeurs hostiles** : environ 1 400 valeurs, sur chaque option et sur sept variables. Chacune laisserait une trace si elle était exécutée ;
4. **fichiers piégés** : 360 versions de `/etc/os-release`.

Des témoins volontairement vulnérables prouvent que l'essai sait détecter une exécution. Lancé en root, il se relance sous le compte `nobody`.

## Vraies machines virtuelles

`vm.sh` télécharge l'image « cloud » d'une distribution, vérifie sa somme, la démarre avec KVM, puis y lance `real-vm.sh`. La machine a deux réseaux, pour vérifier de l'extérieur que les consoles ne répondent que sur celui d'administration.

```bash
# avec qemu, KVM, cloud-image-utils et socat ; dernier argument : commit du dépôt à essayer
tests/vm.sh https://cloud.debian.org/images/cloud/trixie/latest/debian-13-genericcloud-amd64.qcow2 \
            https://cloud.debian.org/images/cloud/trixie/latest/SHA512SUMS "$(git rev-parse origin/main)"
```

Les images essayées sont dans `.github/workflows/real-vm.yml`. Aucun avertissement n'est admis.

## ConfigEL.sh

`run-tests.sh` lance `ConfigEL.sh` en **simulation** (`-n`) en lui faisant croire qu'il tourne sur chaque distribution prise en charge. Aucune commande réelle de gestion de paquets n'est exécutée et aucun fichier système n'est modifié.

```bash
tests/run-tests.sh        # de préférence sans root : le journal va alors dans un dossier temporaire
tests/run-tests.sh -v     # affiche aussi le chemin du journal de chaque cas
```

Code retour : `0` si tous les cas donnent le résultat attendu, `1` sinon. `shellcheck` est utilisé s'il est installé.

En fin de banc, un contrôle vérifie qu'aucun appel modifiant le système (`dnf install`, `systemctl enable`, `firewall-cmd --add-…`, `flatpak install`…) n'a atteint les fausses commandes : en simulation, toute modification doit passer par `run`, `try` ou `write_file`, qui l'affichent sans l'exécuter.

## Comment ça marche

Le script lit trois chemins qui peuvent être remplacés par l'environnement :

| Variable | Valeur réelle | Rôle dans les tests |
|---|---|---|
| `OS_RELEASE` | `/etc/os-release` | fichier de `os-release/` décrivant le système simulé |
| `SYSFS_PCI` | `/sys/bus/pci/devices` | `pci/` : une carte Intel et une carte NVIDIA factices |
| `OSTREE_FLAG` | `/run/ostree-booted` | présent = système immuable (refusé) |
| `SYSFS_DMI` | `/sys/class/dmi/id` | fabricant et modèle (repli de la détection d'hyperviseur) ; absent dans les tests |
| `CONTAINER_FLAGS` | `/run/.containerenv:/.dockerenv` | fichiers témoins d'un conteneur ; absents dans les tests (qui peuvent eux-mêmes tourner en conteneur) |
| `PM_CONF_FILES` | `/etc/dnf/dnf.conf:/etc/yum.conf` | fichiers où chercher un proxy déjà enregistré |

Le `PATH` commence par `stubs/` : ces fausses commandes (`dnf`, `yum`, `rpm`, `curl`, `systemctl`, `subscription-manager`, `firewall-cmd`, `flatpak`, `fwupdmgr`…) affichent l'appel reçu et renvoient une réponse plausible. Pour Fedora 41 et suivantes, `stubs-dnf5/dnf5` est placé devant, avec un lien `dnf -> dnf5` recréé à chaque lancement (c'est ainsi que le script reconnaît dnf5).

## Réglages des fausses commandes

| Variable | Effet | Défaut |
|---|---|---|
| `RPM_RHEL`, `RPM_FEDORA` | valeurs renvoyées par `rpm -E %{?rhel}` / `%{?fedora}` | vide |
| `INSTALLED` | paquets considérés comme installés (séparés par des espaces) | aucun |
| `AVAIL` | `1` = tout paquet est disponible dans les dépôts, `0` = aucun | `1` |
| `CURL_DIRECT` | accès Internet direct : `ok` ou `fail` | `fail` (`ok` dans `run-tests.sh`) |
| `CURL_PROXY` | accès par le proxy : `ok` ou `fail` | `ok` |
| `FEDORA_RELEASED` | versions de Fedora publiées (ex. `"41 42"`) | aucune |
| `FEDORA_NET` | `fail` = site Fedora injoignable | `ok` |
| `DL_FAIL` | `1` = `system-upgrade download` échoue sans `--allowerasing` | `0` |
| `TARGET` | cible systemd (`graphical.target` = poste de travail) | `graphical.target` |
| `ZONE` | zone par défaut du pare-feu | `public` |
| `SB` | état de Secure Boot renvoyé par `mokutil` | `disabled` |
| `VM` | `1` = machine virtuelle | `0` |
| `RH_REG` | `0` = RHEL non enregistrée | `1` |
| `VIRT` | hyperviseur renvoyé par `systemd-detect-virt` (`kvm`, `vmware`, `microsoft`, `oracle`, `xen`, `parallels`…) | `none` |
| `CONTAINER` | `1` = conteneur | `0` |
| `FIREWALLD` | `off` = firewalld arrêté (règles écrites avec `firewall-offline-cmd`) | `on` |
| `AUTOUPD` | `on` = mises à jour automatiques déjà actives (relance) | `off` |

## Ajouter un cas

Dans `run-tests.sh` :

```bash
run NOM CODE_ATTENDU FICHIER_OS_RELEASE [VARIABLE=valeur...] -- options du script
```

Exemple : `run rocky8-docker 0 rocky8 RPM_RHEL=8 -- --apps docker --no-reboot`.

## Vérification sur de vrais systèmes

`real-system.sh` sert aux workflows « Systèmes réels » : il est lancé dans un conteneur officiel (Rocky, Alma, Oracle Linux, CentOS Stream, CentOS 7, Fedora), en root, en mode `simulation` (`ConfigEL.sh -n --yes` avec toutes les options) ou `installation` (le script installe vraiment, à réserver à un conteneur jetable). Rien n'y est simulé autour du script : vrai `/etc/os-release`, vrais `rpm` et `yum` / `dnf` / `dnf5`, vraies métadonnées des dépôts.

```bash
real-system.sh MODE ATTENDU GESTIONNAIRE DOSSIER_SORTIE [options...]
# GESTIONNAIRE : yum (EL7), dnf (EL8 à EL10) ou dnf5 (Fedora 41 et suivantes)
# ex. dans un conteneur : bash /src/tests/real-system.sh simulation EL9 dnf /out
```

Il échoue si le code retour n'est ni 0 ni 2, si le système ou le gestionnaire détecté n'est pas celui attendu, si la sortie contient une erreur bash, ou si le script déclare absent un dépôt que yum / dnf connaît. Il écrit le journal complet et un résumé Markdown dans `DOSSIER_SORTIE`.

Pour le lancer soi-même avec Docker ou Podman, depuis la racine du dépôt :

```bash
docker run --rm -v "$PWD:/src:ro" -v /tmp/out:/out almalinux:9 bash /src/tests/real-system.sh simulation EL9 dnf /out
```

## ConfigDEB.sh (Debian, Ubuntu)

- `run-tests-deb.sh` : banc simulé, même principe (fausses commandes dans `stubs-deb/`). Variables propres : `TODAY` (date simulée, pour les fins de support), `GONE` (morceaux d'URL à déclarer introuvables), `PRO=on` (machine rattachée à Ubuntu Pro), `APT_PROXY` (proxy déjà enregistré), `INSTALLED`, `AUTOUPD`, `VIRT`, `CONTAINER`.
- `../outils/commun.sh --verifier` : copies du code commun à jour dans les quatre scripts Linux.
- `real-deb.sh` : simulation, installation réelle puis relance dans un conteneur jetable :

```bash
docker run --rm -v "$PWD:/src:ro" -v /tmp/out:/out debian:13 bash /src/tests/real-deb.sh "Debian 13" /out
```

## ConfigSUSE.sh (SUSE, openSUSE)

- `run-tests-suse.sh` : banc simulé (fausses commandes dans `stubs-suse/`). Variables propres : `TODAY`, `GONE`, `SCC_FILE` (machine enregistrée si le fichier n'est pas vide), `ROOT_OPTS` (options de montage de la racine, `ro` = système immuable), `AUTOUPD`, `VIRT`, `CONTAINER`.
- `real-suse.sh` : simulation, installation réelle, relance et programme de mise à jour quotidienne :

```bash
docker run --rm -v "$PWD:/src:ro" -v /tmp/out:/out registry.opensuse.org/opensuse/leap:16.1 bash /src/tests/real-suse.sh "Leap 16.1" /out
```

## ConfigBSD.sh (FreeBSD, OpenBSD, NetBSD)

- `run-tests-bsd.sh` : banc simulé, dans dash et busybox ash, et dans mksh ou oksh pour OpenBSD. Une seule fausse commande (`stubs-bsd/commande`) joue tous les outils. Réglages : `FAKE_OS`, `FAKE_REL`, `FAKE_ARCH`, `FAKE_VM`, `FAKE_NET` (`direct`, `proxy`, `non`), `FAKE_PKGBASE`, `FAKE_JAIL`, `FAKE_ZFS`, `FAKE_SSH`, et `MARKS` (racine des fichiers témoins).
- `real-bsd.sh avant|proxy|apres` : **installation réelle**, dans une machine virtuelle jetable seulement. Lancé par `real-bsd.yml`, qui pilote la machine par SSH : si le pare-feu coupait la session, l'essai échouerait. Aucun avertissement n'est admis.

## Modèles de conteneurs

`conteneurs.sh alpine|debian|ubi` construit le modèle, le démarre avec toutes les restrictions et contrôle compte, santé, réponse et arrêt.
