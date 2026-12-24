#!/usr/bin/env bash
# =============================================================================
#  ConfigDEB.sh - Post-installation de Debian, d'Ubuntu et de leurs dérivés
#  Version 1.1 - 12/2026                                     A exécuter en root
#  Dépôt   : https://github.com/Piq21max/scriptEnterprise-Linux  (licence MIT)
#  Pendant de ConfigEL.sh (famille Red Hat) pour les systèmes à paquets deb.
# -----------------------------------------------------------------------------
#  Systèmes pris en charge : toutes les versions encore maintenues, gratuitement
#  ou par abonnement (dates dans support_info, section 9)
#    - Debian 12, 13            : support officiel ou LTS (gratuit)
#    - Debian 9, 10, 11         : ELTS de Freexian (offre commerciale)
#    - Ubuntu 22.04, 24.04, 26.04 LTS et 26.10 : support standard
#    - Ubuntu 18.04, 20.04 LTS  : Ubuntu Pro (ESM)
#    - Ubuntu 14.04, 16.04 LTS  : Ubuntu Pro + option Legacy
#    - Proxmox VE, Backup Server, Mail Gateway : détectés, réglages risqués écartés
#    - Raspberry Pi OS 64 bits, Armbian, DietPi, MX Linux : reconnus, dépôts et noyau gardés
#    - dérivés déclarant leur base (Linux Mint, LMDE, Pop!_OS...)
#  Refusés (message explicite) : versions sans aucun support, Debian testing /
#    unstable, Kali, Parrot, Devuan, serveurs administrés par leur propre interface
#    (TrueNAS, OpenMediaVault, Univention, Zentyal...), distributions non deb.
#
#  Utilisation
#    ./ConfigDEB.sh                  assistant : 7 étapes de questions, puis exécution
#    ./ConfigDEB.sh --yes [options]  sans question (Ansible, preseed, cloud-init)
#    ./ConfigDEB.sh -n [...]         simulation : affiche les actions sans rien modifier
#                                    (possible sans root)
#    ./ConfigDEB.sh --help           liste complète des options
#
#  Codes retour : 0 = OK | 1 = erreur bloquante | 2 = terminé avec avertissements
#                 130 = interrompu (Ctrl+C)
#  Journal      : /var/log/configdeb/configdeb-AAAAMMJJ-HHMMSS.log (droits 600)
#
#  Organisation du fichier
#     1. Configuration (valeurs à adapter)      9. Détection du système, support
#     2. Choix de l'utilisateur, état interne  10. Assistant interactif
#     3. Outils généraux                       11. Applications complémentaires
#     4. Paquets, dépôts, services, pare-feu   12. Groupes et versions
#     5. Réseau et proxy                       13. Étapes d'exécution (do_*)
#     6. Validation des saisies                14. Bilan et redémarrage
#     7. Questions de l'assistant              15. Programme principal
#     8. Libellés, aide et options
#
#  Principe (identique à ConfigEL.sh)
#    - Réglage « __unset__ » tant qu'il n'est pas choisi : option, sinon assistant,
#      sinon apply_defaults.
#    - Toute modification passe par run(), try() ou write_file(), qui respectent la
#      simulation (-n) et n'arrêtent jamais le script.
#    - Relançable : ce qui est déjà en place est détecté et sauté.
#    - Dépôts tiers signés, chacun avec sa propre clé (signed-by) ; un dépôt non
#      publié pour la version du système est ignoré, un dépôt injoignable désactivé.
#    - AppArmor n'est jamais assoupli ; ses refus sont signalés dans le bilan.
#    - Mots de passe et jetons : jamais en option (visibles dans ps).
#    - Compatible bash 4.3 (Ubuntu 14.04).
#    - Les fonctions communes à tous les scripts viennent de commun/fonctions.sh et y
#      sont recopiées par outils/commun.sh : les modifier là-bas, pas ici.
# =============================================================================
# shellcheck disable=SC2329  # fonctions appelées par leur nom : app_<clé>, valid_<type>, trap
set -o pipefail   # échec d'un tube = échec de la commande
umask 022         # droits prévisibles, même si root a un umask restrictif (clés et dépôts lisibles par apt, dnf)
PATH=$PATH:/usr/sbin:/sbin   # « su » sans tiret les oublie sur Debian

readonly SCRIPT_VERSION="1.1"

# ===================== 1. CONFIGURATION (valeurs à adapter) =================
DEFAULT_PROXY=""     # proposé par l'assistant ; utilisé par --yes si Internet ne répond pas en direct
DEFAULT_PAC=""       # PAC proposé pour l'interface graphique (GNOME, KDE)
DEFAULT_NO_PROXY="localhost,127.0.0.1,::1"
TEST_URL="http://deb.debian.org/debian/dists/stable/Release"    # sert à tester l'accès Internet
COCKPIT_PKGS=(cockpit cockpit-storaged cockpit-packagekit)
EXTRA_PKGS=()        # paquets communs supplémentaires, ex. (bash-completion vim tmux git)
# Codecs multimédia (poste de travail)
MULTIMEDIA_PKGS=(ffmpeg gstreamer1.0-libav gstreamer1.0-plugins-good gstreamer1.0-plugins-bad gstreamer1.0-plugins-ugly)

# ===================== 2. CHOIX DE L'UTILISATEUR ============================
readonly U="__unset__"
PROXY_URL=${PROXY_URL-$U}      # variables d'environnement acceptées : PROXY_URL,
PROXY_USER=${PROXY_USER-$U}    # PROXY_USER, PROXY_PASS et UBUNTU_PRO_TOKEN
PROXY_PASS=${PROXY_PASS-}      # (secrets jamais en option : visibles dans ps)
export -n PROXY_PASS           # secret non transmis aux programmes lancés
PRO_TOKEN=${UBUNTU_PRO_TOKEN-}; unset UBUNTU_PRO_TOKEN     # non transmis aux commandes lancées
NO_PROXY_LIST=$U
PERSIST_PROXY=$U
PAC_URL=$U
PROFILE=$U            # desktop | server
EXT_SUPPORT=$U        # support étendu (Ubuntu Pro, ELTS Freexian) : yes | no
FIRMWARE=$U           # no | check | apply
GUEST_TOOLS=$U        # auto | no
COMPONENTS=$U         # Debian : contrib, non-free ; Ubuntu : universe, multiverse
BACKPORTS=$U          # Debian : dépôt backports
ENABLE_MICROSOFT=$U
ENABLE_MULTIMEDIA=$U
ENABLE_FLATPAK=$U
ENABLE_COCKPIT=$U
FIREWALL=$U           # keep = ouvrir les ports dans ufw s'il est installé | enable = installer et activer
ADMIN_SOURCE=$U       # réseau autorisé pour les consoles web ; vide = toutes les adresses
UPGRADE_MODE=$U       # full | safe | security | none
UPGRADE_EXCLUDE=$U
AUTO_UPDATES=$U       # no | check | download | security | all (keep, interne : inchangées)
AUTO_REBOOT=$U        # never | when-needed
AUTO_TIME=$U          # HH:MM ; vide = heure de la distribution
REBOOT=$U             # ask | no | yes
APPS=$U
PKG_GROUPS=$U
FLATPAKS=$U
PHP_VER=$U
NODE_VER=$U
PG_VER=$U
JAVA_VERS=$U
PYTHON_VERS=$U
KERNEL_FLAVOR=$U      # hwe (Ubuntu LTS) | backports (Debian) | vide
USER_PKGS=$U
LOCK_PKGS=$U
INTERACTIVE=$U
DRY_RUN=0

# ------------------------------ État interne ---------------------------------
# OS_RELEASE, MARKS, APT_DIR, TODAY, SYSFS_PCI, SYSFS_DMI et CONTAINER_FLAGS peuvent être
# surchargés par l'environnement pour tester le script en simulant un autre système.
readonly SCRIPT_NAME=${0##*/}
readonly OS_RELEASE=${OS_RELEASE:-/etc/os-release}
readonly APT_DIR=${APT_DIR:-/etc/apt}
readonly MARKS=${MARKS:-}                  # racine des fichiers témoins (voir detect_lookalike)
readonly SYSFS_PCI=${SYSFS_PCI:-/sys/bus/pci/devices}
readonly SYSFS_DMI=${SYSFS_DMI:-/sys/class/dmi/id}
readonly CONTAINER_FLAGS=${CONTAINER_FLAGS:-/run/.containerenv:/.dockerenv}
readonly KEYRINGS=/usr/share/keyrings
readonly MS_KEY=https://packages.microsoft.com/keys/microsoft.asc
readonly MS_KEY2=https://packages.microsoft.com/keys/microsoft-2025.asc     # Debian 13, Ubuntu 26.04 et suivants
readonly APP_KEYS=(chrome edge brave vscode intune office remmina vlc keepassxc nvidia
                   podman docker hashicorp grafana netdata gh admin reseau fail2ban)
readonly FLATPAK_CATALOG=("com.slack.Slack|Slack" "us.zoom.Zoom|Zoom" "org.signal.Signal|Signal"
  "com.bitwarden.desktop|Bitwarden" "org.keepassxc.KeePassXC|KeePassXC" "com.spotify.Client|Spotify"
  "com.obsproject.Studio|OBS Studio" "com.getpostman.Postman|Postman"
  "io.dbeaver.DBeaverCommunity|DBeaver Community" "org.libreoffice.LibreOffice|LibreOffice")
LOG_DIR=/var/log/configdeb
LOCK_FILE=/run/configdeb.lock
WARNINGS=(); NOTICES=(); APT=()
REBOOT_NEEDED=0; IS_VM=0; PROXY_SRC=""; START=$SECONDS
FAMILY=""; REL=""; CODENAME=""; VER=0; DERIVED=0; PHASE=""; PHASE_END=""; APT_VER=0; LTS=0; ARCHIVED=0
HYPERVISOR=""; IS_CONTAINER=0; SVC_DEFERRED=(); SVC_MANUAL=(); TMP_HOLD=(); TMP_FILES=()
EDGE_DONE=0; PROXMOX=""; BOARD=""; OFF_URI=""; OFF_SIGNED=""; OFF_COMPS=""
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
# installed PAQUET... : tous installés (et configurés) ?
installed() {
  local p
  for p in "$@"; do
    dpkg-query -W -f='${Status}\n' "$p" 2>/dev/null | grep -q '^install ok installed' || return 1
  done
}
# shown ARGS : texte d'une commande prêt à afficher, mot de passe du proxy masqué s'il fait
# au moins 4 caractères (plus court, le masquer déformerait le reste du texte).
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
# mktmp VAR : fichier temporaire (droits 600), supprimé à la sortie du script.
mktmp() { local f; f=$(mktemp) || return 1; TMP_FILES+=("$f"); printf -v "$1" '%s' "$f"; }
cleanup() {
  (( ${#TMP_FILES[@]} == 0 )) || rm -rf -- "${TMP_FILES[@]}"
  release_holds
}
# release_holds : retire les blocages temporaires posés par --upgrade-exclude.
release_holds() {
  (( ${#TMP_HOLD[@]} == 0 )) || run apt-mark unhold "${TMP_HOLD[@]}" >/dev/null
  TMP_HOLD=()
}

# =========== 4. PAQUETS (apt), DÉPÔTS, SERVICES, PARE-FEU =====================
# apt_init : commande de base. Fichiers de configuration modifiés localement gardés,
# aucune question debconf, attente du verrou de dpkg (apt >= 1.9.11 ; ignoré avant).
apt_init() {
  APT=(apt-get -y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold
       -o DPkg::Lock::Timeout=300 -o Acquire::Retries=3)
  export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a APT_LISTCHANGES_FRONTEND=none
}
# apt_ge X.Y : version d'apt au moins égale (X.Y codée XYY : 1.5 -> 105).
apt_ge() { (( APT_VER >= ${1%%.*} * 100 + ${1#*.} )); }
# pm_available PAQUET : proposé par un dépôt actif (paquet réel, pas virtuel) ?
pm_available() {
  # nom exact exigé : apt prend « python3.12 » pour un motif si ce paquet n'existe pas
  local c; c=$(LC_ALL=C apt-cache policy "$1" 2>/dev/null | awk -v p="$1:" '/^[^ ]/ {on = ($0 == p)} on && $1 == "Candidate:" {print $2; exit}')
  [[ -n $c && $c != "(none)" ]]
}
# pkg_install PAQUET[=version]... : apt refuse toute la transaction si un seul nom est
# inconnu : les paquets absents sont donc écartés avant, puis listés. Un échec
# complet est retenté une fois, listes rafraîchies.
pkg_install() {
  local p ok=() missing=() rc=0
  if (( DRY_RUN )); then run "${APT[@]}" install "$@"; return 0; fi
  for p in "$@"; do
    if [[ $p == -* || $p == *.deb ]] || pm_available "${p%%=*}"; then ok+=("$p"); else missing+=("$p"); fi
  done
  if (( ${#ok[@]} )); then
    if ! try "${APT[@]}" install "${ok[@]}"; then
      dpkg_repair
      try "${APT[@]}" -qq update; run "${APT[@]}" install "${ok[@]}" || { rc=1; dpkg_repair; }
    fi
  fi
  if (( ${#missing[@]} )); then info "Indisponibles pour $REL (ignorés) : ${missing[*]}"; rc=1; fi
  return "$rc"
}
# dpkg_repair : un paquet dont la configuration échoue ferait échouer toutes les
# commandes apt suivantes. Nouvel essai de configuration, sinon le paquet est retiré.
dpkg_repair() {
  local p bad=()
  dpkg_broken | grep -q . || return 0
  try dpkg --configure -a
  mapfile -t bad < <(dpkg_broken)
  (( ${#bad[@]} )) || return 0
  for p in "${bad[@]}"; do warn "$p : configuration impossible, paquet retiré pour ne pas bloquer apt."; done
  run dpkg --remove --force-remove-reinstreq "${bad[@]}"
  try "${APT[@]}" -f install
}
dpkg_broken() { dpkg-query -W -f='${Status}|${Package}\n' 2>/dev/null | sed -n 's/^install [a-z]* \(half-configured\|half-installed\|unpacked\)|//p'; }
# url_ok URL : vrai si l'URL répond. Sans curl (image minimale), passe par wget, puis
# par l'outil de téléchargement d'apt.
url_ok() {
  local c t rc
  if command -v curl >/dev/null 2>&1; then
    c=$(http_code "$1" "$PROXY_URL"); [[ $c == [23]* ]]; return
  fi
  if command -v wget >/dev/null 2>&1; then wget -q --timeout=10 --tries=1 --spider "$1" 2>/dev/null; return; fi
  t=$(mktemp -d) || return 1; chmod 755 "$t"
  /usr/lib/apt/apt-helper -o Acquire::http::Timeout=10 -o Acquire::Retries=0 download-file "$1" "$t/f" >/dev/null 2>&1; rc=$?
  rm -rf -- "$t"; return "$rc"
}
# official_src : dépôt officiel de la distribution tel qu'il est configuré : OFF_URI,
# OFF_SIGNED (clé) et OFF_COMPS (composants), formats .list et .sources.
# Beaucoup d'autres dépôts ont « debian » dans leur adresse (Proxmox, Docker...) : prendre leur
# clé pour celle de Debian rend apt inutilisable. L'officiel a un composant « main » et la clé
# de la distribution, ou aucune ; à défaut (miroir interne signé), le premier qui a « main ».
official_src() {
  OFF_URI=""; OFF_SIGNED=""; OFF_COMPS=""
  local f line re u s c k off i ref="" luris=() lcomps=() lkeys=()
  re="^deb[[:space:]]+(\\[[^]]*\\][[:space:]]+)?([^[:space:]]+)[[:space:]]+${CODENAME}[[:space:]]+(.*)\$"
  for f in "$APT_DIR/sources.list" "$APT_DIR"/sources.list.d/*.list; do
    [[ -r $f && ${f##*/} != configdeb-* ]] || continue
    while IFS= read -r line || [[ -n $line ]]; do
      [[ $line =~ $re ]] || continue
      k=${BASH_REMATCH[1]}; u=${BASH_REMATCH[2]}; c=${BASH_REMATCH[3]%%#*}
      [[ $u == *debian* || $u == *ubuntu* ]] || continue
      if [[ $k == *signed-by=* ]]; then k=${k#*signed-by=}; k=${k%%[] ]*}; else k=""; fi
      luris+=("$u"); lcomps+=("$c"); lkeys+=("$k")
    done < "$f"
  done
  for f in "$APT_DIR"/sources.list.d/*.sources; do
    [[ -r $f ]] || continue
    u=""; s=""; c=""; k=""; off=""
    while IFS= read -r line; do
      case $line in
        URIs:*) u=${line#URIs:} ;; Suites:*) s=${line#Suites:} ;;
        Components:*) c=${line#Components:} ;; Signed-By:*) k=${line#Signed-By:} ;;
        Enabled:*[Nn]o*|Enabled:*[Ff]alse*) off=1 ;;
        "")                                       # fin d'un bloc
          if [[ -z $off && " $s " == *" $CODENAME "* && -n $c && $u =~ (debian|ubuntu) ]]; then
            read -r u _ <<<"$u"; read -r k _ <<<"$k"
            luris+=("$u"); lcomps+=("$c"); lkeys+=("$k")
          fi
          u=""; s=""; c=""; k=""; off="" ;;
      esac
    done < <(cat "$f"; echo; echo)
  done
  for i in "${!luris[@]}"; do
    [[ " ${lcomps[i]} " == *" main "* ]] || continue
    if [[ -z ${lkeys[i]} || ${lkeys[i]##*/} == @(debian|ubuntu)-archive-* ]]; then ref=$i; break; fi
    ref=${ref:-$i}
  done
  [[ -n $ref ]] || return 0
  OFF_URI=${luris[ref]}; [[ ${lkeys[ref]} != /* ]] || OFF_SIGNED=${lkeys[ref]}
  for i in "${!luris[@]}"; do
    [[ ${luris[i]%/} == "${OFF_URI%/}" || ( ${lkeys[i]} == "${lkeys[ref]}" && " ${lcomps[i]} " == *" main "* ) ]] && OFF_COMPS+=" ${lcomps[i]}"
  done
  return 0
}
# sources_ok FICHIER : apt lit-il encore ses dépôts après l'ajout de ce fichier ? Sinon il est
# retiré : une seule contradiction, comme deux clés pour une adresse, bloque tout apt.
sources_ok() {
  (( DRY_RUN )) && return 0
  local out; out=$(LC_ALL=C apt-cache policy 2>&1 >/dev/null | grep -m1 '^E:') || return 0
  mv -f "$1" "$1.disabled"
  warn "Dépôt ${1##*/} retiré : apt ne pouvait plus lire ses dépôts ($out)."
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
# flathub_add : dépôt Flathub, après contrôle de la clé contenue dans son fichier.
flathub_add() {
  local u=https://dl.flathub.org/repo/flathub.flatpakrepo t k v
  if (( DRY_RUN )); then run flatpak remote-add --if-not-exists flathub "$u"; return 0; fi
  mktmp t && mktmp k && mktmp v || return 1
  curl -q -fsSL --proto '=https' --proto-redir '=https' --retry 3 --max-time 60 -o "$t" "$u" || { warn "Flathub inaccessible : $u"; return 1; }
  sed -n 's/^GPGKey=//p' "$t" | base64 -d > "$k" 2>/dev/null
  key_verify "$k" "$u" "$v" && run flatpak remote-add --if-not-exists --from flathub "$t"
}
# add_key NOM URL : clé d'un éditeur, contrôlée puis rangée à part (format binaire, lu par
# toutes les versions d'apt). « signed-by » limite chaque clé à son seul dépôt.
add_key() {
  local dst="$KEYRINGS/configdeb-$1.gpg" t
  [[ -s $dst ]] && return 0
  if (( DRY_RUN )); then info "[simulation] clé contrôlée puis ajoutée : $2 -> $dst"; return 0; fi
  mktmp t && key_fetch "$2" "$t" || return 1
  mkdir -p "$KEYRINGS"
  install -m 644 "$t" "$dst" || { warn "Impossible d'écrire $dst"; return 1; }
}
# repo_known URI : un dépôt actif utilise-t-il déjà cette adresse ?
repo_known() {
  local l; l=$(grep -hsF -- "${1%/}" "$APT_DIR/sources.list" "$APT_DIR"/sources.list.d/*.list "$APT_DIR"/sources.list.d/*.sources | grep -v '^[[:space:]]*#')
  [[ -n $l ]]
}
# repo_check FICHIER : charge ce seul dépôt ; s'il échoue, il est renommé .disabled
# (laissé actif, il ferait échouer « apt update » pour tout le système).
repo_check() {
  (( DRY_RUN )) && return 0
  local out cause i
  for i in 1 2; do
    out=$(LC_ALL=C "${APT[@]}" update -o Dir::Etc::sourcelist="$1" -o Dir::Etc::sourceparts=- -o APT::Get::List-Cleanup=0 2>&1)
    cause=$(grep -A1 -m1 -E '^(E:|Err:|W: (Failed|GPG error|An error))' <<<"$out" | tr '\n' ' ' | cut -c1-300)
    [[ -z $cause ]] && { sources_ok "$1"; return; }
    (( i == 1 )) && sleep 5                         # panne passagère : second essai
  done
  warn "Dépôt inutilisable pour $REL, désactivé : $1.disabled. Cause : $cause"
  run mv "$1" "$1.disabled"
  return 1
}
# add_repo NOM URI SUITE COMPOSANTS URL_CLÉ [ARCHITECTURES] : dépôt d'un
# éditeur, avec sa propre clé. SUITE terminée par « / » : dépôt sans composants.
add_repo() {
  local name=$1 uri=${2%/} suite=$3 comps=$4 arch=${6:+arch=$6 } f="$APT_DIR/sources.list.d/$1.list" rel
  if repo_known "$uri"; then info "Dépôt déjà présent : $uri"; return 0; fi
  if (( ! DRY_RUN )) && ! command -v curl >/dev/null 2>&1; then warn "$name : dépôt non ajouté, curl n'a pas pu être installé."; return 1; fi
  if [[ $suite == */ ]]; then rel="$uri/$suite"; else rel="$uri/dists/$suite/"; fi
  if ! url_ok "${rel}InRelease" && ! url_ok "${rel}Release"; then
    note "$name : l'éditeur ne publie pas pour $REL ($suite) ; ignoré."; return 1
  fi
  add_key "$name" "$5" || { warn "Dépôt $name non ajouté : sa clé n'a pas pu être contrôlée."; return 1; }
  write_file "$f" "# Généré par ConfigDEB.sh
deb [${arch}signed-by=$KEYRINGS/configdeb-$name.gpg] $uri $suite${comps:+ $comps}" 644 || return 1
  repo_check "$f"
}
# dedupe_repo NOM URI : certains paquets (Chrome, Edge, VS Code) créent leur propre
# fichier de dépôt ; deux déclarations avec deux clés bloquent apt : la nôtre est retirée.
dedupe_repo() {
  (( DRY_RUN )) && return 0
  local ours="$APT_DIR/sources.list.d/$1.list" o
  [[ -f $ours ]] && grep -q 'Généré par ConfigDEB' "$ours" || return 0
  for o in "$APT_DIR"/sources.list.d/*.list "$APT_DIR"/sources.list.d/*.sources; do
    [[ -f $o && $o != "$ours" ]] || continue
    if grep -v '^[[:space:]]*#' "$o" | grep -qF -- "${2#*://}"; then
      info "Dépôt désormais géré par le paquet installé (${o##*/})."; run rm -f "$ours"; return 0
    fi
  done
}

# ---- Services (systemd ; Upstart sur Ubuntu 14.04) et pare-feu (ufw) ----------
# Sous Debian et Ubuntu, un paquet active et démarre lui-même son service : ces
# fonctions le confirment et couvrent les services laissés inactifs.
# Sans systemd actif (chroot, fin d'installation preseed, conteneur), ils sont seulement
# activés et démarreront au prochain démarrage ; les règles ufw, elles, sont enregistrées.
# AppArmor : aucun profil n'est modifié ; les refus survenus pendant l'exécution sont
# comptés dans le bilan (do_checks).
systemd_running() { [[ -d /run/systemd/system ]]; }
# svc_enable UNITÉ... : active au démarrage et démarre tout de suite si systemd tourne.
svc_enable() {
  if (( ! DRY_RUN )) && ! command -v systemctl >/dev/null 2>&1; then
    SVC_MANUAL+=("$@"); return 0                 # signalés une seule fois dans le bilan
  fi
  if (( DRY_RUN )) || systemd_running; then run systemctl enable --now "$@"
  else run systemctl enable "$@" && SVC_DEFERRED+=("$@"); fi
}
# svc_start UNITÉ... : démarre des services « statiques » (lancés par udev au démarrage,
# comme les agents QEMU et Hyper-V) : rien à activer, seulement à démarrer maintenant.
svc_start() {
  local u
  if (( DRY_RUN )) || systemd_running; then for u in "$@"; do try systemctl start "$u"; done; fi
  return 0
}
# fw_open LIBELLÉ PORT/PROTO : ouvre un port dans ufw (règle gardée même s'il est
# inactif), limité à ADMIN_SOURCE s'il est défini.
fw_open() {
  if [[ -n $PROXMOX ]]; then note "$1 : à ouvrir dans le pare-feu de Proxmox s'il est actif."; return 0; fi
  local port=${2%/*} proto=${2#*/}
  if systemctl is-active -q firewalld 2>/dev/null; then
    note "firewalld est actif : ouvrir soi-même $1 (firewall-cmd --permanent --add-port=$2)."; return 0
  fi
  if (( ! DRY_RUN )) && ! command -v ufw >/dev/null 2>&1; then info "Pas de pare-feu ufw : $1 n'est pas filtré."; return 0; fi
  if [[ -n $ADMIN_SOURCE ]]; then
    try ufw delete allow "$2"
    run ufw allow from "$ADMIN_SOURCE" to any port "$port" proto "$proto"
    info "$1 : accessible depuis $ADMIN_SOURCE seulement."
  else
    run ufw allow "$2"
    info "$1 : ouvert à tous dans ufw (--admin-source pour restreindre)."
  fi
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
# net_test [PROXY] : vrai si TEST_URL répond (accès Internet) ; sans curl, accès
# direct testé par url_ok, proxy supposé bon.
net_test() {
  local c
  if ! command -v curl >/dev/null 2>&1; then
    [[ -n $1 ]] && return 0
    local PROXY_URL=""; url_ok "$TEST_URL"; return
  fi
  c=$(http_code "$TEST_URL" "$1"); [[ $c == [23]* ]]
}
# saved_proxy : proxy enregistré dans la configuration d'apt (vide si aucun).
saved_proxy() {
  local p; p=$(apt-config dump 2>/dev/null | sed -n 's/^Acquire::http::Proxy "\(.*\)";$/\1/p' | head -n 1)
  [[ $p == DIRECT ]] && p=""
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
# configuration d'apt, sinon DEFAULT_PROXY (identifiants retirés).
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
valid_kflavor() { [[ -z $1 || $1 == hwe || $1 == backports ]] || { echo "  Valeurs : hwe ou backports"; return 1; }; }
# valid_pkgs : paquets, version possible (nginx,git=1:2.43*)
valid_pkgs() {
  local re='^[a-z0-9][a-z0-9.+:-]*(=[A-Za-z0-9.+:~*-]+)?(,[a-z0-9][a-z0-9.+:-]*(=[A-Za-z0-9.+:~*-]+)?)*$'
  [[ -z $1 || $1 =~ $re ]] || { echo "  Format attendu : nginx,git=1:2.43*"; return 1; }
}
valid_token() { [[ -z $1 || $1 =~ ^[A-Za-z0-9]{20,60}$ ]] || { echo "  Jeton invalide (lettres et chiffres, voir ubuntu.com/pro/dashboard)."; return 1; }; }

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

# ===================== 8. LIBELLÉS, AIDE ET OPTIONS =========================
# Libellés lisibles utilisés par le récapitulatif.
yn() { if [[ $1 == 1 ]]; then echo oui; else echo non; fi; }
profile_label() { case $1 in desktop) echo "poste de travail" ;; server) echo "serveur" ;; *) echo "$1" ;; esac; }
fw_label() { case $1 in no) echo "aucune action" ;; check) echo "lister sans appliquer" ;; apply) echo "appliquer" ;; *) echo "$1" ;; esac; }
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
upgrade_label() {
  case $1 in
    full)     echo "complète (dist-upgrade)" ;;
    safe)     echo "prudente (aucun paquet ajouté ni supprimé)" ;;
    security) echo "correctifs de sécurité seulement" ;;
    none)     echo "aucune" ;;
    *)        echo "$1" ;;
  esac
}
# phase_label : niveau de support en cours et sa date de fin.
phase_label() {
  case $PHASE in
    standard) echo "support standard jusqu'au $PHASE_END" ;;
    lts)      echo "Debian LTS (gratuit) jusqu'au $PHASE_END" ;;
    elts)     echo "ELTS de Freexian (abonnement) jusqu'au $PHASE_END" ;;
    pro)      echo "Ubuntu Pro / ESM (abonnement) jusqu'au $PHASE_END" ;;
    legacy)   echo "Ubuntu Pro + option Legacy (payante) jusqu'au $PHASE_END" ;;
    *)        echo "version non répertoriée" ;;
  esac
}
usage() {
  cat <<EOT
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
      --persist-proxy      Proxy permanent (apt, terminaux)
      --pac URL            Fichier PAC pour l'interface graphique (GNOME, KDE)
Support étendu (versions sorties du support gratuit)
      --extended-support   Active l'offre correspondante :
                           Ubuntu LTS : Ubuntu Pro, jeton dans la variable UBUNTU_PRO_TOKEN
                           Debian 9 à 11 : dépôt ELTS de Freexian (offre commerciale)
      --no-extended-support
Système
      --profile P          desktop | server | auto (auto = selon graphical.target)
      --firmware MODE      no | check | apply   (défaut : no)
      --guest-tools MODE   auto | no : outils de l'hyperviseur détecté (défaut : auto)
      --firewall MODE      keep (défaut : règles ajoutées si ufw est installé) | enable
                           (installe et active ufw, SSH autorisé d'abord)
      --reboot / --no-reboot   Redémarrer ou non si nécessaire à la fin
Mises à jour
      --upgrade MODE       full (défaut, dist-upgrade) | safe (upgrade, sans ajout ni
                           suppression) | security | none ; --no-upgrade = none
      --upgrade-exclude LISTE   Paquets tenus à l'écart de cette mise à jour, ex. linux-*
      --auto-updates MODE  Ensuite, chaque jour (unattended-upgrades) : check | download |
                           security | all | no (désactive) ; défaut : inchangées
      --auto-security      = --auto-updates security ; --no-auto-updates = no
      --auto-reboot MODE   never (défaut) | when-needed
      --auto-time HH:MM    Heure fixe (systemd)
Dépôts et logiciels
      --no-components      Sans contrib / non-free (Debian) ni universe / multiverse (Ubuntu)
      --backports          Dépôt backports de Debian
      --no-microsoft  --no-multimedia  --no-flatpak  --no-cockpit
      --admin-source CIDR  Consoles web (Cockpit 9090, Netdata 19999, Grafana 3000)
                           accessibles depuis ce réseau seulement
      --apps LISTE         Applications, séparées par des virgules (ignorées si non applicables) :
$(printf '%s\n' "${APP_KEYS[@]}" | paste -sd' ' | fold -s -w 52 | sed 's/^/                             /')
      --no-apps            Aucune application complémentaire
      --flatpaks LISTE     Applications Flathub (alias : slack zoom signal bitwarden...)
Groupes et versions
      --groups LISTE       development, virtualization, security, server-tools
      --php X.Y            PHP (Sury / Ondřej)        --nodejs N     Node.js (NodeSource)
      --postgresql N       PostgreSQL (PGDG)          --java LISTE   ex. 17,21 (Temurin si absent)
      --python LISTE       ex. 3.12 (Ubuntu : dépôt deadsnakes)
      --kernel hwe|backports   Noyau récent : hwe (Ubuntu LTS), backports (Debian)
      --packages LISTE     Paquets supplémentaires, version possible (nginx,git=1:2.43*)
      --hold LISTE         Paquets à figer (apt-mark hold) ; --versionlock : alias
  -h, --help
EOT
}
need_arg() { (( $# >= 2 )) || die "L'option $1 attend une valeur."; }   # need_arg OPTION VALEUR...
# parse_args ARGS... : lit les options, puis vérifie toutes les valeurs.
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
      --extended-support)    EXT_SUPPORT=yes ;;
      --no-extended-support) EXT_SUPPORT=no ;;
      --profile)         need_arg "$@"; PROFILE=$2; shift ;;
      --firmware)        need_arg "$@"; FIRMWARE=$2; shift ;;
      --guest-tools)     need_arg "$@"; GUEST_TOOLS=$2; shift ;;
      --no-guest-tools)  GUEST_TOOLS=no ;;
      --firewall)        need_arg "$@"; FIREWALL=$2; shift ;;
      --admin-source)    need_arg "$@"; ADMIN_SOURCE=$2; shift ;;
      --reboot)          REBOOT=yes ;;
      --no-reboot)       REBOOT=no ;;
      --upgrade)         need_arg "$@"; UPGRADE_MODE=$2; shift ;;
      --no-upgrade)      UPGRADE_MODE=none ;;
      --upgrade-exclude) need_arg "$@"; UPGRADE_EXCLUDE=${2// /}; shift ;;
      --auto-updates)    need_arg "$@"; AUTO_UPDATES=$2; shift ;;
      --auto-security)   AUTO_UPDATES=security ;;
      --no-auto-updates) AUTO_UPDATES=no ;;
      --auto-reboot)     need_arg "$@"; AUTO_REBOOT=$2; shift ;;
      --auto-time)       need_arg "$@"; AUTO_TIME=$2; shift ;;
      --no-components)   COMPONENTS=0 ;;
      --backports)       BACKPORTS=1 ;;
      --no-microsoft)    ENABLE_MICROSOFT=0 ;;
      --no-multimedia)   ENABLE_MULTIMEDIA=0 ;;
      --no-flatpak)      ENABLE_FLATPAK=0 ;;
      --no-cockpit)      ENABLE_COCKPIT=0 ;;
      --apps)            need_arg "$@"; APPS=${2// /}; shift ;;
      --no-apps)         APPS="" ;;
      --flatpaks)        need_arg "$@"; FLATPAKS=${2// /}; shift ;;
      --groups)          need_arg "$@"; PKG_GROUPS=${2// /}; shift ;;
      --php)             need_arg "$@"; PHP_VER=$2; shift ;;
      --nodejs)          need_arg "$@"; NODE_VER=$2; shift ;;
      --postgresql)      need_arg "$@"; PG_VER=$2; shift ;;
      --java)            need_arg "$@"; JAVA_VERS=${2// /}; shift ;;
      --python)          need_arg "$@"; PYTHON_VERS=${2// /}; shift ;;
      --kernel)          need_arg "$@"; KERNEL_FLAVOR=$2; shift ;;
      --packages)        need_arg "$@"; USER_PKGS=${2// /}; shift ;;
      --hold|--versionlock) need_arg "$@"; LOCK_PKGS=${2// /}; shift ;;
      -h|--help)         usage; exit 0 ;;
      *)                 usage >&2; die "Option inconnue : $1" ;;
    esac
    shift
  done
  local o name fn vals
  # réglages à valeurs fixes
  for o in "PROFILE:auto desktop server" "FIRMWARE:no check apply" "GUEST_TOOLS:auto no" "FIREWALL:keep enable" \
           "UPGRADE_MODE:full safe security none" "AUTO_UPDATES:no check download security all" "AUTO_REBOOT:never when-needed"; do
    name=${o%%:*}; vals=${o#*:}
    is_unset "$name" || [[ -n ${!name} && " $vals " == *" ${!name} "* ]] || die "Valeur invalide pour $name : ${!name} (valeurs : $vals)"
  done
  if ! is_unset PROXY_URL && [[ -n $PROXY_URL ]]; then valid_proxy "$PROXY_URL" >/dev/null || die "Proxy invalide : $(hide_cred "$PROXY_URL") (hôte:port, sans identifiant : voir --proxy-user)"; fi
  for o in "ADMIN_SOURCE:valid_cidr" "PAC_URL:valid_url" "NO_PROXY_LIST:valid_noproxy" "PHP_VER:valid_php" "NODE_VER:valid_num" \
           "PG_VER:valid_num" "JAVA_VERS:valid_numlist" "PYTHON_VERS:valid_pylist" "KERNEL_FLAVOR:valid_kflavor" \
           "PKG_GROUPS:valid_list" "FLATPAKS:valid_list" "USER_PKGS:valid_pkgs" "LOCK_PKGS:valid_list" \
           "UPGRADE_EXCLUDE:valid_list" "AUTO_TIME:valid_time"; do
    name=${o%%:*}; fn=${o#*:}
    is_unset "$name" || "$fn" "${!name}" >/dev/null || die "Valeur invalide pour $name : ${!name}"
  done
  valid_token "$PRO_TOKEN" >/dev/null || die "UBUNTU_PRO_TOKEN : format de jeton invalide."
  local a
  if ! is_unset APPS; then
    for a in ${APPS//,/ }; do [[ " ${APP_KEYS[*]} " == *" $a "* ]] || die "Application inconnue : $a (valeurs : ${APP_KEYS[*]})"; done
  fi
  if ! is_unset PKG_GROUPS; then
    for a in ${PKG_GROUPS//,/ }; do [[ -n $(group_pkgs "$a") ]] || die "Groupe inconnu : $a (development, virtualization, security, server-tools)"; done
  fi
}

# ================= 9. DÉTECTION DU SYSTÈME ET DE SON SUPPORT =================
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
# support_info DISTRIBUTION VERSION : « nom_de_code fin_standard fin_2 fin_3 » (- = aucune).
#   Debian : support officiel, LTS (gratuit), ELTS (Freexian)
#   Ubuntu : support standard, Ubuntu Pro (ESM), option Legacy
# Sources (12/2026) : debian.org/releases, wiki.debian.org/LTS/Extended,
# ubuntu.com/about/release-cycle. A compléter à chaque nouvelle version.
support_info() {
  case "$1 $2" in
    "debian 9")     echo "stretch  2020-07-18 2022-06-30 2027-06-30" ;;
    "debian 10")    echo "buster   2022-09-10 2024-06-30 2029-06-30" ;;
    "debian 11")    echo "bullseye 2024-08-14 2026-08-31 2031-06-30" ;;
    "debian 12")    echo "bookworm 2026-07-11 2028-06-30 2033-06-30" ;;
    "debian 13")    echo "trixie   2028-08-09 2030-06-30 2035-06-30" ;;
    "ubuntu 14.04") echo "trusty   2019-04-30 2024-05-31 2029-05-31" ;;
    "ubuntu 16.04") echo "xenial   2021-04-30 2026-05-31 2031-05-31" ;;
    "ubuntu 18.04") echo "bionic   2023-05-31 2028-05-31 2033-05-31" ;;
    "ubuntu 20.04") echo "focal    2025-05-31 2030-05-31 2035-05-31" ;;
    "ubuntu 22.04") echo "jammy    2027-05-31 2032-05-31 2037-05-31" ;;
    "ubuntu 24.04") echo "noble    2029-05-31 2034-05-31 2039-05-31" ;;
    "ubuntu 26.04") echo "resolute 2031-05-31 2036-05-31 2041-05-31" ;;
    "ubuntu 26.10") echo "stonking 2027-07-31 - -" ;;
  esac
}
# base_version DISTRIBUTION NOM_DE_CODE : numéro de version (dérivés : seul le nom de
# code de la base est connu).
base_version() {
  local v
  for v in 9 10 11 12 13 14.04 16.04 18.04 20.04 22.04 24.04 26.04 26.10; do
    [[ $(support_info "$1" "$v") == "$2 "* ]] && { echo "$v"; return; }
  done
}
# detect_system : FAMILY (debian | ubuntu), VERSION_ID de la base, VER (13 ou 2404),
# CODENAME, PHASE de support, ARCH (deb), profil, virtualisation ; arrête le script
# sur un système non pris en charge.
detect_system() {
  [[ -r $OS_RELEASE ]] || die "$OS_RELEASE introuvable : distribution non reconnue."
  local id like ub db today std two three n2 n3
  id=$(osr_get ID); like=" $(osr_get ID_LIKE) "
  id=${id,,}; OS_ID=${id:-inconnu}; OS_NAME=$(osr_get PRETTY_NAME); OS_NAME=${OS_NAME:-$OS_ID}
  VERSION_ID=$(osr_get VERSION_ID)
  ub=$(osr_get UBUNTU_CODENAME); db=$(osr_get DEBIAN_CODENAME)
  case $OS_ID in
    debian|ubuntu) FAMILY=$OS_ID; detect_lookalike ;;
    kali|parrot) die "$OS_NAME est une distribution d'audit, avec ses propres dépôts : non prise en charge." ;;
    devuan)   die "$OS_NAME n'a ni systemd ni les dépôts de Debian : non prise en charge." ;;
    raspbian) die "Raspberry Pi OS 32 bits a ses propres paquets, incompatibles avec ceux de Debian : utiliser la version 64 bits." ;;
    ucs|truenas|vyos|cumulus-linux|gardenlinux|ubuntu-core)
      die "$OS_NAME s'administre par sa propre interface ou par image complète : ces réglages y seraient écrasés. Non pris en charge." ;;
    *)  # dérivés : base annoncée par os-release
      if [[ -n $ub ]]; then FAMILY=ubuntu; VERSION_ID=$(base_version ubuntu "$ub")
      elif [[ -n $db ]]; then FAMILY=debian; VERSION_ID=$(base_version debian "$db")
      elif [[ $like == *" rhel "* || $like == *" fedora "* || $OS_ID == fedora || $OS_ID == rhel ]]; then
        die "$OS_NAME : système à paquets rpm, utiliser ConfigEL.sh."
      else die "Distribution non prise en charge : $OS_NAME (ni Debian, ni Ubuntu, ni dérivé déclarant sa base)."; fi
      [[ -n $VERSION_ID ]] || die "$OS_NAME : version de base non maintenue ou inconnue (${ub:-$db})."
      DERIVED=1; note "Dérivé non testé ($OS_NAME) : traité comme $FAMILY $VERSION_ID." ;;
  esac
  [[ -n $VERSION_ID ]] || die "$OS_NAME : Debian testing / unstable, non prise en charge (versions stables seulement)."
  [[ $FAMILY == debian ]] && VERSION_ID=${VERSION_ID%%.*}
  read -r CODENAME std two three <<<"$(support_info "$FAMILY" "$VERSION_ID")"
  [[ -n $CODENAME ]] || die "$OS_NAME : version sans aucun support (ni gratuit, ni par abonnement) ou pas encore répertoriée."
  VER=${VERSION_ID//./}; [[ $FAMILY == ubuntu && $two != - ]] && LTS=1
  REL="${FAMILY^} $VERSION_ID"
  today=${TODAY:-$(date +%F)}
  if [[ $FAMILY == debian ]]; then n2=lts; n3=elts; else n2=pro; n3=legacy; fi
  if [[ ! $today > $std ]]; then PHASE=standard; PHASE_END=$std
  elif [[ $two != - && ! $today > $two ]]; then PHASE=$n2; PHASE_END=$two
  elif [[ $three != - && ! $today > $three ]]; then PHASE=$n3; PHASE_END=$three
  else die "$OS_NAME n'a plus aucun support, même par abonnement : migrer vers une version maintenue."; fi
  ARCH=$(dpkg --print-architecture 2>/dev/null); ARCH=${ARCH:-$(uname -m)}
  local av; av=$(apt-get --version 2>/dev/null | sed -n '1s/^apt \([0-9]*\)\.\([0-9]*\).*/\1 \2/p')
  read -r std two <<<"$av"; APT_VER=$(( ${std:-0} * 100 + ${two:-0} ))
  DETECTED_PROFILE=server
  [[ $(systemctl get-default 2>/dev/null) == graphical.target ]] && command -v Xorg Xwayland gnome-shell plasmashell >/dev/null 2>&1 && DETECTED_PROFILE=desktop
  [[ $PROFILE == auto ]] && PROFILE=$DETECTED_PROFILE
  detect_virt
  detect_proxmox
  return 0
}
# detect_lookalike : systèmes qui s'annoncent « ID=debian » ou « ID=ubuntu » sans être une
# Debian ou une Ubuntu ordinaire ; seuls un fichier, un paquet ou le noyau les trahissent.
#   - administrés par leur interface : refusés ;
#   - cartes (Raspberry Pi...) et MX Linux : dépôts et noyau de la distribution conservés.
detect_lookalike() {
  local k
  [[ $(uname -r) == *truenas* ]] && die "TrueNAS s'administre par sa propre interface, apt y est désactivé. Non pris en charge."
  for k in "openmediavault|OpenMediaVault" "zentyal-core|Zentyal"; do
    installed "${k%%|*}" && die "${k#*|} s'administre par sa propre interface, qui écraserait ces réglages. Non pris en charge."
  done
  if [[ -e $MARKS/etc/rpi-issue ]]; then BOARD="Raspberry Pi OS"
  elif [[ -n $(osr_get ARMBIAN_PRETTY_NAME) ]]; then BOARD=Armbian
  elif [[ -e $MARKS/boot/dietpi/.version ]]; then BOARD=DietPi
  elif grep -qs '^DISTRIB_ID="\?MX' "$MARKS/etc/lsb-release"; then BOARD="MX Linux"; fi
  [[ -n $BOARD ]] || return 0
  DERIVED=1; OS_NAME="$BOARD ($OS_NAME)"
  note "$BOARD : dépôts et noyau de la distribution conservés."
}
# detect_proxmox : les produits Proxmox s'annoncent comme une Debian ordinaire dans
# os-release ; seuls leurs paquets les distinguent. PROXMOX = nom du produit, ou vide.
detect_proxmox() {
  local k
  for k in "pve-manager|Proxmox VE" "proxmox-backup-server|Proxmox Backup Server" \
           "pmg-api|Proxmox Mail Gateway" "proxmox-datacenter-manager|Proxmox Datacenter Manager"; do
    installed "${k%%|*}" && { PROXMOX=${k#*|}; OS_NAME="$PROXMOX ($OS_NAME)"; return 0; }
  done
  return 0
}
# protect_proxmox : écarte ce qui peut couper le réseau, remplacer le noyau ou retirer
# des paquets d'un hyperviseur. Appelée par apply_defaults, donc prioritaire sur les options.
protect_proxmox() {
  [[ -n $PROXMOX ]] || return 0
  local g keep=""
  note "$PROXMOX détecté : pare-feu, noyau, Cockpit et conteneurs laissés à Proxmox."
  if [[ $FIREWALL == enable ]]; then note "--firewall enable refusé : ufw entre en conflit avec le pare-feu de Proxmox (Datacenter > Firewall)."; fi
  FIREWALL=keep
  if [[ -n $KERNEL_FLAVOR ]]; then note "Noyau $KERNEL_FLAVOR refusé : Proxmox fournit le sien."; KERNEL_FLAVOR=""; fi
  # Cockpit s'appuie sur NetworkManager, qui prendrait la main sur les ponts réseau des VM
  ENABLE_COCKPIT=0
  for g in ${PKG_GROUPS//,/ }; do
    if [[ $g == virtualization ]]; then note "Groupe virtualization refusé : ses paquets remplaceraient ceux de Proxmox."; else keep+="${keep:+,}$g"; fi
  done
  PKG_GROUPS=$keep
  if [[ $UPGRADE_MODE == safe ]]; then
    note "--upgrade safe remplacé par full : Proxmox demande dist-upgrade (upgrade laisse un système à moitié à jour)."; UPGRADE_MODE=full
  fi
  if [[ $AUTO_UPDATES == all ]]; then
    note "Mises à jour automatiques limitées aux correctifs de sécurité de Debian : celles de Proxmox se font sous surveillance."; AUTO_UPDATES=security
  fi
  if [[ $AUTO_REBOOT != never ]]; then note "Redémarrage automatique refusé : il arrêterait les machines virtuelles."; AUTO_REBOOT=never; fi
  if [[ $REBOOT == yes ]]; then note "--reboot refusé : arrêter ou migrer les machines virtuelles, puis redémarrer soi-même."; REBOOT=no; fi
  if (( ! DRY_RUN )) && ! grep -rhsE '^[^#]*(pve|pbs|pmg|pdm)-no-subscription' "$APT_DIR/sources.list" "$APT_DIR/sources.list.d" >/dev/null; then
    note "Dépôt Proxmox sans abonnement absent : sans clé d'abonnement, « apt update » échoue sur enterprise.proxmox.com (voir pve.proxmox.com/wiki/Package_Repositories)."
  fi
}
# proxmox_removals : paquets Proxmox qu'un dist-upgrade supprimerait (dépôts mal réglés).
proxmox_removals() { awk '/^Remv (proxmox|pve|pmg|pbs|qemu-server|lxc-pve)/ { print $2 }'; }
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
# recent : système assez récent pour les applications de bureau et consoles actuelles.
recent() { if [[ $FAMILY == debian ]]; then (( VER >= 11 )); else (( VER >= 2004 )); fi; }
# pro_cmd : nom du client Ubuntu Pro (« ua » sur les anciennes versions).
pro_cmd() { local c; for c in pro ua; do command -v "$c" >/dev/null 2>&1 && { echo "$c"; return 0; }; done; return 1; }
# pro_attached : machine déjà rattachée à un abonnement Ubuntu Pro ?
pro_attached() { local c; c=$(pro_cmd) && "$c" status --format json 2>/dev/null | grep -Eq '"attached": ?true'; }

# ======================== 10. ASSISTANT INTERACTIF ===========================
# Sept étapes ; seuls les réglages encore « __unset__ » sont demandés. Rien n'est
# modifié sur la machine avant la confirmation qui suit le récapitulatif.
# title TEXTE : titre d'une étape de l'assistant
title() { printf '\n%s== %s ==%s\n' "$BOLD" "$*" "$NORM"; }
# Étape 2 : proxy (test direct, adresse, identifiant, test, permanence), puis PAC.
wizard_proxy() {
  local use def=o choice auth ask_auth=0 sugg
  is_unset PROXY_USER && ask_auth=1
  if ! is_unset PROXY_URL; then
    echo "  Proxy imposé (option ou variable PROXY_URL) : ${PROXY_URL:-aucun}"
    [[ -n $PROXY_URL ]] && PROXY_URL=$(norm_proxy "$PROXY_URL")
    if [[ -n $PROXY_URL && -n $PROXY_USER && $PROXY_USER != "$U" && -z $PROXY_PASS ]]; then
      ask_secret PROXY_PASS "Mot de passe de $PROXY_USER (masqué)"
    fi
  else
    printf '  Test de l'\''accès direct à Internet... '
    if net_test ""; then echo "OK : Internet répond sans proxy."; def=n; else echo "impossible."; fi
    ask_yn use "Utiliser un proxy ?" "$def"
    (( use )) || PROXY_URL=""
    sugg=$(suggest_proxy)
    while (( use )); do
      ask_text PROXY_URL "Adresse du proxy (« - » ou vide = aucun)" "$sugg" valid_proxy
      if [[ -z $PROXY_URL ]]; then echo "  Pas de proxy."; PROXY_USER=""; PROXY_PASS=""; break; fi
      PROXY_URL=$(norm_proxy "$PROXY_URL"); sugg=$PROXY_URL
      if (( ask_auth )); then
        ask_yn auth "Ce proxy demande-t-il un identifiant ?" n
        if (( auth )); then ask_text PROXY_USER "Identifiant" ""; ask_secret PROXY_PASS "Mot de passe (masqué)"
        else PROXY_USER=""; PROXY_PASS=""; fi
      elif [[ -n $PROXY_USER && -z $PROXY_PASS ]]; then ask_secret PROXY_PASS "Mot de passe de $PROXY_USER (masqué)"; fi
      printf '  Test du proxy... '
      if net_test "$PROXY_URL"; then echo "OK"; break; fi
      echo "échec : $TEST_URL ne répond pas via ce proxy."
      ask_menu choice "Que faire ?" 1 "retry|Ressaisir" "keep|Garder ce proxy quand même" "none|Continuer sans proxy"
      case $choice in
        keep) break ;;
        none) PROXY_URL=""; PROXY_USER=""; PROXY_PASS=""; break ;;
      esac
    done
  fi
  if [[ -n $PROXY_URL ]]; then
    is_unset NO_PROXY_LIST && ask_text NO_PROXY_LIST "Adresses joignables sans proxy (no_proxy)" "$DEFAULT_NO_PROXY" valid_noproxy
    if is_unset PERSIST_PROXY && [[ -n $PROXY_USER ]]; then
      PERSIST_PROXY=0; echo "  Proxy avec identifiant : utilisé pendant le script seulement."
    fi
    is_unset PERSIST_PROXY && ask_yn PERSIST_PROXY "Rendre le proxy permanent (apt, terminaux) ?" n
  fi
  if [[ $PROFILE == desktop ]] && is_unset PAC_URL; then
    ask_text PAC_URL "URL d'un fichier PAC pour GNOME / KDE (vide = ne rien changer)" "$DEFAULT_PAC" valid_url
  fi
}
# Étape 3a : support étendu, si la version n'est plus maintenue gratuitement.
wizard_support() {
  echo "  $OS_NAME : $(phase_label)."
  is_unset EXT_SUPPORT || { echo "  Support étendu fixé par option : $EXT_SUPPORT"; return 0; }
  local yes
  case $PHASE in
    pro|legacy)
      if pro_attached; then echo "  Machine déjà rattachée à Ubuntu Pro."; EXT_SUPPORT=yes; return 0; fi
      echo "  Sans abonnement, cette version ne reçoit plus de correctifs de sécurité."
      ask_yn yes "Rattacher cette machine à Ubuntu Pro (jeton : ubuntu.com/pro/dashboard) ?" n
      if (( yes )) && [[ -z $PRO_TOKEN ]]; then
        while :; do ask_secret PRO_TOKEN "Jeton Ubuntu Pro (masqué, vide = renoncer)"; valid_token "$PRO_TOKEN" && break; done
        [[ -n $PRO_TOKEN ]] || yes=0
      fi ;;
    elts)
      echo "  Le support gratuit est terminé ; Freexian fournit des correctifs (ELTS, offre commerciale)."
      ask_yn yes "Ajouter le dépôt ELTS de Freexian ?" n ;;
    *) yes=0 ;;
  esac
  if (( yes )); then EXT_SUPPORT=yes; else EXT_SUPPORT=no; fi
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
# Étape 4 : applications du catalogue applicables, puis applications Flatpak.
wizard_apps() {
  local k items=() extra
  if ! is_unset APPS; then echo "  Applications fixées par option : ${APPS:-aucune}"
  else
    for k in "${APP_KEYS[@]}"; do app_ok "$k" && items+=("$k|$(app_label "$k")"); done
    pick_multi APPS "Applications et dépôts complémentaires" "${items[@]}"
  fi
  [[ $PROFILE == desktop && $ENABLE_FLATPAK != 0 ]] && flatpak_ok || return 0
  if ! is_unset FLATPAKS; then echo "  Flatpak fixés par option : ${FLATPAKS:-aucun}"; return; fi
  echo
  pick_multi FLATPAKS "Applications Flatpak (Flathub)" "${FLATPAK_CATALOG[@]}"
  ask_text extra "Autres identifiants Flathub (ex. org.gimp.GIMP)" "" valid_list
  [[ -n $extra ]] && FLATPAKS+="${FLATPAKS:+,}${extra// /}"
  return 0
}
# Étape 5 : groupes de paquets, puis versions précises (facultatif).
wizard_groups() {
  if ! is_unset PKG_GROUPS; then echo "  Groupes fixés par option : ${PKG_GROUPS:-aucun}"
  else
    pick_multi PKG_GROUPS "Groupes de paquets" "development|Développement (gcc, make, git, cmake...)" \
      "virtualization|Virtualisation KVM (libvirt, virt-manager)" "security|Sécurité (lynis, AIDE, ClamAV, auditd...)" \
      "server-tools|Outils serveur (nginx, rsync, tmux, logwatch...)"
  fi
  local want=0
  echo
  ask_yn want "Choisir des versions précises (PHP, Node.js, PostgreSQL, Java, Python, noyau, blocage...) ?" n
  (( want )) || return 0
  echo "  Entrée = garder la version de la distribution."
  is_unset PHP_VER     && ask_text PHP_VER "PHP, version X.Y (ex. 8.3, 8.4)" "" valid_php
  is_unset NODE_VER    && ask_text NODE_VER "Node.js, version majeure (ex. 22, 24)" "" valid_num
  is_unset PG_VER      && ask_text PG_VER "PostgreSQL via PGDG (ex. 16, 17, 18)" "" valid_num
  is_unset JAVA_VERS   && ask_text JAVA_VERS "Java (ex. 17,21 ; Temurin si absent)" "" valid_numlist
  is_unset PYTHON_VERS && ask_text PYTHON_VERS "Python supplémentaires (ex. 3.12)" "" valid_pylist
  if is_unset KERNEL_FLAVOR; then
    if (( LTS )); then ask_menu KERNEL_FLAVOR "Noyau :" 1 "|Noyau de la distribution" "hwe|Noyau HWE (matériel récent)"
    elif [[ $FAMILY == debian && $PHASE != elts ]]; then ask_menu KERNEL_FLAVOR "Noyau :" 1 "|Noyau de la distribution" "backports|Noyau de backports"; fi
  fi
  is_unset USER_PKGS   && ask_text USER_PKGS "Autres paquets, version possible (ex. nginx,git=1:2.43*)" "" valid_pkgs
  is_unset LOCK_PKGS   && ask_text LOCK_PKGS "Paquets à figer (ex. nginx,docker-ce)" "" valid_list
  return 0
}
# Étape 6 : mises à jour, maintenant et ensuite.
wizard_updates() {
  if is_unset UPGRADE_MODE; then
    ask_menu UPGRADE_MODE "Mise à jour du système pendant la configuration :" 1 "full|Complète : tous les paquets (recommandé)" \
      "safe|Prudente : sans ajouter ni supprimer de paquet" "security|Correctifs de sécurité seulement" "none|Aucune"
  fi
  if [[ $UPGRADE_MODE != none ]] && is_unset UPGRADE_EXCLUDE; then
    ask_text UPGRADE_EXCLUDE "Paquets à tenir à l'écart de cette mise à jour (ex. linux-*, Entrée = aucun)" "" valid_list
  fi
  if is_unset AUTO_UPDATES; then
    local cur=()
    auto_active && cur=("keep|Déjà actives : ne rien changer")
    ask_menu AUTO_UPDATES "Mises à jour automatiques ensuite, chaque jour (unattended-upgrades) :" 1 "${cur[@]}" "no|Aucune" \
      "check|Actualiser la liste seulement" "download|Télécharger sans installer" \
      "security|Installer les correctifs de sécurité" "all|Installer toutes les mises à jour"
  fi
  if [[ $AUTO_UPDATES == security || $AUTO_UPDATES == all ]] && is_unset AUTO_REBOOT; then
    ask_menu AUTO_REBOOT "Redémarrage après une mise à jour automatique :" 1 "never|Jamais" "when-needed|Si nécessaire (noyau, libc...)"
  fi
  if [[ $AUTO_UPDATES != no && $AUTO_UPDATES != keep ]] && is_unset AUTO_TIME && command -v systemctl >/dev/null 2>&1; then
    ask_text AUTO_TIME "Heure (HH:MM, Entrée = celle de la distribution)" "" valid_time
  fi
  return 0
}
# Étape 7 : dépôts, codecs, Flatpak, Cockpit, pare-feu et redémarrage final.
wizard_options() {
  local custom
  echo "  Par défaut : composants complets, dépôt Microsoft, Cockpit$( [[ $PROFILE == desktop ]] && echo ', codecs, Flathub') ;"
  echo "  pas de backports, pare-feu ufw laissé dans son état."
  ask_yn custom "Personnaliser ces choix ?" n
  (( custom )) || return 0
  is_unset COMPONENTS && ask_yn COMPONENTS "Composants $( [[ $FAMILY == debian ]] && echo 'contrib et non-free' || echo 'universe et multiverse') ?" o
  [[ $FAMILY == debian ]] && is_unset BACKPORTS && ask_yn BACKPORTS "Dépôt backports ?" n
  is_unset ENABLE_MICROSOFT && ask_yn ENABLE_MICROSOFT "Dépôt Microsoft (PowerShell, .NET) ?" o
  if [[ $PROFILE == desktop ]]; then
    is_unset ENABLE_MULTIMEDIA && ask_yn ENABLE_MULTIMEDIA "Codecs multimédia ?" o
    [[ -n $FLATPAKS && $FLATPAKS != "$U" ]] && ENABLE_FLATPAK=1
    is_unset ENABLE_FLATPAK && ask_yn ENABLE_FLATPAK "Flatpak + Flathub ?" o
  fi
  is_unset ENABLE_COCKPIT && ask_yn ENABLE_COCKPIT "Cockpit (administration web, port 9090) ?" o
  if is_unset FIREWALL; then
    ask_menu FIREWALL "Pare-feu ufw :" 1 "keep|Le laisser dans son état (ports ajoutés à ses règles)" "enable|L'installer et l'activer (SSH autorisé d'abord)"
  fi
  is_unset ADMIN_SOURCE && ask_text ADMIN_SOURCE "Réseau autorisé pour les consoles web (CIDR, vide = tous)" "" valid_cidr
  if is_unset REBOOT; then
    ask_menu REBOOT "Si un redémarrage est nécessaire à la fin :" 1 "ask|Me demander" "no|Ne pas redémarrer" "yes|Redémarrer automatiquement (dans 1 min)"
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
# apply_defaults : valeur par défaut de chaque réglage non choisi, puis dépendances.
apply_defaults() {
  is_unset PROXY_USER && PROXY_USER=""
  is_unset PROXY_URL && auto_proxy
  [[ -n $PROXY_URL ]] && PROXY_URL=$(norm_proxy "$PROXY_URL")
  [[ -z $PROXY_URL ]] && { PROXY_USER=""; PROXY_PASS=""; }
  [[ -n $PROXY_USER && -z $PROXY_PASS ]] && note "Identifiant proxy « $PROXY_USER » sans mot de passe (variable PROXY_PASS vide)."
  is_unset PROFILE && PROFILE=$DETECTED_PROFILE
  local d=0 o; [[ $PROFILE == desktop ]] && d=1
  for o in "NO_PROXY_LIST:$DEFAULT_NO_PROXY" PERSIST_PROXY:0 PAC_URL: FIRMWARE:no GUEST_TOOLS:auto COMPONENTS:1 BACKPORTS:0 \
           ENABLE_MICROSOFT:1 "ENABLE_MULTIMEDIA:$d" "ENABLE_FLATPAK:$d" ENABLE_COCKPIT:1 FIREWALL:keep ADMIN_SOURCE: \
           UPGRADE_MODE:full UPGRADE_EXCLUDE: AUTO_REBOOT:never AUTO_TIME: APPS: PKG_GROUPS: FLATPAKS: PHP_VER: NODE_VER: \
           PG_VER: JAVA_VERS: PYTHON_VERS: KERNEL_FLAVOR: USER_PKGS: LOCK_PKGS:; do
    is_unset "${o%%:*}" && printf -v "${o%%:*}" '%s' "${o#*:}"
  done
  if is_unset EXT_SUPPORT; then EXT_SUPPORT=no; [[ -n $PRO_TOKEN && $LTS == 1 ]] && EXT_SUPPORT=yes; fi
  if [[ $EXT_SUPPORT == no && $PHASE =~ ^(elts|pro|legacy)$ ]] && ! pro_attached; then
    note "$OS_NAME ne reçoit plus de correctifs gratuits : $(phase_label). L'activer avec --extended-support, ou migrer."
  fi
  if (( IS_VM || IS_CONTAINER )) && [[ $FIRMWARE != no ]]; then note "Machine virtuelle ou conteneur : firmware ignoré."; FIRMWARE=no; fi
  (( IS_VM && ! IS_CONTAINER )) || GUEST_TOOLS=no
  [[ -n $FLATPAKS ]] && ENABLE_FLATPAK=1
  if (( ENABLE_FLATPAK )) && ! flatpak_ok; then note "Flatpak trop ancien ou absent sur $REL : ignoré."; ENABLE_FLATPAK=0; FLATPAKS=""; fi
  (( ENABLE_COCKPIT )) && ! cockpit_ok && { info "Cockpit n'existe pas pour $REL."; ENABLE_COCKPIT=0; }
  [[ $FAMILY == debian ]] || BACKPORTS=0
  [[ $KERNEL_FLAVOR == backports ]] && BACKPORTS=1
  if is_unset AUTO_UPDATES; then AUTO_UPDATES=no; auto_active && AUTO_UPDATES=keep; fi
  if [[ $AUTO_UPDATES == no || $AUTO_UPDATES == keep ]]; then
    [[ $AUTO_REBOOT == never && -z $AUTO_TIME ]] || note "--auto-reboot et --auto-time ignorés : préciser aussi --auto-updates."
    AUTO_REBOOT=never; AUTO_TIME=""
  elif [[ $AUTO_REBOOT != never && $AUTO_UPDATES != security && $AUTO_UPDATES != all ]]; then
    note "--auto-reboot ignoré : rien n'est installé automatiquement en mode « $AUTO_UPDATES »."; AUTO_REBOOT=never
  fi
  if is_unset REBOOT; then if (( INTERACTIVE )); then REBOOT=ask; else REBOOT=no; fi; fi
  if [[ -n $BOARD && -n $KERNEL_FLAVOR ]]; then note "Noyau $KERNEL_FLAVOR refusé : $BOARD fournit le sien."; KERNEL_FLAVOR=""; fi
  protect_proxmox
  return 0
}
# recap : récapitulatif des choix (affiché avant confirmation, écrit dans le journal).
recap() {
  local n auto
  row() { local w; w=$(printf %s "$1" | LC_ALL=C tr -d '\200-\277' | wc -c)
          printf '  %s%*s %s\n' "$1" $(( 24 - w )) "" "$2"; }
  row "Système" "$OS_NAME ($REL, $ARCH, apt)$( (( IS_VM )) && echo ", VM ${HYPERVISOR}")$( (( IS_CONTAINER )) && echo ', conteneur')"
  row "Support" "$(phase_label)"
  row "Support étendu" "$(if [[ $EXT_SUPPORT == yes ]]; then echo oui; elif pro_attached; then echo 'déjà actif (Ubuntu Pro)'; else echo non; fi)"
  row "Profil" "$(profile_label "$PROFILE")"
  row "Proxy" "${PROXY_URL:-aucun}${PROXY_USER:+ (identifiant : $PROXY_USER)}${PROXY_SRC:+ [$PROXY_SRC]}"
  [[ -n $PROXY_URL ]] && row "  sans proxy | permanent" "$NO_PROXY_LIST | $(yn "$PERSIST_PROXY")"
  [[ -n $PAC_URL ]] && row "Proxy PAC (graphique)" "$PAC_URL"
  row "Firmware" "$(fw_label "$FIRMWARE")"
  (( IS_VM && ! IS_CONTAINER )) && row "Outils invité" "$( [[ $GUEST_TOOLS == auto ]] && guest_label || echo non)"
  row "Composants | backports" "$(yn "$COMPONENTS") | $(yn "$BACKPORTS")"
  row "Dépôt Microsoft" "$(yn "$ENABLE_MICROSOFT")"
  [[ $PROFILE == desktop ]] && row "Codecs | Flatpak" "$(yn "$ENABLE_MULTIMEDIA") | $(yn "$ENABLE_FLATPAK")"
  row "Cockpit" "$(yn "$ENABLE_COCKPIT")"
  row "Pare-feu ufw" "$( [[ $FIREWALL == enable ]] && echo 'installé et activé' || echo 'état inchangé') ; consoles : ${ADMIN_SOURCE:-toutes les adresses}"
  row "Applications" "${APPS:-aucune}"
  [[ -n $FLATPAKS ]] && row "Flatpak (Flathub)" "$FLATPAKS"
  row "Groupes de paquets" "${PKG_GROUPS:-aucun}"
  row "Versions" "$(versions_summary)"
  row "Mise à jour maintenant" "$(upgrade_label "$UPGRADE_MODE")${UPGRADE_EXCLUDE:+ (sauf $UPGRADE_EXCLUDE)}"
  auto=$(auto_label "$AUTO_UPDATES")
  if [[ $AUTO_UPDATES != no && $AUTO_UPDATES != keep ]]; then
    auto+=", ${AUTO_TIME:-heure de la distribution}"
    [[ $AUTO_UPDATES == security || $AUTO_UPDATES == all ]] && auto+=", redémarrage : $(auto_reboot_label "$AUTO_REBOOT")"
  fi
  row "Mises à jour auto." "$auto"
  row "Redémarrage final" "$(reboot_label "$REBOOT")"
  row "Mode" "$( (( DRY_RUN )) && echo 'SIMULATION (aucune modification)' || echo 'réel')"
  for n in "${NOTICES[@]}"; do printf '  ! %s\n' "$n"; done
}
# wizard : enchaîne les sept étapes, applique les valeurs par défaut, confirme.
wizard() {
  local go
  printf '\n%sConfigDEB %s%s : %s (%s, %s)\n' "$BOLD" "$SCRIPT_VERSION" "$NORM" "$OS_NAME" "$REL" "$ARCH"
  echo "Entrée = valeur proposée entre crochets. Ctrl+C = abandon (rien n'est encore modifié)."
  title "1/7 Profil"
  if is_unset PROFILE; then
    local def=2; [[ $DETECTED_PROFILE == desktop ]] && def=1
    ask_menu PROFILE "Type de machine (détecté : $(profile_label "$DETECTED_PROFILE")) :" "$def" \
      "desktop|Poste de travail (interface graphique, codecs, Flatpak)" "server|Serveur"
  else echo "  Fixé par option : $(profile_label "$PROFILE")"; fi
  title "2/7 Proxy";          wizard_proxy
  title "3/7 Support, firmware et virtualisation"; wizard_support; wizard_firmware; wizard_guest
  title "4/7 Applications";   wizard_apps
  title "5/7 Groupes de paquets et versions"; wizard_groups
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
  LOG_FILE="$LOG_DIR/configdeb-$(printf '%(%Y%m%d-%H%M%S)T' -1).log"
  { printf 'ConfigDEB %s - %(%F %T)T\n' "$SCRIPT_VERSION" -1; (( INTERACTIVE )) && recap; } > "$LOG_FILE"
  chmod 600 "$LOG_FILE"
  exec > >(tee -a "$LOG_FILE") 2>&1
  info "Journal : $LOG_FILE"
}

# ===================== 11. APPLICATIONS COMPLÉMENTAIRES ======================
# Ajouter une application : sa clé dans APP_KEYS (section 2), son libellé
# (app_label), sa règle d'applicabilité (app_ok) et sa fonction app_<clé>.
has_app() { [[ ,$APPS, == *",$1,"* ]]; }                       # has_app CLÉ : application choisie
flatpak_ok() { if [[ $FAMILY == debian ]]; then (( VER >= 10 )); else (( VER >= 1810 )); fi; }
cockpit_ok() { if [[ $FAMILY == debian ]]; then (( VER >= 10 )); else (( VER >= 1804 )); fi; }
app_label() {
  case $1 in
    chrome)    echo "Google Chrome" ;;
    edge)      echo "Microsoft Edge" ;;
    brave)     echo "Brave (navigateur)" ;;
    vscode)    echo "Visual Studio Code" ;;
    intune)    echo "Microsoft Intune : inscription du poste (+ Edge)" ;;
    office)    echo "Bureautique : LibreOffice (FR) + Thunderbird" ;;
    remmina)   echo "Remmina (bureau à distance RDP / VNC)" ;;
    vlc)       echo "VLC (lecteur multimédia)" ;;
    keepassxc) echo "KeePassXC (gestionnaire de mots de passe)" ;;
    nvidia)    echo "Pilote NVIDIA propriétaire (carte détectée)" ;;
    podman)    echo "Outils conteneurs Podman (buildah, skopeo, podman-compose)" ;;
    docker)    echo "Docker CE (dépôt officiel)" ;;
    hashicorp) echo "Dépôt HashiCorp (Terraform, Vault, Packer...)" ;;
    grafana)   echo "Grafana (dépôt officiel, port 3000)" ;;
    netdata)   echo "Netdata (supervision temps réel, dépôt officiel, port 19999)" ;;
    gh)        echo "GitHub CLI (gh)" ;;
    admin)     echo "Outils d'administration (vim, tmux, htop, git, tcpdump...)" ;;
    reseau)    echo "Outils réseau (nmap, wireshark, mtr, iperf3...)" ;;
    fail2ban)  echo "Fail2ban (blocage des attaques SSH)" ;;
    *)         echo "$1" ;;
  esac
}
# app_ok CLÉ : l'application s'applique-t-elle à ce système ? L'absence de publication
# par l'éditeur pour cette version est, elle, constatée au moment de l'ajout du dépôt.
app_ok() {
  local desk=0; [[ $PROFILE == desktop ]] && desk=1
  case $1 in
    chrome|edge) recent && [[ $ARCH == amd64 ]] && (( desk )) ;;
    brave|vscode) recent && [[ $ARCH == amd64 || $ARCH == arm64 ]] && (( desk )) ;;
    intune)      [[ $FAMILY == ubuntu && $ARCH == amd64 && $LTS == 1 ]] && (( VER >= 2204 && desk )) ;;
    office|remmina|vlc) (( desk )) ;;
    keepassxc)   (( desk )) && [[ $VER != 1404 && $VER != 1604 && $VER != 9 ]] ;;
    nvidia)      (( desk )) && recent && has_gpu 0x10de ;;
    podman|docker) [[ -z $PROXMOX ]] || return 1 ;;&   # leurs règles réseau gênent celles des VM : utiliser une VM
    podman)      if [[ $FAMILY == debian ]]; then (( VER >= 11 )); else (( VER >= 2204 )); fi ;;
    docker|hashicorp|grafana|netdata|gh) recent && [[ $ARCH == amd64 || $ARCH == arm64 ]] ;;
    admin|reseau|fail2ban) return 0 ;;
    *) return 1 ;;
  esac
}
app_chrome() {
  installed google-chrome-stable && { info "Déjà présent : Google Chrome"; return 0; }
  local u=https://dl.google.com/linux/chrome/deb
  add_repo google-chrome "$u" stable main https://dl.google.com/linux/linux_signing_key.pub amd64
  pkg_install google-chrome-stable; dedupe_repo google-chrome dl.google.com/linux/chrome
}
app_edge() {
  [[ $EDGE_DONE == 1 ]] && return 0; EDGE_DONE=1         # appelé aussi par app_intune
  installed microsoft-edge-stable && { info "Déjà présent : Microsoft Edge"; return 0; }
  add_repo microsoft-edge https://packages.microsoft.com/repos/edge stable main "$MS_KEY" amd64
  pkg_install microsoft-edge-stable; dedupe_repo microsoft-edge packages.microsoft.com/repos/edge
}
app_vscode() {
  installed code && { info "Déjà présent : Visual Studio Code"; return 0; }
  add_repo vscode https://packages.microsoft.com/repos/code stable main "$MS_KEY" "$ARCH"
  pkg_install code; dedupe_repo vscode packages.microsoft.com/repos/code
}
app_brave() {
  add_repo brave https://brave-browser-apt-release.s3.brave.com stable main \
    https://brave-browser-apt-release.s3.brave.com/brave-browser-archive-keyring.gpg "$ARCH"
  pkg_install brave-browser; dedupe_repo brave brave-browser-apt-release.s3.brave.com
}
app_intune() {
  app_edge
  if (( ! DRY_RUN )) && ! systemd_running; then note "Intune : son paquet exige systemd actif ; à installer sur le poste démarré."; return 0; fi
  microsoft_repo
  pkg_install intune-portal && note "Intune : l'utilisateur inscrit ensuite le poste depuis « Microsoft Intune » (session GNOME)."
}
# Bureautique ; Ubuntu 24.04 et suivantes : Thunderbird n'existe plus qu'en Snap.
app_office() {
  local p=(libreoffice-writer libreoffice-calc libreoffice-impress libreoffice-l10n-fr)
  if [[ $FAMILY == debian ]]; then p+=(thunderbird thunderbird-l10n-fr)
  elif (( VER < 2404 )); then p+=(thunderbird thunderbird-locale-fr)
  else note "Thunderbird n'est plus fourni qu'en Snap sur $REL : snap install thunderbird."; fi
  pkg_install "${p[@]}"
}
app_remmina()   { pkg_install remmina remmina-plugin-rdp remmina-plugin-vnc remmina-plugin-secret; }
app_vlc()       { pkg_install vlc; }
app_keepassxc() { if (( ! DRY_RUN )) && pm_available keepassxc-full; then pkg_install keepassxc-full; else pkg_install keepassxc; fi; }
app_nvidia() {
  if [[ $FAMILY == ubuntu ]]; then
    pkg_install ubuntu-drivers-common && run ubuntu-drivers install && REBOOT_NEEDED=1
  else
    pkg_install "linux-headers-$ARCH" nvidia-driver firmware-misc-nonfree && REBOOT_NEEDED=1
  fi
  if mokutil --sb-state 2>/dev/null | grep -qi enabled; then
    note "Secure Boot actif : la clé des modules compilés (DKMS) est à enrôler avec mokutil, puis à valider au redémarrage."
  fi
}
app_podman() {
  local p=(podman buildah skopeo podman-compose)
  [[ $ENABLE_COCKPIT == 1 ]] && p+=(cockpit-podman)
  pkg_install "${p[@]}"
}
app_docker() {
  add_repo docker "https://download.docker.com/linux/$FAMILY" "$CODENAME" stable "https://download.docker.com/linux/$FAMILY/gpg" "$ARCH"
  if pkg_install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin; then
    svc_enable docker
    note "Docker : le groupe docker donne l'équivalent d'un accès root ; les ports publiés par un conteneur contournent ufw."
  fi
}
app_hashicorp() {
  add_repo hashicorp https://apt.releases.hashicorp.com "$CODENAME" main https://apt.releases.hashicorp.com/gpg "$ARCH" &&
    info "Dépôt HashiCorp prêt : installer ensuite terraform, vault, packer... selon le besoin."
}
app_gh() {
  add_repo github-cli https://cli.github.com/packages stable main https://cli.github.com/packages/githubcli-archive-keyring.gpg "$ARCH"
  pkg_install gh
}
app_grafana() {
  add_repo grafana https://apt.grafana.com stable main https://apt.grafana.com/gpg.key
  if pkg_install grafana; then
    svc_enable grafana-server; fw_open "Grafana (port 3000)" 3000/tcp
    note "Grafana : http://<adresse>:3000, compte admin / admin à changer dès la première connexion."
  fi
}
app_netdata() {
  add_repo netdata "https://repository.netdata.cloud/repos/stable/$FAMILY" "$CODENAME/" "" https://repository.netdata.cloud/netdatabot.gpg.key || return 0
  if pkg_install netdata; then
    svc_enable netdata; fw_open "Netdata (port 19999)" 19999/tcp
    note "Netdata : http://<adresse>:19999, sans authentification$( [[ -n $ADMIN_SOURCE ]] && echo ", réservé à $ADMIN_SOURCE" || echo ' : limiter l'\''accès (--admin-source)')."
  fi
}
app_admin() {
  local p=(bash-completion vim tmux htop git rsync wget unzip lsof tcpdump traceroute chrony)
  if (( ! DRY_RUN )) && pm_available bind9-dnsutils; then p+=(bind9-dnsutils); else p+=(dnsutils); fi
  pkg_install "${p[@]}"; if (( DRY_RUN )) || installed chrony; then svc_enable chrony; fi
}
app_reseau() {
  local p=(nmap ncat mtr-tiny iperf3 whois socat)
  if [[ $PROFILE == desktop ]]; then p+=(wireshark); else p+=(tshark); fi
  pkg_install "${p[@]}"
}
# ssh_ports : ports où sshd écoute, et celui de la session en cours.
ssh_ports() {
  { sshd -T 2>/dev/null | awk '$1 == "port" { print $2 }'
    [[ -n $SSH_CONNECTION ]] && awk '{ print $4 }' <<<"$SSH_CONNECTION"; } | grep -xE '[0-9]{1,5}' | sort -un
}
# Fail2ban : protection SSH. Sans rsyslog (Debian 12 et suivantes), lecture du journal systemd.
app_fail2ban() {
  local ports; ports=$(ssh_ports | paste -sd, -)       # sans cela, seul le port 22 serait bloqué
  local b="" outil
  if [[ $FAMILY == debian ]] && (( VER >= 12 )); then b=$'\nbackend = systemd'; pkg_install fail2ban python3-systemd; else pkg_install fail2ban; fi
  # Le paquet n'impose pas l'outil de pare-feu qu'il appelle : sans lui, rien n'est bloqué
  outil=$(cat /etc/fail2ban/jail.conf /etc/fail2ban/jail.d/*.conf 2>/dev/null | sed -nE 's/^banaction *= *(nftables|iptables).*/\1/p' | tail -n 1)
  if (( DRY_RUN )) || [[ -n $outil ]]; then pkg_install "${outil:-nftables}"; fi
  if (( DRY_RUN )) || installed fail2ban; then
    [[ -f /etc/fail2ban/jail.d/configdeb-sshd.local ]] || write_file /etc/fail2ban/jail.d/configdeb-sshd.local "# Généré par ConfigDEB.sh
[sshd]
enabled = true
port = ${ports:-ssh}$b" 644
    svc_enable fail2ban
  fi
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

# ========================= 12. GROUPES ET VERSIONS ===========================
# group_pkgs GROUPE : paquets d'un groupe (vide = groupe inconnu).
group_pkgs() {
  case $1 in
    development)    echo "build-essential git cmake pkg-config gdb autoconf automake" ;;
    virtualization) echo "qemu-system-x86 qemu-utils libvirt-daemon-system libvirt-clients virtinst$( [[ $PROFILE == desktop ]] && echo ' virt-manager')" ;;
    security)       echo "lynis aide clamav auditd debsums needrestart" ;;
    server-tools)   echo "nginx rsync tmux logwatch logrotate ncdu" ;;
  esac
}
versions_summary() {
  local v=()
  [[ -n $PHP_VER ]]       && v+=("PHP $PHP_VER")
  [[ -n $NODE_VER ]]      && v+=("Node.js $NODE_VER")
  [[ -n $PG_VER ]]        && v+=("PostgreSQL $PG_VER")
  [[ -n $JAVA_VERS ]]     && v+=("Java ${JAVA_VERS//,/\/}")
  [[ -n $PYTHON_VERS ]]   && v+=("Python ${PYTHON_VERS//,/\/}")
  [[ -n $KERNEL_FLAVOR ]] && v+=("noyau $KERNEL_FLAVOR")
  [[ -n $USER_PKGS ]]     && v+=("paquets $USER_PKGS")
  [[ -n $LOCK_PKGS ]]     && v+=("figés : $LOCK_PKGS")
  if (( ${#v[@]} )); then (IFS=,; printf '%s' "${v[*]}" | sed 's/,/, /g'); else printf 'celles de la distribution'; fi
}
do_groups() {
  [[ -n $PKG_GROUPS ]] || return 0
  step "Groupes de paquets"
  local g p=()
  for g in ${PKG_GROUPS//,/ }; do
    # shellcheck disable=SC2207  # liste de paquets, découpage voulu
    p+=($(group_pkgs "$g"))
  done
  pkg_install "${p[@]}"
}
# ppa COMPTE/NOM EMPREINTE : dépôt Launchpad (Ubuntu), s'il publie pour cette version.
ppa() {
  if (( VER < 1804 )); then note "ppa:$1 : plus rien de publié pour $REL ; ignoré."; return 1; fi
  if repo_known "launchpadcontent.net/$1/ubuntu"; then info "Dépôt déjà présent : ppa:$1"; return 0; fi
  add_repo "ppa-${1//\//-}" "https://ppa.launchpadcontent.net/$1/ubuntu" "$CODENAME" main \
    "https://keyserver.ubuntu.com/pks/lookup?op=get&options=mr&search=0x$2"
}
# ver_php : dépôt d'Ondřej Surý (packages.sury.org pour Debian, PPA pour Ubuntu).
ver_php() {
  if [[ $FAMILY == ubuntu ]]; then ppa ondrej/php B8DC7E53946656EFBCE4C1DD71DAEAAB4AD4CAB6 || return 0
  elif (( VER < 12 )); then note "PHP $PHP_VER : packages.sury.org a retiré ses paquets pour $REL ; ignoré."; return 0
  else add_repo sury-php https://packages.sury.org/php "$CODENAME" main https://packages.sury.org/php/apt.gpg || return 0; fi
  pkg_install "php$PHP_VER-cli" "php$PHP_VER-common" "php$PHP_VER-fpm" &&
    note "PHP $PHP_VER : ajouter les extensions voulues (php$PHP_VER-mysql, php$PHP_VER-intl...)."
}
ver_node() {
  if ! recent; then note "Node.js $NODE_VER : NodeSource demande un système plus récent que $REL ; ignoré."; return 0; fi
  add_repo nodesource "https://deb.nodesource.com/node_$NODE_VER.x" nodistro main https://deb.nodesource.com/gpgkey/nodesource.gpg.key "$ARCH" || return 0
  pkg_install nodejs
}
ver_postgresql() {
  add_repo pgdg https://apt.postgresql.org/pub/repos/apt "$CODENAME-pgdg" main https://www.postgresql.org/media/keys/ACCC4CF8.asc "$ARCH" || return 0
  pkg_install "postgresql-$PG_VER" "postgresql-client-$PG_VER"
}
# ver_java : OpenJDK de la distribution, sinon Eclipse Temurin (Adoptium).
ver_java() {
  local v distro=() tem=()
  for v in ${JAVA_VERS//,/ }; do
    if (( DRY_RUN )) || pm_available "openjdk-$v-jdk"; then distro+=("openjdk-$v-jdk"); else tem+=("temurin-$v-jdk"); fi
  done
  (( ${#distro[@]} )) && pkg_install "${distro[@]}"
  if (( ${#tem[@]} )) && add_repo adoptium https://packages.adoptium.net/artifactory/deb "$CODENAME" main https://packages.adoptium.net/artifactory/api/gpg/key/public "$ARCH"; then
    pkg_install "${tem[@]}"
  fi
  command -v java >/dev/null 2>&1 && note "Java : choisir la version par défaut avec update-alternatives --config java."
}
# ver_python : versions de la distribution, sinon PPA deadsnakes (Ubuntu seulement).
ver_python() {
  local v p=() lack=0
  for v in ${PYTHON_VERS//,/ }; do p+=("python$v" "python$v-venv"); (( DRY_RUN )) || pm_available "python$v" || lack=1; done
  if (( lack || DRY_RUN )) && [[ $FAMILY == ubuntu ]]; then ppa deadsnakes/ppa F23C5A6CF475977595C89F51BA6932366A755776; fi
  if (( lack )) && [[ $FAMILY == debian ]]; then
    for v in ${PYTHON_VERS//,/ }; do pm_available "python$v" && pkg_install "python$v" "python$v-venv"; done
  else pkg_install "${p[@]}"; fi
  (( lack )) && [[ $FAMILY == debian ]] && note "Python $PYTHON_VERS : Debian ne fournit que sa propre version ; voir uv ou pyenv pour les autres."
  return 0
}
ver_kernel() {
  if [[ $KERNEL_FLAVOR == hwe ]]; then
    if (( ! LTS )); then note "Noyau HWE : réservé aux versions LTS d'Ubuntu ; ignoré."; return 0; fi
    pkg_install "linux-generic-hwe-$VERSION_ID" && REBOOT_NEEDED=1
  else
    if [[ $FAMILY != debian ]]; then note "Noyau de backports : réservé à Debian ; ignoré."; return 0; fi
    if (( ! DRY_RUN )) && ! apt-cache policy 2>/dev/null | grep -q "$CODENAME-backports"; then note "Backports indisponible pour $REL : noyau inchangé."; return 0; fi
    run "${APT[@]}" install -t "$CODENAME-backports" "linux-image-$ARCH" "linux-headers-$ARCH" && REBOOT_NEEDED=1
  fi
}
do_versions() {
  [[ -n $PHP_VER$NODE_VER$PG_VER$JAVA_VERS$PYTHON_VERS$KERNEL_FLAVOR$USER_PKGS$LOCK_PKGS ]] || return 0
  step "Versions des logiciels"
  local l=()
  [[ -n $PHP_VER ]]       && ver_php
  [[ -n $NODE_VER ]]      && ver_node
  [[ -n $PG_VER ]]        && ver_postgresql
  [[ -n $JAVA_VERS ]]     && ver_java
  [[ -n $PYTHON_VERS ]]   && ver_python
  [[ -n $KERNEL_FLAVOR ]] && ver_kernel
  if [[ -n $USER_PKGS ]]; then IFS=, read -r -a l <<<"$USER_PKGS"; pkg_install "${l[@]}"; fi
  if [[ -n $LOCK_PKGS ]]; then
    IFS=, read -r -a l <<<"$LOCK_PKGS"
    run apt-mark hold "${l[@]}" && note "Paquets figés : $LOCK_PKGS (apt-mark showhold / unhold pour les gérer)."
  fi
  return 0
}

# ========================= 13. ÉTAPES D'EXÉCUTION ============================
# do_proxy : proxy pour toutes les commandes. Avec identifiant, seules les variables
# d'environnement le portent. Un ancien proxy enregistré dans apt est neutralisé.
do_proxy() {
  step "Proxy"
  local eff=$PROXY_URL hp saved
  saved=$(saved_proxy)
  if [[ -z $PROXY_URL ]]; then
    unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY
    if [[ -n $saved ]]; then
      APT+=(-o Acquire::http::Proxy=DIRECT -o Acquire::https::Proxy=DIRECT)
      note "Proxy $(hide_cred "$saved") enregistré dans la configuration d'apt : ignoré pendant le script ; le retirer s'il n'existe plus."
    fi
    info "Aucun proxy."; return 0
  fi
  hp=$(proxy_hostport)
  [[ -n $PROXY_USER ]] && eff="${PROXY_URL%%://*}://$(urlencode "$PROXY_USER"):$(urlencode "$PROXY_PASS")@$hp"
  export http_proxy=$eff https_proxy=$eff HTTP_PROXY=$eff HTTPS_PROXY=$eff
  export no_proxy=$NO_PROXY_LIST NO_PROXY=$NO_PROXY_LIST
  if [[ -z $PROXY_USER ]]; then APT+=(-o "Acquire::http::Proxy=$PROXY_URL" -o "Acquire::https::Proxy=$PROXY_URL")
  elif [[ -n $saved ]]; then note "apt utilise le proxy enregistré $(hide_cred "$saved"), qui prime sur $PROXY_URL : le corriger si besoin."; fi
  info "Proxy : $PROXY_URL${PROXY_USER:+ (identifiant $PROXY_USER)} | sans proxy : $NO_PROXY_LIST"
  if (( PERSIST_PROXY )) && [[ -n $PROXY_USER ]]; then
    note "Proxy avec identifiant : rien n'est rendu permanent (le mot de passe serait lisible)."
  elif (( PERSIST_PROXY )); then
    write_file "$APT_DIR/apt.conf.d/95configdeb-proxy" "// Généré par ConfigDEB.sh
Acquire::http::Proxy \"$PROXY_URL\";
Acquire::https::Proxy \"$PROXY_URL\";" 644
    write_file /etc/profile.d/configdeb-proxy.sh "# Généré par ConfigDEB.sh
export http_proxy=\"$PROXY_URL\" https_proxy=\"$PROXY_URL\" HTTP_PROXY=\"$PROXY_URL\" HTTPS_PROXY=\"$PROXY_URL\"
export no_proxy=\"$NO_PROXY_LIST\" NO_PROXY=\"$NO_PROXY_LIST\"" 644
  fi
}

# do_archive (Debian) : une version ancienne quitte deb.debian.org pour
# archive.debian.org. Chaque suite (principale, mises à jour, sécurité) est cherchée
# aux deux endroits ; si l'une est archivée, les lignes debian.org sont remplacées par un
# fichier unique. Les archives n'étant plus signées à nouveau, leur date d'expiration
# n'est pas contrôlée (option limitée à ces lignes) ; la signature l'est toujours.
do_archive() {
  [[ $FAMILY == debian && $DERIVED == 0 && $PHASE == elts ]] || return 0
  local f files=() live=http://deb.debian.org arch=http://archive.debian.org out="" moved=0 sec="$CODENAME-security" s path comps="main"
  local dst="$APT_DIR/sources.list.d/configdeb-archive.list"
  [[ -f $dst ]] && { ARCHIVED=1; info "Dépôts Debian déjà redirigés vers les archives."; return 0; }
  (( VER <= 10 )) && sec="$CODENAME/updates"
  (( COMPONENTS )) && comps+=" contrib non-free"
  for s in "debian $CODENAME" "debian $CODENAME-updates" "debian-security $sec"; do
    path="${s%% *}/dists/${s#* }/Release"
    # Archives d'abord : les miroirs gardent un temps l'index d'une suite dont les
    # paquets ont déjà été retirés (vu sur bullseye-security)
    if url_ok "$arch/$path"; then moved=1; out+="deb [check-valid-until=no] $arch/${s%% *} ${s#* } $comps"$'\n'
    elif url_ok "$live/$path"; then out+="deb $live/${s%% *} ${s#* } $comps"$'\n'; fi
  done
  (( moved )) && [[ -n $out ]] || return 0
  step "Dépôts Debian archivés (archive.debian.org)"
  for f in "$APT_DIR/sources.list" "$APT_DIR"/sources.list.d/*.list; do
    [[ -f $f ]] && grep -qE '^deb.*debian\.org' "$f" && files+=("$f")
  done
  if (( ! DRY_RUN && ${#files[@]} == 0 )); then info "Aucune ligne debian.org : miroir interne conservé."; return 0; fi
  (( ${#files[@]} == 0 )) || run sed -i.configdeb.bak -E 's/^(deb(-src)? .*debian\.org)/# &/' "${files[@]}"
  write_file "$dst" "# Généré par ConfigDEB.sh : $REL n'est plus sur les miroirs
${out%$'\n'}" 644
  ARCHIVED=1
  note "$REL : dépôts redirigés vers archive.debian.org (figés, plus aucun correctif sans ELTS)."
}

# do_bootstrap : outils nécessaires à la suite (absents des images minimales).
do_bootstrap() {
  step "Préparation d'apt"
  run "${APT[@]}" update
  local p=(ca-certificates curl gnupg)
  apt_ge 1.5 || p+=(apt-transport-https)
  if installed "${p[@]}"; then info "Outils déjà présents."; else run "${APT[@]}" install "${p[@]}"; fi
}

# do_support : support étendu demandé - Ubuntu Pro (+ Legacy) ou ELTS de Freexian.
do_support() {
  [[ $EXT_SUPPORT == yes ]] || return 0
  step "Support étendu"
  local c t
  if [[ $FAMILY == debian ]]; then
    if [[ $PHASE != elts ]]; then info "$REL : support gratuit en cours, ELTS inutile."; return 0; fi
    if add_repo freexian-elts https://deb.freexian.com/extended-lts "$CODENAME" "main contrib non-free" \
         https://deb.freexian.com/extended-lts/archive-key.gpg; then
      try "${APT[@]}" -qq update
      note "ELTS : dépôt de Freexian ajouté. C'est une offre commerciale (freexian.com/lts/extended) : souscrire pour garantir le suivi de vos paquets."
    fi
    return 0
  fi
  if (( ! LTS )); then info "Ubuntu Pro : réservé aux versions LTS."; return 0; fi
  if pro_attached; then info "Machine déjà rattachée à Ubuntu Pro."
  elif (( VER == 1404 )); then
    # Le client de 14.04 n'accepte le jeton qu'en argument (visible dans ps) : laissé à l'administrateur
    pkg_install ubuntu-advantage-tools
    note "Ubuntu 14.04 : lancer soi-même « ua attach <jeton> », puis « ua enable esm-infra-legacy » (ce client n'accepte pas le jeton par fichier)."
    return 0
  else
    if [[ -z $PRO_TOKEN ]]; then warn "Ubuntu Pro : jeton absent (variable UBUNTU_PRO_TOKEN) ; machine non rattachée."; return 0; fi
    pkg_install ubuntu-advantage-tools               # met le client à jour (l'image peut en avoir un ancien)
    if (( DRY_RUN )); then info "[simulation] pro attach --attach-config <fichier temporaire>"
    else
      c=$(pro_cmd) || { warn "Client Ubuntu Pro introuvable."; return 0; }
      mktmp t || return 0
      printf 'token: %s\n' "$PRO_TOKEN" > "$t"       # fichier 600 : jeton absent de ps et du journal
      "$c" attach --attach-config "$t"; local rc=$?
      rm -f -- "$t"
      if (( rc != 0 && rc != 2 )); then warn "Rattachement à Ubuntu Pro refusé (code $rc)."; return 0; fi
    fi
  fi
  PRO_TOKEN=""
  if [[ $PHASE == legacy ]]; then
    run "$(pro_cmd || echo pro)" enable esm-infra-legacy --assume-yes ||
      note "Option Legacy non activée : elle s'ajoute, contre paiement, à l'abonnement Ubuntu Pro."
  fi
  try "${APT[@]}" -qq update
}

# do_components : composants complémentaires et backports, dans un fichier séparé.
do_components() {
  step "Dépôts de la distribution"
  official_src
  local uri=${OFF_URI%/} want=() c lack="" s txt="" f="$APT_DIR/sources.list.d/configdeb-components.list" opt="" sec
  if (( DERIVED )); then info "Dérivé : dépôts de la distribution inchangés."; return 0; fi
  [[ -n $OFF_SIGNED ]] && opt="[signed-by=$OFF_SIGNED] "
  if [[ $FAMILY == debian ]]; then
    uri=${uri:-http://deb.debian.org/debian}; want=(contrib non-free); (( VER >= 12 )) && want+=(non-free-firmware)
  else uri=${uri:-http://archive.ubuntu.com/ubuntu}; want=(universe multiverse); fi
  if (( COMPONENTS && ! ARCHIVED )) && [[ ! -f $f ]]; then
    for c in "${want[@]}"; do [[ " $OFF_COMPS " == *" $c "* ]] || lack+=" $c"; done
    if [[ -n $lack ]]; then
      for s in "$CODENAME" "$CODENAME-updates"; do txt+="deb $opt$uri $s$lack"$'\n'; done
      if [[ $FAMILY == ubuntu ]]; then txt+="deb $opt$uri $CODENAME-security$lack"$'\n'
      else
        sec="$CODENAME-security"
        (( VER <= 10 )) && sec="$CODENAME/updates"
        url_ok "http://deb.debian.org/debian-security/dists/$sec/Release" && txt+="deb ${opt}http://deb.debian.org/debian-security $sec$lack"$'\n'
      fi
      write_file "$f" "# Généré par ConfigDEB.sh
${txt%$'\n'}" 644 && sources_ok "$f"
    fi
  fi
  if (( BACKPORTS )); then
    if repo_known "$CODENAME-backports"; then info "Backports déjà présent."
    elif url_ok "http://deb.debian.org/debian/dists/$CODENAME-backports/Release"; then
      write_file "$APT_DIR/sources.list.d/configdeb-backports.list" "# Généré par ConfigDEB.sh (priorité 100 : installé seulement si demandé avec -t)
deb ${opt}$uri $CODENAME-backports main contrib non-free$( (( VER >= 12 )) && echo ' non-free-firmware')" 644
    else note "Backports : plus publié pour $REL ; ignoré."; fi
  fi
  run "${APT[@]}" update
}

# microsoft_repo : dépôt « prod » de Microsoft (PowerShell, .NET...). Déclaré ici plutôt que
# par le paquet .deb de Microsoft : un .deb téléchargé n'a pas de signature à contrôler.
microsoft_repo() {
  (( VER == 1404 )) && { note "Dépôt Microsoft : inutilisable sur $REL (TLS trop ancien) ; ignoré."; return 0; }
  installed packages-microsoft-prod && { info "Déjà présent : packages-microsoft-prod"; return 0; }
  local k=$MS_KEY
  if [[ $FAMILY == debian ]]; then (( VER >= 13 )) && k=$MS_KEY2; else (( VER >= 2510 )) && k=$MS_KEY2; fi
  add_repo microsoft-prod "https://packages.microsoft.com/$FAMILY/$VERSION_ID/prod" "$CODENAME" main "$k" amd64,arm64,armhf || return 0
}
do_thirdparty() { (( ENABLE_MICROSOFT )) || return 0; step "Dépôts tiers"; microsoft_repo; }

# sec_filter : garde, dans la sortie de « apt-get -s dist-upgrade », les paquets dont la
# version proposée vient d'un dépôt de sécurité (Debian, Ubuntu, ESM, ELTS).
sec_filter() { awk '/^Inst / && /-security|Debian-Security|UbuntuESM|[Ff]reexian|extended-lts/ { print $2 }'; }
# do_upgrade : mise à jour selon UPGRADE_MODE. « apt update » ne fait que rafraîchir
# les listes ; c'est upgrade / dist-upgrade qui installe.
do_upgrade() {
  if [[ $UPGRADE_MODE == none ]]; then info "Mise à jour du système : non demandée (--upgrade none)."; return 0; fi
  step "Mise à jour du système ($(upgrade_label "$UPGRADE_MODE"))"
  local l=() p held n
  if [[ -n $UPGRADE_EXCLUDE ]]; then          # blocage temporaire, retiré juste après
    IFS=, read -r -a l <<<"$UPGRADE_EXCLUDE"; held=$'\n'$(apt-mark showhold 2>/dev/null)$'\n'
    for p in "${l[@]}"; do
      while read -r n; do [[ -n $n && $held != *$'\n'"$n"$'\n'* ]] && TMP_HOLD+=("$n"); done \
        < <(dpkg-query -W -f='${Package} ${Status}\n' "$p" 2>/dev/null | awk '/install ok installed/ {print $1}' | sort -u)
    done
    if (( ${#TMP_HOLD[@]} )); then run apt-mark hold "${TMP_HOLD[@]}"; else info "Exclusions : aucun paquet installé ne correspond à $UPGRADE_EXCLUDE."; fi
  fi
  if [[ -n $PROXMOX && $UPGRADE_MODE == full ]] && (( ! DRY_RUN )); then
    n=$(LC_ALL=C apt-get -s dist-upgrade 2>/dev/null | proxmox_removals | paste -sd' ')
    if [[ -n $n ]]; then
      warn "Mise à jour annulée : elle supprimerait des paquets de Proxmox ($n). Corriger d'abord les dépôts."
      release_holds; return 0
    fi
  fi
  case $UPGRADE_MODE in
    full) run "${APT[@]}" dist-upgrade ;;
    safe) run "${APT[@]}" upgrade ;;
    security)
      if (( DRY_RUN )); then info "[simulation] apt-get install --only-upgrade <paquets ayant un correctif de sécurité>"
      else
        mapfile -t l < <(LC_ALL=C apt-get -s dist-upgrade 2>/dev/null | sec_filter | sort -u)
        if (( ${#l[@]} )); then run "${APT[@]}" install --only-upgrade "${l[@]}"; else info "Aucun correctif de sécurité en attente."; fi
      fi ;;
  esac
  release_holds
}

do_packages() {
  step "Installation des paquets"
  local p=("${EXTRA_PKGS[@]}")
  (( ENABLE_COCKPIT ))  && p+=("${COCKPIT_PKGS[@]}")
  [[ $FIRMWARE != no ]] && p+=(fwupd)
  [[ $AUTO_UPDATES != no && $AUTO_UPDATES != keep ]] && p+=(unattended-upgrades)
  (( ENABLE_FLATPAK ))  && p+=(flatpak)
  (( ENABLE_MULTIMEDIA )) && p+=("${MULTIMEDIA_PKGS[@]}")
  [[ $FIREWALL == enable ]] && p+=(ufw)
  if (( ${#p[@]} )); then pkg_install "${p[@]}"; else info "Aucun paquet à installer."; fi
}

# do_firewall : --firewall enable. SSH est autorisé AVANT l'activation (ports lus dans
# la configuration de sshd), pour ne pas couper une session distante.
do_firewall() {
  [[ $FIREWALL == enable ]] || return 0
  step "Pare-feu ufw"
  if (( ! DRY_RUN )) && ! command -v ufw >/dev/null 2>&1; then warn "ufw absent : pare-feu non activé."; return 0; fi
  if (( IS_CONTAINER )); then note "Conteneur : pare-feu non activé (celui de l'hôte s'applique)."; return 0; fi
  local port ports=()
  mapfile -t ports < <(ssh_ports)
  (( ${#ports[@]} )) || ports=(22)
  for port in "${ports[@]}"; do run ufw allow "$port/tcp" || { warn "SSH non autorisé : pare-feu laissé inactif."; return 0; }; done
  run ufw --force enable
}

do_guest_tools() {
  [[ $GUEST_TOOLS == auto ]] || return 0
  step "Outils d'intégration : $(guest_label)"
  local desk=0 p=(); [[ $PROFILE == desktop ]] && desk=1
  case $HYPERVISOR in
    kvm|qemu|bochs) p=(qemu-guest-agent); (( desk )) && p+=(spice-vdagent) ;;
    vmware)    p=(open-vm-tools); (( desk )) && p+=(open-vm-tools-desktop) ;;
    microsoft) if [[ $FAMILY == ubuntu ]]; then p=(linux-tools-virtual linux-cloud-tools-virtual); else p=(hyperv-daemons); fi ;;
    xen)       p=(xe-guest-utilities) ;;
    oracle)
      if [[ $FAMILY == ubuntu ]]; then p=(virtualbox-guest-utils); (( desk )) && p+=(virtualbox-guest-x11)
      else p=(build-essential dkms "linux-headers-$(uname -r)")
           note "VirtualBox : prérequis installés ; insérer le CD des additions, puis lancer en root VBoxLinuxAdditions.run."; fi ;;
    parallels) note "Parallels : installer Parallels Tools depuis le menu Actions de Parallels Desktop."; return 0 ;;
    *) info "Aucun outil à ajouter pour cet hyperviseur."; return 0 ;;
  esac
  pkg_install "${p[@]}"
  [[ ${p[0]} == qemu-guest-agent ]] && svc_start qemu-guest-agent
  [[ ${p[0]} == open-vm-tools ]] && svc_enable open-vm-tools
  return 0
}

do_apps() {
  [[ -n $APPS ]] || return 0
  step "Applications complémentaires"
  local k
  for k in ${APPS//,/ }; do
    if app_ok "$k"; then info "-> $(app_label "$k")"; "app_$k"
    else info "$(app_label "$k") : non applicable ici ($REL, $ARCH, $(profile_label "$PROFILE")), ignoré."; fi
  done
}
# do_flatpak : Flathub, mise à jour, applications choisies.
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
do_cockpit() {
  (( ENABLE_COCKPIT )) || return 0
  step "Cockpit"
  if (( ! DRY_RUN )) && ! installed cockpit; then note "Cockpit indisponible sur $REL : étape ignorée."; return 0; fi
  svc_enable cockpit.socket
  fw_open "Cockpit (port 9090)" 9090/tcp
}

# auto_active : unattended-upgrades déjà actif ? (cas par défaut d'Ubuntu)
auto_active() { apt-config dump 2>/dev/null | grep -q '^APT::Periodic::Unattended-Upgrade "[1-9]'; }
# do_autoupdates : mises à jour automatiques. Nos deux fichiers sont lus après ceux de
# la distribution (20auto-upgrades, 50unattended-upgrades), laissés intacts.
do_autoupdates() {
  local per="$APT_DIR/apt.conf.d/60configdeb-periodic" uu="$APT_DIR/apt.conf.d/60configdeb-unattended" t u up=1 dl=0 un=0 h m d
  local drop=/etc/systemd/system
  case $AUTO_UPDATES in
    keep) info "Mises à jour automatiques déjà actives : inchangées (--no-auto-updates pour les désactiver)."; return 0 ;;
    no)   auto_active || return 0; up=0 ;;
    download) dl=1 ;;
    security|all) dl=1; un=1 ;;
  esac
  step "Mises à jour automatiques : $(auto_label "$AUTO_UPDATES")"
  if (( un && ! DRY_RUN )) && ! installed unattended-upgrades; then warn "unattended-upgrades absent : mises à jour automatiques non activées."; return 0; fi
  write_file "$per" "// Généré par ConfigDEB.sh
APT::Periodic::Update-Package-Lists \"$up\";
APT::Periodic::Download-Upgradeable-Packages \"$dl\";
APT::Periodic::Unattended-Upgrade \"$un\";" 644
  if (( un )); then
    if [[ $AUTO_UPDATES == all ]]; then t='        "origin=*";'
    elif [[ $FAMILY == debian ]]; then
      # shellcheck disable=SC2016  # ${distro_codename} est remplacé par unattended-upgrades
      t='        "origin=Debian,codename=${distro_codename},label=Debian-Security";
        "origin=Debian,codename=${distro_codename}-security,label=Debian-Security";
        "site=deb.freexian.com";'
    else
      # shellcheck disable=SC2016
      t='        "origin=Ubuntu,archive=${distro_codename}-security";
        "origin=UbuntuESMApps,archive=${distro_codename}-apps-security";
        "origin=UbuntuESM,archive=${distro_codename}-infra-security";
        "origin=UbuntuESM,archive=${distro_codename}-infra-legacy-security";'
    fi
    write_file "$uu" "// Généré par ConfigDEB.sh
#clear Unattended-Upgrade::Allowed-Origins;
#clear Unattended-Upgrade::Origins-Pattern;
Unattended-Upgrade::Origins-Pattern {
$t
};
Unattended-Upgrade::Automatic-Reboot \"$( [[ $AUTO_REBOOT == when-needed ]] && echo true || echo false)\";" 644
  fi
  command -v systemctl >/dev/null 2>&1 || { [[ -n $AUTO_TIME ]] && note "Sans systemd, l'heure $AUTO_TIME n'est pas appliquée (cron.daily)."; return 0; }
  # Deux minuteurs : listes et téléchargement (apt-daily), installation (apt-daily-upgrade)
  d=0
  if [[ -n $AUTO_TIME ]]; then
    h=$((10#${AUTO_TIME%:*})); m=$((10#${AUTO_TIME#*:})); m=$(( (h * 60 + m + 1410) % 1440 ))      # 30 min avant
    for u in "apt-daily $(printf '%02d:%02d' $((m / 60)) $((m % 60)))" "apt-daily-upgrade $AUTO_TIME"; do
      write_file "$drop/${u% *}.timer.d/configdeb.conf" "[Timer]
OnCalendar=
OnCalendar=*-*-* ${u#* }:00
RandomizedDelaySec=0" 644
    done; d=1
  else
    for u in apt-daily apt-daily-upgrade; do
      [[ -f $drop/$u.timer.d/configdeb.conf ]] && { run rm -f "$drop/$u.timer.d/configdeb.conf"; d=1; }
    done
  fi
  (( d )) && { (( DRY_RUN )) || systemd_running; } && run systemctl daemon-reload
  (( up )) && svc_enable apt-daily.timer apt-daily-upgrade.timer
  info "Journal : /var/log/unattended-upgrades/ ; paquets en attente : apt list --upgradable"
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
# do_checks : contrôles de base, sans rien modifier.
do_checks() {
  cockpit_check; fail2ban_check
  local s n
  (( ${#SVC_DEFERRED[@]} )) && note "systemd inactif (chroot, preseed, conteneur) : services activés, démarrés au prochain démarrage : ${SVC_DEFERRED[*]}."
  (( ${#SVC_MANUAL[@]} )) && note "Sans systemd, ces services dépendent du script de démarrage de leur paquet : ${SVC_MANUAL[*]}."
  if [[ -r /sys/module/apparmor/parameters/enabled ]]; then
    read -r s < /sys/module/apparmor/parameters/enabled
    [[ $s == Y ]] || note "AppArmor est inactif : l'activer est recommandé."
    if (( ! DRY_RUN && ! IS_CONTAINER )) && systemd_running; then
      # Ubuntu 25.10 et suivantes : les profils de « who » et de systemd-detect-virt fournis par
      # Ubuntu refusent des accès normaux (Launchpad 2152801 et 2121248), sans lien avec ce script
      s=$(journalctl -k --since "$STARTED" 2>/dev/null | grep 'apparmor="DENIED"')
      [[ $FAMILY == ubuntu ]] && (( VER >= 2510 )) && s=$(grep -vE ' profile="(who|systemd-detect-virt)"' <<<"$s")
      if [[ -n $s ]]; then
        n=$(grep -c . <<<"$s")
        s=$(grep -o ' profile="[^"]*"' <<<"$s" | sort -u | sed 's/.*="//; s/"//' | paste -sd' ')
        warn "AppArmor a bloqué $n action(s) pendant l'exécution (profils : ${s:-?}). Diagnostic : journalctl -k | grep DENIED"
      fi
    fi
  fi
  if [[ -n $PROXMOX ]]; then :
  elif ! ufw status 2>/dev/null | grep -q '^Status: active' && ! systemctl is-active -q firewalld 2>/dev/null; then
    (( IS_CONTAINER || DRY_RUN )) || note "Aucun pare-feu actif (--firewall enable pour activer ufw)."
  fi
  s=$(timedatectl show -p NTP --value 2>/dev/null)
  [[ $s == no ]] && note "Synchronisation horaire désactivée (timedatectl set-ntp true)."
  return 0
}
# needs_reboot : témoin posé par les paquets, ou noyau installé plus récent que l'actif.
needs_reboot() {
  [[ -e /var/run/reboot-required ]] && return 0
  (( IS_CONTAINER )) && return 1
  local k; k=$(printf '%s\n' /boot/vmlinuz-* | sort -V | tail -n 1)
  [[ -e $k && ${k#/boot/vmlinuz-} != "$(uname -r)" ]]
}

# ========================= 14. BILAN ET REDÉMARRAGE ==========================
do_summary() {
  local n r code=0 cmd=(shutdown -r +1 "ConfigDEB : redémarrage")
  step "Bilan"
  if (( ! DRY_RUN )) && needs_reboot; then REBOOT_NEEDED=1; fi
  info "Durée : $(( SECONDS - START )) s | journal : $LOG_FILE"
  do_checks
  for n in "${NOTICES[@]}"; do info "Remarque : $n"; done
  (( REBOOT_NEEDED )) && info "Redémarrage nécessaire pour appliquer les mises à jour (noyau, bibliothèques...)."
  if (( ${#WARNINGS[@]} )); then
    printf '\n%d avertissement(s) :\n' "${#WARNINGS[@]}"
    printf ' - %s\n' "${WARNINGS[@]}"
    code=2
  else info "Terminé sans avertissement."; fi
  if (( REBOOT_NEEDED )); then
    if [[ $REBOOT == ask ]] && (( INTERACTIVE && ! DRY_RUN )); then
      ask_yn r "Redémarrer maintenant ?" n; if (( r )); then REBOOT=yes; fi
    fi
    if [[ $REBOOT == yes ]]; then run "${cmd[@]}"; else info "Commande à lancer pour redémarrer : ${cmd[*]}"; fi
  fi
  return "$code"
}
STAGE=questions
on_interrupt() {
  echo
  if [[ $STAGE == questions ]]; then echo "Abandon : rien n'a été modifié."
  else printf '%(%T)T [ERREUR] %s\n' -1 "Interruption : configuration incomplète, relancer le script pour la terminer." >&2; fi
  exit 130
}

# ========================= 15. PROGRAMME PRINCIPAL ===========================
# Tout est dans une fonction, appelée à la dernière ligne : un fichier tronqué ou modifié
# pendant l'exécution ne peut pas être exécuté à moitié.
main() {
  parse_args "$@"
  if (( EUID != 0 )); then                  # la simulation (-n) ne modifie rien : root inutile
    (( DRY_RUN )) || die "Ce script doit être lancé en tant que root (ou en simulation avec -n)."
    LOG_DIR=$(mktemp -d "${TMPDIR:-/tmp}/configdeb-XXXXXXXX") || die "Dossier temporaire impossible à créer."
    LOCK_FILE="$LOG_DIR/verrou"             # dossier privé : un nom prévisible dans /tmp pourrait être piégé
    info "Simulation sans les droits root : journal dans $LOG_DIR."
  fi
  trap on_interrupt INT TERM
  trap cleanup EXIT
  detect_system
  apt_init
  exec 9>"$LOCK_FILE"
  if command -v flock >/dev/null 2>&1; then
    flock -n 9 || die "Une autre exécution de $SCRIPT_NAME est déjà en cours."
  fi
  if is_unset INTERACTIVE; then if [[ -t 0 ]]; then INTERACTIVE=1; else INTERACTIVE=0; fi; fi

  if (( INTERACTIVE )); then wizard; else apply_defaults; fi
  start_log
  STAGE=execution                           # à partir d'ici, une interruption laisse un état partiel
  STARTED=$(date '+%F %T')                  # repère des refus AppArmor
  (( INTERACTIVE )) || { step "Récapitulatif"; recap; }

  do_proxy
  do_archive
  do_bootstrap
  do_support
  do_components
  do_thirdparty
  do_upgrade
  do_packages
  do_firewall
  do_guest_tools
  do_groups
  do_apps
  do_versions
  do_flatpak
  do_firmware
  do_cockpit
  do_autoupdates
  do_pac
  do_summary
}
{ main "$@"; exit $?; }      # accolades : coupée n'importe où, cette ligne est une erreur de syntaxe
