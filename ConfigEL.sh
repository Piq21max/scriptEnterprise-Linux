#!/usr/bin/env bash
# =============================================================================
#  ConfigEL.sh - Post-installation des distributions de la famille Red Hat
#  Version 8.8 - 12/2026                                     A exécuter en root
#  Dépôt   : https://github.com/Piq21max/scriptEnterprise-Linux  (licence MIT)
# -----------------------------------------------------------------------------
#  Systèmes pris en charge
#    - Fedora 22 et suivantes (dnf 4 jusqu'à la 40, dnf5 à partir de la 41)
#    - Enterprise Linux 7 à 10+ : RHEL, CentOS 7 / 8 / Stream, AlmaLinux, Rocky
#      Linux, Oracle Linux, Scientific Linux, Amazon Linux 2 et 2023, et tout dérivé
#      déclarant ID_LIKE=rhel, centos ou fedora dans /etc/os-release
#  Refusés (message explicite) : systèmes immuables (Silverblue, CoreOS, bootc),
#    Fedora < 22, EL6 et antérieurs, hyperviseurs (XCP-ng, XenServer, Virtuozzo, Qubes),
#    systèmes qui se disent proches de Red Hat mais ont leurs propres dépôts (Azure Linux,
#    Anolis, TencentOS...) ou leur propre interface d'administration (NethServer, ClearOS)
#  Fin de vie : les dépôts disparus des miroirs sont redirigés vers les archives
#    (CentOS 7, CentOS Linux 8, Stream 8 -> vault.centos.org ; Scientific Linux 7
#    -> répertoire « obsolete » ; EPEL 7 -> archives.fedoraproject.org).
#
#  Utilisation
#    ./ConfigEL.sh                  assistant : 7 étapes de questions, puis exécution
#    ./ConfigEL.sh --yes [options]  sans question (Ansible, ordonnanceur, kickstart)
#    ./ConfigEL.sh -n [...]         simulation : affiche les actions sans rien modifier
#                                   (possible sans root)
#    ./ConfigEL.sh --help           liste complète des options
#
#  Codes retour : 0 = OK | 1 = erreur bloquante | 2 = terminé avec avertissements
#                 130 = interrompu (Ctrl+C)
#  Journal      : /var/log/configel/configel-AAAAMMJJ-HHMMSS.log (mot de passe masqué)
#
#  Organisation du fichier
#     1. Configuration (valeurs à adapter)     9. Options de ligne de commande
#     2. Choix de l'utilisateur, état interne 10. Détection du système
#     3. Outils généraux                      11. Assistant interactif
#     4. Paquets, services, pare-feu          12. Applications complémentaires
#     5. Réseau et proxy                      13. Groupes et versions
#     6. Validation des saisies               14. Étapes d'exécution (do_*)
#     7. Questions de l'assistant             15. Bilan et redémarrage
#     8. Libellés et aide                     16. Programme principal
#
#  Principe
#    - Chaque réglage vaut « __unset__ » tant qu'il n'est pas choisi : une option
#      le fixe ; sinon l'assistant le demande ; sinon apply_defaults lui donne sa
#      valeur par défaut (mode --yes).
#    - Toute modification passe par run(), try() ou write_file(), qui respectent
#      la simulation (-n) et n'arrêtent jamais le script : run() et write_file()
#      transforment un échec en avertissement (listé dans le bilan, code 2) ;
#      try(), réservé aux étapes facultatives, le signale seulement.
#    - Le script est relançable : ce qui est déjà en place est détecté et sauté.
#    - Services, pare-feu, SELinux : chaque service installé est activé (systemd),
#      chaque console web est ouverte au pare-feu (firewalld), limitée au réseau
#      --admin-source s'il est donné ; SELinux n'est jamais assoupli, ses refus
#      survenus pendant l'exécution sont signalés dans le bilan.
#    - Mises à jour pilotées : maintenant (--upgrade full | security | minimal | sync
#      | none) et ensuite (--auto-updates check | download | security | all, avec
#      redémarrage et heure au choix).
#    - En machine virtuelle, les outils d'intégration de l'hyperviseur détecté sont
#      installés (agent QEMU, open-vm-tools, démons Hyper-V, Xen, VirtualBox).
#    - Compatible bash 4.2 (EL7) : pas de « set -u » ni de fonctionnalités récentes.
#    - Choix d'architecture documentés dans docs/adr/ (dépôt GitHub).
# =============================================================================
# shellcheck disable=SC2329  # fonctions appelées par leur nom : app_<clé>, valid_<type>, trap
set -o pipefail   # échec d'un tube = échec de la commande ; pas de « set -u » (bash 4.2 d'EL7)
umask 022         # droits prévisibles, même si root a un umask restrictif (clés et dépôts lisibles par apt, dnf)
PATH=$PATH:/usr/sbin:/sbin   # « su » sans tiret les oublie sur Debian

readonly SCRIPT_VERSION="8.8"   # pas « VERSION » : nom réservé par /etc/os-release

# ===================== 1. CONFIGURATION (valeurs à adapter) =================
# Valeurs proposées par défaut ; le reste se choisit dans l'assistant ou par option.
# Proxy et fichier PAC proposés par défaut : vides = aucun (renseigner si besoin,
# ex. DEFAULT_PROXY="http://proxy.exemple.local:8080")
DEFAULT_PROXY=""     # proposé par l'assistant ; utilisé par --yes si Internet ne répond pas en direct
DEFAULT_PAC=""       # PAC proposé pour l'interface graphique (GNOME, KDE)
DEFAULT_NO_PROXY="localhost,127.0.0.1,::1"
TEST_URL="https://dl.fedoraproject.org/pub/epel/"              # sert à tester l'accès Internet

# Modules Cockpit : ajouter cockpit-podman, cockpit-machines (tire libvirt)... si besoin
COCKPIT_PKGS=(cockpit cockpit-storaged cockpit-packagekit)
# Paquets communs supplémentaires, ex. (bash-completion vim-enhanced tmux git)
EXTRA_PKGS=()
# Codecs multimédia d'Enterprise Linux (AppStream, EPEL, RPM Fusion) ; Fedora suit sa
# propre procédure (do_multimedia_fedora). Les paquets « -extras » n'existent que sur
# Fedora : absents des dépôts EL 8 à 10, vérifié par l'installation réelle en CI.
MULTIMEDIA_PKGS=(
  gstreamer1-plugins-base gstreamer1-plugins-good gstreamer1-plugins-bad-free
  gstreamer1-plugins-ugly-free gstreamer1-plugins-bad-freeworld
  gstreamer1-plugins-ugly gstreamer1-libav gstreamer1-plugin-mpg123 libdvdcss
)

# ===================== 2. CHOIX DE L'UTILISATEUR ============================
# « __unset__ » = pas encore choisi. Ordre de priorité : option de ligne de commande,
# puis réponse à l'assistant, puis valeur par défaut (apply_defaults).
readonly U="__unset__"
PROXY_URL=${PROXY_URL-$U}      # variables d'environnement acceptées : PROXY_URL,
PROXY_USER=${PROXY_USER-$U}    # PROXY_USER et PROXY_PASS (jamais le mot de passe
PROXY_PASS=${PROXY_PASS-}      # en option de ligne de commande : visible dans ps)
export -n PROXY_PASS           # secret non transmis aux programmes lancés
NO_PROXY_LIST=$U
PERSIST_PROXY=$U
PAC_URL=$U
PROFILE=$U            # desktop | server
FIRMWARE=$U           # no | check | apply
GUEST_TOOLS=$U        # auto = outils d'intégration de l'hyperviseur détecté | no
EXTRA_REPOS=$U
ENABLE_REMI=$U
ENABLE_MICROSOFT=$U
ENABLE_MULTIMEDIA=$U  # RPM Fusion + codecs
ENABLE_FLATPAK=$U
ENABLE_COCKPIT=$U
ADMIN_SOURCE=$U       # réseau autorisé pour les consoles web (Cockpit, Netdata, Grafana) ; vide = zone
UPGRADE_MODE=$U       # full | security | minimal | sync | none : mise à jour pendant l'exécution
UPGRADE_EXCLUDE=$U    # paquets tenus à l'écart de cette mise à jour (virgules, motifs acceptés)
AUTO_UPDATES=$U       # no | check | download | security | all : mises à jour automatiques ensuite
                      # (keep, interne : déjà actives et rien de demandé, on n'y touche pas)
AUTO_REBOOT=$U        # never | when-needed | when-changed (après une mise à jour automatique)
AUTO_TIME=$U          # HH:MM : heure fixe du minuteur ; vide = heure de la distribution
REBOOT=$U             # ask | no | yes
APPS=$U               # liste séparée par des virgules (voir APP_KEYS)
FEDORA_TARGET=$U      # Fedora : 0 = rester, next = version suivante, ou numéro (N+1 / N+2)
FEDORA_ERASE=$U       # 1 = --allowerasing si des paquets bloquent la mise à niveau
PKG_GROUPS=$U         # groupes de paquets (identifiants séparés par des virgules ; ^id = environnement)
FLATPAKS=$U           # applications Flathub (identifiants ou alias, séparés par des virgules)
PHP_VER=$U            # versions choisies (vide = celle de la distribution)
NODE_VER=$U
PG_VER=$U
JAVA_VERS=$U
PYTHON_VERS=$U
KERNEL_FLAVOR=$U      # lt | ml (ELRepo, EL8-10) | vide
MODULES=$U            # flux de modules nom:flux,...
USER_PKGS=$U          # paquets supplémentaires, version possible (nginx,git-2.43*)
LOCK_PKGS=$U          # paquets à figer (versionlock)
KERNELS_KEEP=$U       # installonly_limit
INTERACTIVE=$U
DRY_RUN=0

# ------------------------------ État interne ---------------------------------
# OS_RELEASE, OSTREE_FLAG, SYSFS_PCI, SYSFS_DMI, CONTAINER_FLAGS et PM_CONF_FILES
# peuvent être surchargés par l'environnement pour tester le script en simulant un autre système.
readonly SCRIPT_NAME=${0##*/}
readonly OS_RELEASE=${OS_RELEASE:-/etc/os-release}
readonly OSTREE_FLAG=${OSTREE_FLAG:-/run/ostree-booted}
readonly SYSFS_PCI=${SYSFS_PCI:-/sys/bus/pci/devices}
readonly SYSFS_DMI=${SYSFS_DMI:-/sys/class/dmi/id}      # fabricant et modèle (hyperviseur)
readonly CONTAINER_FLAGS=${CONTAINER_FLAGS:-/run/.containerenv:/.dockerenv}   # témoins d'un conteneur
readonly PM_CONF_FILES=${PM_CONF_FILES:-/etc/dnf/dnf.conf:/etc/yum.conf}   # proxy déjà enregistré
readonly MS_KEY=https://packages.microsoft.com/keys/microsoft.asc
readonly MS_KEY2=https://packages.microsoft.com/keys/microsoft-2025.asc     # RHEL 10, Fedora 43 et suivants
readonly EPEL_KEY=https://dl.fedoraproject.org/pub/epel/RPM-GPG-KEY-EPEL-   # suivi de la version d'EL
readonly REMI_KEY=https://rpms.remirepo.net/RPM-GPG-KEY-remi                # suivi d'une année, sauf EL7
readonly FUSION_KEY='https://rpmfusion.org/keys?action=AttachFile&do=get&target=RPM-GPG-KEY-rpmfusion'
readonly PGDG_KEY=https://download.postgresql.org/pub/repos/yum/keys/PGDG-RPM-GPG-KEY
readonly KEY_DIR=/etc/pki/rpm-gpg GPG_PKG=gnupg2
# Catalogue des applications et dépôts complémentaires (proposés selon le système)
readonly APP_KEYS=(chrome edge brave vscode intune office remmina vlc keepassxc nvidia
                   podman docker hashicorp grafana netdata gh elrepo admin reseau fail2ban)
# Applications Flatpak proposées (identifiant Flathub|libellé) ; tout autre identifiant est accepté
readonly FLATPAK_CATALOG=("com.slack.Slack|Slack" "us.zoom.Zoom|Zoom" "org.signal.Signal|Signal"
  "com.bitwarden.desktop|Bitwarden" "org.keepassxc.KeePassXC|KeePassXC" "com.spotify.Client|Spotify"
  "com.obsproject.Studio|OBS Studio" "com.getpostman.Postman|Postman"
  "io.dbeaver.DBeaverCommunity|DBeaver Community" "org.libreoffice.LibreOffice|LibreOffice")
LOG_DIR=/var/log/configel                 # /tmp/configel-UID en simulation sans root
LOCK_FILE=/run/configel.lock              # empêche deux exécutions simultanées
readonly CRB_RE='^([A-Za-z0-9]+[-_])*(crb|powertools|codeready[-_]builder)$'
WARNINGS=(); NOTICES=(); SM_PROXY=(); PMC=()
REBOOT_NEEDED=0; IS_VM=0; CRB_DONE=0; PROXY_SRC=""; START=$SECONDS
UPGRADE_READY=0; EDGE_DONE=0; EL=0; FEDORA_VER=0; REL=""; IS_STREAM=0   # REL = libellé : « EL9 » ou « Fedora 44 »
SL_OBSOLETE=0; PM_CONF=""
HYPERVISOR=""; IS_CONTAINER=0; SVC_DEFERRED=(); SVC_MANUAL=(); AUDIT_START=""   # virtualisation, services, SELinux
TMP_FILES=()                                    # fichiers temporaires, supprimés à la sortie
FW_STATE=""; FW_CMD=(); FW_ZONE=""; FW_LIVE=0; FW_CHANGED=0        # pare-feu (voir fw_init)
BOLD=""; NORM=""
if [[ -t 1 ]]; then BOLD=$'\e[1m'; NORM=$'\e[0m'; fi

# ============================ 3. OUTILS GÉNÉRAUX =============================
# info : message de suivi | warn : avertissement (code retour 2 en fin de script)
# die : arrêt immédiat (code 1) | step : titre d'étape | note : remarque reprise
# dans le bilan, sans effet sur le code retour. Tout est copié dans le journal.
info() { printf '%(%T)T [INFO]   %s\n' -1 "$*"; }
warn() { printf '%(%T)T [AVERT]  %s\n' -1 "$*" >&2; WARNINGS+=("$*"); }
die()  { printf '%(%T)T [ERREUR] %s\n' -1 "$*" >&2; exit 1; }
step() { printf '\n===== %s =====\n' "$*"; }
note() { NOTICES+=("$*"); }                 # remarque importante, sans effet sur le code retour
is_unset()  { [[ ${!1} == "$U" ]]; }                          # is_unset VAR : réglage pas encore choisi
installed() { rpm -q "$@" >/dev/null 2>&1; }                 # paquet(s) installé(s), nom exact
provided()  { rpm -q --whatprovides "$@" >/dev/null 2>&1; }  # capacité fournie par un paquet installé
# shown ARGS : texte d'une commande prêt à afficher, mot de passe du proxy masqué
# (option --proxypassword de subscription-manager, et partout ailleurs s'il fait au
# moins 4 caractères : plus court, le masquer déformerait le reste du texte).
shown() {
  local s="$*"
  if [[ -n $PROXY_PASS ]]; then
    s=${s//"--proxypassword=$PROXY_PASS"/--proxypassword=******}
    (( ${#PROXY_PASS} >= 4 )) && s=${s//"$PROXY_PASS"/******}
  fi
  printf '%s' "$s"
}

# Exécute une commande ; un échec devient un avertissement sans arrêter le script.
run() {
  if (( DRY_RUN )); then info "[simulation] $(shown "$@")"; return 0; fi
  "$@"; local rc=$?
  (( rc == 0 )) || warn "Échec (code $rc) : $(shown "$@")"
  return "$rc"
}
# Idem pour une étape facultative : un échec est seulement signalé.
try() {
  if (( DRY_RUN )); then info "[simulation] $(shown "$@")"; return 0; fi
  "$@"; local rc=$?
  (( rc == 0 )) || info "Non abouti (code $rc) : $(shown "$@")"
  return "$rc"
}
# write_file CHEMIN CONTENU [DROITS] : écrit un fichier ; respecte la simulation.
# L'original est gardé en .configel.bak lors de la première modification (une
# nouvelle exécution du script ne l'écrase pas).
write_file() {
  if (( DRY_RUN )); then info "[simulation] écriture de $1"; return 0; fi
  mkdir -p "$(dirname "$1")" || { warn "Impossible de créer $(dirname "$1")"; return 1; }
  if [[ ! -f $1 || $(<"$1") != "$(printf '%s' "$2")" ]]; then     # déjà identique : rien à écrire ni à garder
    [[ -f $1 && ! -e $1.configel.bak ]] && cp -p "$1" "$1.configel.bak"
    printf '%s\n' "$2" > "$1" || { warn "Impossible d'écrire $1"; return 1; }
  fi
  [[ -n $3 ]] && chmod "$3" "$1"
  return 0
}

# mktmp VAR : fichier temporaire (droits 600), supprimé à la sortie du script.
mktmp() { local f; f=$(mktemp) || return 1; TMP_FILES+=("$f"); printf -v "$1" '%s' "$f"; }
cleanup() { (( ${#TMP_FILES[@]} == 0 )) || rm -rf -- "${TMP_FILES[@]}"; }

# ======== 4. GESTIONNAIRE DE PAQUETS (yum / dnf 4 / dnf5), SERVICES, PARE-FEU ======
# Toutes les opérations sur les paquets et les dépôts passent par ces fonctions,
# qui masquent les différences de syntaxe entre yum (EL7, Amazon Linux 2),
# dnf 4 (EL8 à EL10, Fedora <= 40) et dnf5 (Fedora >= 41).
# « dnf » désigne dnf5 sur Fedora >= 41 : on regarde ce que la commande est vraiment.
dnf_is_5() {
  local d; d=$(command -v dnf 2>/dev/null) || return 1
  [[ $(readlink -f "$d") == */dnf5 ]]
}
# pm_init : choisit l'outil (PM = yum | dnf | dnf5), sa commande de base (PMC), son
# fichier de configuration (PM_CONF), ses options de tolérance (SKIP) et les
# paquets associés (outils, correctifs automatiques).
# skip_if_unavailable (pour les commandes du script seulement) : un dépôt tiers
# injoignable est ignoré au lieu de faire échouer toutes les installations suivantes.
pm_init() {
  if [[ $FAMILY == fedora ]] || (( EL >= 8 )); then
    if dnf_is_5; then
      PM=dnf5; PM_TOOLS=dnf5-plugins; AUTOSEC_PKG=dnf5-plugin-automatic; AUTOSEC_UNIT=dnf5-automatic.timer
      SKIP=(--skip-unavailable --skip-broken)
    else
      PM=dnf; PM_TOOLS=dnf-plugins-core; AUTOSEC_PKG=dnf-automatic; AUTOSEC_UNIT=dnf-automatic.timer
      SKIP=(--skip-broken)
    fi
    PMC=(dnf -y --setopt=skip_if_unavailable=True --setopt=localpkg_gpgcheck=1); PM_CONF=/etc/dnf/dnf.conf
  else
    PM=yum; PM_TOOLS=yum-utils; AUTOSEC_PKG=yum-cron; AUTOSEC_UNIT=yum-cron
    SKIP=(--skip-broken); PMC=(yum -y --setopt=skip_if_unavailable=1 --setopt=localpkg_gpgcheck=1); PM_CONF=/etc/yum.conf
  fi
}
yum_config_manager() { yum-config-manager "$@" >/dev/null; }      # yum-config-manager est très bavard
pm_save() {      # pm_save --setopt=clé=valeur... : enregistre des options principales
  local a=() o
  case $PM in
    dnf5) for o in "$@"; do a+=("${o#--setopt=}"); done; run dnf config-manager setopt "${a[@]}" ;;
    dnf)  run dnf config-manager --save "$@" ;;
    yum)  run yum_config_manager --save "$@" ;;
  esac
}
pm_enable() {    # pm_enable dépôt... : active des dépôts existants
  local a=() r on=""
  case $PM in
    dnf5)          # dnf5 note chaque réglage dans un fichier à part, même s'il ne change rien
      (( DRY_RUN )) || on=$(dnf -q repolist --enabled 2>/dev/null | awk '{ print $1 }')
      for r in "$@"; do grep -qxF -- "$r" <<<"$on" || a+=("$r.enabled=1"); done
      (( ${#a[@]} == 0 )) || run dnf config-manager setopt "${a[@]}" ;;
    dnf)  run dnf config-manager --set-enabled "$@" ;;
    yum)  run yum_config_manager --enable "$@" ;;
  esac
}
pm_disable() {   # pm_disable dépôt... : désactive des dépôts (le fichier .repo est gardé)
  local a=() r
  case $PM in
    dnf5) for r in "$@"; do a+=("$r.enabled=0"); done; run dnf config-manager setopt "${a[@]}" ;;
    dnf)  run dnf config-manager --set-disabled "$@" ;;
    yum)  run yum_config_manager --disable "$@" ;;
  esac
}
# repo_ids_in FICHIER : identifiants des dépôts actifs déclarés dans un fichier .repo.
repo_ids_in() {
  [[ -r $1 ]] || return 0
  awk '/^[[:space:]]*\[/ { if (id != "" && on) print id; id = $0; gsub(/^[[:space:]]*\[|\][[:space:]]*$/, "", id); on = 1; next }
       /^[[:space:]]*enabled[[:space:]]*=/ { v = $0; sub(/^[^=]*=[[:space:]]*/, "", v); on = (v ~ /^(1|[Tt]rue|[Yy]es)/) }
       END { if (id != "" && on) print id }' "$1"
}
# repo_check DÉPÔT... : vérifie qu'un dépôt tiers qui vient d'être ajouté répond. Un
# dépôt injoignable (version pas encore ou plus publiée par l'éditeur) est désactivé :
# laissé actif, il ferait échouer les prochaines commandes dnf / yum du système.
repo_check() {
  (( DRY_RUN )) && return 0
  local r bad=() one out cause=""
  for r in "$@"; do
    one=(--setopt="$r.skip_if_unavailable=False")       # prime sur l'option générale de PMC
    if [[ $PM == dnf5 ]]; then one+=(--repo="$r"); else one+=(--disablerepo='*' --enablerepo="$r"); fi
    if ! out=$("${PMC[@]}" -q "${one[@]}" makecache 2>&1) &&
       ! { sleep 5; out=$("${PMC[@]}" -q "${one[@]}" makecache 2>&1); }; then   # 2e essai : panne passagère
      bad+=("$r")
      # Première ligne explicite du message d'erreur (404, certificat, signature...)
      [[ -n $cause ]] || cause=$(grep -m1 -iE 'curl|status code|[0-9]{3}|gpg|signature|key|certificate|error' <<<"$out" | cut -c1-200)
    fi
  done
  (( ${#bad[@]} )) || return 0
  local again
  case $PM in
    dnf5) again="dnf config-manager setopt ${bad[*]/%/.enabled=1}" ;;
    dnf)  again="dnf config-manager --set-enabled ${bad[*]}" ;;
    yum)  again="yum-config-manager --enable ${bad[*]}" ;;
  esac
  warn "Dépôt injoignable pour $REL, désactivé : ${bad[*]} (panne ou version pas publiée par l'éditeur ; le réactiver ensuite : $again)${cause:+. Cause : $cause}"
  pm_disable "${bad[@]}"
  return 1
}
# pm_available NOM : vrai si le paquet est proposé par un dépôt actif (lecture seule).
pm_available() {
  if [[ $PM == yum ]]; then "${PMC[@]}" -q list available "$1" >/dev/null 2>&1
  else "${PMC[@]}" -q list --available "$1" >/dev/null 2>&1; fi
}
# pm_needs_restart : 0 = rien à faire, 1 = redémarrage nécessaire (noyau, glibc...).
# needs-restarting est fourni par PM_TOOLS : s'il manque, aucune conclusion.
# dnf5 accepte encore -r (sans effet) : son comportement par défaut est celui-là.
pm_needs_restart() {
  installed "$PM_TOOLS" || return 0
  if [[ $PM == yum ]]; then needs-restarting -r >/dev/null 2>&1; else dnf needs-restarting -r >/dev/null 2>&1; fi
}
# pkg_install PAQUET|@GROUPE... : une seule transaction ; les paquets absents des
# dépôts sont ignorés puis listés. Renvoie 1 si quelque chose n'a pas pu être installé.
pkg_install() {
  local p rc=0 missing=()
  # Un échec complet vient souvent d'un miroir passagèrement en défaut : un seul
  # nouvel essai, avec des métadonnées rafraîchies.
  if ! try "${PMC[@]}" install "${SKIP[@]}" "$@"; then
    if [[ $PM == yum ]]; then try yum -q clean expire-cache; run "${PMC[@]}" install "${SKIP[@]}" "$@" || rc=1
    else run "${PMC[@]}" --refresh install "${SKIP[@]}" "$@" || rc=1; fi
  fi
  (( DRY_RUN )) && return 0
  for p in "$@"; do
    [[ $p == -* || $p == *[/*@]* ]] && continue      # options, URL, motifs et groupes : non vérifiables
    installed "$p" || provided "$p" || missing+=("$p")   # nom, nom-version ou capacité
  done
  if (( ${#missing[@]} )); then info "Indisponibles pour $REL (ignorés) : ${missing[*]}"; rc=1; fi
  return "$rc"
}
# swap_pkg ANCIEN NOUVEAU : remplace un paquet seulement si c'est utile et possible
# (noms exacts : une capacité fournie ne suffit pas, cf. ffmpeg-free / ffmpeg).
swap_pkg() {
  if (( ! DRY_RUN )); then
    installed "$1" || { info "$1 absent : remplacement par $2 inutile."; return 0; }
    installed "$2" && { info "Déjà présent : $2"; return 0; }
    pm_available "$2" || { info "$2 indisponible : $1 conservé."; return 0; }
  fi
  run "${PMC[@]}" swap "$1" "$2" --allowerasing
}
# ini_set FICHIER SECTION CLÉ VALEUR : modifie la clé là où elle se trouve, sinon
# l'ajoute dans la section (crée le fichier si besoin). La clé est supposée unique
# dans le fichier, ce qui est le cas de celles modifiées ici.
ini_set() {
  local f=$1 s=$2 k=$3 v=$4
  if (( DRY_RUN )); then info "[simulation] $f : [$s] $k = $v"; return 0; fi
  [[ -f $f ]] || printf '[%s]\n' "$s" > "$f" || { warn "Impossible de créer $f"; return 1; }
  if grep -q "^[[:space:]]*${k}[[:space:]]*=" "$f"; then
    sed -i "s|^[[:space:]]*${k}[[:space:]]*=.*|$k = $v|" "$f"
  elif grep -q "^\[$s\]" "$f"; then
    sed -i "/^\[$s\]/a $k = $v" "$f"
  else
    printf '\n[%s]\n%s = %s\n' "$s" "$k" "$v" >> "$f"
  fi || { warn "Impossible de modifier $f ([$s] $k = $v)"; return 1; }
}
# has_gpu 0x10de : une carte graphique (classe PCI 0x03) de ce fabricant est-elle présente ?
has_gpu() {
  local d v c
  for d in "$SYSFS_PCI"/*; do
    [[ -r $d/vendor && -r $d/class ]] || continue
    read -r v < "$d/vendor"; read -r c < "$d/class"
    [[ $v == "$1" && $c == 0x03* ]] && return 0
  done
  return 1
}
# ---- Clés de signature des éditeurs --------------------------------------------
# key_prints URL : empreintes des clés acceptées à cette adresse. Toute autre clé est
# refusée : un site d'éditeur piraté, ou un proxy qui ouvre le HTTPS, ne peut pas faire
# installer un paquet falsifié. Chaque empreinte vient de deux sources (ADR-013) ;
# outils/cles.sh signale leurs changements.
key_prints() {
  case $1 in
    https://packages.microsoft.com/keys/microsoft.asc) echo BC528686B50D79E339D3721CEB3E94ADBE1229CF ;;
    https://packages.microsoft.com/keys/microsoft-2025.asc) echo AA86F75E427A19DD33346403EE4D7792F748182B ;;
    https://dl.google.com/linux/linux_signing_key.pub) echo EB4C1BFD4F042F6DDDCCEC917721F63BD38B4796 ;;
    https://download.docker.com/linux/centos/gpg|https://download.docker.com/linux/rhel/gpg|https://download.docker.com/linux/fedora/gpg)
      echo 060A61C51B558A7F742B77AAC52FEB6B621E9F35 ;;
    https://download.docker.com/linux/debian/gpg|https://download.docker.com/linux/ubuntu/gpg)
      echo 9DC858229FC7DD38854AE2D88D81803C0EBFCD88 ;;
    https://rpm.releases.hashicorp.com/gpg|https://apt.releases.hashicorp.com/gpg)
      echo D55C0D1AC78A8D8126CB631CFC9CA96ACA026560 ;;
    https://cli.github.com/packages/githubcli-archive-keyring.asc|https://cli.github.com/packages/githubcli-archive-keyring.gpg)
      echo 2C6106201985B60E6C7AC87323F3D4EA75716059 7F38BBB59D064DBCB3D84D725612B36462313325 ;;
    https://rpm.grafana.com/gpg.key|https://apt.grafana.com/gpg.key) echo B53AE77BADB630A683046005963FA27710458545 ;;
    https://repository.netdata.cloud/netdatabot.gpg.key) echo 6E155DC153906B73765A74A99DD4A74CECFA8F4F ;;
    https://brave-browser-rpm-release.s3.brave.com/brave-core.asc|https://brave-browser-apt-release.s3.brave.com/brave-browser-archive-keyring.gpg)
      echo DBF1A116C220B8C7164F98230686B78420038257 47D32A74E9A9E013A4B4926C68D513D36A73CD96 B2A3DCA350E67256740DF904DE4EC67BE4B0DCA0 ;;
    https://packages.adoptium.net/artifactory/api/gpg/key/public) echo 3B04D753C9050D9A5D343F39843C48A565F8F04B ;;
    https://dl.fedoraproject.org/pub/epel/RPM-GPG-KEY-EPEL-7) echo 91E97D7C4A5E96F17F3E888F6A2FAEA2352C64E5 ;;
    https://dl.fedoraproject.org/pub/epel/RPM-GPG-KEY-EPEL-8) echo 94E279EB8D8F25B21810ADF121EA45AB2F86D6A1 ;;
    https://dl.fedoraproject.org/pub/epel/RPM-GPG-KEY-EPEL-9) echo FF8AD1344597106ECE813B918A3872BF3228467C ;;
    https://dl.fedoraproject.org/pub/epel/RPM-GPG-KEY-EPEL-10) echo 7D8D15CBFC4E62688591FB2633D98517E37ED158 ;;
    https://rpms.remirepo.net/RPM-GPG-KEY-remi) echo 1EE04CCE88A4AE4AA29A5DF5004E6F4700F97F56 ;;
    https://rpms.remirepo.net/RPM-GPG-KEY-remi2018) echo 6B38FEA7231F87F52B9CA9D8555097595F11735A ;;
    https://rpms.remirepo.net/RPM-GPG-KEY-remi2021) echo B1ABF71E14C9D74897E198A8B19527F1478F8947 ;;
    https://rpms.remirepo.net/RPM-GPG-KEY-remi2024) echo CF1DF0057CE85DFF5B2F2A37C2FD3B2C2A0948E4 ;;
    https://rpms.remirepo.net/RPM-GPG-KEY-remi2025) echo 83833E4687A4AA03B6AC94F2061566968F1F4B2D ;;
    https://rpms.remirepo.net/RPM-GPG-KEY-remi2026) echo 2E375FE24EDFF0F2E0D8E165ED5B58C5BEFA00E2 ;;
    'https://rpmfusion.org/keys?action=AttachFile&do=get&target=RPM-GPG-KEY-rpmfusion-free-el-7') echo DB9A9A57CAFD23DA3A88792F758B3D18F5CF6C1E ;;
    'https://rpmfusion.org/keys?action=AttachFile&do=get&target=RPM-GPG-KEY-rpmfusion-nonfree-el-7') echo C3FAF3A96B39858391EDD8D9C8F76DF1A3108F6C ;;
    'https://rpmfusion.org/keys?action=AttachFile&do=get&target=RPM-GPG-KEY-rpmfusion-free-el-8') echo 837935CD19E123AA7F8A8E69979F0C69158B3811 ;;
    'https://rpmfusion.org/keys?action=AttachFile&do=get&target=RPM-GPG-KEY-rpmfusion-nonfree-el-8') echo CF9FD59F61D6612146CDAC8E14B6792DBDDA8475 ;;
    'https://rpmfusion.org/keys?action=AttachFile&do=get&target=RPM-GPG-KEY-rpmfusion-free-el-9') echo EDC00FE7418C9DF7EF4991A47403EA33296458F3 ;;
    'https://rpmfusion.org/keys?action=AttachFile&do=get&target=RPM-GPG-KEY-rpmfusion-nonfree-el-9') echo BB24128A4BB3C3352C0B75A2E4174E6BAAB212EA ;;
    'https://rpmfusion.org/keys?action=AttachFile&do=get&target=RPM-GPG-KEY-rpmfusion-free-el-10') echo 5FC4AE73FC2B08B9DFE7EB990C8489D8DB85DDD7 ;;
    'https://rpmfusion.org/keys?action=AttachFile&do=get&target=RPM-GPG-KEY-rpmfusion-nonfree-el-10') echo 06DEE60AC32C1F081BD547DBF447105D1BC7B804 ;;
    'https://rpmfusion.org/keys?action=AttachFile&do=get&target=RPM-GPG-KEY-rpmfusion-free-fedora-2020') echo E9A491A3DE247814E7E067EAE06F8ECDD651FF2E ;;
    'https://rpmfusion.org/keys?action=AttachFile&do=get&target=RPM-GPG-KEY-rpmfusion-nonfree-fedora-2020') echo 79BDB88F9BBF73910FD4095B6A2AF96194843C65 ;;
    https://www.elrepo.org/RPM-GPG-KEY-elrepo.org) echo 96C0104F631547311E0BB1AE309BC305BAADAE52 ;;
    https://www.elrepo.org/RPM-GPG-KEY-v2-elrepo.org) echo B8A755874DA240C9DAC4E71551600989EAA31D4A ;;
    https://download.postgresql.org/pub/repos/yum/keys/PGDG-RPM-GPG-KEY-RHEL|https://download.postgresql.org/pub/repos/yum/keys/PGDG-RPM-GPG-KEY-Fedora)
      echo D4BF08AE67A0B4C7A1DBCCD240BCA2B408B40D20 ;;
    https://download.postgresql.org/pub/repos/yum/keys/PGDG-RPM-GPG-KEY-AARCH64-RHEL) echo B031F89FC983E98262906B6E177B343BB9738825 ;;
    https://www.postgresql.org/media/keys/ACCC4CF8.asc) echo B97B0AFCAA1A47F044F244A07FCC7D46ACCC4CF8 ;;
    https://packages.sury.org/php/apt.gpg) echo 15058500A0235D97F5D10063B188E2B695BD4743 ;;
    https://deb.nodesource.com/gpgkey/nodesource.gpg.key) echo 6F71F525282841EEDAF851B42F59B5F99B1BE0B4 ;;
    https://deb.freexian.com/extended-lts/archive-key.gpg) echo AB597C4F6F3380BD4B2BEBC2A07310D369055D5A ;;
    'https://keyserver.ubuntu.com/pks/lookup?op=get&options=mr&search=0xB8DC7E53946656EFBCE4C1DD71DAEAAB4AD4CAB6') echo B8DC7E53946656EFBCE4C1DD71DAEAAB4AD4CAB6 ;;
    'https://keyserver.ubuntu.com/pks/lookup?op=get&options=mr&search=0xF23C5A6CF475977595C89F51BA6932366A755776') echo F23C5A6CF475977595C89F51BA6932366A755776 ;;
    https://ftp.gwdg.de/pub/linux/misc/packman/suse/*/Essentials/repodata/repomd.xml.key) echo F8875B880D518B6B8C530D1345A1D0671ABD1AFB ;;
    https://dl.flathub.org/repo/flathub.flatpakrepo) echo 6E5C05D979C76DAF93C081354184DD4D907A7CAE ;;
  esac
}
# key_read FICHIER DOSSIER : « empreinte état » de chaque clé principale, lue dans un trousseau provisoire.
key_read() {
  gpg --batch --quiet --homedir "$2" --import "$1" >/dev/null 2>&1
  gpg --batch --homedir "$2" --with-colons --fingerprint 2>/dev/null |
    awk -F: '$1 == "pub" { v = $2; p = 1 } $1 == "fpr" && p { print $10, (v ~ /^[er]/ ? "expirée" : "valable"); p = 0 }'
}
# key_verify FICHIER URL SORTIE [--armor] : une seule clé inconnue fait tout refuser. SORTIE
# reçoit les clés relues par gpg, jamais le fichier d'origine : il pourrait contenir en plus
# une clé que gpg ne sait pas lire mais que rpm accepterait. Clés expirées : laissées de côté.
key_verify() {
  local want h f etat n=0 rc=0
  want=" $(key_prints "$2") "
  [[ $want != "  " ]] || { warn "Clé refusée : $2 n'est pas dans la liste des clés connues."; return 1; }
  command -v gpg >/dev/null 2>&1 || { warn "Clé refusée : gpg est absent, contrôle impossible ($2)."; return 1; }
  h=$(mktemp -d) || return 1
  chmod 700 "$h"; : > "$3"
  while read -r f etat; do
    if [[ $want != *" $f "* ]]; then
      warn "Clé refusée : empreinte $f inconnue ($2). Fichier falsifié, ou nouvelle clé de l'éditeur : voir s'il existe une version plus récente de ce script."
      rc=1; break
    fi
    [[ $etat == valable ]] || continue
    # shellcheck disable=SC2086  # $4 : --armor ou rien
    gpg --batch --homedir "$h" $4 --export "$f" >> "$3" 2>/dev/null && n=$((n + 1))
  done < <(key_read "$1" "$h")
  rm -rf -- "$h"
  if (( rc == 0 && n == 0 )); then warn "Clé refusée : aucune clé valable à cette adresse ($2)."; rc=1; fi
  (( rc == 0 )) || : > "$3"
  return "$rc"
}
# key_fetch URL SORTIE [--armor] : télécharge une clé (HTTPS seulement), puis la contrôle.
key_fetch() {
  local t; mktmp t || return 1
  curl -q -fsSL --proto '=https' --proto-redir '=https' --retry 3 --max-time 60 -o "$t" "$1" || { warn "Clé introuvable : $1"; return 1; }
  key_verify "$t" "$1" "$2" "$3"
}
# rpm_import FICHIER : la base rpm peut être verrouillée un instant par une autre commande.
rpm_import() {
  local i
  for i in 1 2 3; do rpm --import "$1" 2>/dev/null && return 0; sleep 4; done
  run rpm --import "$1"
}
# import_key URL... : clés contrôlées, puis ajoutées au trousseau rpm.
import_key() {
  local u k
  for u in "$@"; do
    if (( DRY_RUN )); then info "[simulation] clé contrôlée puis importée : $u"; continue; fi
    command -v gpg >/dev/null 2>&1 || pkg_install "$GPG_PKG"
    mktmp k && key_fetch "$u" "$k" --armor && rpm_import "$k" || return 1
  done
}
# flathub_add : dépôt Flathub, après contrôle de la clé contenue dans son fichier.
flathub_add() {
  local u=https://dl.flathub.org/repo/flathub.flatpakrepo t k v
  if (( DRY_RUN )); then run flatpak remote-add --if-not-exists flathub "$u"; return 0; fi
  mktmp t && mktmp k && mktmp v || return 1
  curl -q -fsSL --proto '=https' --proto-redir '=https' --retry 3 --max-time 60 -o "$t" "$u" || { warn "Flathub inaccessible : $u"; return 1; }
  sed -n 's/^GPGKey=//p' "$t" | base64 -d > "$k" 2>/dev/null
  key_verify "$k" "$u" "$v" && run flatpak remote-add --if-not-exists --from flathub "$t"
}
# repo_key IDENTIFIANT URL : clé d'un dépôt ajouté par ce script. Pendant cette exécution, dnf
# ne lit que la copie contrôlée ; l'adresse de l'éditeur reste dans le fichier du dépôt, pour
# que ses changements de clé ne bloquent pas plus tard les mises à jour du système entier.
repo_key() {
  local f="$KEY_DIR/RPM-GPG-KEY-configel-$1"
  if (( DRY_RUN )); then info "[simulation] clé contrôlée puis importée : $2"; return 0; fi
  if [[ ! -s $f ]]; then                             # déjà contrôlée par une exécution précédente
    command -v gpg >/dev/null 2>&1 || pkg_install "$GPG_PKG"
    local k; mktmp k && key_fetch "$2" "$k" --armor || return 1
    mkdir -p "$KEY_DIR" && install -m 644 "$k" "$f" && rpm_import "$f" || return 1
  fi
  PMC+=("--setopt=$1.gpgkey=file://$f")
}
# Installe un paquet de définition de dépôt seulement s'il manque, puis vérifie
# que les dépôts actifs qu'il déclare répondent (repo_check).
# ensure_release "<paquet(s) à vérifier>" "<clés à importer avant>" <arguments de install...>
# Les clés sont nécessaires pour un paquet donné par adresse : PMC contient
# localpkg_gpgcheck=1, sans quoi dnf installerait un tel paquet sans contrôler sa signature.
ensure_release() {
  local check=$1 keys=$2; shift 2
  # shellcheck disable=SC2086  # découpage voulu : plusieurs noms possibles
  if installed $check; then info "Déjà présent : $check"; return 0; fi
  # shellcheck disable=SC2086  # découpage voulu : plusieurs adresses
  [[ -z $keys ]] || import_key $keys || return 1
  run "${PMC[@]}" install "$@" || return 1
  # shellcheck disable=SC2086
  release_check $check
}
# release_check PAQUET... : vérifie les dépôts actifs déclarés par ces paquets.
release_check() {
  (( DRY_RUN )) && return 0
  local p f ids=()
  for p in "$@"; do
    while read -r f; do
      [[ $f == *.repo ]] && mapfile -t -O "${#ids[@]}" ids < <(repo_ids_in "$f")
    done < <(rpm -ql "$p" 2>/dev/null)
  done
  (( ${#ids[@]} == 0 )) || repo_check "${ids[@]}"
  return 0
}
# known_repos : identifiants de tous les dépôts définis (actifs ou non), dans tous les
# dossiers lus par dnf / yum. Depuis Fedora 45, les dépôts de la distribution sont
# dans /usr/share/dnf5/repos.d et /etc/yum.repos.d est vide.
readonly REPO_DIRS=(/etc/yum.repos.d /etc/distro.repos.d /usr/share/dnf5/repos.d)
known_repos() {
  local d
  for d in "${REPO_DIRS[@]}"; do
    [[ -d $d ]] && sed -n 's/^[[:space:]]*\[\([^]]*\)\][[:space:]]*$/\1/p' "$d"/*.repo 2>/dev/null
  done
  return 0
}
# enable_repos DÉPÔT... : active en un seul appel ceux des dépôts demandés qui
# existent sur cette machine ; les autres sont listés et ignorés.
enable_repos() {
  local r known wanted=() absent=()
  known=$(known_repos)
  for r in "$@"; do
    if grep -qxF -- "$r" <<<"$known"; then wanted+=("$r"); else absent+=("$r"); fi
  done
  (( ${#absent[@]} == 0 )) || info "Dépôts inexistants ici (ignorés) : ${absent[*]}"
  (( ${#wanted[@]} == 0 )) || pm_enable "${wanted[@]}"
}
sm_enable() {   # sm_enable run|try dépôt... : active des dépôts Red Hat (abonnement requis)
  local mode=$1 a=() r; shift
  for r in "$@"; do a+=(--enable "$r"); done
  "$mode" subscription-manager repos "${SM_PROXY[@]}" "${a[@]}"
}

# ---- Services (systemd), pare-feu (firewalld) et SELinux ---------------------
# Le script peut tourner sans systemd actif (chroot, %post de kickstart, conteneur) :
# les services sont alors seulement activés (démarrage au prochain boot) et le
# pare-feu est réglé hors ligne (firewall-offline-cmd).
# SELinux : aucun booléen, aucun module ni mode n'est modifié. Les fichiers sont
# écrits en place (jamais déplacés depuis /tmp) et gardent donc le contexte prévu
# pour leur dossier ; les refus (AVC) survenus pendant l'exécution sont comptés
# dans le bilan (do_checks).
systemd_running() { [[ -d /run/systemd/system ]]; }

# svc_enable UNITÉ... : active au démarrage et démarre tout de suite si systemd tourne.
svc_enable() {
  if (( ! DRY_RUN )) && ! command -v systemctl >/dev/null 2>&1; then
    SVC_MANUAL+=("$@"); return 0                 # signalés une seule fois dans le bilan
  fi
  if (( DRY_RUN )) || systemd_running; then run systemctl enable --now "$@"
  else run systemctl enable "$@" && SVC_DEFERRED+=("$@"); fi
}
# svc_disable UNITÉ... : arrête et désactive (désactive seulement sans systemd actif).
svc_disable() {
  if (( DRY_RUN )) || systemd_running; then run systemctl disable --now "$@"
  else run systemctl disable "$@"; fi
}
# svc_start UNITÉ... : démarre des services « statiques » (lancés par udev au démarrage,
# comme les agents QEMU et Hyper-V) : rien à activer, seulement à démarrer maintenant.
svc_start() {
  local u
  if (( DRY_RUN )) || systemd_running; then for u in "$@"; do try systemctl start "$u"; done; fi
  return 0
}

# fw_init : choisit, une seule fois, la commande du pare-feu : firewall-cmd --permanent
# si firewalld tourne, firewall-offline-cmd s'il est installé mais arrêté, rien sinon.
fw_init() {
  [[ -n $FW_STATE ]] && return 0
  if systemctl is-active -q firewalld 2>/dev/null; then
    FW_STATE=online; FW_LIVE=1; FW_CMD=(firewall-cmd --permanent)
    FW_ZONE=$(firewall-cmd --get-default-zone 2>/dev/null)
  elif command -v firewall-offline-cmd >/dev/null 2>&1; then
    FW_STATE=offline; FW_CMD=(firewall-offline-cmd)
    FW_ZONE=$(firewall-offline-cmd --get-default-zone 2>/dev/null)
    info "firewalld arrêté : règles écrites hors ligne, actives à son prochain démarrage."
  else
    FW_STATE=none
  fi
  FW_ZONE=${FW_ZONE:-public}
  if [[ $FW_ZONE == FedoraWorkstation && -n $ADMIN_SOURCE ]]; then
    note "Zone FedoraWorkstation : les ports 1025-65535 y sont déjà ouverts ; la limitation à $ADMIN_SOURCE ne vaut que pour les ports inférieurs (Cockpit) tant que cette zone reste par défaut."
  fi
}
# fw_open LIBELLÉ SERVICE|PORT/PROTO : ouvre un accès dans la zone par défaut, limité à
# ADMIN_SOURCE s'il est défini (règle riche ; l'accès large éventuel est alors retiré).
fw_open() {
  local label=$1 what=$2 elem add rm fam=ipv4
  fw_init
  if [[ $FW_STATE == none ]]; then info "Pas de pare-feu firewalld : $label n'est pas filtré."; return 0; fi
  if [[ $what == */* ]]; then
    elem="port port=\"${what%/*}\" protocol=\"${what#*/}\""; add=(--add-port="$what"); rm=(--remove-port="$what")
  else
    elem="service name=\"$what\""; add=(--add-service="$what"); rm=(--remove-service="$what")
  fi
  if [[ -n $ADMIN_SOURCE ]]; then
    [[ $ADMIN_SOURCE == *:* ]] && fam=ipv6
    try "${FW_CMD[@]}" --zone="$FW_ZONE" "${rm[@]}"
    run "${FW_CMD[@]}" --zone="$FW_ZONE" \
      --add-rich-rule="rule family=\"$fam\" source address=\"$ADMIN_SOURCE\" $elem accept"
    info "$label : accessible depuis $ADMIN_SOURCE seulement (zone $FW_ZONE)."
  else
    run "${FW_CMD[@]}" --zone="$FW_ZONE" "${add[@]}"
    info "$label : ouvert à toute la zone $FW_ZONE (--admin-source pour restreindre)."
  fi
  FW_CHANGED=1
}
# fw_apply : recharge firewalld si des règles permanentes viennent d'être ajoutées.
fw_apply() {
  if (( FW_CHANGED && FW_LIVE )); then run firewall-cmd --reload; fi
  FW_CHANGED=0
}

# =========================== 5. RÉSEAU ET PROXY ==============================
# urlencode TEXTE : encode un identifiant ou un mot de passe pour une URL de proxy
# (octet par octet, accents compris).
urlencode() {
  local LC_ALL=C s=$1 i c n out=""
  for (( i = 0; i < ${#s}; i++ )); do
    c=${s:i:1}
    case $c in
      [A-Za-z0-9._~-]) out+=$c ;;
      *) printf -v n '%d' "'$c"; printf -v c '%%%02X' $(( n & 255 )); out+=$c ;;
    esac
  done
  printf '%s' "$out"
}
# cfg_escape TEXTE : échappe \\ et " pour un fichier de configuration curl (-K)
cfg_escape() {          # valeur entre guillemets pour « curl -K » ; un retour à la ligne y ajouterait une option
  local s=${1//\\/\\\\}
  s=${s//\"/\\\"}; s=${s//$'\n'/\\n}; printf '%s' "${s//$'\r'/\\r}"
}
# norm_proxy URL : ajoute http:// si besoin et retire la barre oblique finale
norm_proxy() { local u=$1; [[ $u == *://* ]] || u="http://$u"; printf '%s' "${u%/}"; }
# proxy_hostport : « hôte:port » du proxy choisi, sans schéma
proxy_hostport() { local h=${PROXY_URL#*://}; printf '%s' "${h%/}"; }
# http_code URL [PROXY] : affiche le code HTTP obtenu (000 si injoignable) ; en direct
# si aucun proxy n'est donné. Les identifiants passent par l'entrée de curl, pas par ps.
# Délai : 8 s, modifiable par la variable d'environnement NET_TIMEOUT.
http_code() {
  local args=(-q -s -o /dev/null -w '%{http_code}' --max-time "${NET_TIMEOUT:-8}")
  command -v curl >/dev/null 2>&1 || { echo 000; return; }
  if [[ -z $2 || $2 == "$U" ]]; then args+=(--noproxy '*'); else args+=(--proxy "$2"); fi
  if [[ -n $2 && $2 != "$U" && -n $PROXY_USER && $PROXY_USER != "$U" ]]; then   # identifiants via stdin, pas dans ps
    printf 'proxy-user = "%s"\n' "$(cfg_escape "$PROXY_USER:$PROXY_PASS")" | curl "${args[@]}" -K - "$1" 2>/dev/null
  else
    curl "${args[@]}" "$1" 2>/dev/null
  fi
}
# net_test [PROXY] : vrai si TEST_URL répond (accès Internet)
net_test() { local c; c=$(http_code "$TEST_URL" "$1"); [[ $c == [23]* ]]; }
# fedora_state N : 0 = Fedora N publiée, 1 = pas encore publiée, 2 = vérification impossible
fedora_state() {
  local c
  c=$(http_code "https://dl.fedoraproject.org/pub/fedora/linux/releases/$1/Everything/$ARCH/os/repodata/repomd.xml" "$PROXY_URL")
  case $c in [23]*) return 0 ;; 404) return 1 ;; *) return 2 ;; esac
}
# saved_proxy : proxy enregistré dans la configuration de dnf / yum (vide si aucun).
saved_proxy() {
  local p files
  IFS=: read -r -a files <<<"$PM_CONF_FILES"
  p=$(sed -n 's/^[[:space:]]*proxy[[:space:]]*=[[:space:]]*//p' "${files[@]}" 2>/dev/null | head -n 1)
  [[ $p == _none_ ]] && p=""
  printf '%s' "$p"
}
# hide_cred URL : URL affichable, « identifiant:mot de passe@ » éventuel masqué.
hide_cred() {
  local s=""
  [[ $1 == *@* ]] || { printf '%s' "$1"; return; }
  [[ $1 == *://* ]] && s="${1%%://*}://"
  printf '%s***@%s' "$s" "${1##*@}"
}
# suggest_proxy : proxy proposé par l'assistant : variables d'environnement, puis
# dnf.conf / yum.conf, sinon DEFAULT_PROXY (identifiants retirés).
suggest_proxy() {
  local p=${https_proxy:-${HTTPS_PROXY:-${http_proxy:-${HTTP_PROXY:-}}}}
  [[ -n $p ]] || p=$(saved_proxy)
  p=${p:-$DEFAULT_PROXY}
  [[ $p == *@* ]] && p="${p%%://*}://${p##*@}"     # retire d'éventuels identifiants
  printf '%s' "$p"
}

# ======================== 6. VALIDATION DES SAISIES ==========================
# Utilisées pour les options et les réponses : la valeur vide est acceptée,
# le format attendu est affiché et le code 1 est renvoyé si la valeur est invalide.
# valid_proxy : hôte:port ou http(s)://hôte:port (IPv6 entre crochets)
valid_proxy() {
  local re='^(https?://)?([A-Za-z0-9._-]+|\[[0-9A-Fa-f:]+\]):[0-9]{1,5}/?$'
  [[ -z $1 || $1 =~ $re ]] && return 0
  echo "  Format attendu : hôte:port ou http://hôte:port (ex. proxy.exemple.local:8080)"; return 1
}
# valid_cidr : réseau IPv4 ou IPv6, masque facultatif
valid_cidr() {
  local o='(25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])' re4 re6
  re4="^($o\\.){3}$o(/([0-9]|[12][0-9]|3[0-2]))?\$"
  re6='^[0-9A-Fa-f:]+(/([0-9]{1,2}|1[01][0-9]|12[0-8]))?$'
  [[ -z $1 || $1 =~ $re4 ]] && return 0
  [[ $1 == *:* && $1 =~ $re6 ]] && return 0
  echo "  Format attendu : 192.168.1.0/24 (vide = pas de restriction)"; return 1
}
valid_php()     { [[ -z $1 || $1 =~ ^[5-9]\.[0-9]$ ]] || { echo "  Format attendu : X.Y (ex. 8.3)"; return 1; }; }
valid_num()     { [[ -z $1 || $1 =~ ^[0-9]{1,3}$ ]] || { echo "  Format attendu : un nombre (ex. 17)"; return 1; }; }
valid_numlist() { [[ -z $1 || $1 =~ ^[0-9]{1,2}(,[0-9]{1,2})*$ ]] || { echo "  Format attendu : 17,21"; return 1; }; }
valid_pylist()  { [[ -z $1 || $1 =~ ^3\.[0-9]{1,2}(,3\.[0-9]{1,2})*$ ]] || { echo "  Format attendu : 3.11,3.12"; return 1; }; }
valid_time()    { [[ -z $1 || $1 =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] || { echo "  Format attendu : HH:MM (ex. 03:30)"; return 1; }; }
valid_kflavor() { [[ -z $1 || $1 == lt || $1 == ml ]] || { echo "  Valeurs : lt ou ml"; return 1; }; }
valid_kernels() { [[ -z $1 ]] || { [[ $1 =~ ^[0-9]+$ ]] && (( $1 >= 2 && $1 <= 10 )); } || { echo "  Nombre de 2 à 10"; return 1; }; }
valid_modules() {
  local re='^[A-Za-z0-9_.+-]+:[A-Za-z0-9_.+-]+(,[A-Za-z0-9_.+-]+:[A-Za-z0-9_.+-]+)*$'
  [[ -z $1 || $1 =~ $re ]] || { echo "  Format attendu : nom:flux (ex. nodejs:20,ruby:3.3)"; return 1; }
}
# valid_noproxy : liste no_proxy (noms, IP, réseaux, *.domaine) ; ni espace ni guillemet,
# car elle est écrite dans /etc/profile.d en mode proxy permanent.
valid_noproxy() {
  local re='^[][A-Za-z0-9.*:/_-]+(,[][A-Za-z0-9.*:/_-]+)*$'
  [[ -z $1 || $1 =~ $re ]] && return 0
  echo "  Format attendu : localhost,127.0.0.1,.exemple.local,10.0.0.0/8"; return 1
}
valid_list() {   # liste séparée par des virgules : paquets, groupes, identifiants Flatpak
  local re='^[A-Za-z0-9^@][A-Za-z0-9_.+:*~@-]*(,[A-Za-z0-9^@][A-Za-z0-9_.+:*~@-]*)*$'
  [[ -z $1 || $1 =~ $re ]] || { echo "  Format attendu : noms séparés par des virgules (ex. nginx,git-2.43*)"; return 1; }
}
# valid_url : http(s)://..., sans espace ni guillemet (l'URL est écrite dans dconf / KDE)
valid_url() {
  local re='^https?://[^][:space:]'"'"'"\\[]+$'
  [[ -z $1 || $1 =~ $re ]] && return 0
  echo "  Format attendu : http://... (« - » = aucun)"; return 1
}

# ===================== 7. QUESTIONS DE L'ASSISTANT ==========================
# Lecture sur l'entrée standard ; une fin de saisie (Ctrl+D) arrête le script.
ask_yn() {      # ask_yn VAR "Question" o|n
  local rep hint="o/N"; [[ $3 == o ]] && hint="O/n"
  while :; do
    read -r -p "  $2 [$hint] " rep || die "Saisie interrompue."
    rep=${rep,,}; rep=${rep:-$3}
    case $rep in
      o|oui|y|yes) printf -v "$1" 1; return 0 ;;
      n|non|no)    printf -v "$1" 0; return 0 ;;
    esac
    echo "  Répondre o (oui) ou n (non)."
  done
}
ask_text() {    # ask_text VAR "Question" défaut [validation]   (« - » = valeur vide)
  local rep
  while :; do
    read -r -p "  $2${3:+ [$3]} : " rep || die "Saisie interrompue."
    rep=${rep:-$3}; [[ $rep == "-" ]] && rep=""
    if [[ -z $4 ]] || "$4" "$rep"; then printf -v "$1" '%s' "$rep"; return 0; fi
  done
}
ask_secret() {  # ask_secret VAR "Question"
  local rep
  read -r -s -p "  $2 : " rep || die "Saisie interrompue."
  echo; printf -v "$1" '%s' "$rep"
}
ask_menu() {    # ask_menu VAR "Question" n°_par_défaut "clé|libellé"...
  local var=$1 q=$2 def=$3 i rep c; shift 3
  echo "  $q"
  for (( i = 1; i <= $#; i++ )); do c=${!i}; echo "    $i) ${c#*|}"; done
  while :; do
    read -r -p "  Choix [$def] : " rep || die "Saisie interrompue."
    rep=${rep:-$def}
    if [[ $rep =~ ^[0-9]+$ ]] && (( rep >= 1 && rep <= $# )); then
      c=${!rep}; printf -v "$var" '%s' "${c%%|*}"; return 0
    fi
    echo "  Choix invalide."
  done
}

# ========================== 8. LIBELLÉS ET AIDE ==============================
# Libellés lisibles utilisés par le récapitulatif.
yn() { if [[ $1 == 1 ]]; then echo oui; else echo non; fi; }
profile_label() { case $1 in desktop) echo "poste de travail" ;; server) echo "serveur" ;; *) echo "$1" ;; esac; }
fw_label() { case $1 in no) echo "aucune action" ;; check) echo "lister sans appliquer" ;; apply) echo "appliquer" ;; *) echo "$1" ;; esac; }
fedora_target_label() {
  case $FEDORA_TARGET in
    0|"$U") echo "rester en Fedora $FEDORA_VER" ;;
    next)   echo "passer en Fedora $((FEDORA_VER + 1))" ;;
    *)      echo "passer en Fedora $FEDORA_TARGET$( [[ $FEDORA_ERASE == 1 ]] && echo ' (paquets bloquants supprimés)')" ;;
  esac
}
# guest_label : hyperviseur détecté et outils d'intégration correspondants.
guest_label() {
  case $HYPERVISOR in
    kvm|qemu|bochs) echo "KVM / QEMU, Proxmox, oVirt, OpenStack, Nutanix (qemu-guest-agent)" ;;
    vmware)    echo "VMware (open-vm-tools)" ;;
    microsoft) echo "Hyper-V / Azure (hyperv-daemons)" ;;
    oracle)    echo "VirtualBox (additions invité)" ;;
    xen)       echo "Xen / XCP-ng / Citrix (xe-guest-utilities)" ;;
    parallels) echo "Parallels (Parallels Tools, depuis le logiciel)" ;;
    amazon|google) echo "cloud $HYPERVISOR (agents fournis par l'image du fournisseur)" ;;
    *)         echo "${HYPERVISOR:-inconnu} (aucun outil connu)" ;;
  esac
}
reboot_label() { case $1 in ask) echo "demander à la fin" ;; yes) echo "automatique (1 min)" ;; *) echo "non" ;; esac; }
upgrade_label() {
  case $1 in
    full)     echo "complète" ;;
    security) echo "correctifs de sécurité seulement" ;;
    minimal)  echo "minimale (correctifs publiés, versions les plus proches)" ;;
    sync)     echo "synchronisation avec les dépôts (distro-sync)" ;;
    none)     echo "aucune" ;;
    *)        echo "$1" ;;
  esac
}
auto_label() {
  case $1 in
    no)       echo "non" ;;
    keep)     echo "déjà actives, réglages inchangés" ;;
    check)    echo "vérifier et signaler" ;;
    download) echo "télécharger sans installer" ;;
    security) echo "installer les correctifs de sécurité" ;;
    all)      echo "installer toutes les mises à jour" ;;
    *)        echo "$1" ;;
  esac
}
auto_reboot_label() {
  case $1 in never) echo "jamais" ;; when-needed) echo "si nécessaire" ;; when-changed) echo "après toute mise à jour" ;; *) echo "$1" ;; esac
}
# repo_summary : dépôts qui seront configurés (récapitulatif).
repo_summary() {
  local s="EPEL"
  [[ $FAMILY == al2023 ]] && s="SPAL"
  if [[ $FAMILY == fedora ]]; then
    s="Fedora"; [[ $ENABLE_MULTIMEDIA == 1 ]] && s+=", openh264"
  fi
  [[ $FAMILY == ol ]] && s+=" (Oracle + Fedora)"
  [[ $FAMILY == rhel || $EL -ge 8 ]] && [[ $FAMILY != al2023 ]] && s+=", CRB"
  [[ $ENABLE_REMI == 1 ]] && s+=", Remi"
  [[ $ENABLE_MICROSOFT == 1 ]] && s+=", Microsoft"
  [[ $ENABLE_MULTIMEDIA == 1 ]] && s+=", RPM Fusion"
  [[ $EXTRA_REPOS == 1 ]] && s+=" + dépôts étendus"
  printf '%s' "$s"
}

# usage : aide de --help (la liste des applications est tirée de APP_KEYS).
usage() {
  cat <<EOF
Usage : $SCRIPT_NAME [options]        (sans option : assistant interactif)

Mode
  -i, --interactive        Pose les questions (défaut si lancé depuis un terminal)
  -y, --yes                Aucune question : options + valeurs par défaut
  -n, --dry-run            Simulation : affiche les actions sans rien modifier
Proxy
  -p, --proxy URL          Proxy HTTP(S), ex. proxy.exemple.local:8080
      --no-proxy           Pas de proxy
      --proxy-user NOM     Identifiant (mot de passe : variable PROXY_PASS ou question)
      --no-proxy-for LISTE Adresses sans proxy (défaut : $DEFAULT_NO_PROXY)
      --persist-proxy      Proxy permanent (dnf/yum, terminaux, subscription-manager)
      --pac URL            Fichier PAC pour l'interface graphique (GNOME, KDE)
      Variables d'environnement acceptées : PROXY_URL, PROXY_USER, PROXY_PASS
      (le mot de passe ne passe jamais en option : il serait visible dans ps)
Système
      --profile P          desktop | server | auto (auto = selon graphical.target)
      --firmware MODE      no | check | apply   (défaut : no)
      --guest-tools MODE   auto | no : outils d'intégration de l'hyperviseur détecté (KVM,
                           VMware, Hyper-V, VirtualBox, Xen ; Parallels : consigne seule) ;
                           défaut auto ; --no-guest-tools équivaut à « no »
      --fedora-upgrade V   Fedora : « next » (N+1), un numéro (N+1 ou N+2), ou 0 = aucune
      --fedora-upgrade-allowerasing   Autorise la suppression des paquets qui bloquent
      --reboot / --no-reboot   Redémarrer ou non si nécessaire à la fin
Mises à jour
      --upgrade MODE       Pendant l'exécution : full (défaut, tous les paquets) | security
                           (correctifs de sécurité) | minimal (correctifs publiés, versions les
                           plus proches) | sync (distro-sync) | none ; --no-upgrade = none
      --upgrade-exclude LISTE   Paquets tenus à l'écart de cette mise à jour, ex. kernel*,nvidia*
      --auto-updates MODE  Ensuite, chaque jour (dnf-automatic / yum-cron) : no (défaut) |
                           check (signaler) | download (télécharger) | security | all
                           --auto-security = --auto-updates security ; « no » donné
                           explicitement désactive celles déjà en place
      --auto-reboot MODE   never (défaut) | when-needed | when-changed (dnf5, dnf >= 4.16)
      --auto-time HH:MM    Heure fixe des mises à jour automatiques (systemd)
      Remarque : « dnf update » est un alias de « dnf upgrade » ; les enchaîner ne fait rien de plus.
Dépôts et logiciels
      --extra-repos        Dépôts étendus (EL : HA, temps réel, SAP, SCL, centosplus... ;
                           Fedora : dépôts tiers Fedora - Chrome, Steam, NVIDIA)
      --no-remi  --no-microsoft  --no-multimedia  --no-flatpak  --no-cockpit
      --admin-source CIDR  Consoles web (Cockpit 9090, Netdata 19999, Grafana 3000)
                           accessibles depuis ce réseau seulement (--cockpit-source : alias)
      --apps LISTE         Applications complémentaires, séparées par des virgules
                           (ignorées si non applicables à la machine) :
$(printf '%s\n' "${APP_KEYS[@]}" | paste -sd' ' | fold -s -w 52 | sed 's/^/                             /')
      --no-apps            Aucune application complémentaire
      --flatpaks LISTE     Applications Flathub (alias : slack zoom signal bitwarden keepassxc
                           spotify obs postman dbeaver libreoffice, ou identifiants complets)
Groupes et versions
      --groups LISTE       Groupes de paquets, ex. security-lab,development (^id = environnement)
      --php X.Y            PHP (Remi), ex. 8.3        --nodejs N     Node.js, ex. 22
      --postgresql N       PostgreSQL (PGDG), ex. 17  --java LISTE   Java, ex. 17,21 (Temurin si absent)
      --python LISTE       Python supplémentaires, ex. 3.11,3.12
      --kernel lt|ml       Noyau ELRepo (EL8-10)      --kernels N    Noyaux conservés (2-10)
      --modules LISTE      Flux de modules, ex. nodejs:20,ruby:3.3
      --packages LISTE     Paquets supplémentaires, version possible (nginx,git-2.43*)
      --versionlock LISTE  Paquets à figer à leur version installée
  -h, --help
EOF
}

# ===================== 9. OPTIONS DE LIGNE DE COMMANDE =======================
need_arg() { (( $# >= 2 )) || die "L'option $1 attend une valeur."; }   # need_arg OPTION VALEUR...
# parse_args ARGS... : lit les options, puis vérifie toutes les valeurs (arrêt si invalide).
# Les listes (applications, groupes, paquets...) perdent leurs espaces.
parse_args() {
  while (( $# )); do
    case $1 in
      -i|--interactive)  INTERACTIVE=1 ;;
      -y|--yes)          INTERACTIVE=0 ;;
      -n|--dry-run)      DRY_RUN=1 ;;
      -p|--proxy)        need_arg "$@"; PROXY_URL=$2; shift ;;
      --no-proxy)        PROXY_URL="" ;;
      --proxy-user)      need_arg "$@"; PROXY_USER=$2; shift ;;
      --no-proxy-for)    need_arg "$@"; NO_PROXY_LIST=$2; shift ;;
      --persist-proxy)   PERSIST_PROXY=1 ;;
      --pac)             need_arg "$@"; PAC_URL=$2; shift ;;
      --profile)         need_arg "$@"; PROFILE=$2; shift ;;
      --firmware)        need_arg "$@"; FIRMWARE=$2; shift ;;
      --auto-security)   AUTO_UPDATES=security ;;
      --auto-updates)    need_arg "$@"; AUTO_UPDATES=$2; shift ;;
      --no-auto-updates) AUTO_UPDATES=no ;;
      --auto-reboot)     need_arg "$@"; AUTO_REBOOT=$2; shift ;;
      --auto-time)       need_arg "$@"; AUTO_TIME=$2; shift ;;
      --upgrade)         need_arg "$@"; UPGRADE_MODE=$2; shift ;;
      --no-upgrade)      UPGRADE_MODE=none ;;
      --upgrade-exclude) need_arg "$@"; UPGRADE_EXCLUDE=${2// /}; shift ;;
      --reboot)          REBOOT=yes ;;
      --no-reboot)       REBOOT=no ;;
      --extra-repos)     EXTRA_REPOS=1 ;;
      --no-remi)         ENABLE_REMI=0 ;;
      --no-microsoft)    ENABLE_MICROSOFT=0 ;;
      --no-multimedia)   ENABLE_MULTIMEDIA=0 ;;
      --no-flatpak)      ENABLE_FLATPAK=0 ;;
      --no-cockpit)      ENABLE_COCKPIT=0 ;;
      --apps)            need_arg "$@"; APPS=${2// /}; shift ;;
      --fedora-upgrade)  need_arg "$@"; FEDORA_TARGET=$2; shift ;;
      --fedora-upgrade-allowerasing) FEDORA_ERASE=1 ;;
      --no-apps)         APPS="" ;;
      --flatpaks)        need_arg "$@"; FLATPAKS=${2// /}; shift ;;
      --groups)          need_arg "$@"; PKG_GROUPS=${2// /}; shift ;;
      --php)             need_arg "$@"; PHP_VER=$2; shift ;;
      --nodejs)          need_arg "$@"; NODE_VER=$2; shift ;;
      --postgresql)      need_arg "$@"; PG_VER=$2; shift ;;
      --java)            need_arg "$@"; JAVA_VERS=${2// /}; shift ;;
      --python)          need_arg "$@"; PYTHON_VERS=${2// /}; shift ;;
      --kernel)          need_arg "$@"; KERNEL_FLAVOR=$2; shift ;;
      --kernels)         need_arg "$@"; KERNELS_KEEP=$2; shift ;;
      --modules)         need_arg "$@"; MODULES=${2// /}; shift ;;
      --packages)        need_arg "$@"; USER_PKGS=${2// /}; shift ;;
      --versionlock)     need_arg "$@"; LOCK_PKGS=${2// /}; shift ;;
      --admin-source|--cockpit-source) need_arg "$@"; ADMIN_SOURCE=$2; shift ;;
      --guest-tools)     need_arg "$@"; GUEST_TOOLS=$2; shift ;;
      --no-guest-tools)  GUEST_TOOLS=no ;;
      -h|--help)         usage; exit 0 ;;
      *)                 usage >&2; die "Option inconnue : $1" ;;
    esac
    shift
  done
  case $PROFILE in "$U"|auto|desktop|server) ;; *) die "Profil invalide : $PROFILE" ;; esac
  case $FIRMWARE in "$U"|no|check|apply) ;; *) die "Mode firmware invalide : $FIRMWARE (no, check ou apply)" ;; esac
  case $GUEST_TOOLS in "$U"|auto|no) ;; *) die "Outils invité : auto ou no (reçu : $GUEST_TOOLS)" ;; esac
  case $UPGRADE_MODE in "$U"|full|security|minimal|sync|none) ;; *) die "Mise à jour invalide : $UPGRADE_MODE (full, security, minimal, sync ou none)" ;; esac
  case $AUTO_UPDATES in "$U"|no|check|download|security|all) ;; *) die "Mises à jour automatiques invalides : $AUTO_UPDATES (no, check, download, security ou all)" ;; esac
  case $AUTO_REBOOT in "$U"|never|when-needed|when-changed) ;; *) die "Redémarrage automatique invalide : $AUTO_REBOOT (never, when-needed ou when-changed)" ;; esac
  if ! is_unset PROXY_URL && [[ -n $PROXY_URL ]]; then valid_proxy "$PROXY_URL" >/dev/null || die "Proxy invalide : $(hide_cred "$PROXY_URL") (hôte:port, sans identifiant : voir --proxy-user)"; fi
  if ! is_unset ADMIN_SOURCE; then valid_cidr "$ADMIN_SOURCE" >/dev/null || die "Réseau invalide : $ADMIN_SOURCE"; fi
  if ! is_unset PAC_URL; then valid_url "$PAC_URL" >/dev/null || die "URL PAC invalide : $PAC_URL"; fi
  if ! is_unset NO_PROXY_LIST; then valid_noproxy "$NO_PROXY_LIST" >/dev/null || die "Liste no_proxy invalide : $NO_PROXY_LIST"; fi
  case $FEDORA_TARGET in "$U"|0|no|next) ;; *[!0-9]*|"") die "Version Fedora invalide : $FEDORA_TARGET (next ou numéro)" ;; esac
  [[ $FEDORA_TARGET == no ]] && FEDORA_TARGET=0
  local o name fn
  for o in "PHP_VER:valid_php" "NODE_VER:valid_num" "PG_VER:valid_num" "JAVA_VERS:valid_numlist" \
           "PYTHON_VERS:valid_pylist" "KERNEL_FLAVOR:valid_kflavor" "KERNELS_KEEP:valid_kernels" "MODULES:valid_modules" \
           "PKG_GROUPS:valid_list" "FLATPAKS:valid_list" "USER_PKGS:valid_list" "LOCK_PKGS:valid_list" \
           "UPGRADE_EXCLUDE:valid_list" "AUTO_TIME:valid_time"; do
    name=${o%%:*}; fn=${o#*:}
    is_unset "$name" || "$fn" "${!name}" >/dev/null || die "Valeur invalide pour $name : ${!name}"
  done
  if ! is_unset APPS && [[ -n $APPS ]]; then
    local a
    for a in ${APPS//,/ }; do
      [[ " ${APP_KEYS[*]} " == *" $a "* ]] || die "Application inconnue : $a (valeurs : ${APP_KEYS[*]})"
    done
  fi
}

# ========================= 10. DÉTECTION DU SYSTÈME ==========================
# osr_get CLÉ : valeur de CLÉ dans os-release, guillemets retirés. Le fichier est lu,
# jamais exécuté (« . /etc/os-release » écraserait des variables du script, comme
# VERSION, et exécuterait tout ce qu'il contient).
osr_get() {
  local line v=""
  while IFS= read -r line || [[ -n $line ]]; do
    [[ $line == "$1="* ]] && v=${line#*=}
  done < "$OS_RELEASE"
  v=${v%$'\r'}
  if [[ $v == \"*\" || $v == \'*\' ]]; then v=${v:1:${#v}-2}; fi
  printf '%s' "$v"
}

# detect_system : renseigne FAMILY (rhel, ol, centos, clone, amzn, al2023, fedora), EL ou
# FEDORA_VER, REL, ARCH, CENTOS_VAULT, SL_OBSOLETE, IS_STREAM, DETECTED_PROFILE,
# IS_VM, HYPERVISOR et IS_CONTAINER, ou arrête le script sur un système non pris en
# charge. Les macros rpm (%rhel, %fedora) priment sur os-release pour les dérivés.
detect_system() {
  [[ -r $OS_RELEASE ]] || die "$OS_RELEASE introuvable : distribution non reconnue."
  # Clés lues une à une (le fichier n'est jamais exécuté) ; VARIANT_ID sert aussi
  # plus loin (variante de RHEL 7).
  ID=$(osr_get ID); ID_LIKE=$(osr_get ID_LIKE); NAME=$(osr_get NAME)
  PRETTY_NAME=$(osr_get PRETTY_NAME); VERSION_ID=$(osr_get VERSION_ID)
  SUPPORT_END=$(osr_get SUPPORT_END); VARIANT_ID=$(osr_get VARIANT_ID)
  OS_ID=${ID:-inconnu}; OS_NAME=${PRETTY_NAME:-${NAME:-$OS_ID}}
  OS_ID=${OS_ID,,}                          # « XCP-ng », « openEuler » : casse variable selon les versions
  ARCH=$(uname -m)
  # Systèmes immuables : les paquets s'y ajoutent par rpm-ostree / bootc, pas par dnf.
  [[ -e $OSTREE_FLAG ]] && die "$OS_NAME est un système immuable (rpm-ostree / bootc : Silverblue, Kinoite, CoreOS, RHEL en mode image...) : non pris en charge."
  local el_m fc_m like=" ${ID_LIKE:-} " today platform
  el_m=$(rpm -E '%{?rhel}' 2>/dev/null); fc_m=$(rpm -E '%{?fedora}' 2>/dev/null)
  platform=$(osr_get PLATFORM_ID)           # platform:el9, platform:f45...
  [[ -z $el_m$fc_m && $platform =~ ^platform:f([0-9]+)$ ]] && fc_m=${BASH_REMATCH[1]}

  case $OS_ID in
    amzn)
      case ${VERSION_ID%%.*} in
        2)    FAMILY=amzn; el_m=7 ;;
        2023) FAMILY=al2023; el_m=9 ;;      # dnf 4 et génération d'EL9, mais dépôts propres à AWS
        *)    die "Amazon Linux ${VERSION_ID:-?} : version non prise en charge (2 et 2023 seulement)." ;;
      esac ;;
    # Systèmes qui déclarent ID_LIKE=rhel ou fedora, ou définissent %rhel / %fedora, sans en
    # avoir les dépôts : refusés avant toute lecture de ces indices, qui les feraient accepter.
    xenenterprise|xcp-ng|xenserver|virtuozzo|qubes)
      die "$OS_NAME est un hyperviseur : y ajouter des paquets peut l'empêcher de démarrer. Non pris en charge." ;;
    azurelinux|mariner|photon|anolis|alinux|opencloudos|tencentos|openeuler)
      die "$OS_NAME a ses propres dépôts : ceux de Fedora, d'EPEL et des éditeurs n'y sont pas compatibles. Non pris en charge." ;;
    nethserver|koozali|clearos)
      die "$OS_NAME s'administre par sa propre interface, qui écraserait ces réglages. Non pris en charge." ;;
    mageia|openmandriva) die "$OS_NAME n'est dérivée ni de Fedora ni de RHEL. Non prise en charge." ;;
    fedora) FAMILY=fedora ;;
    rhel|ol|centos) FAMILY=$OS_ID ;;
    *)  # dérivés : les macros rpm priment sur ID_LIKE
      if [[ $el_m =~ ^[0-9]+$ ]]; then
        FAMILY=clone              # AlmaLinux, Rocky, Scientific, Navy, MIRACLE, Circle...
      elif [[ $fc_m =~ ^[0-9]+$ || ( $like == *" fedora "* && $like != *" rhel "* ) ]]; then
        FAMILY=fedora; note "Dérivé de Fedora non testé ($OS_NAME) : traité comme Fedora."
      elif [[ $like == *" rhel "* || $like == *" centos "* ]]; then
        FAMILY=clone
      else
        die "Distribution non prise en charge : $OS_NAME (ni Fedora, ni RHEL, ni dérivée)."
      fi ;;
  esac

  if [[ $FAMILY == fedora ]]; then
    FEDORA_VER=$fc_m
    [[ $FEDORA_VER =~ ^[0-9]+$ ]] || FEDORA_VER=${VERSION_ID%%.*}
    [[ $FEDORA_VER =~ ^[0-9]+$ ]] || die "Version de Fedora introuvable dans $OS_RELEASE."
    (( FEDORA_VER >= 22 )) || die "Fedora $FEDORA_VER (yum) non prise en charge : minimum Fedora 22."
    EL=0; REL="Fedora $FEDORA_VER"
  else
    EL=$el_m
    [[ $EL =~ ^[0-9]+$ ]] || EL=${VERSION_ID%%.*}
    [[ $EL =~ ^[0-9]+$ ]] || die "Version Enterprise Linux introuvable dans $OS_RELEASE."
    (( EL >= 7 )) || die "EL$EL non pris en charge (minimum : EL7)."
    # Un vrai clone d'EL8 ou plus annonce la même plateforme que RHEL (platform:el9)
    if [[ $FAMILY == clone && -n $platform && $platform != "platform:el$EL" ]]; then
      die "$OS_NAME annonce « $platform », pas « platform:el$EL » : ses paquets diffèrent d'Enterprise Linux $EL. Non pris en charge."
    fi
    (( EL > 10 )) && note "EL$EL est plus récent que les versions testées (7 à 10) : traitement d'EL10 appliqué."
    REL="EL$EL"; [[ $FAMILY == al2023 ]] && REL="Amazon Linux 2023"
  fi
  # Date de fin de support publiée dans os-release (Fedora >= 38 notamment)
  printf -v today '%(%Y-%m-%d)T' -1
  if [[ -n ${SUPPORT_END:-} && $SUPPORT_END < $today ]]; then
    if [[ $FAMILY == fedora ]]; then
      note "$OS_NAME n'est plus maintenue depuis le $SUPPORT_END : mettre à niveau (--fedora-upgrade next)."
    else
      note "$OS_NAME n'est plus maintenue depuis le $SUPPORT_END."
    fi
  fi

  CENTOS_VAULT=""
  if [[ $FAMILY == centos ]]; then
    [[ "${NAME:-} $OS_NAME" == *Stream* ]] && IS_STREAM=1
    if (( EL == 7 )); then
      CENTOS_VAULT=7.9.2009; note "CentOS 7 en fin de vie depuis le 30/06/2024 : dépôts redirigés vers vault.centos.org (figés)."
    elif (( EL == 8 && IS_STREAM )); then
      CENTOS_VAULT=8-stream; note "CentOS Stream 8 en fin de vie depuis le 31/05/2024 : dépôts redirigés vers vault.centos.org (figés)."
    elif (( EL == 8 )); then
      CENTOS_VAULT=8.5.2111; note "CentOS Linux 8 en fin de vie depuis le 31/12/2021 : dépôts redirigés vers vault.centos.org (figés)."
    fi
  fi
  if [[ $OS_ID == scientific ]] && (( EL == 7 )); then
    SL_OBSOLETE=1; note "Scientific Linux 7 en fin de vie depuis le 30/06/2024 : dépôts redirigés vers le répertoire « obsolete » (figés)."
  fi
  if [[ $FAMILY == amzn && $today > 2026-06-30 ]]; then
    note "Amazon Linux 2 n'est plus maintenue depuis le 30/06/2026 : migrer vers Amazon Linux 2023 (nouvelle instance)."
  fi
  (( EL == 7 )) && note "EL7 : EPEL, Remi et RPM Fusion sont archivés, plus aucune mise à jour. Prévoir la migration (Leapp / ELevate)."

  case $OS_ID in
    cloudlinux) note "CloudLinux : noyau laissé à la distribution (CageFS, LVE). Avec un panneau d'hébergement (cPanel, Plesk), préférer --no-remi." ;;
    eurolinux)  note "EuroLinux n'est plus maintenue depuis le 03/11/2024 : migrer vers AlmaLinux ou Rocky Linux." ;;
  esac
  [[ $NAME == *Kitten* ]] && note "AlmaLinux Kitten est une préversion : ne pas l'utiliser en production."

  DETECTED_PROFILE=server
  [[ $(systemctl get-default 2>/dev/null) == graphical.target ]] && DETECTED_PROFILE=desktop
  [[ $PROFILE == auto ]] && PROFILE=$DETECTED_PROFILE
  detect_virt
  return 0
}

# detect_virt : HYPERVISOR (kvm, vmware, microsoft, oracle, xen, parallels, amazon,
# google...) et IS_VM, IS_CONTAINER. systemd-detect-virt d'abord, sinon fabricant et
# modèle DMI (conteneurs, chroot). Un conteneur hérite du matériel de son hôte : il est
# repéré à part pour ne pas y installer d'outils invité ni de firmware.
detect_virt() {
  local v="" dmi=""
  v=$(systemd-detect-virt --vm 2>/dev/null); [[ $v == none ]] && v=""
  if [[ -z $v && -r $SYSFS_DMI/sys_vendor ]]; then
    dmi="$(<"$SYSFS_DMI/sys_vendor") $(cat "$SYSFS_DMI/product_name" 2>/dev/null)"
    case $dmi in
      *QEMU*|*KVM*|*"Red Hat"*|*oVirt*|*Nutanix*|*OpenStack*) v=kvm ;;
      *VMware*)                         v=vmware ;;
      *Microsoft*"Virtual Machine"*)    v=microsoft ;;
      *innotek*|*VirtualBox*)           v=oracle ;;
      *Xen*)                            v=xen ;;
      *Parallels*)                      v=parallels ;;
      *"Amazon EC2"*)                   v=amazon ;;
      *Google*)                         v=google ;;
    esac
  fi
  HYPERVISOR=$v; [[ -n $v ]] && IS_VM=1
  local f flags
  IFS=: read -r -a flags <<<"$CONTAINER_FLAGS"
  systemd-detect-virt -q --container 2>/dev/null && IS_CONTAINER=1
  for f in "${flags[@]}"; do [[ -e $f ]] && IS_CONTAINER=1; done
  if (( IS_CONTAINER )); then
    note "Conteneur détecté : services activés sans démarrage ; firmware et outils invité ignorés."
  fi
  return 0
}

# ======================== 11. ASSISTANT INTERACTIF ===========================
# Sept étapes ; seuls les réglages encore « __unset__ » sont demandés. Rien n'est
# modifié sur la machine avant la confirmation qui suit le récapitulatif.
# title TEXTE : titre d'une étape de l'assistant
title() { printf '\n%s== %s ==%s\n' "$BOLD" "$*" "$NORM"; }

# Étape 2 : proxy - test d'accès direct, adresse, identifiant, test du proxy (avec
# possibilité de ressaisir), adresses sans proxy, permanence, puis fichier PAC (poste).
wizard_proxy() {
  local use def=o choice auth ask_auth=0 sugg q
  is_unset PROXY_USER && ask_auth=1
  if ! is_unset PROXY_URL; then
    echo "  Proxy imposé (option ou variable PROXY_URL) : ${PROXY_URL:-aucun}"
    if [[ -n $PROXY_URL ]]; then
      PROXY_URL=$(norm_proxy "$PROXY_URL")
      if [[ -n $PROXY_USER && $PROXY_USER != "$U" && -z $PROXY_PASS ]]; then
        ask_secret PROXY_PASS "Mot de passe de $PROXY_USER (masqué)"
      fi
      printf '  Test du proxy... '
      if net_test "$PROXY_URL"; then echo "OK"; else echo "échec (conservé quand même)."; fi
    fi
  else
    printf '  Test de l'\''accès direct à Internet... '
    if net_test ""; then echo "OK : Internet répond sans proxy."; def=n; else echo "impossible."; fi
    ask_yn use "Utiliser un proxy ?" "$def"
    if (( use )); then
      sugg=$(suggest_proxy)
      while :; do
        if [[ -n $sugg ]]; then q="Adresse du proxy (« - » = aucun)"; else q="Adresse du proxy (Entrée vide = aucun)"; fi
        ask_text PROXY_URL "$q" "$sugg" valid_proxy
        if [[ -z $PROXY_URL ]]; then echo "  Aucune adresse : pas de proxy."; PROXY_USER=""; PROXY_PASS=""; break; fi
        PROXY_URL=$(norm_proxy "$PROXY_URL"); sugg=$PROXY_URL
        if (( ask_auth )); then
          ask_yn auth "Ce proxy demande-t-il un identifiant ?" n
          if (( auth )); then
            ask_text PROXY_USER "Identifiant" ""
            ask_secret PROXY_PASS "Mot de passe (masqué)"
          else
            PROXY_USER=""; PROXY_PASS=""
          fi
        elif [[ -n $PROXY_USER && -z $PROXY_PASS ]]; then        # identifiant fourni par PROXY_USER
          ask_secret PROXY_PASS "Mot de passe de $PROXY_USER (masqué)"
        fi
        printf '  Test du proxy... '
        if net_test "$PROXY_URL"; then echo "OK"; break; fi
        echo "échec : $TEST_URL ne répond pas via ce proxy."
        ask_menu choice "Que faire ?" 1 "retry|Ressaisir" "keep|Garder ce proxy quand même" "none|Continuer sans proxy"
        case $choice in
          keep) break ;;
          none) PROXY_URL=""; PROXY_USER=""; PROXY_PASS=""; break ;;
        esac
      done
    else
      PROXY_URL=""
    fi
  fi
  if [[ -n $PROXY_URL ]]; then
    is_unset NO_PROXY_LIST && ask_text NO_PROXY_LIST "Adresses joignables sans proxy (no_proxy)" "$DEFAULT_NO_PROXY" valid_noproxy
    if is_unset PERSIST_PROXY && [[ -n $PROXY_USER ]]; then
      PERSIST_PROXY=0      # identifiant : jamais écrit dans des fichiers lisibles par tous
      echo "  Proxy avec identifiant : utilisé pendant le script seulement (rien n'est rendu permanent)."
    fi
    is_unset PERSIST_PROXY && ask_yn PERSIST_PROXY "Rendre le proxy permanent (dnf/yum, terminaux, subscription-manager) ?" n
  fi
  if [[ $PROFILE == desktop ]] && is_unset PAC_URL; then
    if [[ -n $DEFAULT_PAC ]]; then
      echo "  Interface graphique (GNOME/KDE) : proxy automatique par fichier PAC (« - » = ne rien changer)."
    else
      echo "  Interface graphique (GNOME/KDE) : proxy automatique par fichier PAC (Entrée vide = ne rien changer)."
    fi
    ask_text PAC_URL "URL du fichier PAC" "$DEFAULT_PAC" valid_url
  fi
}

# Étape 3a : mises à jour firmware (question omise en machine virtuelle).
wizard_firmware() {
  if ! is_unset FIRMWARE; then echo "  Fixé par option : $(fw_label "$FIRMWARE")"; return; fi
  if (( IS_VM || IS_CONTAINER )); then echo "  Machine virtuelle ou conteneur : pas de firmware à mettre à jour."; FIRMWARE=no; return; fi
  echo "  fwupd met à jour BIOS/UEFI, SSD, stations d'accueil... depuis le service LVFS."
  ask_menu FIRMWARE "Mises à jour firmware :" 1 \
    "no|Ne rien faire" \
    "check|Lister les mises à jour disponibles, sans les appliquer" \
    "apply|Appliquer les mises à jour (redémarrage probable)"
}

# Étape 3b (machine virtuelle) : outils d'intégration de l'hyperviseur détecté.
wizard_guest() {
  (( IS_VM && ! IS_CONTAINER )) || return 0
  if ! is_unset GUEST_TOOLS; then echo "  Outils invité fixés par option : $GUEST_TOOLS"; return; fi
  local yes
  echo "  Machine virtuelle : $(guest_label)."
  ask_yn yes "Installer et activer ces outils d'intégration (arrêt propre, IP, horloge, presse-papiers) ?" o
  if (( yes )); then GUEST_TOOLS=auto; else GUEST_TOOLS=no; fi
}

# Étape 3c (Fedora uniquement) : version cible parmi N+1 / N+2 réellement publiées.
wizard_fedora_upgrade() {
  [[ $FAMILY == fedora ]] || return 0
  if ! is_unset FEDORA_TARGET; then echo "  Version Fedora fixée par option : $(fedora_target_label)"; return; fi
  if [[ $OS_ID != fedora ]]; then
    echo "  $OS_NAME : la mise à niveau de version passe par l'outil de cette distribution."; FEDORA_TARGET=0; return
  fi
  local n st opts=("0|Rester en Fedora $FEDORA_VER") unknown=0
  printf '  Recherche des versions de Fedora publiées... '
  for n in $((FEDORA_VER + 1)) $((FEDORA_VER + 2)); do     # Fedora ne prend en charge que N+1 et N+2
    fedora_state "$n"; st=$?
    if (( st == 0 )); then opts+=("$n|Passer en Fedora $n")
    elif (( st == 2 )); then unknown=1; fi
  done
  if (( ${#opts[@]} == 1 && unknown )); then
    echo "vérification impossible."
    opts+=("$((FEDORA_VER + 1))|Passer en Fedora $((FEDORA_VER + 1)) (disponibilité non vérifiée)")
  elif (( ${#opts[@]} == 1 )); then
    echo "aucune version plus récente."; FEDORA_TARGET=0; return
  else
    echo "OK"
  fi
  echo "  Téléchargement pendant ce script, installation hors ligne au redémarrage (20 à 60 min)."
  ask_menu FEDORA_TARGET "Version de Fedora :" 1 "${opts[@]}"
  [[ $FEDORA_TARGET == 0 ]] && return 0
  is_unset FEDORA_ERASE && ask_yn FEDORA_ERASE "Si des paquets bloquent la mise à niveau, les supprimer (--allowerasing) ?" n
  if is_unset REBOOT; then
    ask_menu REBOOT "À la fin du script, pour lancer l'installation de Fedora $FEDORA_TARGET :" 1 \
      "ask|Me demander" "no|Ne pas redémarrer (je lancerai la commande plus tard)" "yes|Redémarrer automatiquement"
  fi
}

# pick_multi VAR "Invite" "clé|libellé"... : choix multiple par numéros (espaces ou
# virgules) ; VAR reçoit les clés choisies séparées par des virgules.
pick_multi() {
  local var=$1 q=$2 i rep n ok c; shift 2
  local items=("$@") sel=() parts=()
  echo "  $q (numéros séparés par des espaces, Entrée = aucun) :"
  for (( i = 0; i < ${#items[@]}; i++ )); do printf '    %2d) %s\n' $((i + 1)) "${items[i]#*|}"; done
  while :; do
    read -r -p "  Choix : " rep || die "Saisie interrompue."
    IFS=' ,' read -r -a parts <<<"$rep"
    sel=(); ok=1
    for n in "${parts[@]}"; do
      if [[ $n =~ ^[0-9]+$ ]] && (( n >= 1 && n <= ${#items[@]} )); then c=${items[n-1]}; sel+=("${c%%|*}")
      else echo "  Numéro invalide : $n"; ok=0; break; fi
    done
    (( ok )) && break
  done
  printf -v "$var" '%s' "$(IFS=,; printf '%s' "${sel[*]}")"
}

# Étape 4 : applications du catalogue applicables à la machine, puis applications
# Flatpak (poste de travail, si Flatpak n'a pas été refusé).
wizard_apps() {
  local k items=() extra
  if ! is_unset APPS; then
    echo "  Applications fixées par option : ${APPS:-aucune}"
  else
    for k in "${APP_KEYS[@]}"; do app_ok "$k" && items+=("$k|$(app_label "$k")$(app_hint "$k")"); done
    if (( ${#items[@]} )); then pick_multi APPS "Applications et dépôts complémentaires" "${items[@]}"
    else echo "  Aucune application proposée pour ce système."; APPS=""; fi
  fi
  if { has_app netdata || has_app grafana; } && is_unset ADMIN_SOURCE; then
    ask_text ADMIN_SOURCE "Réseau autorisé pour les consoles web Netdata / Grafana / Cockpit (CIDR, vide = toute la zone)" "" valid_cidr
  fi
  [[ $PROFILE == desktop && $ENABLE_FLATPAK != 0 ]] || return 0
  if ! is_unset FLATPAKS; then echo "  Flatpak fixés par option : ${FLATPAKS:-aucun}"; return; fi
  echo
  pick_multi FLATPAKS "Applications Flatpak (Flathub)" "${FLATPAK_CATALOG[@]}"
  ask_text extra "Autres identifiants Flathub (ex. org.gimp.GIMP, séparés par des virgules)" "" valid_list
  [[ -n $extra ]] && FLATPAKS+="${FLATPAKS:+,}${extra// /}"
  return 0
}

# Étape 5a : groupes de paquets - catalogue propre à la famille + identifiants libres.
wizard_groups() {
  local items=() extra
  if ! is_unset PKG_GROUPS; then echo "  Groupes fixés par option : ${PKG_GROUPS:-aucun}"; return; fi
  mapfile -t items < <(group_catalog)
  pick_multi PKG_GROUPS "Groupes de paquets" "${items[@]}"
  ask_text extra "Autres groupes (identifiants, voir « $( [[ $PM == yum ]] && echo 'yum group list hidden ids' || echo 'dnf group list --hidden') »)" "" valid_list
  [[ -n $extra ]] && PKG_GROUPS+="${PKG_GROUPS:+,}${extra// /}"
  return 0
}

# Étape 5b (facultative) : versions précises ; Entrée = version de la distribution.
# Les questions sans objet sur le système (EL7, Fedora...) ne sont pas posées.
wizard_versions() {
  local v want=0 asked=0
  for v in PHP_VER NODE_VER PG_VER JAVA_VERS PYTHON_VERS KERNEL_FLAVOR MODULES USER_PKGS LOCK_PKGS KERNELS_KEEP; do
    is_unset "$v" && asked=1
  done
  (( asked )) || { echo "  Versions fixées par option : $(versions_summary)"; return; }
  echo
  ask_yn want "Choisir des versions précises (PHP, Node.js, PostgreSQL, Java, Python, noyau, verrouillage...) ?" n
  (( want )) || return 0
  echo "  Entrée = garder la version de la distribution."
  is_unset PHP_VER     && ask_text PHP_VER "PHP via Remi, version X.Y (ex. 8.3, 8.4)" "" valid_php
  if (( EL != 7 )); then
    is_unset NODE_VER    && ask_text NODE_VER "Node.js, version majeure (ex. 20, 22)" "" valid_num
    is_unset PG_VER      && ask_text PG_VER "PostgreSQL via le dépôt officiel PGDG (ex. 16, 17, 18)" "" valid_num
    is_unset PYTHON_VERS && ask_text PYTHON_VERS "Python supplémentaires (ex. 3.11,3.12)" "" valid_pylist
  fi
  is_unset JAVA_VERS   && ask_text JAVA_VERS "Java : versions séparées par des virgules (ex. 17,21 ; Temurin si absent)" "" valid_numlist
  if [[ $FAMILY != fedora && $FAMILY != amzn && $FAMILY != al2023 ]] && (( EL >= 8 )) && is_unset KERNEL_FLAVOR; then
    ask_menu KERNEL_FLAVOR "Noyau :" 1 "|Noyau de la distribution" "lt|ELRepo kernel-lt (long terme)" "ml|ELRepo kernel-ml (dernière version stable)"
  fi
  if (( EL == 8 || EL == 9 )) && [[ $FAMILY != al2023 ]] && is_unset MODULES; then
    ask_text MODULES "Flux de modules (nom:flux, ex. nodejs:20,ruby:3.3 ; « dnf module list »)" "" valid_modules
  fi
  is_unset USER_PKGS    && ask_text USER_PKGS "Autres paquets, version possible (ex. nginx,git-2.43*)" "" valid_list
  is_unset LOCK_PKGS    && ask_text LOCK_PKGS "Paquets à figer à leur version installée (ex. kernel*,nginx)" "" valid_list
  is_unset KERNELS_KEEP && ask_text KERNELS_KEEP "Nombre de noyaux conservés (2 à 10, Entrée = inchangé)" "" valid_kernels
  return 0
}

# Étape 6 : mises à jour, maintenant (dnf upgrade) et ensuite (dnf-automatic / yum-cron).
wizard_updates() {
  if [[ $FAMILY == fedora && $FEDORA_TARGET != 0 && $FEDORA_TARGET != "$U" ]]; then
    echo "  Mise à niveau de Fedora choisie : mise à jour complète préalable."; UPGRADE_MODE=full
  fi
  if is_unset UPGRADE_MODE; then
    ask_menu UPGRADE_MODE "Mise à jour du système pendant la configuration :" 1 \
      "full|Complète : tous les paquets (recommandé)" \
      "security|Correctifs de sécurité seulement" \
      "minimal|Minimale : correctifs publiés, versions les plus proches" \
      "sync|Synchronisation avec les dépôts (distro-sync)" \
      "none|Aucune"
  fi
  if [[ $UPGRADE_MODE != none ]] && is_unset UPGRADE_EXCLUDE; then
    ask_text UPGRADE_EXCLUDE "Paquets à tenir à l'écart de cette mise à jour (ex. kernel*, Entrée = aucun)" "" valid_list
  fi
  if is_unset AUTO_UPDATES; then
    local cur=()
    auto_active && cur=("keep|Déjà actives : ne rien changer")
    ask_menu AUTO_UPDATES "Mises à jour automatiques ensuite, chaque jour ($AUTOSEC_PKG) :" 1 "${cur[@]}" \
      "no|Aucune" \
      "check|Vérifier et signaler seulement" \
      "download|Télécharger sans installer" \
      "security|Installer les correctifs de sécurité" \
      "all|Installer toutes les mises à jour"
  fi
  if [[ $AUTO_UPDATES == security || $AUTO_UPDATES == all ]]; then
    if is_unset AUTO_REBOOT && auto_reboot_ok; then
      ask_menu AUTO_REBOOT "Redémarrage après une mise à jour automatique :" 1 \
        "never|Jamais (à planifier soi-même)" \
        "when-needed|Si nécessaire (noyau, systemd, glibc...)" \
        "when-changed|Après toute mise à jour"
    fi
  fi
  if [[ $AUTO_UPDATES != no && $AUTO_UPDATES != keep && $PM != yum ]] && is_unset AUTO_TIME; then
    ask_text AUTO_TIME "Heure des mises à jour automatiques (HH:MM, Entrée = vers 6 h)" "" valid_time
  fi
  return 0
}

# Étape 7 : dépôts, codecs, Flatpak, Cockpit et redémarrage final, seulement si
# l'utilisateur veut personnaliser les valeurs par défaut.
wizard_options() {
  local custom extra=""
  [[ $PROFILE == desktop ]] && extra=", RPM Fusion + codecs, Flathub"
  local base='EPEL, '
  [[ $FAMILY == ol ]] && base='EPEL Oracle + Fedora, '
  [[ $FAMILY == fedora ]] && base=''
  if [[ $FAMILY == al2023 ]]; then
    ENABLE_REMI=0; EXTRA_REPOS=0; ENABLE_MULTIMEDIA=0; ENABLE_FLATPAK=0; base='SPAL (pas de Remi), '; extra=''
  fi
  echo "  Par défaut : ${base}Remi, Microsoft, Cockpit$extra ;"
  echo "  pas de dépôts étendus."
  ask_yn custom "Personnaliser ces choix ?" n
  (( custom )) || return 0
  is_unset ENABLE_REMI      && ask_yn ENABLE_REMI "Dépôt Remi (PHP...) ?" o
  is_unset ENABLE_MICROSOFT && ask_yn ENABLE_MICROSOFT "Dépôt Microsoft (Azure CLI, PowerShell, .NET) ?" o
  if [[ $PROFILE == desktop ]]; then
    is_unset ENABLE_MULTIMEDIA && ask_yn ENABLE_MULTIMEDIA "RPM Fusion + codecs multimédia (+ libdvdcss) ?" o
    if [[ -n $FLATPAKS && $FLATPAKS != "$U" ]]; then ENABLE_FLATPAK=1     # applications Flatpak choisies à l'étape 4
    elif is_unset ENABLE_FLATPAK; then ask_yn ENABLE_FLATPAK "Flatpak + Flathub ?" o; fi
  fi
  local xlabel="Dépôts étendus (HA, temps réel, SAP, SCL, centosplus...) ?"
  [[ $FAMILY == fedora ]] && xlabel="Dépôts tiers proposés par Fedora (Chrome, Steam, NVIDIA) ?"
  is_unset EXTRA_REPOS    && ask_yn EXTRA_REPOS "$xlabel" n
  is_unset ENABLE_COCKPIT && ask_yn ENABLE_COCKPIT "Cockpit (administration web, port 9090) ?" o
  if [[ $ENABLE_COCKPIT == 1 ]] && is_unset ADMIN_SOURCE; then
    ask_text ADMIN_SOURCE "Réseau autorisé pour Cockpit et les consoles web (CIDR, vide = toute la zone)" "" valid_cidr
  fi
  if is_unset REBOOT; then
    ask_menu REBOOT "Si un redémarrage est nécessaire à la fin :" 1 \
      "ask|Me demander" "no|Ne pas redémarrer" "yes|Redémarrer automatiquement (dans 1 min)"
  fi
}

# auto_proxy (mode --yes) : accès direct si Internet répond, sinon DEFAULT_PROXY.
auto_proxy() {
  if net_test ""; then
    PROXY_URL=""; PROXY_SRC="auto : accès direct"
  elif [[ -n $DEFAULT_PROXY ]] && net_test "$DEFAULT_PROXY"; then PROXY_URL=$DEFAULT_PROXY; PROXY_SRC="auto : proxy par défaut"
  elif [[ -n $DEFAULT_PROXY ]]; then
    PROXY_URL=$DEFAULT_PROXY; PROXY_SRC="auto, non vérifié"
    note "Accès Internet non vérifié (direct impossible, proxy $DEFAULT_PROXY injoignable)."
  else
    PROXY_URL=""; PROXY_SRC="auto, non vérifié"
    note "Accès Internet impossible en direct et aucun proxy par défaut : relancer avec --proxy si un proxy est nécessaire."
  fi
}

# apply_defaults : valeur par défaut pour chaque réglage encore non choisi, puis
# dépendances entre réglages (PHP -> Remi, applications Flatpak -> Flatpak, VM ou
# conteneur -> pas de firmware, outils invité seulement en VM, version Fedora cible).
apply_defaults() {
  is_unset PROXY_USER && PROXY_USER=""
  is_unset PROXY_URL && auto_proxy
  [[ -n $PROXY_URL ]] && PROXY_URL=$(norm_proxy "$PROXY_URL")
  [[ -z $PROXY_URL ]] && { PROXY_USER=""; PROXY_PASS=""; }   # pas de proxy : identifiants inutiles
  if [[ -n $PROXY_URL && -n $PROXY_USER && -z $PROXY_PASS ]]; then
    note "Identifiant proxy « $PROXY_USER » sans mot de passe (variable PROXY_PASS vide)."
  fi
  is_unset NO_PROXY_LIST && NO_PROXY_LIST=$DEFAULT_NO_PROXY
  is_unset PERSIST_PROXY && PERSIST_PROXY=0
  is_unset PROFILE && PROFILE=$DETECTED_PROFILE
  is_unset PAC_URL && PAC_URL=""
  is_unset FIRMWARE && FIRMWARE=no
  if (( IS_VM || IS_CONTAINER )) && [[ $FIRMWARE != no ]]; then note "Machine virtuelle ou conteneur : firmware ignoré."; FIRMWARE=no; fi
  is_unset GUEST_TOOLS && GUEST_TOOLS=auto
  (( IS_VM && ! IS_CONTAINER )) || GUEST_TOOLS=no                 # rien à intégrer
  local d=0; [[ $PROFILE == desktop ]] && d=1
  is_unset ENABLE_MULTIMEDIA && ENABLE_MULTIMEDIA=$d
  is_unset ENABLE_FLATPAK    && ENABLE_FLATPAK=$d
  is_unset EXTRA_REPOS       && EXTRA_REPOS=0
  is_unset ENABLE_REMI       && ENABLE_REMI=1
  is_unset ENABLE_MICROSOFT  && ENABLE_MICROSOFT=1
  is_unset ENABLE_COCKPIT    && ENABLE_COCKPIT=1
  is_unset ADMIN_SOURCE    && ADMIN_SOURCE=""
  is_unset UPGRADE_MODE      && UPGRADE_MODE=full
  is_unset UPGRADE_EXCLUDE   && UPGRADE_EXCLUDE=""
  [[ $UPGRADE_MODE == none ]] && UPGRADE_EXCLUDE=""
  if is_unset AUTO_UPDATES; then AUTO_UPDATES=no; auto_active && AUTO_UPDATES=keep; fi
  is_unset AUTO_REBOOT       && AUTO_REBOOT=never
  is_unset AUTO_TIME         && AUTO_TIME=""
  if [[ $AUTO_UPDATES == no || $AUTO_UPDATES == keep ]]; then
    [[ $AUTO_REBOOT == never && -z $AUTO_TIME ]] || note "--auto-reboot et --auto-time ignorés : préciser aussi --auto-updates."
    AUTO_REBOOT=never; AUTO_TIME=""
  fi
  if [[ $AUTO_REBOOT != never && $AUTO_UPDATES != security && $AUTO_UPDATES != all ]]; then
    note "--auto-reboot ignoré : rien n'est installé automatiquement en mode « $AUTO_UPDATES »."; AUTO_REBOOT=never
  fi
  if [[ $AUTO_REBOOT != never ]] && ! auto_reboot_ok; then
    warn "--auto-reboot non pris en charge par $AUTOSEC_PKG ici (EL8 / EL9 : dnf 4.14 et avant ; EL7 : yum-cron) : redémarrer soi-même après les mises à jour (needs-restarting -r)."
    AUTO_REBOOT=never
  fi
  is_unset APPS              && APPS=""
  local v
  for v in PKG_GROUPS FLATPAKS PHP_VER NODE_VER PG_VER JAVA_VERS PYTHON_VERS KERNEL_FLAVOR MODULES USER_PKGS LOCK_PKGS KERNELS_KEEP; do
    is_unset "$v" && printf -v "$v" '%s' ""
  done
  if [[ -n $PHP_VER && $ENABLE_REMI == 0 ]]; then note "PHP $PHP_VER demandé : dépôt Remi activé."; fi
  [[ -n $PHP_VER ]] && ENABLE_REMI=1
  [[ -n $FLATPAKS ]] && ENABLE_FLATPAK=1
  is_unset FEDORA_ERASE      && FEDORA_ERASE=0
  is_unset FEDORA_TARGET     && FEDORA_TARGET=0
  if [[ $FEDORA_TARGET != 0 ]]; then
    if [[ $FAMILY != fedora || $OS_ID != fedora ]]; then
      note "--fedora-upgrade ignorée : réservée à Fedora (EL : Leapp ou ELevate)."; FEDORA_TARGET=0
    else
      [[ $FEDORA_TARGET == next ]] && FEDORA_TARGET=$((FEDORA_VER + 1))
      if (( FEDORA_TARGET != FEDORA_VER + 1 && FEDORA_TARGET != FEDORA_VER + 2 )); then
        warn "Fedora $FEDORA_TARGET refusée : depuis Fedora $FEDORA_VER, seules les versions $((FEDORA_VER + 1)) et $((FEDORA_VER + 2)) sont prises en charge."
        FEDORA_TARGET=0
      fi
    fi
  fi
  if [[ $FEDORA_TARGET != 0 && $UPGRADE_MODE != full ]]; then
    note "Mise à niveau de Fedora : mise à jour complète préalable (recommandée par dnf), au lieu de « $(upgrade_label "$UPGRADE_MODE") »."
    UPGRADE_MODE=full
  fi
  if [[ $FAMILY == centos ]] && [[ $UPGRADE_MODE == security || $UPGRADE_MODE == minimal || $AUTO_UPDATES == security ]]; then
    note "$OS_NAME ne publie pas d'avis de sécurité : les modes « security » et « minimal » n'y installent rien (choisir full ou all)."
  fi
  if is_unset REBOOT; then if (( INTERACTIVE )); then REBOOT=ask; else REBOOT=no; fi; fi
  [[ $FAMILY == al2023 ]] && al2023_defaults
  if [[ $OS_ID == cloudlinux ]]; then        # son noyau porte l'isolation des clients
    [[ -n $KERNEL_FLAVOR ]] && note "Noyau $KERNEL_FLAVOR refusé : CloudLinux fournit le sien."
    KERNEL_FLAVOR=""
  fi
  return 0
}
# al2023_defaults : Amazon Linux 2023 n'a ni EPEL, ni Remi, ni RPM Fusion, ni modules.
# Ses dépôts sont figés sur la version installée : sans releasever=latest, aucune mise
# à jour n'est visible.
al2023_defaults() {
  ENABLE_REMI=0; ENABLE_MULTIMEDIA=0; ENABLE_FLATPAK=0; FLATPAKS=""; EXTRA_REPOS=0
  [[ $PROFILE == desktop ]] && note "Amazon Linux 2023 est un système serveur : applications de bureau, codecs et Flatpak ignorés."
  if [[ -n $MODULES ]]; then note "Amazon Linux 2023 n'a pas de modules dnf : --modules ignoré (les versions sont des paquets, ex. nodejs22)."; MODULES=""; fi
  if [[ $UPGRADE_MODE == none ]]; then
    note "Amazon Linux 2023 reste figée sur sa version actuelle (--upgrade none) ; pour la suivante : dnf upgrade --releasever=latest."
  else PMC+=(--releasever=latest); fi
}
# al2023_unlock : version « latest » permanente, indispensable aux mises à jour automatiques.
al2023_unlock() {
  local f=/etc/dnf/vars/releasever
  [[ -r $f && $(<"$f") == latest ]] && return 0
  write_file "$f" latest 644
  note "Amazon Linux 2023 suit désormais la dernière version de ses dépôts ($f) ; supprimer ce fichier pour la figer de nouveau."
}

# recap : récapitulatif des choix (affiché avant confirmation, écrit dans le journal).
recap() {
  local n c
  # row LIBELLÉ VALEUR : colonnes alignées quelle que soit la locale (les octets de
  # suite UTF-8 des accents sont retirés avant de compter les caractères)
  row() { local w; w=$(printf %s "$1" | LC_ALL=C tr -d '\200-\277' | wc -c)
          printf '  %s%*s %s\n' "$1" $(( 24 - w )) "" "$2"; }
  row "Système" "$OS_NAME ($REL, $ARCH, $PM)$( (( IS_VM )) && echo ", VM ${HYPERVISOR}")$( (( IS_CONTAINER )) && echo ', conteneur')"
  row "Profil" "$(profile_label "$PROFILE")"
  row "Proxy" "${PROXY_URL:-aucun}${PROXY_USER:+ (identifiant : $PROXY_USER)}${PROXY_SRC:+ [$PROXY_SRC]}"
  if [[ -n $PROXY_URL ]]; then
    local perm; perm=$(yn "$PERSIST_PROXY")
    [[ $PERSIST_PROXY == 1 && -n $PROXY_USER ]] && perm="non (identifiant : à configurer à la main)"
    row "  sans proxy | permanent" "$NO_PROXY_LIST | $perm"
  fi
  row "Proxy PAC (graphique)" "${PAC_URL:-inchangé}"
  row "Firmware" "$(fw_label "$FIRMWARE")"
  (( IS_VM && ! IS_CONTAINER )) && row "Outils invité" "$( [[ $GUEST_TOOLS == auto ]] && guest_label || echo non)"
  row "Dépôts" "$(repo_summary)"
  [[ $PROFILE == desktop ]] && row "Codecs | Flatpak" "$(yn "$ENABLE_MULTIMEDIA") | $(yn "$ENABLE_FLATPAK")"
  row "Cockpit" "$(yn "$ENABLE_COCKPIT")"
  if [[ $ENABLE_COCKPIT == 1 ]] || has_app netdata || has_app grafana; then
    row "Consoles web : accès" "${ADMIN_SOURCE:-toute la zone du pare-feu}"
  fi
  [[ $FAMILY == fedora ]] && row "Version Fedora" "$(fedora_target_label)"
  row "Applications" "${APPS:-aucune}"
  [[ -n $FLATPAKS ]] && row "Flatpak (Flathub)" "$FLATPAKS"
  row "Groupes de paquets" "${PKG_GROUPS:-aucun}"
  row "Versions" "$(versions_summary)"
  row "Mise à jour maintenant" "$(upgrade_label "$UPGRADE_MODE")${UPGRADE_EXCLUDE:+ (sauf $UPGRADE_EXCLUDE)}"
  local auto; auto=$(auto_label "$AUTO_UPDATES")
  if [[ $AUTO_UPDATES != no && $AUTO_UPDATES != keep ]]; then
    auto+=", ${AUTO_TIME:-vers 6 h}"
    [[ $AUTO_UPDATES == security || $AUTO_UPDATES == all ]] && auto+=", redémarrage : $(auto_reboot_label "$AUTO_REBOOT")"
  fi
  row "Mises à jour auto." "$auto"
  row "Redémarrage final" "$(reboot_label "$REBOOT")"
  row "Mode" "$( (( DRY_RUN )) && echo 'SIMULATION (aucune modification)' || echo 'réel')"
  for n in "${NOTICES[@]}"; do printf '  ! %s\n' "$n"; done
}

# wizard : enchaîne les sept étapes, applique les valeurs par défaut, affiche le
# récapitulatif et demande confirmation (sinon sortie sans rien modifier).
wizard() {
  local go
  printf '\n%sConfigEL %s%s : %s (%s, %s)\n' "$BOLD" "$SCRIPT_VERSION" "$NORM" "$OS_NAME" "$REL" "$ARCH"
  echo "Entrée = valeur proposée entre crochets. Ctrl+C = abandon (rien n'est encore modifié)."
  title "1/7 Profil"
  if is_unset PROFILE; then
    local def=2; [[ $DETECTED_PROFILE == desktop ]] && def=1
    echo "  Détecté : $(profile_label "$DETECTED_PROFILE")"
    ask_menu PROFILE "Type de machine :" "$def" \
      "desktop|Poste de travail (interface graphique, codecs, Flatpak)" "server|Serveur"
  else
    echo "  Fixé par option : $(profile_label "$PROFILE")"
  fi
  title "2/7 Proxy";          wizard_proxy
  title "3/7 Firmware, virtualisation et version du système"; wizard_firmware; wizard_guest; wizard_fedora_upgrade
  title "4/7 Applications";   wizard_apps
  title "5/7 Groupes de paquets et versions"; wizard_groups; wizard_versions
  title "6/7 Mises à jour";   wizard_updates
  title "7/7 Autres options"; wizard_options
  apply_defaults
  title "Récapitulatif";      recap
  echo
  ask_yn go "Lancer la configuration$( (( DRY_RUN )) && echo ' (simulation)') ?" o
  (( go )) || { echo "Abandon : rien n'a été modifié."; exit 0; }
}

# start_log : crée le journal (droits 600) ; toute la sortie suivante y est copiée.
start_log() {
  mkdir -p "$LOG_DIR" && chmod 700 "$LOG_DIR"
  LOG_FILE="$LOG_DIR/configel-$(printf '%(%Y%m%d-%H%M%S)T' -1).log"
  { printf 'ConfigEL %s - %(%F %T)T\n' "$SCRIPT_VERSION" -1; (( INTERACTIVE )) && recap; } > "$LOG_FILE"
  chmod 600 "$LOG_FILE"
  exec > >(tee -a "$LOG_FILE") 2>&1
  info "Journal : $LOG_FILE"
}

# ===================== 12. APPLICATIONS COMPLÉMENTAIRES ======================
# Ajouter une application : sa clé dans APP_KEYS (section 2), son libellé
# (app_label), sa règle d'applicabilité (app_ok) et sa fonction app_<clé>.
has_app() { [[ ,$APPS, == *",$1,"* ]]; }                       # has_app CLÉ : application choisie
# rpmfusion_needed : RPM Fusion est requis par les codecs, le pilote NVIDIA ou VLC.
rpmfusion_needed() {
  (( ENABLE_MULTIMEDIA )) || { has_app nvidia && app_ok nvidia; } || { has_app vlc && app_ok vlc; }
}
# app_label CLÉ : libellé affiché dans l'assistant et le journal.
app_label() {
  case $1 in
    chrome)    echo "Google Chrome" ;;
    edge)      echo "Microsoft Edge" ;;
    brave)     echo "Brave (navigateur)" ;;
    office)    echo "Bureautique : LibreOffice (FR) + Thunderbird" ;;
    remmina)   echo "Remmina (bureau à distance RDP / VNC)" ;;
    vlc)       echo "VLC (lecteur multimédia, RPM Fusion)" ;;
    keepassxc) echo "KeePassXC (gestionnaire de mots de passe)" ;;
    podman)    echo "Outils conteneurs Podman (buildah, skopeo, podman-compose)" ;;
    grafana)   echo "Grafana (dépôt officiel + serveur, port 3000)" ;;
    netdata)   echo "Netdata (supervision temps réel, dépôt officiel, port 19999)" ;;
    reseau)    echo "Outils réseau (nmap, wireshark, mtr, iperf3...)" ;;
    vscode)    echo "Visual Studio Code" ;;
    intune)    echo "Microsoft Intune : application d'inscription du poste (+ Edge)" ;;
    nvidia)    echo "Pilote NVIDIA propriétaire (RPM Fusion, akmod)" ;;
    docker)    echo "Docker CE (remplace podman-docker / runc si besoin)" ;;
    hashicorp) echo "Dépôt HashiCorp (Terraform, Vault, Packer...)" ;;
    gh)        echo "GitHub CLI (gh)" ;;
    elrepo)    echo "ELRepo (pilotes matériels récents)" ;;
    admin)     echo "Outils d'administration (vim, tmux, htop, git, rsync, tcpdump...)" ;;
    fail2ban)  echo "Fail2ban (blocage des attaques SSH)" ;;
    *)         echo "$1" ;;
  esac
}
# Vrai si l'application s'applique à ce système (famille, version, architecture, profil, matériel).
app_ok() {
  local recent=0 x64=0 x64arm=0 desk=0
  [[ $FAMILY == fedora ]] && recent=1
  (( EL >= 8 )) && recent=1
  [[ $ARCH == x86_64 ]] && x64=1
  [[ $ARCH == x86_64 || $ARCH == aarch64 ]] && x64arm=1
  [[ $PROFILE == desktop ]] && desk=1
  if [[ $FAMILY == al2023 ]]; then          # système serveur : pas d'applications de bureau
    case $1 in chrome|edge|brave|vscode|intune|office|remmina|vlc|keepassxc|nvidia|elrepo) return 1 ;; esac
  fi
  case $1 in
    chrome|edge) (( recent && x64 && desk )) ;;
    brave)       (( recent && x64arm && desk )) ;;
    office|remmina|vlc) (( desk )) ;;
    keepassxc)   (( recent && desk )) ;;               # retiré de l'archive EPEL 7
    podman)      [[ $FAMILY != amzn ]] && (( recent )) ;;
    grafana)     (( recent && x64arm )) ;;
    netdata)     [[ $FAMILY != amzn ]] && (( recent && x64arm )) ;;
    reseau)      return 0 ;;
    vscode)      (( recent && x64arm && desk )) ;;
    intune)      [[ $FAMILY == rhel ]] && (( (EL == 9 || EL == 10) && x64 && desk )) ;;
    nvidia)      (( recent && desk )) && has_gpu 0x10de ;;
    docker)      [[ $FAMILY != amzn ]] && (( recent && x64arm )) ;;
    hashicorp)   (( x64arm )) && { (( recent )) || [[ $FAMILY == amzn ]]; } ;;   # plus publié pour EL7
    elrepo)      [[ $OS_ID != cloudlinux ]] || return 1
                 [[ $FAMILY == rhel || $FAMILY == centos || $FAMILY == clone || $FAMILY == ol ]] && (( EL >= 8 )) ;;
    gh|admin|fail2ban) return 0 ;;
    *) return 1 ;;
  esac
}
# app_hint CLÉ : précision ajoutée au libellé dans l'assistant.
app_hint() {
  case $1 in
    nvidia)   echo " - carte NVIDIA détectée" ;;
    intune)   echo " - RHEL 9/10, session GNOME" ;;
    fail2ban) [[ $PROFILE == server ]] && echo " - conseillé sur un serveur exposé" ;;
    netdata|grafana) echo " - console web ouverte au pare-feu" ;;
  esac
}
# add_repo ID FICHIER CONTENU : crée le dépôt s'il n'existe pas ; s'il existe déjà sous
# cet identifiant (ex. google-chrome fourni par Fedora), l'active simplement.
add_repo() {    # add_repo identifiant fichier contenu
  local k; k=$(sed -n 's|^gpgkey=\(https://.*\)|\1|p' <<<"$3")
  repo_key "$1" "$k" || { warn "Dépôt $1 non ajouté : sa clé n'a pas pu être contrôlée."; return 1; }
  if grep -qxF -- "$1" <<<"$(known_repos)"; then pm_enable "$1"; return; fi
  write_file "/etc/yum.repos.d/$2" "$3" 644 && repo_check "$1"
}
# ---- Installateurs : une fonction app_<clé> par entrée du catalogue ----------
# Script relançable : un logiciel déjà présent est détecté et sauté, ou son
# installation ne change rien (dnf / yum ne réinstallent pas un paquet présent).
app_chrome() {
  installed google-chrome-stable && { info "Déjà présent : Google Chrome"; return 0; }
  add_repo google-chrome google-chrome.repo "[google-chrome]
name=google-chrome
baseurl=https://dl.google.com/linux/chrome/rpm/stable/x86_64
enabled=1
gpgcheck=1
gpgkey=https://dl.google.com/linux/linux_signing_key.pub" || return 0
  run "${PMC[@]}" install google-chrome-stable
}
app_edge() {
  [[ $EDGE_DONE == 1 ]] && return 0; EDGE_DONE=1         # appelé aussi par app_intune
  installed microsoft-edge-stable && { info "Déjà présent : Microsoft Edge"; return 0; }
  add_repo microsoft-edge microsoft-edge.repo "[microsoft-edge]
name=microsoft-edge
baseurl=https://packages.microsoft.com/yumrepos/edge/
enabled=1
gpgcheck=1
gpgkey=$MS_KEY" || return 0
  run "${PMC[@]}" install microsoft-edge-stable
}
app_vscode() {
  installed code && { info "Déjà présent : Visual Studio Code"; return 0; }
  add_repo code vscode.repo "[code]
name=Visual Studio Code
baseurl=https://packages.microsoft.com/yumrepos/vscode
enabled=1
autorefresh=1
type=rpm-md
gpgcheck=1
gpgkey=$MS_KEY" || return 0
  run "${PMC[@]}" install code
}
# Intune (RHEL 9/10) : Edge + dépôt Microsoft propre à la version (clé différente en 10).
app_intune() {
  app_edge                                          # Edge est un prérequis de l'inscription
  installed intune-portal && { info "Déjà présent : Microsoft Intune"; return 0; }
  if (( EL >= 10 )); then                           # RHEL 10 : nouvelle clé de signature Microsoft
    installed packages-microsoft-prod || add_repo microsoft-prod-rhel10 microsoft-prod-rhel10.repo "[microsoft-prod-rhel10]
name=Microsoft prod - RHEL 10
baseurl=https://packages.microsoft.com/rhel/10/prod
enabled=1
gpgcheck=1
gpgkey=$MS_KEY2" || return 0
  else
    add_repo "microsoft-rhel$EL.0-prod" "microsoft-rhel$EL.0-prod.repo" "[microsoft-rhel$EL.0-prod]
name=Microsoft prod - RHEL $EL
baseurl=https://packages.microsoft.com/yumrepos/microsoft-rhel$EL.0-prod
enabled=1
gpgcheck=1
gpgkey=$MS_KEY" || return 0
  fi
  run "${PMC[@]}" install intune-portal && \
    note "Intune : l'utilisateur inscrit ensuite le poste depuis l'application « Microsoft Intune » (session GNOME)."
}
# Pilote NVIDIA (RPM Fusion, akmod) : module recompilé à chaque noyau ; Secure Boot signalé.
app_nvidia() {
  installed akmod-nvidia && { info "Déjà présent : pilote NVIDIA"; return 0; }
  local p=(akmod-nvidia)
  [[ $FAMILY == fedora ]] && p+=(xorg-x11-drv-nvidia-cuda)
  if run "${PMC[@]}" install "${p[@]}"; then
    REBOOT_NEEDED=1
    note "NVIDIA : le module se compile après l'installation (quelques minutes) ; attendre la fin avant de redémarrer."
    if mokutil --sb-state 2>/dev/null | grep -qi enabled; then
      note "Secure Boot actif : signer le module NVIDIA (kmodgenca -a ; mokutil --import /etc/pki/akmods/certs/public_key.der), puis valider la clé au redémarrage."
    fi
  fi
}
# Docker CE : dépôt Docker (fedora, centos pour CentOS/dérivés, rhel pour RHEL/OL) ;
# --allowerasing retire seulement ce qui entre en conflit (runc, podman-docker...).
app_docker() {
  if [[ $FAMILY == al2023 ]]; then          # Docker Inc. ne publie pas pour Amazon Linux : paquet d'AWS
    if pkg_install docker || (( DRY_RUN )); then svc_enable docker; fi
    return 0
  fi
  local d=rhel
  [[ $FAMILY == fedora ]] && d=fedora
  [[ $FAMILY == centos || $FAMILY == clone ]] && d=centos
  add_repo docker-ce-stable docker-ce.repo "[docker-ce-stable]
name=Docker CE Stable - \$basearch
baseurl=https://download.docker.com/linux/$d/\$releasever/\$basearch/stable
enabled=1
gpgcheck=1
gpgkey=https://download.docker.com/linux/$d/gpg" || return 0
  if run "${PMC[@]}" install --allowerasing docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin; then
    svc_enable docker
    note "Docker : ajouter les comptes autorisés au groupe docker (usermod -aG docker <compte>) ; ce groupe donne l'équivalent d'un accès root."
  fi
}
app_hashicorp() {
  local d="RHEL/\$releasever"
  [[ $FAMILY == fedora ]] && d="fedora/\$releasever"
  [[ $FAMILY == amzn || $FAMILY == al2023 ]] && d=AmazonLinux/latest
  add_repo hashicorp hashicorp.repo "[hashicorp]
name=HashiCorp Stable - \$basearch
baseurl=https://rpm.releases.hashicorp.com/$d/\$basearch/stable
enabled=1
gpgcheck=1
gpgkey=https://rpm.releases.hashicorp.com/gpg" || return 0
  info "Dépôt HashiCorp prêt : installer ensuite terraform, vault, packer... selon le besoin."
}
app_gh() {
  [[ $FAMILY == fedora ]] || add_repo gh-cli gh-cli.repo "[gh-cli]
name=GitHub CLI
baseurl=https://cli.github.com/packages/rpm
enabled=1
gpgcheck=1
gpgkey=https://cli.github.com/packages/githubcli-archive-keyring.asc" || return 0
  pkg_install gh
}
# ELRepo (EL8-10) : paquet du dépôt extras s'il existe (Rocky, Alma), sinon URL ELRepo.
app_elrepo() {
  installed elrepo-release && { info "Déjà présent : elrepo-release"; return 0; }
  if pm_available elrepo-release; then run "${PMC[@]}" install elrepo-release     # extras Rocky / Alma
  else
    local k=https://www.elrepo.org/RPM-GPG-KEY-v2-elrepo.org
    (( EL >= 10 )) || k+=" https://www.elrepo.org/RPM-GPG-KEY-elrepo.org"          # ancienne clé, refusée par EL10
    # shellcheck disable=SC2086  # découpage voulu : deux adresses
    import_key $k && run "${PMC[@]}" install "https://www.elrepo.org/elrepo-release-$EL.el$EL.elrepo.noarch.rpm"
  fi
  installed elrepo-release && release_check elrepo-release
  info "ELRepo : noyaux récents disponibles dans le dépôt elrepo-kernel (désactivé par défaut)."
  [[ $FAMILY == ol ]] && note "ELRepo sur Oracle Linux : ses pilotes visent le noyau RHCK, pas le noyau UEK."
}
# Outils d'administration courants ; chrony activé pour l'heure.
app_admin() {
  local p=(bash-completion vim-enhanced tmux htop git rsync wget unzip lsof tcpdump bind-utils traceroute chrony)
  if (( EL == 7 )); then p+=(policycoreutils-python); else p+=(policycoreutils-python-utils); fi
  pkg_install "${p[@]}"
  if (( DRY_RUN )) || installed chrony; then svc_enable chronyd; fi
}
app_brave() {
  installed brave-browser && { info "Déjà présent : Brave"; return 0; }
  add_repo brave-browser brave-browser.repo "[brave-browser]
name=Brave Browser
baseurl=https://brave-browser-rpm-release.s3.brave.com/\$basearch
enabled=1
gpgcheck=1
gpgkey=https://brave-browser-rpm-release.s3.brave.com/brave-core.asc" || return 0
  run "${PMC[@]}" install brave-browser
}
# Bureautique : LibreOffice en RPM, ou en Flatpak quand la distribution ne le fournit plus.
app_office() {
  pkg_install libreoffice-writer libreoffice-calc libreoffice-impress libreoffice-langpack-fr thunderbird
  if (( ! DRY_RUN )) && ! installed libreoffice-writer; then     # ex. EL10 : LibreOffice n'est plus en RPM
    if [[ $ENABLE_FLATPAK == 1 ]] && command -v flatpak >/dev/null 2>&1; then
      info "LibreOffice indisponible en RPM : la version Flatpak sera installée."
      FLATPAKS+="${FLATPAKS:+,}org.libreoffice.LibreOffice"; ENABLE_FLATPAK=1
    else
      note "LibreOffice indisponible en RPM ici : l'installer depuis Flathub."
    fi
  fi
}
app_remmina()   { pkg_install remmina remmina-plugins-rdp remmina-plugins-vnc remmina-plugins-secret; }
app_vlc()       { pkg_install vlc; }
app_keepassxc() { pkg_install keepassxc; }
app_podman() {
  local p=(podman buildah skopeo podman-compose)
  [[ $ENABLE_COCKPIT == 1 ]] && p+=(cockpit-podman)
  [[ $FAMILY == fedora ]] && p+=(toolbox)
  pkg_install "${p[@]}"
}
# Grafana : dépôt officiel. Pas de « sslcacert » : le fichier ca-bundle.crt cité par
# l'exemple de Grafana n'existe plus depuis Fedora 44 ; les certificats du système
# sont utilisés par défaut (sslverify reste actif). Un fichier écrit par une version
# précédente du script est corrigé.
app_grafana() {
  local f=/etc/yum.repos.d/grafana.repo old=/etc/pki/tls/certs/ca-bundle.crt
  if [[ -f $f && ! -e $old ]] && grep -qxF "sslcacert=$old" "$f"; then
    run sed -i "\\|^sslcacert=$old\$|d" "$f"
  fi
  add_repo grafana grafana.repo "[grafana]
name=grafana
baseurl=https://rpm.grafana.com
repo_gpgcheck=1
enabled=1
gpgcheck=1
gpgkey=https://rpm.grafana.com/gpg.key
sslverify=1" || return 0
  if pkg_install grafana; then
    svc_enable grafana-server
    fw_open "Grafana (port 3000)" 3000/tcp
    note "Grafana : http://<adresse>:3000, compte admin / admin à changer dès la première connexion."
  fi
}
# Netdata : dépôt officiel de Netdata (les paquets de Fedora et d'EPEL ne sont plus
# suivis) ; service, port 19999 ouvert au pare-feu (tableau de bord sans authentification).
app_netdata() {
  local d=el v=$EL
  [[ $FAMILY == ol ]] && d=ol
  [[ $FAMILY == fedora ]] && { d=fedora; v=$FEDORA_VER; }
  [[ $FAMILY == al2023 ]] && { d=amazonlinux; v=2023; }
  add_repo netdata netdata.repo "[netdata]
name=Netdata (stable)
baseurl=https://repository.netdata.cloud/repos/stable/$d/$v/\$basearch/
enabled=1
gpgcheck=1
repo_gpgcheck=1
gpgkey=https://repository.netdata.cloud/netdatabot.gpg.key" || return 0
  if pkg_install netdata; then
    svc_enable netdata
    fw_open "Netdata (port 19999)" 19999/tcp
    if [[ -n $ADMIN_SOURCE ]]; then note "Netdata : http://<adresse>:19999 (sans authentification), réservé à $ADMIN_SOURCE."
    else note "Netdata : http://<adresse>:19999, sans authentification : limiter l'accès au réseau d'administration (--admin-source)."; fi
  fi
}
# Outils réseau ; Wireshark : interface graphique sur un poste, ligne de commande
# (tshark) sur un serveur. Noms des paquets différents sur EL7.
app_reseau() {
  local p=(nmap nmap-ncat mtr iperf3 whois socat)
  if (( EL == 7 )); then
    p+=(wireshark); [[ $PROFILE == desktop ]] && p+=(wireshark-gnome)
  elif [[ $PROFILE == desktop ]]; then p+=(wireshark)
  else p+=(wireshark-cli); fi
  pkg_install "${p[@]}"
}
# ssh_ports : ports où sshd écoute, et celui de la session en cours.
ssh_ports() {
  { sshd -T 2>/dev/null | sed -n 's/^port //p'; echo "${SSH_CONNECTION##* }"; } | grep -xE '[0-9]{1,5}' | sort -un
}
# Fail2ban : protection SSH (règle sshd activée dans un fichier dédié, non écrasé).
app_fail2ban() {
  local ports; ports=$(ssh_ports | paste -sd, -)       # sans cela, seul le port 22 serait bloqué
  pkg_install fail2ban
  if (( DRY_RUN )) || installed fail2ban-server || installed fail2ban; then
    [[ -f /etc/fail2ban/jail.d/configel-sshd.local ]] || write_file /etc/fail2ban/jail.d/configel-sshd.local "# Généré par ConfigEL.sh
[sshd]
enabled = true
port = ${ports:-ssh}" 644
    svc_enable fail2ban
  fi
}

# ========================= 13. GROUPES ET VERSIONS ===========================
# Groupes proposés selon la famille : « identifiant|libellé » (^ = environnement complet)
group_catalog() {
  case $FAMILY in
    fedora) printf '%s\n' \
      "security-lab|Security Lab : audit, tests d'intrusion, forensique (Fedora Security Lab)" \
      "development-tools|Outils de développement" \
      "c-development|Développement C/C++" \
      "rpm-development-tools|Création de paquets RPM" \
      "container-management|Gestion de conteneurs (Podman, Buildah)" \
      "virtualization|Virtualisation KVM (libvirt, virt-manager)" \
      "system-tools|Outils système" \
      "libreoffice|Suite LibreOffice" \
      "design-suite|Design Suite (GIMP, Inkscape, Blender...)" \
      "sound-and-video|Son et vidéo" \
      "python-science|Python scientifique" ;;
    amzn|al2023) printf '%s\n' "development|Outils de développement" ;;
    *)
      if (( EL == 7 )); then printf '%s\n' \
        "development|Outils de développement" \
        "security-tools|Outils de sécurité (OpenSCAP, AIDE...)" \
        "system-admin-tools|Outils d'administration système" \
        "virtualization-hypervisor|Hyperviseur KVM" \
        "smart-card|Cartes à puce" \
        "^gnome-desktop-environment|Environnement de bureau GNOME"
      else printf '%s\n' \
        "development|Outils de développement (gcc, make, git...)" \
        "rpm-development-tools|Création de paquets RPM" \
        "container-management|Gestion de conteneurs (Podman, Buildah, Skopeo)" \
        "security-tools|Outils de sécurité (OpenSCAP, AIDE...)" \
        "system-tools|Outils système" \
        "network-server|Serveurs réseau (DHCP, DNS...)" \
        "virtualization-hypervisor|Hyperviseur KVM" \
        "headless-management|Administration à distance" \
        "smart-card|Cartes à puce" \
        "^graphical-server-environment|Environnement « Server with GUI »"
      fi ;;
  esac
}
flatpak_id() {   # alias courts acceptés par --flatpaks
  case ${1,,} in
    slack) echo com.slack.Slack ;;          zoom) echo us.zoom.Zoom ;;
    signal) echo org.signal.Signal ;;       bitwarden) echo com.bitwarden.desktop ;;
    keepassxc) echo org.keepassxc.KeePassXC ;; spotify) echo com.spotify.Client ;;
    obs) echo com.obsproject.Studio ;;      postman) echo com.getpostman.Postman ;;
    dbeaver) echo io.dbeaver.DBeaverCommunity ;; libreoffice) echo org.libreoffice.LibreOffice ;;
    *) echo "$1" ;;
  esac
}
# versions_summary : résumé des versions demandées (récapitulatif).
versions_summary() {
  local v=()
  [[ -n $PHP_VER ]]       && v+=("PHP $PHP_VER")
  [[ -n $NODE_VER ]]      && v+=("Node.js $NODE_VER")
  [[ -n $PG_VER ]]        && v+=("PostgreSQL $PG_VER")
  [[ -n $JAVA_VERS ]]     && v+=("Java ${JAVA_VERS//,/\/}")
  [[ -n $PYTHON_VERS ]]   && v+=("Python ${PYTHON_VERS//,/\/}")
  [[ -n $KERNEL_FLAVOR ]] && v+=("noyau kernel-$KERNEL_FLAVOR")
  [[ -n $MODULES ]]       && v+=("modules $MODULES")
  [[ -n $USER_PKGS ]]     && v+=("paquets $USER_PKGS")
  [[ -n $LOCK_PKGS ]]     && v+=("figés : $LOCK_PKGS")
  [[ -n $KERNELS_KEEP ]]  && v+=("$KERNELS_KEEP noyaux conservés")
  if (( ${#v[@]} )); then (IFS=,; printf '%s' "${v[*]}" | sed 's/,/, /g'); else printf 'celles de la distribution'; fi
}

# do_groups : installe les groupes choisis (@id ; ^id = environnement complet).
do_groups() {
  [[ -n $PKG_GROUPS ]] || return 0
  step "Groupes de paquets"
  local g l=() a=()
  IFS=, read -r -a l <<<"$PKG_GROUPS"
  for g in "${l[@]}"; do
    if [[ $g == @* ]]; then a+=("$g"); else a+=("@$g"); fi    # ^id -> @^id (environnement)
  done
  pkg_install "${a[@]}"
}

# module_stream NOM FLUX [PAQUET_TÉMOIN] : réinitialise puis active un flux de module
# (EL8/9, dépôts modulaires comme Remi) ; si le témoin est installé, distro-sync.
module_stream() {
  try "${PMC[@]}" module reset "$1"
  run "${PMC[@]}" module enable "$1:$2" || return 1
  # Déjà installé : « install » ne changerait rien, les paquets passent sur le nouveau flux
  if installed "${3:-$1}"; then run "${PMC[@]}" distro-sync "$1*"; fi
}
# ver_php : PHP X.Y par Remi - flux php:remi-X.Y (EL8+, Fedora) ou dépôt remi-phpXY (EL7).
ver_php() {
  if [[ $FAMILY == al2023 ]]; then          # versions parallèles fournies par AWS
    pkg_install "php$PHP_VER-cli" "php$PHP_VER-common" "php$PHP_VER-fpm"; return 0
  fi
  if (( EL == 7 )); then                                    # EL7 : un dépôt par version
    enable_repos "remi-php${PHP_VER//./}"
    if installed php-common; then run "${PMC[@]}" distro-sync 'php*'; fi
  else
    module_stream php "remi-$PHP_VER" php-common
  fi
  pkg_install php-cli php-common php-fpm
  note "PHP $PHP_VER (Remi) : ajouter les extensions voulues (php-mysqlnd, php-pgsql, php-intl...)."
}
# ver_node : Node.js N - flux de module (EL8/9) ou paquet parallèle nodejsN (Fedora, EL10).
ver_node() {
  if (( EL == 7 )); then info "Node.js : versions supplémentaires non gérées sur EL7."; return 0; fi
  if (( EL == 8 || EL == 9 )) && [[ $FAMILY != al2023 ]]; then
    module_stream nodejs "$NODE_VER"; pkg_install nodejs npm
  else                                                              # Fedora, EL10 : paquets parallèles
    if (( DRY_RUN )) || pm_available "nodejs$NODE_VER"; then
      pkg_install "nodejs$NODE_VER" "nodejs$NODE_VER-npm"
      note "Node.js $NODE_VER : paquet parallèle nodejs$NODE_VER ; s'il n'est pas la version par défaut, ses commandes portent son numéro (rpm -ql nodejs$NODE_VER)."
    else                                    # souvent : la version demandée EST celle par défaut
      pkg_install nodejs npm
      note "nodejs$NODE_VER introuvable : Node.js par défaut installé, vérifier sa version avec node --version."
    fi
  fi
}
# ver_postgresql : PostgreSQL N par le dépôt officiel PGDG (EL8+, Fedora) ; le module
# de la distribution est désactivé sur EL8/9 ; l'initialisation reste manuelle.
# Depuis 09/2026, les dépôts PGDG d'EL suivent la version mineure de RHEL, inconnue
# d'Oracle Linux et de CentOS Stream (adresse « rhel-9.- ») : PGDG ne les prend plus
# en charge, la version de la distribution est alors proposée (module sur EL8/9).
ver_postgresql() {
  if (( EL == 7 )) || [[ $FAMILY == amzn ]]; then info "PostgreSQL (PGDG) : EL7 n'est plus pris en charge."; return 0; fi
  if [[ $FAMILY == al2023 ]]; then
    pkg_install "postgresql$PG_VER-server" "postgresql$PG_VER"
    note "PostgreSQL $PG_VER (paquet d'AWS) : initialiser avec postgresql-setup --initdb, puis systemctl enable --now postgresql."
    return 0
  fi
  if [[ $FAMILY == ol ]] || (( IS_STREAM )); then
    if (( EL == 8 || EL == 9 )) && try "${PMC[@]}" module enable "postgresql:$PG_VER"; then
      pkg_install postgresql-server postgresql-contrib
      note "PostgreSQL $PG_VER (module de la distribution, PGDG ne publiant pas pour $OS_NAME) : initialiser avec postgresql-setup --initdb, puis systemctl enable --now postgresql."
    else
      note "PostgreSQL $PG_VER non installé : PGDG ne publie pas pour $OS_NAME, et la distribution ne le fournit pas en module ; voir dnf module list postgresql ou dnf search postgresql."
    fi
    return 0
  fi
  local base=https://download.postgresql.org/pub/repos/yum/reporpms k="$PGDG_KEY-RHEL"
  [[ $ARCH == aarch64 ]] && k="$PGDG_KEY-AARCH64-RHEL"
  if [[ $FAMILY == fedora ]]; then
    ensure_release pgdg-fedora-repo "$k" "$base/F-$FEDORA_VER-$ARCH/pgdg-fedora-repo-latest.noarch.rpm"
  else
    ensure_release pgdg-redhat-repo "$k" "$base/EL-$EL-$ARCH/pgdg-redhat-repo-latest.noarch.rpm"
  fi
  (( EL == 8 || EL == 9 )) && try "${PMC[@]}" module disable postgresql   # sinon le module masque PGDG
  (( DRY_RUN )) || installed pgdg-redhat-repo || installed pgdg-fedora-repo || return 0
  pkg_install "postgresql$PG_VER-server" "postgresql$PG_VER" "postgresql$PG_VER-contrib"
  note "PostgreSQL $PG_VER : initialiser avec /usr/pgsql-$PG_VER/bin/postgresql-$PG_VER-setup initdb, puis systemctl enable --now postgresql-$PG_VER."
}
# ver_java : OpenJDK de la distribution si disponible, sinon Eclipse Temurin (Adoptium).
ver_java() {
  local rv="\$releasever" v name d vs=() distro=() temurin=()
  IFS=, read -r -a vs <<<"$JAVA_VERS"
  for v in "${vs[@]}"; do
    if (( v == 8 )); then name=java-1.8.0-openjdk; else name="java-$v-openjdk"; fi
    [[ $FAMILY == al2023 ]] && name=${name/openjdk/amazon-corretto}
    if installed "$name" || pm_available "$name"; then distro+=("$name"); else temurin+=("temurin-$v-jdk"); fi
  done
  (( ${#distro[@]} )) && pkg_install "${distro[@]}"
  if (( ${#temurin[@]} )); then                  # versions absentes de la distribution : Eclipse Temurin
    d=rhel
    [[ $FAMILY == fedora ]] && d=fedora
    [[ $FAMILY == centos ]] && d=centos
    [[ $FAMILY == amzn || $FAMILY == al2023 ]] && d=amazonlinux
    [[ $FAMILY == al2023 ]] && rv=2023     # son $releasever est une date (2023.12.20261021)
    info "Java via le dépôt Adoptium (Temurin) : ${temurin[*]}"
    add_repo Adoptium adoptium.repo "[Adoptium]
name=Adoptium
baseurl=https://packages.adoptium.net/artifactory/rpm/$d/$rv/\$basearch
enabled=1
gpgcheck=1
gpgkey=https://packages.adoptium.net/artifactory/api/gpg/key/public" && pkg_install "${temurin[@]}"
  fi
  note "Java : choisir la version par défaut avec alternatives --config java."
}
# ver_python : versions parallèles python3.X (EL8+, Fedora) ; pip séparé sur EL.
ver_python() {
  if (( EL == 7 )); then info "Python : versions supplémentaires non gérées sur EL7."; return 0; fi
  local v vs=() p=()
  IFS=, read -r -a vs <<<"$PYTHON_VERS"
  for v in "${vs[@]}"; do
    p+=("python$v"); [[ $FAMILY == fedora ]] || p+=("python$v-pip")
  done
  pkg_install "${p[@]}"
  note "Python : chaque version s'appelle par son numéro (ex. python3.12 -m venv mon_env)."
}
# ver_kernel : noyau ELRepo kernel-lt / kernel-ml (EL8-10) ; Secure Boot signalé.
ver_kernel() {
  if [[ $FAMILY == fedora || $FAMILY == amzn || $FAMILY == al2023 ]] || (( EL < 8 )); then info "Noyau ELRepo : EL8 à EL10 uniquement."; return 0; fi
  app_elrepo
  if run "${PMC[@]}" --enablerepo=elrepo-kernel install "kernel-$KERNEL_FLAVOR"; then
    REBOOT_NEEDED=1
    note "Noyau kernel-$KERNEL_FLAVOR (ELRepo) : les modules externes (NVIDIA, VirtualBox...) peuvent ne pas suivre."
    if mokutil --sb-state 2>/dev/null | grep -qi enabled; then
      note "Secure Boot actif : le noyau ELRepo ne démarrera qu'après enrôlement de la clé ELRepo (elrepo.org, page SecureBootKey)."
    fi
  fi
}
# ver_lock : fige des paquets à leur version installée (plugin sous dnf 4 / yum,
# commande intégrée à dnf5).
ver_lock() {
  local l=()
  case $PM in
    dnf) installed python3-dnf-plugin-versionlock || pkg_install python3-dnf-plugin-versionlock ;;
    yum) installed yum-plugin-versionlock || pkg_install yum-plugin-versionlock ;;
  esac                                             # dnf5 : commande versionlock intégrée
  IFS=, read -r -a l <<<"$LOCK_PKGS"
  run "${PMC[@]}" versionlock add "${l[@]}" && \
    note "Versions figées : $LOCK_PKGS (${PMC[0]} versionlock list / delete pour les gérer)."
}
# do_versions : applique les choix de versions ; le verrouillage vient en dernier
# pour figer les versions qui viennent d'être installées.
do_versions() {
  [[ -n $PHP_VER$NODE_VER$PG_VER$JAVA_VERS$PYTHON_VERS$KERNEL_FLAVOR$MODULES$USER_PKGS$LOCK_PKGS$KERNELS_KEEP ]] || return 0
  step "Versions des logiciels"
  local m l=()
  [[ -n $KERNELS_KEEP ]] && pm_save --setopt=installonly_limit="$KERNELS_KEEP"
  if [[ -n $MODULES ]]; then
    IFS=, read -r -a l <<<"$MODULES"
    for m in "${l[@]}"; do module_stream "${m%%:*}" "${m#*:}"; done
  fi
  [[ -n $PHP_VER ]]       && ver_php
  [[ -n $NODE_VER ]]      && ver_node
  [[ -n $PG_VER ]]        && ver_postgresql
  [[ -n $JAVA_VERS ]]     && ver_java
  [[ -n $PYTHON_VERS ]]   && ver_python
  [[ -n $KERNEL_FLAVOR ]] && ver_kernel
  if [[ -n $USER_PKGS ]]; then IFS=, read -r -a l <<<"$USER_PKGS"; pkg_install "${l[@]}"; fi
  [[ -n $LOCK_PKGS ]]     && ver_lock               # en dernier : fige les versions installées
  return 0
}

# ========================= 14. ÉTAPES D'EXÉCUTION ============================
# Appelées dans l'ordre par le programme principal (section 16). Chacune ne fait
# rien si elle n'a pas été demandée ou ne s'applique pas au système.
# do_proxy : exporte le proxy pour toutes les commandes (dnf/yum, curl, flatpak, fwupd)
# et prépare les options de subscription-manager. Avec identifiant, seules les
# variables d'environnement le portent : le mot de passe n'apparaît pas dans les
# commandes dnf (il reste visible dans celles de subscription-manager, RHEL).
# Un proxy déjà enregistré dans PM_CONF (ancien proxy disparu, par exemple) est
# neutralisé pendant le script si aucun proxy n'est choisi, et signalé sinon.
do_proxy() {
  step "Proxy"
  local eff=$PROXY_URL hp saved
  saved=$(saved_proxy)
  if [[ -z $PROXY_URL ]]; then
    unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY
    if [[ -n $saved ]]; then            # proxy enregistré (peut-être disparu) : neutralisé ici
      if [[ $PM == yum ]]; then PMC+=(--setopt=proxy=_none_); else PMC+=(--setopt=proxy=); fi
      note "Proxy $(hide_cred "$saved") enregistré dans $PM_CONF : ignoré pendant le script ; le retirer de ce fichier s'il n'existe plus."
    fi
    info "Aucun proxy."; return 0
  fi
  hp=$(proxy_hostport)
  [[ -n $PROXY_USER ]] && eff="${PROXY_URL%%://*}://$(urlencode "$PROXY_USER"):$(urlencode "$PROXY_PASS")@$hp"
  export http_proxy=$eff https_proxy=$eff HTTP_PROXY=$eff HTTPS_PROXY=$eff
  export no_proxy=$NO_PROXY_LIST NO_PROXY=$NO_PROXY_LIST
  if [[ -z $PROXY_USER ]]; then
    PMC+=(--setopt="proxy=$PROXY_URL")      # prime sur un proxy enregistré dans PM_CONF
  elif [[ -n $saved && $saved != "$PROXY_URL" ]]; then   # identifiant : variables d'environnement seules
    note "$PM_CONF contient le proxy $(hide_cred "$saved"), qui prime sur $PROXY_URL pour $PM : le corriger si des téléchargements échouent."
  fi
  if [[ $FAMILY == rhel ]]; then
    SM_PROXY=(--proxy="$hp")
    [[ -n $PROXY_USER ]] && SM_PROXY+=(--proxyuser="$PROXY_USER" --proxypassword="$PROXY_PASS")
  fi
  info "Proxy : $PROXY_URL${PROXY_USER:+ (identifiant $PROXY_USER)} | sans proxy : $NO_PROXY_LIST"
}

# do_vault : dépôts de distributions en fin de vie, disparus des miroirs.
#  - CentOS 7, CentOS Linux 8 et Stream 8 : mirror.centos.org n'existe plus, les
#    dépôts sont redirigés vers vault.centos.org (altarch compris) ;
#  - Scientific Linux 7 : arborescence déplacée sous linux/scientific/obsolete/.
# Relançable : seuls les fichiers encore non redirigés sont modifiés.
do_vault() {
  local files
  if (( SL_OBSOLETE )); then
    files=$(grep -l '^[^#]*scientificlinux\.org/linux/scientific/[^o]' /etc/yum.repos.d/*.repo 2>/dev/null)
    if [[ -z $files ]]; then
      (( DRY_RUN )) && info "[simulation] dépôts Scientific Linux redirigés vers linux/scientific/obsolete/"
      return 0
    fi
    step "Dépôts Scientific Linux archivés (obsolete)"
    # shellcheck disable=SC2086  # liste de fichiers
    run sed -i -e '/^mirrorlist=.*scientificlinux\.org/s/^/#/' \
      -e 's|\(scientificlinux\.org/linux/scientific/\)\([^o]\)|\1obsolete/\2|g' $files
    return
  fi
  [[ -n $CENTOS_VAULT ]] || return 0
  files=$(grep -l 'mirror\(list\)\?\.centos\.org' /etc/yum.repos.d/*.repo 2>/dev/null)
  [[ -n $files ]] || { info "Dépôts CentOS déjà redirigés vers vault.centos.org."; return 0; }
  step "Dépôts CentOS archivés (vault.centos.org/$CENTOS_VAULT)"
  # shellcheck disable=SC2086  # liste de fichiers
  run sed -i -e '/^mirrorlist=.*centos\.org/s/^/#/' \
    -e 's|^#[[:space:]]*\(baseurl=https\{0,1\}://mirror\.centos\.org\)|\1|' \
    -e "s|https\{0,1\}://mirror\.centos\.org/altarch/[^/]*/|https://vault.centos.org/altarch/$CENTOS_VAULT/|" \
    -e "s|https\{0,1\}://mirror\.centos\.org/[^/]*/[^/]*/|https://vault.centos.org/$CENTOS_VAULT/|" $files
}

# do_pm_config : outils du gestionnaire, téléchargements parallèles, fastestmirror
# (désactivé derrière un proxy) et proxy permanent si demandé (sans identifiant).
do_pm_config() {
  step "Configuration de $PM"
  installed "$PM_TOOLS" || run "${PMC[@]}" install "$PM_TOOLS"
  if [[ $PM != yum ]]; then
    if [[ -f /etc/dnf/dnf.conf ]] && grep -qx 'fastestmirror=true' /etc/dnf/dnf.conf; then
      run sed -i '/^fastestmirror=true$/d' /etc/dnf/dnf.conf      # doublons laissés par la v1
    fi
    local o=(--setopt=max_parallel_downloads=10)
    if [[ -n $PROXY_URL ]]; then o+=(--setopt=fastestmirror=False); else o+=(--setopt=fastestmirror=True); fi
    pm_save "${o[@]}"
  fi
  if [[ -n $PROXY_URL ]] && (( PERSIST_PROXY )) && [[ -n $PROXY_USER ]]; then
    # Sans le mot de passe, un proxy enregistré casserait dnf (erreur 407) ; avec, il serait lisible.
    note "Proxy avec identifiant : rien n'est rendu permanent. Au besoin, renseigner proxy, proxy_username et proxy_password dans $PM_CONF (fichier lisible par tous)."
  elif [[ -n $PROXY_URL ]] && (( PERSIST_PROXY )); then
    local hp; hp=$(proxy_hostport)
    pm_save --setopt="proxy=$PROXY_URL"
    write_file /etc/profile.d/configel-proxy.sh "# Généré par ConfigEL.sh $SCRIPT_VERSION
export http_proxy=\"$PROXY_URL\" https_proxy=\"$PROXY_URL\" HTTP_PROXY=\"$PROXY_URL\" HTTPS_PROXY=\"$PROXY_URL\"
export no_proxy=\"$NO_PROXY_LIST\" NO_PROXY=\"$NO_PROXY_LIST\"" 644
    [[ $FAMILY == rhel ]] && run subscription-manager config --server.proxy_hostname="${hp%:*}" --server.proxy_port="${hp##*:}"
  fi
}

# do_distro_repos : dépôts officiels utiles de chaque famille (CRB / PowerTools /
# optional, extras...) et, si demandés, les dépôts étendus.
do_distro_repos() {
  step "Dépôts de la distribution"
  local base=() ext=() crb=() r v
  case $FAMILY in
    rhel)
      if ! subscription-manager identity >/dev/null 2>&1; then
        warn "RHEL non enregistré : dépôts Red Hat non activés (subscription-manager register)."; return 0
      fi
      if (( EL == 7 )); then
        v=${VARIANT_ID:-server}
        base=("rhel-7-$v-optional-rpms" "rhel-7-$v-extras-rpms")
        ext=("rhel-7-$v-supplementary-rpms" rhel-ha-for-rhel-7-server-rpms rhel-rs-for-rhel-7-server-rpms
             rhel-7-server-rt-rpms rhel-sap-for-rhel-7-server-rpms rhel-sap-hana-for-rhel-7-server-rpms)
      else
        base=("codeready-builder-for-rhel-$EL-$ARCH-rpms")
        for r in supplementary highavailability resilientstorage rt sap-netweaver sap-solutions; do
          ext+=("rhel-$EL-for-$ARCH-$r-rpms")
        done
        ext+=("satellite-client-6-for-rhel-$EL-$ARCH-rpms")
      fi
      sm_enable run "${base[@]}" && CRB_DONE=1
      (( EL == 7 )) && sm_enable try rhel-7-server-els-rpms      # mises à jour RHEL 7 : abonnement ELS
      (( EXTRA_REPOS )) && sm_enable try "${ext[@]}"
      ;;
    ol)
      if (( EL == 7 )); then
        base=(ol7_latest ol7_optional_latest ol7_addons)
        ext=(ol7_software_collections ol7_kvm_utils ol7_developer)
      else
        base=("ol${EL}_baseos_latest" "ol${EL}_appstream" "ol${EL}_addons" "ol${EL}_codeready_builder")
        # Virtualisation : ol8_kvm_appstream, puis ol9_kvm_utils / ol10_kvm_utils ;
        # noyau RHCK modulaire (MODRHCK) seulement en 8 et 9
        if (( EL == 8 )); then ext=(ol8_kvm_appstream ol8_distro_builder ol8_MODRHCK)
        else ext=("ol${EL}_kvm_utils" "ol${EL}_distro_builder"); (( EL == 9 )) && ext+=(ol9_MODRHCK); fi
      fi
      (( EXTRA_REPOS )) && base+=("${ext[@]}")
      enable_repos "${base[@]}"; CRB_DONE=1
      ;;
    amzn)
      info "Amazon Linux 2 : dépôts amzn2 conservés (EPEL via amazon-linux-extras)."
      ;;
    al2023) info "Amazon Linux 2023 : dépôt amazonlinux conservé." ;;
    fedora)
      info "Fedora : dépôts fedora et updates conservés."
      if (( EXTRA_REPOS )); then        # Chrome, Steam, NVIDIA, PyCharm... (paquet fedora-workstation-repositories)
        if (( DRY_RUN )) || command -v fedora-third-party >/dev/null 2>&1; then
          run fedora-third-party enable
        else
          pkg_install fedora-workstation-repositories && try fedora-third-party enable
        fi
      fi
      ;;
    *)  # CentOS, AlmaLinux, Rocky, Scientific et autres dérivés : détection par nom de dépôt
      base=(extras)
      if ! known_repos | grep -qx extras && known_repos | grep -qx extras-common; then
        base=(extras-common)                  # CentOS Stream 9 et 10
      fi
      if (( EL == 7 )); then
        (( SL_OBSOLETE )) && base+=(sl-extras)   # Scientific Linux 7
        ext=(centosplus)
      else
        mapfile -t crb < <(known_repos | grep -iE "$CRB_RE")
        (( ${#crb[@]} )) && { base+=("${crb[@]}"); CRB_DONE=1; }
        # Identifiants selon la distribution : ha / resilient-storage (Rocky 8), ha (Alma 8)
        ext=(plus ha highavailability resilientstorage resilient-storage nfv rt sap saphana)
      fi
      (( EXTRA_REPOS )) && base+=("${ext[@]}")
      enable_repos "${base[@]}"
      if [[ $FAMILY == centos ]] && (( EL == 7 && EXTRA_REPOS )); then
        note "centosplus remplace certains paquets de base (noyau, postfix...)."
        try "${PMC[@]}" install centos-release-scl centos-release-scl-rh && do_vault
      fi
      ;;
  esac
}

# do_epel (EL uniquement) : EPEL ; Oracle Linux = miroir Oracle + EPEL Fedora ;
# EPEL Next sur CentOS Stream 9 ; outil « crb » en dernier recours pour CRB.
do_epel() {
  [[ $FAMILY == fedora ]] && return 0      # EPEL et CRB n'existent que pour EL
  if [[ $FAMILY == al2023 ]]; then
    step "SPAL (paquets complémentaires d'Amazon, dérivés d'EPEL 9)"
    if installed spal-release; then info "Déjà présent : spal-release"
    elif run "${PMC[@]}" install spal-release; then
      note "SPAL : paquets fournis en l'état, hors support AWS."
    fi
    return 0
  fi
  step "EPEL"
  case $FAMILY in
    amzn)
      if installed epel-release; then info "Déjà présent : epel-release"; else run amazon-linux-extras install -y epel; fi
      epel7_archive
      return 0 ;;
    ol)   # miroir Oracle + EPEL Fedora en complément (le miroir Oracle est incomplet)
      ensure_release "oracle-epel-release-el$EL" "" "oracle-epel-release-el$EL"
      enable_repos "ol${EL}_developer_EPEL" ;;
  esac
  install_fedora_epel
  epel7_archive
  if (( IS_STREAM && EL == 9 )) && ! installed epel-next-release; then    # recommandé par EPEL pour Stream 9
    if pm_available epel-next-release; then run "${PMC[@]}" install epel-next-release
    else import_key "${EPEL_KEY}9" && run "${PMC[@]}" install https://dl.fedoraproject.org/pub/epel/epel-next-release-latest-9.noarch.rpm; fi
  fi
  if (( ! CRB_DONE && EL >= 8 )) && { (( DRY_RUN )) || command -v crb >/dev/null 2>&1; }; then
    try crb enable && CRB_DONE=1      # outil fourni par epel-release
  fi
  return 0
}

# epel7_archive (EL7) : EPEL 7 n'existe plus que sur archives.fedoraproject.org, or
# les fichiers installés par epel-release passent encore par les miroirs (metalink)
# et bloqueraient yum : metalink commenté, baseurl pointé vers les archives.
epel7_archive() {
  (( EL == 7 )) || return 0
  local files
  files=$(grep -l '^[[:space:]]*\(metalink\|mirrorlist\)=.*mirrors\.fedoraproject\.org' /etc/yum.repos.d/epel*.repo 2>/dev/null)
  if [[ -z $files ]]; then
    (( DRY_RUN )) && info "[simulation] EPEL 7 redirigé vers archives.fedoraproject.org"
    return 0
  fi
  info "EPEL 7 : dépôts redirigés vers archives.fedoraproject.org."
  # shellcheck disable=SC2086  # liste de fichiers
  run sed -i -e '/^[[:space:]]*\(metalink\|mirrorlist\)=.*mirrors\.fedoraproject\.org/s/^/#/' \
    -e 's|^#\{0,1\}[[:space:]]*baseurl=https\{0,1\}://download\.[A-Za-z.]*/pub/epel/|baseurl=https://archives.fedoraproject.org/pub/archive/epel/|' $files
}

# install_fedora_epel : epel-release depuis extras, l'URL Fedora, ou les archives (EL7).
install_fedora_epel() {
  local by_name=0
  if installed epel-release; then info "Déjà présent : epel-release"; return 0; fi
  # Les clones fournissent epel-release dans « extras » ; RHEL et Oracle passent par l'URL Fedora.
  if [[ $FAMILY != rhel && $FAMILY != ol ]] && pm_available epel-release; then by_name=1; fi   # requête en lecture seule
  if (( EL >= 8 )); then
    if (( by_name )); then run "${PMC[@]}" install epel-release
    else import_key "$EPEL_KEY$EL" && run "${PMC[@]}" install "https://dl.fedoraproject.org/pub/epel/epel-release-latest-$EL.noarch.rpm"; fi
    return
  fi
  # EL7 : EPEL 7 est archivé sur archives.fedoraproject.org
  (( by_name )) && { run "${PMC[@]}" install epel-release; return; }
  import_key "${EPEL_KEY}7" || return 1
  try "${PMC[@]}" install "https://archives.fedoraproject.org/pub/archive/epel/7/$ARCH/Packages/e/epel-release-7-14.noarch.rpm" && return 0
  info "Création directe du dépôt EPEL 7 (archives)."
  # shellcheck disable=SC2016  # $basearch est une variable yum, pas bash
  write_file /etc/yum.repos.d/epel-archive.repo '[epel]
name=Extra Packages for Enterprise Linux 7 - $basearch (archive)
baseurl=https://archives.fedoraproject.org/pub/archive/epel/7/$basearch/
enabled=1
gpgcheck=1
gpgkey=https://dl.fedoraproject.org/pub/epel/RPM-GPG-KEY-EPEL-7'
}

# do_thirdparty : Remi, Microsoft et RPM Fusion, avec les adresses propres à Fedora ou EL.
do_thirdparty() {
  step "Dépôts tiers"
  local ms="https://packages.microsoft.com/config" k
  if [[ $FAMILY == fedora ]]; then
    # Remi change de clé chaque année : une même clé sert à deux versions de Fedora (44 et 45 : 2026)
    (( ENABLE_REMI )) && ensure_release remi-release "$REMI_KEY$(( 2026 + (FEDORA_VER - 44) / 2 ))" "https://rpms.remirepo.net/fedora/remi-release-$FEDORA_VER.rpm"
    if (( ENABLE_MICROSOFT )); then
      if installed packages-microsoft-prod; then info "Déjà présent : packages-microsoft-prod"
      elif ! import_key "$MS_KEY2"; then :
      elif ! try "${PMC[@]}" install "$ms/fedora/$FEDORA_VER/packages-microsoft-prod.rpm"; then
        info "Pas de configuration Microsoft pour Fedora $FEDORA_VER : celle de RHEL 9 est utilisée."
        import_key "$MS_KEY" && run "${PMC[@]}" install "$ms/rhel/9/packages-microsoft-prod.rpm" && release_check packages-microsoft-prod
      else release_check packages-microsoft-prod
      fi
    fi
    if rpmfusion_needed; then
      ensure_release "rpmfusion-free-release rpmfusion-nonfree-release" "$FUSION_KEY-free-fedora-2020 $FUSION_KEY-nonfree-fedora-2020" \
        "https://mirrors.rpmfusion.org/free/fedora/rpmfusion-free-release-$FEDORA_VER.noarch.rpm" \
        "https://mirrors.rpmfusion.org/nonfree/fedora/rpmfusion-nonfree-release-$FEDORA_VER.noarch.rpm"
      pkg_install rpmfusion-free-release-tainted rpmfusion-nonfree-release-tainted   # libdvdcss...
    fi
  else
    k=$REMI_KEY
    case $EL in 8) k+="2018" ;; 9) k+="2021" ;; 10) k+="2024" ;; esac
    (( ENABLE_REMI )) && ensure_release remi-release "$k" "https://rpms.remirepo.net/enterprise/remi-release-$EL.rpm"
    local md="rhel/$EL"; [[ $FAMILY == al2023 ]] && md=amazonlinux/2023
    k=$MS_KEY; [[ $FAMILY != al2023 ]] && (( EL >= 10 )) && k=$MS_KEY2
    (( ENABLE_MICROSOFT )) && ensure_release packages-microsoft-prod "$k" "$ms/$md/packages-microsoft-prod.rpm"
    if rpmfusion_needed; then
      ensure_release "rpmfusion-free-release rpmfusion-nonfree-release" "$FUSION_KEY-free-el-$EL $FUSION_KEY-nonfree-el-$EL" \
        "https://mirrors.rpmfusion.org/free/el/rpmfusion-free-release-$EL.noarch.rpm" \
        "https://mirrors.rpmfusion.org/nonfree/el/rpmfusion-nonfree-release-$EL.noarch.rpm"
      pkg_install rpmfusion-free-release-tainted rpmfusion-nonfree-release-tainted   # libdvdcss...
    fi
  fi
  (( ENABLE_REMI || ENABLE_MICROSOFT )) || rpmfusion_needed || info "Aucun dépôt tiers demandé."
}

# do_upgrade : mise à jour du système selon UPGRADE_MODE, métadonnées rafraîchies.
#   full     : dnf upgrade          (« dnf update » en est un simple alias)
#   security : dnf upgrade --security / yum update --security
#   minimal  : dnf upgrade-minimal  / yum update-minimal (versions les plus proches
#              qui corrigent un avis publié)
#   sync     : dnf distro-sync      (aligne sur les dépôts, rétrogradation comprise)
#   none     : rien ; les paquets installés ensuite arrivent quand même à jour
# UPGRADE_EXCLUDE tient des paquets à l'écart de cette transaction seulement
# (pour un blocage durable : --versionlock).
do_upgrade() {
  if [[ $UPGRADE_MODE == none ]]; then
    info "Mise à jour du système : non demandée (--upgrade none)."; return 0
  fi
  step "Mise à jour du système ($(upgrade_label "$UPGRADE_MODE"))"
  local cmd=() x=() l=() p
  if [[ -n $UPGRADE_EXCLUDE ]]; then
    IFS=, read -r -a l <<<"$UPGRADE_EXCLUDE"
    for p in "${l[@]}"; do x+=("--exclude=$p"); done
  fi
  if [[ $PM == yum ]]; then
    try yum -q clean expire-cache
    case $UPGRADE_MODE in
      full)     cmd=(upgrade) ;;
      security) cmd=(update --security) ;;
      minimal)  cmd=(update-minimal) ;;
      sync)     cmd=(distro-sync) ;;
    esac
  else
    case $UPGRADE_MODE in
      full)     cmd=(upgrade) ;;
      security) cmd=(upgrade --security) ;;
      minimal)  cmd=(upgrade-minimal) ;;
      sync)     cmd=(distro-sync) ;;
    esac
    cmd+=(--refresh)
  fi
  run "${PMC[@]}" "${cmd[@]}" "${x[@]}"
}

# do_packages : paquets de base en une transaction (Cockpit, fwupd, correctifs
# automatiques, Flatpak, codecs EL ; Fedora a sa propre étape multimédia).
do_packages() {
  step "Installation des paquets"
  local p=("${EXTRA_PKGS[@]}")
  (( ENABLE_COCKPIT ))    && p+=("${COCKPIT_PKGS[@]}")
  [[ $FIRMWARE != no ]]   && p+=(fwupd)
  [[ $AUTO_UPDATES != no && $AUTO_UPDATES != keep ]] && p+=("$AUTOSEC_PKG")
  (( ENABLE_FLATPAK ))    && p+=(flatpak)
  [[ $ENABLE_MULTIMEDIA == 1 && $FAMILY != fedora ]] && p+=("${MULTIMEDIA_PKGS[@]}")
  if (( ${#p[@]} )); then pkg_install "${p[@]}"; else info "Aucun paquet à installer."; fi
}

# do_multimedia_fedora : procédure RPM Fusion - openh264, ffmpeg complet, groupe
# multimedia, pilotes VA-API « freeworld », libdvdcss, pilote Intel si GPU Intel.
do_multimedia_fedora() {
  [[ $FAMILY == fedora && $ENABLE_MULTIMEDIA == 1 ]] || return 0
  step "Multimédia Fedora (RPM Fusion)"
  enable_repos fedora-cisco-openh264                           # H.264 de Cisco (Firefox, GStreamer)
  swap_pkg ffmpeg-free ffmpeg                                  # ffmpeg complet de RPM Fusion
  run "${PMC[@]}" install "${SKIP[@]}" @multimedia --setopt=install_weak_deps=False --exclude=PackageKit-gstreamer-plugin
  swap_pkg mesa-va-drivers mesa-va-drivers-freeworld           # VA-API H.264/H.265 (AMD, Intel ancien)
  swap_pkg mesa-vdpau-drivers mesa-vdpau-drivers-freeworld
  local p=(libdvdcss gstreamer1-plugins-ugly gstreamer1-plugins-bad-freeworld
           rpmfusion-free-appstream-data rpmfusion-nonfree-appstream-data)
  has_gpu 0x8086 && p+=(intel-media-driver)                     # VA-API Intel récent
  pkg_install "${p[@]}"
}

# do_apps : installe chaque application choisie qui s'applique à la machine.
do_apps() {
  [[ -n $APPS ]] || return 0
  step "Applications complémentaires"
  local k list=()
  IFS=, read -r -a list <<<"$APPS"
  for k in "${list[@]}"; do
    if app_ok "$k"; then
      info "-> $(app_label "$k")"; "app_$k"
    else
      info "$(app_label "$k") : non applicable ici ($REL, $ARCH, $(profile_label "$PROFILE")), ignoré."
    fi
  done
  fw_apply
}

# do_guest_tools : outils d'intégration de l'hyperviseur (arrêt propre et sauvegardes
# cohérentes, adresse IP et état remontés à la console, horloge, presse-papiers).
# Agents QEMU et Hyper-V : services « statiques », lancés par udev quand l'hyperviseur
# expose le canal (Proxmox : option « QEMU Guest Agent » de la VM).
do_guest_tools() {
  [[ $GUEST_TOOLS == auto ]] || return 0
  step "Outils d'intégration : $(guest_label)"
  local desk=0 p=() svc=() start=()
  [[ $PROFILE == desktop ]] && desk=1
  case $HYPERVISOR in
    kvm|qemu|bochs)
      p=(qemu-guest-agent); start=(qemu-guest-agent)
      (( desk )) && p+=(spice-vdagent) ;;
    vmware)
      p=(open-vm-tools); svc=(vmtoolsd)
      (( desk )) && p+=(open-vm-tools-desktop) ;;
    microsoft)
      p=(hyperv-daemons); start=(hypervkvpd hypervvssd) ;;
    xen)
      p=(xe-guest-utilities-latest); svc=(xe-linux-distribution) ;;       # EPEL sur EL
    oracle)
      if [[ $FAMILY == fedora ]]; then
        p=(virtualbox-guest-additions); svc=(vboxservice)
      else                                  # EL : pas de paquet maintenu, CD des additions
        p=(gcc make perl bzip2 tar elfutils-libelf-devel "kernel-devel-$(uname -r)")
        (( EL >= 8 )) && p+=(dkms)
        note "VirtualBox : prérequis installés ; insérer le CD des additions (menu Périphériques), puis lancer en root VBoxLinuxAdditions.run depuis ce CD."
      fi ;;
    parallels)
      note "Parallels : installer Parallels Tools depuis le menu Actions de Parallels Desktop (aucun paquet de distribution)."; return 0 ;;
    amazon|google)
      info "Cloud $HYPERVISOR : les agents sont fournis par l'image du fournisseur, rien à ajouter."; return 0 ;;
    *)
      info "Hyperviseur « ${HYPERVISOR:-inconnu} » : aucun outil d'intégration connu."; return 0 ;;
  esac
  pkg_install "${p[@]}"                     # un paquet facultatif absent n'empêche pas la suite
  if (( DRY_RUN )) || installed "${p[0]}"; then
    (( ${#svc[@]} ))   && svc_enable "${svc[@]}"
    (( ${#start[@]} )) && svc_start "${start[@]}"
  fi
  return 0
}

# cockpit_check : la console est démarrée à la demande ; « actif » ne prouve pas qu'elle répond.
cockpit_check() {
  (( DRY_RUN || IS_CONTAINER )) && return 0
  systemctl is-active -q cockpit.socket 2>/dev/null || return 0
  [[ $(systemctl show -p Listen --value cockpit.socket 2>/dev/null) == *9090* ]] || return 0      # port changé par l'administrateur
  curl -q -fsS --noproxy '*' --max-time 20 -o /dev/null http://127.0.0.1:9090/ping 2>/dev/null ||
    warn "Cockpit est installé mais ne répond pas. Diagnostic : journalctl -u 'cockpit*'"
}
# fail2ban_check : sans l'outil de pare-feu qu'il appelle, fail2ban compte les attaques et
# annonce des adresses « bannies », mais ne bloque rien : à signaler.
fail2ban_check() {
  local i action="" besoin=""
  (( DRY_RUN || IS_CONTAINER )) && return 0
  command -v fail2ban-client >/dev/null 2>&1 && systemctl is-active -q fail2ban 2>/dev/null || return 0
  for i in 1 2 3 4 5; do action=$(fail2ban-client get sshd actions 2>/dev/null) && break; sleep 2; done
  case $action in
    *firewallcmd*) firewall-cmd --state >/dev/null 2>&1 || besoin="un pare-feu firewalld actif" ;;
    *nftables*)    command -v nft >/dev/null 2>&1 || besoin="la commande nft (paquet nftables)" ;;
    *iptables*)    command -v iptables >/dev/null 2>&1 || besoin="la commande iptables (paquet du même nom)" ;;
    *ufw*)         ufw status 2>/dev/null | grep -q '^Status: active' || besoin="un pare-feu ufw actif" ;;
    "")            # réglage de l'administrateur s'il n'y a pas le fichier écrit par ces scripts
      compgen -G '/etc/fail2ban/jail.d/config*-sshd.local' >/dev/null && warn "Fail2ban ne surveille pas SSH. Diagnostic : fail2ban-client status" ;;
  esac
  [[ -z $besoin ]] || warn "Fail2ban ne bloquera personne : il lui faut $besoin."
}
# do_checks : contrôles de base (SELinux, pare-feu, heure), signalés dans le bilan,
# sans rien modifier. SELinux : les refus (AVC) apparus pendant l'exécution sont
# comptés dans le journal d'audit, à partir de sa taille au démarrage (AUDIT_START).
do_checks() {
  cockpit_check; fail2ban_check
  local s n progs
  if (( ${#SVC_DEFERRED[@]} )); then
    note "systemd inactif (chroot, kickstart, conteneur) : services activés, démarrés au prochain démarrage : ${SVC_DEFERRED[*]}."
  fi
  if (( ${#SVC_MANUAL[@]} )); then
    note "systemctl absent : services à activer à la main : ${SVC_MANUAL[*]}."
  fi
  if [[ -n $AUDIT_START && -r /var/log/audit/audit.log ]]; then
    s=$(tail -c +"$((AUDIT_START + 1))" /var/log/audit/audit.log 2>/dev/null | grep 'type=AVC')
    if [[ -n $s ]]; then
      n=$(grep -c . <<<"$s")
      progs=$(grep -o 'comm="[^"]*"' <<<"$s" | sort -u | sed 's/comm=//; s/"//g' | paste -sd' ')
      warn "SELinux a bloqué $n action(s) pendant l'exécution (programmes : ${progs:-?}). Diagnostic : ausearch -m AVC -ts today | audit2why"
    fi
  fi
  if command -v getenforce >/dev/null 2>&1; then
    s=$(getenforce 2>/dev/null)
    [[ $s == Enforcing ]] || note "SELinux est en mode « ${s:-inconnu} » : le mode Enforcing est recommandé."
  fi
  systemctl is-active -q firewalld 2>/dev/null || note "Pare-feu firewalld inactif."
  s=$(timedatectl show -p NTP --value 2>/dev/null)
  [[ $s == no ]] && note "Synchronisation horaire désactivée (timedatectl set-ntp true)."
  return 0
}

# do_flatpak : Flathub (filtre Fedora retiré), mise à jour, applications choisies.
do_flatpak() {
  (( ENABLE_FLATPAK )) || return 0
  step "Flatpak"
  if (( ! DRY_RUN )) && ! command -v flatpak >/dev/null 2>&1; then warn "flatpak absent : étape ignorée."; return 0; fi
  flathub_add
  if [[ $FAMILY == fedora ]] && flatpak remote-modify --help 2>&1 | grep -q -- --no-filter; then
    run flatpak remote-modify --no-filter --enable flathub      # retire le filtre Fedora sur Flathub
  fi
  local fu=(flatpak update -y) fin=(flatpak install -y) ids=() l=() f
  if flatpak update --help 2>&1 | grep -q -- --noninteractive; then fu+=(--noninteractive); fi    # absent sur EL7
  if flatpak install --help 2>&1 | grep -q -- --noninteractive; then fin+=(--noninteractive); fi
  run "${fu[@]}"
  if [[ -n $FLATPAKS ]]; then
    IFS=, read -r -a l <<<"$FLATPAKS"
    for f in "${l[@]}"; do ids+=("$(flatpak_id "$f")"); done
    run "${fin[@]}" flathub "${ids[@]}"
  fi
}

# do_firmware : fwupd - liste (check) ou applique (apply) ; options selon la version.
do_firmware() {
  [[ $FIRMWARE == no ]] && return 0
  step "Firmware : $(fw_label "$FIRMWARE")"
  if (( DRY_RUN )); then info "[simulation] fwupdmgr refresh, get-updates$( [[ $FIRMWARE == apply ]] && echo ', update')"; return 0; fi
  command -v fwupdmgr >/dev/null 2>&1 || { warn "fwupdmgr absent : firmware ignoré."; return 0; }
  local h rc y=() f=() u=()
  h=$(fwupdmgr --help 2>&1)                       # options selon la version (EL7 : fwupd 1.0)
  [[ $h == *--assume-yes* ]] && y=(--assume-yes)
  [[ $h == *--force* ]] && f=(--force)
  [[ $h == *--no-reboot-check* ]] && u=(--no-reboot-check)
  try fwupdmgr refresh "${f[@]}" "${y[@]}" </dev/null
  fwupdmgr get-updates "${y[@]}" </dev/null; rc=$?
  case $rc in
    0) if [[ $FIRMWARE == apply ]]; then
         run fwupdmgr update "${y[@]}" "${u[@]}" </dev/null && REBOOT_NEEDED=1
       else
         note "Mises à jour firmware disponibles (détail dans le journal) : relancer avec --firmware apply."
       fi ;;
    2) info "Aucune mise à jour firmware disponible." ;;
    *) warn "fwupdmgr get-updates a échoué (code $rc)." ;;
  esac
}

# nss_systemd : Cockpit tourne sous des comptes créés à la volée par systemd. Amazon Linux 2023
# ne sait pas les retrouver tant que son module n'est pas dans nsswitch.conf : Cockpit ne démarre pas.
nss_systemd() {
  local base nss=/etc/nsswitch.conf
  [[ $FAMILY == al2023 && -f $nss && -e /usr/lib64/libnss_systemd.so.2 ]] || return 0
  for base in passwd group; do
    grep -qE "^$base:.*[[:space:]]systemd" "$nss" || run sed -i -E "s/^$base:.*$/& systemd/" "$nss"
  done
}
# do_cockpit : active Cockpit et l'ouvre au pare-feu (zone entière ou ADMIN_SOURCE).
do_cockpit() {
  (( ENABLE_COCKPIT )) || return 0
  step "Cockpit"
  if (( ! DRY_RUN )) && ! installed cockpit; then note "Cockpit indisponible sur $REL : étape ignorée."; return 0; fi
  nss_systemd
  svc_enable cockpit.socket
  fw_open "Cockpit (port 9090)" cockpit
  fw_apply
}

# do_autoupdates : mises à jour automatiques (dnf-automatic, dnf5-automatic ou
# yum-cron) selon AUTO_UPDATES :
#   check    : vérifier et signaler (journalctl), rien n'est téléchargé
#   download : télécharger, installer soi-même plus tard
#   security : installer les correctifs de sécurité ; all : tout installer
# AUTO_REBOOT règle le redémarrage (option « reboot » de dnf5 et de dnf >= 4.16,
# détectée dans le fichier livré) ; AUTO_TIME fixe l'heure du minuteur systemd.
#   no       : désactive celles déjà en place ; keep : n'y touche pas
do_autoupdates() {
  local dropin="/etc/systemd/system/$AUTOSEC_UNIT.d/configel.conf"
  if [[ $AUTO_UPDATES == keep ]]; then
    info "Mises à jour automatiques déjà actives ($AUTOSEC_UNIT) : inchangées (--no-auto-updates pour les désactiver)."; return 0
  fi
  if [[ $AUTO_UPDATES == no ]]; then
    auto_active || return 0
    step "Mises à jour automatiques : désactivation"
    svc_disable "$AUTOSEC_UNIT"
    return 0
  fi
  step "Mises à jour automatiques : $(auto_label "$AUTO_UPDATES") ($AUTOSEC_PKG)"
  if (( ! DRY_RUN )) && ! installed "$AUTOSEC_PKG"; then
    warn "$AUTOSEC_PKG absent : mises à jour automatiques non activées."; return 0
  fi
  [[ $FAMILY == al2023 ]] && al2023_unlock
  local dl=yes ap=no type=default conf=/etc/dnf/automatic.conf
  case $AUTO_UPDATES in
    check)    dl=no ;;
    security) ap=yes; type=security ;;
    all)      ap=yes ;;
  esac
  if [[ $PM == yum ]]; then
    conf=/etc/yum/yum-cron.conf
    ini_set "$conf" commands update_cmd "$type"
  else          # dnf 4 et dnf5 lisent /etc/dnf/automatic.conf (dnf5 : surcharges seulement)
    ini_set "$conf" commands upgrade_type "$type"
  fi
  ini_set "$conf" commands download_updates "$dl"
  ini_set "$conf" commands apply_updates "$ap"
  if [[ $ap == yes ]] && auto_reboot_ok; then
    ini_set "$conf" commands reboot "$AUTO_REBOOT"
  fi
  if [[ -n $AUTO_TIME ]]; then
    if [[ $PM == yum ]]; then
      note "yum-cron suit cron.daily (anacron) : heure $AUTO_TIME non appliquée."
    else
      # Fichier complémentaire : l'heure remplace celle de la distribution, sans délai aléatoire
      write_file "$dropin" "[Timer]
OnCalendar=
OnCalendar=*-*-* $AUTO_TIME:00
RandomizedDelaySec=0" 644
      if (( DRY_RUN )) || systemd_running; then run systemctl daemon-reload; fi
    fi
  elif [[ -f $dropin ]]; then       # heure fixée par une exécution précédente, plus demandée
    run rm -f "$dropin"
    if (( DRY_RUN )) || systemd_running; then run systemctl daemon-reload; fi
  fi
  svc_enable "$AUTOSEC_UNIT"
  if [[ $PM != yum ]]; then
    info "Rapports : journalctl -u ${AUTOSEC_UNIT%.timer}.service ; prochaine exécution : systemctl list-timers $AUTOSEC_UNIT"
  fi
  if [[ -n $PROXY_URL && -n $PROXY_USER ]]; then
    warn "$AUTOSEC_PKG ne connaîtra pas le proxy (identifiant) : renseigner proxy, proxy_username et proxy_password dans la configuration de dnf/yum."
  elif [[ -n $PROXY_URL ]] && (( ! PERSIST_PROXY )); then
    warn "$AUTOSEC_PKG ne connaîtra pas le proxy : relancer avec --persist-proxy ou le configurer à la main."
  fi
}

# auto_active : les mises à jour automatiques sont-elles déjà activées ? (lecture seule)
auto_active() { systemctl is-enabled -q "$AUTOSEC_UNIT" 2>/dev/null; }

# auto_reboot_ok : l'outil de mises à jour automatiques sait-il redémarrer ?
# dnf5 : oui ; dnf 4 : seulement si son fichier livré connaît « reboot » (4.16 et
# après : EL10, Fedora ; pas EL8 ni EL9) ; yum-cron : non.
auto_reboot_ok() {
  case $PM in
    dnf5) return 0 ;;
    yum)  return 1 ;;
  esac
  if [[ -f /etc/dnf/automatic.conf ]]; then
    grep -qE '^[#[:space:]]*reboot[[:space:]]*=' /etc/dnf/automatic.conf
  else                                  # paquet pas encore installé : selon la version
    (( EL >= 10 )) || [[ $FAMILY == fedora ]]
  fi
}

# do_pac : proxy automatique (PAC) par défaut pour GNOME (dconf) et KDE (kioslaverc).
do_pac() {
  [[ -n $PAC_URL ]] || return 0
  step "Proxy de l'interface graphique (PAC)"
  local ok=0
  if (( DRY_RUN )) || command -v dconf >/dev/null 2>&1; then          # GNOME
    write_file /etc/dconf/db/local.d/00-configel-proxy "[system/proxy]
mode='auto'
autoconfig-url='$PAC_URL'"
    if [[ ! -f /etc/dconf/profile/user ]]; then
      write_file /etc/dconf/profile/user "user-db:user
system-db:local"
    elif ! grep -qx 'system-db:local' /etc/dconf/profile/user; then
      run sed -i '$a system-db:local' /etc/dconf/profile/user
    fi
    run dconf update && { ok=1; info "GNOME : proxy automatique par défaut pour tous les utilisateurs."; }
  fi
  if installed plasma-workspace || installed plasma-desktop || installed kde-workspace; then   # KDE
    write_file /etc/xdg/kioslaverc "[Proxy Settings]
Proxy Config Script=$PAC_URL
ProxyType=2" && { ok=1; info "KDE : proxy automatique par défaut (/etc/xdg/kioslaverc)."; }
  fi
  (( ok )) || warn "Ni GNOME (dconf) ni KDE détecté : PAC non configuré."
}

# do_fedora_upgrade : télécharge Fedora N+1 / N+2 (dnf system-upgrade) ; l'installation
# se fait hors ligne au redémarrage, déclenché par do_summary.
do_fedora_upgrade() {
  [[ $FAMILY == fedora && $FEDORA_TARGET != 0 ]] || return 0
  step "Mise à niveau vers Fedora $FEDORA_TARGET"
  local st free dl
  fedora_state "$FEDORA_TARGET"; st=$?
  if (( st == 1 )); then warn "Fedora $FEDORA_TARGET n'est pas encore publiée : mise à niveau annulée."; return 0; fi
  (( st == 2 )) && info "Disponibilité de Fedora $FEDORA_TARGET non vérifiée : tentative quand même."
  free=$(df -Pk /var 2>/dev/null | awk 'NR == 2 {print $4}')
  if [[ $free =~ ^[0-9]+$ ]] && (( free < 5 * 1024 * 1024 )); then
    note "Seulement $(( free / 1024 / 1024 )) Go libres sur /var : la mise à niveau en demande souvent plus de 5."
  fi
  if [[ $PM == dnf ]] && ! provided dnf-plugin-system-upgrade; then   # dnf 4 ; intégré à dnf5
    pkg_install dnf-plugin-system-upgrade
  fi
  # Les dépôts tiers pas encore prêts pour la nouvelle version ne bloquent pas le téléchargement.
  dl=("${PMC[@]}" system-upgrade download --releasever="$FEDORA_TARGET" --setopt=skip_if_unavailable=True)
  if ! try "${dl[@]}"; then
    if (( FEDORA_ERASE )); then
      info "Nouvel essai en autorisant la suppression des paquets qui bloquent."
      run "${dl[@]}" --allowerasing || return 0
    else
      warn "Téléchargement de Fedora $FEDORA_TARGET bloqué (dépendances) : relancer avec --fedora-upgrade-allowerasing."
      return 0
    fi
  fi
  UPGRADE_READY=1
  local after="Après la mise à niveau : rpmconf -a (fichiers de configuration), dnf remove --duplicates"
  (( FEDORA_TARGET == FEDORA_VER + 2 )) && after+=", remove-retired-packages $FEDORA_VER"
  note "$after. Annuler avant redémarrage : $( [[ $PM == dnf5 ]] && echo 'dnf offline clean' || echo 'dnf system-upgrade clean')."
}

# ========================= 15. BILAN ET REDÉMARRAGE ==========================
# do_summary : contrôles de base, remarques, avertissements, puis redémarrage
# éventuel - en dernier, car il interrompt le script. Son code de retour devient
# celui du script.
do_summary() {
  local n r rc code=0 what="" cmd=()
  step "Bilan"
  if (( ! DRY_RUN )); then pm_needs_restart; rc=$?; (( rc == 1 )) && REBOOT_NEEDED=1; fi
  info "Durée : $(( SECONDS - START )) s | journal : $LOG_FILE"
  do_checks
  for n in "${NOTICES[@]}"; do info "Remarque : $n"; done
  if (( UPGRADE_READY )); then
    what="installer Fedora $FEDORA_TARGET (environnement de mise à niveau, 20 à 60 min, sans possibilité d'utiliser le poste)"
    if [[ $PM == dnf5 ]]; then cmd=(dnf -y offline reboot); else cmd=(dnf system-upgrade reboot); fi
  elif (( REBOOT_NEEDED )); then
    what="appliquer les mises à jour (noyau, glibc, systemd ou firmware)"
    cmd=(shutdown -r +1 "ConfigEL : redémarrage")
  fi
  [[ -n $what ]] && info "Redémarrage nécessaire pour $what."
  if (( ${#WARNINGS[@]} )); then
    printf '\n%d avertissement(s) :\n' "${#WARNINGS[@]}"
    printf ' - %s\n' "${WARNINGS[@]}"
    code=2
  else
    info "Terminé sans avertissement."
  fi
  if [[ -n $what ]]; then                     # en dernier : le redémarrage interrompt le script
    case $REBOOT in
      yes) run "${cmd[@]}" ;;
      ask) if (( INTERACTIVE && ! DRY_RUN )); then
             ask_yn r "Redémarrer maintenant pour $what ?" n
             if (( r )); then run "${cmd[@]}"; else info "Commande à lancer plus tard : ${cmd[*]}"; fi
           else
             info "Commande à lancer pour redémarrer : ${cmd[*]}"
           fi ;;
      *)   info "Commande à lancer pour redémarrer : ${cmd[*]}" ;;
    esac
  fi
  return "$code"            # dernière commande du script : devient son code retour
}

# ======================= 15 bis. INTERRUPTION (Ctrl+C) =======================
# Avant l'exécution rien n'est modifié ; après, la configuration est partielle.
STAGE=questions
on_interrupt() {
  echo
  if [[ $STAGE == questions ]]; then echo "Abandon : rien n'a été modifié."
  else printf '%(%T)T [ERREUR] %s\n' -1 "Interruption : configuration incomplète, relancer le script pour la terminer." >&2; fi
  exit 130
}

# ========================= 16. PROGRAMME PRINCIPAL ===========================
# Options -> droits -> détection -> verrou -> questions (ou valeurs par défaut)
# -> journal -> étapes dans l'ordre ci-dessous -> bilan.
# Tout est dans une fonction, appelée à la dernière ligne : un fichier tronqué ou modifié
# pendant l'exécution ne peut pas être exécuté à moitié.
main() {
  parse_args "$@"
  if (( EUID != 0 )); then                  # la simulation (-n) ne modifie rien : root inutile
    (( DRY_RUN )) || die "Ce script doit être lancé en tant que root (ou en simulation avec -n)."
    LOG_DIR=$(mktemp -d "${TMPDIR:-/tmp}/configel-XXXXXXXX") || die "Dossier temporaire impossible à créer."
    LOCK_FILE="$LOG_DIR/verrou"             # dossier privé : un nom prévisible dans /tmp pourrait être piégé
    info "Simulation sans les droits root : journal dans $LOG_DIR."
  fi
  trap on_interrupt INT TERM
  trap cleanup EXIT
  detect_system
  pm_init
  exec 9>"$LOCK_FILE"
  if command -v flock >/dev/null 2>&1; then   # util-linux : absent de certains conteneurs
    flock -n 9 || die "Une autre exécution de $SCRIPT_NAME est déjà en cours."
  fi
  if is_unset INTERACTIVE; then if [[ -t 0 ]]; then INTERACTIVE=1; else INTERACTIVE=0; fi; fi

  if (( INTERACTIVE )); then wizard; else apply_defaults; fi
  start_log
  STAGE=execution                           # à partir d'ici, une interruption laisse un état partiel
  (( DRY_RUN )) || AUDIT_START=$(stat -c %s /var/log/audit/audit.log 2>/dev/null)   # repère des refus SELinux
  (( INTERACTIVE )) || { step "Récapitulatif"; recap; }

  do_proxy
  do_vault
  do_pm_config
  do_distro_repos
  do_epel
  do_thirdparty
  do_upgrade
  do_packages
  do_guest_tools
  do_groups
  do_multimedia_fedora
  do_apps
  do_versions
  do_flatpak
  do_firmware
  do_cockpit
  do_autoupdates
  do_pac
  do_fedora_upgrade
  do_summary
}
{ main "$@"; exit $?; }      # accolades : coupée n'importe où, cette ligne est une erreur de syntaxe
