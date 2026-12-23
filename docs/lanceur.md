# ConfigLinux.sh – le lanceur

Point d'entrée unique sur Linux ; les BSD ont [leur propre script](configbsd.md). Il ne modifie rien lui-même : il choisit, vérifie et lance le script adapté, qui fait le travail.

## Ce qu'il fait, dans l'ordre

1. **Se protège** : relance de bash en mode privilégié, environnement nettoyé, refus d'être lu depuis un tube (`curl | bash`).
2. **Reconnaît le système** avec `/etc/os-release`, lu sans jamais être exécuté.
3. **Prépare le réseau** : test de l'accès direct, sinon proxy avec ou sans identifiant.
4. **Obtient le script** : celui placé à côté de lui, sinon la version figée sur GitHub.
5. **Vérifie son empreinte** SHA-256 sur une copie privée. Au moindre écart : arrêt, code 3.
6. **Lance cette copie** en lui transmettant vos options et le proxy, puis rend son code retour.

Les détails (version exacte, support, systèmes immuables) sont contrôlés par le script lancé.

## Options

| Option | Rôle |
|---|---|
| `--check` | étapes 1 à 5 seulement : rien n'est lancé |
| `--offline` | n'accepte que le script placé à côté du lanceur |
| `--download` | télécharge, même si un script est présent à côté |
| `--ref RÉFÉRENCE` | autre étiquette, branche ou commit ; l'empreinte reste exigée |
| `--sha256 EMPREINTE` | empreinte à exiger à la place de celle du lanceur |
| `--script-help` | aide complète du script adapté |
| `--version` | versions et empreintes attendues |

`-i`, `-y`, `-n` et les options de proxy sont comprises par le lanceur **et** transmises. Toutes les autres sont transmises telles quelles.

## Proxy

| Situation | Que faire |
|---|---|
| Assistant | répondre aux questions ; le script lancé ne les repose pas |
| Sans question | `--proxy hôte:port`, et `--proxy-user NOM` si besoin |
| Mot de passe | variable `PROXY_PASS`, ou question masquée ; jamais en option |
| Proxy déjà réglé dans dnf, apt ou zypper | proposé d'office, et essayé par `--yes` si l'accès direct échoue |
| Proxy toujours identique | `DEFAULT_PROXY` en haut du lanceur (l'empreinte du lanceur change alors) |

`sudo` efface les variables `http_proxy`, `https_proxy` et `PROXY_PASS` de votre session. Pour transmettre le mot de passe sans question :

```bash
read -rs PROXY_PASS && export PROXY_PASS
sudo --preserve-env=PROXY_PASS bash ConfigLinux.sh --yes --proxy proxy.exemple.local:8080 --proxy-user NOM
```

**Certificat refusé** : le proxy déchiffre sans doute le trafic HTTPS. Installer d'abord le certificat racine de l'entreprise dans le système. Le contrôle des certificats n'est jamais désactivable.

Avec un proxy en `http://`, l'identifiant circule en clair entre la machine et le proxy : c'est une limite de ce protocole.

## Script modifié par vos soins

Changer une valeur dans `ConfigEL.sh`, `ConfigDEB.sh` ou `ConfigSUSE.sh` change son empreinte : le lanceur le refusera. C'est voulu. Pour utiliser votre version, après l'avoir relue :

```bash
sha256sum ConfigDEB.sh                                  # à noter
sudo bash ConfigLinux.sh --offline --sha256 EMPREINTE
```

Pour un usage durable, faire une copie du dépôt (fork) et lancer `outils/empreintes.sh`.

## Déployer sur un parc

1. Prendre une version publiée, la relire et la [valider sur machine virtuelle](validation-vm.md).
2. Contrôler son origine depuis un poste d'administration : `gh attestation verify ConfigLinux.sh --repo Piq21max/scriptEnterprise-Linux`.
3. Déposer le lanceur et les scripts sur un partage interne, avec leurs empreintes notées ailleurs que sur GitHub.
4. Lancer `sudo bash ConfigLinux.sh --offline --yes …` sur les machines.

## Traces

Chaque lancement, fin et refus est inscrit dans le journal du système : `journalctl -t configlinux`. Le mot de passe n'y figure jamais. Le script lancé tient son propre journal détaillé dans `/var/log/config*/`.

## En cas de refus (code 3)

| Message | Cause probable | Solution |
|---|---|---|
| Empreinte incorrecte | lanceur et script de versions différentes, script modifié, page d'erreur du proxy | reprendre les deux fichiers d'une même version |
| doit être enregistré dans un fichier | lancé par `curl \| bash` | télécharger, puis lancer |
| modifiable par tous | droits trop ouverts sur le lanceur | `chmod o-w ConfigLinux.sh` |
| retour à la ligne ou caractère de contrôle | mot de passe du proxy mal copié | le ressaisir |
