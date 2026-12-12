#!/usr/bin/env bash
# =============================================================================
#  ConfigEL.sh - Post-installation des distributions Red Hat : Fedora et
#  Enterprise Linux 7 à 10+ (RHEL, CentOS 7/8/Stream, AlmaLinux, Rocky Linux,
#  Oracle Linux, Scientific Linux, Amazon Linux 2 et dérivés ID_LIKE=rhel/fedora).
#  Gère yum (EL7), dnf 4 (EL8-10, Fedora <= 40) et dnf5 (Fedora >= 41).
#  A exécuter en root.                                      Version 6.0 - 12/2026
#
#  ./ConfigEL.sh                 assistant : pose les questions (proxy, firmware...)
#  ./ConfigEL.sh --yes [options] aucune question (Ansible, ordonnanceur, kickstart)
#  ./ConfigEL.sh --help          liste des options
#
#  Codes retour : 0 = OK | 1 = erreur bloquante | 2 = terminé avec avertissements
#  Journal      : /var/log/configel/configel-AAAAMMJJ-HHMMSS.log (mot de passe masqué)
# =============================================================================
set -o pipefail   # pas de « set -u » : le bash 4.2 d'EL7 le gère mal avec les tableaux vides

readonly VERSION="6.0"

# ----------------------------- CONFIGURATION ---------------------------------
DEFAULT_PROXY=""                       # proposé par l'assistant
DEFAULT_PAC=""   # PAC proposé (interface graphique)
DEFAULT_NO_PROXY="localhost,127.0.0.1,::1"
TEST_URL="https://dl.fedoraproject.org/pub/epel/"              # sert à tester l'accès Internet

# Modules Cockpit : ajouter cockpit-podman, cockpit-machines (tire libvirt)... si besoin
COCKPIT_PKGS=(cockpit cockpit-storaged cockpit-packagekit)
# Paquets communs supplémentaires, ex. (bash-completion vim-enhanced tmux git)
EXTRA_PKGS=()
MULTIMEDIA_PKGS=(
  gstreamer1-plugins-base gstreamer1-plugins-good gstreamer1-plugins-good-extras
  gstreamer1-plugins-bad-free gstreamer1-plugins-bad-free-extras
  gstreamer1-plugins-ugly-free gstreamer1-plugins-bad-freeworld
  gstreamer1-plugins-ugly gstreamer1-libav gstreamer1-plugin-mpg123 libdvdcss
)

# --------------------- CHOIX (__unset__ = à demander) -------------------------
readonly U="__unset__"
PROXY_URL=${PROXY_URL-$U}      # variables d'environnement acceptées : PROXY_URL,
PROXY_USER=${PROXY_USER-$U}    # PROXY_USER et PROXY_PASS (jamais le mot de passe
PROXY_PASS=${PROXY_PASS-}      # en option de ligne de commande : visible dans ps)
NO_PROXY_LIST=$U
PERSIST_PROXY=$U
PAC_URL=$U
PROFILE=$U            # desktop | server
FIRMWARE=$U           # no | check | apply
EXTRA_REPOS=$U
ENABLE_REMI=$U
ENABLE_MICROSOFT=$U
ENABLE_MULTIMEDIA=$U  # RPM Fusion + codecs
ENABLE_FLATPAK=$U
ENABLE_COCKPIT=$U
COCKPIT_SOURCE=$U
AUTO_SECURITY=$U
REBOOT=$U             # ask | no | yes
APPS=$U               # liste séparée par des virgules (voir APP_KEYS)
FEDORA_TARGET=$U      # Fedora : 0 = rester, next = version suivante, ou numéro (N+1 / N+2)
FEDORA_ERASE=$U       # 1 = --allowerasing si des paquets bloquent la mise à niveau
INTERACTIVE=$U
DRY_RUN=0

# ------------------------------ ÉTAT INTERNE ---------------------------------
readonly SCRIPT_NAME=${0##*/}
readonly OS_RELEASE=${OS_RELEASE:-/etc/os-release}
readonly OSTREE_FLAG=${OSTREE_FLAG:-/run/ostree-booted}
readonly SYSFS_PCI=${SYSFS_PCI:-/sys/bus/pci/devices}
readonly MS_KEY=https://packages.microsoft.com/keys/microsoft.asc
# Catalogue des applications et dépôts complémentaires (proposés selon le système)
readonly APP_KEYS=(chrome edge vscode intune nvidia docker hashicorp gh elrepo admin fail2ban)
readonly LOG_DIR=/var/log/configel
readonly CRB_RE='^([A-Za-z0-9]+[-_])*(crb|powertools|codeready[-_]builder)$'
WARNINGS=(); NOTICES=(); SM_PROXY=(); PMC=()
REBOOT_NEEDED=0; IS_VM=0; CRB_DONE=0; PROXY_SRC=""; START=$SECONDS
UPGRADE_READY=0; EDGE_DONE=0; EL=0; FEDORA_VER=0; REL=""; IS_STREAM=0   # REL = libellé : « EL9 » ou « Fedora 44 »
BOLD=""; NORM=""
if [[ -t 1 ]]; then BOLD=$'\e[1m'; NORM=$'\e[0m'; fi

# ================================ OUTILS =====================================
info() { printf '%(%T)T [INFO]   %s\n' -1 "$*"; }
warn() { printf '%(%T)T [AVERT]  %s\n' -1 "$*" >&2; WARNINGS+=("$*"); }
die()  { printf '%(%T)T [ERREUR] %s\n' -1 "$*" >&2; exit 1; }
step() { printf '\n===== %s =====\n' "$*"; }
note() { NOTICES+=("$*"); }                 # remarque importante, sans effet sur le code retour
is_unset()  { [[ ${!1} == "$U" ]]; }
installed() { rpm -q "$@" >/dev/null 2>&1; }
shown() { local s="$*"; [[ -n $PROXY_PASS ]] && s=${s//"$PROXY_PASS"/******}; printf '%s' "$s"; }

# Exécute une commande ; un échec devient un avertissement sans arrêter le script.
run() {
  if (( DRY_RUN )); then info "[simulation] $(shown "$@")"; return 0; fi
  "$@"; local rc=$?
  (( rc == 0 )) || warn "Échec (code $rc) : $(shown "$@")"
  return $rc
}
# Idem pour une étape facultative : un échec est seulement signalé.
try() {
  if (( DRY_RUN )); then info "[simulation] $(shown "$@")"; return 0; fi
  "$@"; local rc=$?
  (( rc == 0 )) || info "Non abouti (code $rc) : $(shown "$@")"
  return $rc
}
# Écrit un fichier (avec sauvegarde de l'ancien) ; respecte le mode simulation.
write_file() {
  if (( DRY_RUN )); then info "[simulation] écriture de $1"; return 0; fi
  mkdir -p "$(dirname "$1")" || { warn "Impossible de créer $(dirname "$1")"; return 1; }
  [[ -f $1 ]] && cp -p "$1" "$1.configel.bak"
  printf '%s\n' "$2" > "$1" || { warn "Impossible d'écrire $1"; return 1; }
  [[ -n $3 ]] && chmod "$3" "$1"
  return 0
}

# ---------------- Gestionnaire de paquets (yum / dnf 4 / dnf5) ----------------
# « dnf » désigne dnf5 sur Fedora >= 41 : on regarde ce que la commande est vraiment.
dnf_is_5() {
  local d; d=$(command -v dnf 2>/dev/null) || return 1
  [[ $(readlink -f "$d") == */dnf5 ]]
}
pm_init() {
  if [[ $FAMILY == fedora ]] || (( EL >= 8 )); then
    if dnf_is_5; then
      PM=dnf5; PM_TOOLS=dnf5-plugins; AUTOSEC_PKG=dnf5-plugin-automatic; AUTOSEC_UNIT=dnf5-automatic.timer
      SKIP=(--skip-unavailable --skip-broken)
    else
      PM=dnf; PM_TOOLS=dnf-plugins-core; AUTOSEC_PKG=dnf-automatic; AUTOSEC_UNIT=dnf-automatic.timer
      SKIP=(--skip-broken)
    fi
    PMC=(dnf -y)
  else
    PM=yum; PM_TOOLS=yum-utils; AUTOSEC_PKG=yum-cron; AUTOSEC_UNIT=yum-cron
    SKIP=(--skip-broken); PMC=(yum -y)
  fi
}
yum_config_manager() { yum-config-manager "$@" >/dev/null; }      # yum-config-manager est très bavard
pm_save() {      # pm_save --setopt=clé=valeur... (options principales, enregistrées)
  local a=() o
  case $PM in
    dnf5) for o in "$@"; do a+=("${o#--setopt=}"); done; run dnf config-manager setopt "${a[@]}" ;;
    dnf)  run dnf config-manager --save "$@" ;;
    yum)  run yum_config_manager --save "$@" ;;
  esac
}
pm_enable() {    # pm_enable dépôt...
  local a=() r
  case $PM in
    dnf5) for r in "$@"; do a+=("$r.enabled=1"); done; run dnf config-manager setopt "${a[@]}" ;;
    dnf)  run dnf config-manager --set-enabled "$@" ;;
    yum)  run yum_config_manager --enable "$@" ;;
  esac
}
pm_available() {
  if [[ $PM == yum ]]; then "${PMC[@]}" -q list available "$1" >/dev/null 2>&1
  else "${PMC[@]}" -q list --available "$1" >/dev/null 2>&1; fi
}
pm_needs_restart() {   # 0 = rien à faire, 1 = redémarrage nécessaire (dnf5 : -r accepté)
  if [[ $PM == yum ]]; then needs-restarting -r >/dev/null 2>&1; else dnf needs-restarting -r >/dev/null 2>&1; fi
}
# Une seule transaction ; les paquets absents des dépôts sont ignorés puis listés.
pkg_install() {
  local p missing=()
  run "${PMC[@]}" install "${SKIP[@]}" "$@"
  (( DRY_RUN )) && return 0
  for p in "$@"; do
    [[ $p == -* || $p == *[/*@]* ]] && continue
    installed "$p" || missing+=("$p")
  done
  (( ${#missing[@]} == 0 )) || info "Indisponibles pour $REL (ignorés) : ${missing[*]}"
}
# Remplace un paquet par un autre seulement si c'est utile et possible.
swap_pkg() {
  if (( ! DRY_RUN )); then
    installed "$1" || { info "$1 absent : remplacement par $2 inutile."; return 0; }
    installed "$2" && { info "Déjà présent : $2"; return 0; }
    pm_available "$2" || { info "$2 indisponible : $1 conservé."; return 0; }
  fi
  run "${PMC[@]}" swap "$1" "$2" --allowerasing
}
# ini_set fichier section clé valeur : modifie ou ajoute la clé (crée le fichier si besoin).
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
  fi
}
# has_gpu 0x10de : une carte graphique (classe PCI 0x03) de ce fabricant est-elle présente ?
has_gpu() {
  local d v c
  for d in "$SYSFS_PCI"/*; do
    read -r v < "$d/vendor" 2>/dev/null || continue
    read -r c < "$d/class" 2>/dev/null || continue
    [[ $v == "$1" && $c == 0x03* ]] && return 0
  done
  return 1
}
# Installe un paquet de définition de dépôt seulement s'il manque.
# ensure_release "<paquet(s) à vérifier>" <arguments de install...>
ensure_release() {
  local check=$1; shift
  # shellcheck disable=SC2086  # découpage voulu : plusieurs noms possibles
  if installed $check; then info "Déjà présent : $check"; return 0; fi
  run "${PMC[@]}" install "$@"
}
known_repos() { sed -n 's/^[[:space:]]*\[\([^]]*\)\][[:space:]]*$/\1/p' /etc/yum.repos.d/*.repo 2>/dev/null; }
# Active en un seul appel ceux des dépôts demandés qui existent sur cette machine.
enable_repos() {
  local r known wanted=() absent=()
  known=$(known_repos)
  for r in "$@"; do
    if grep -qxF -- "$r" <<<"$known"; then wanted+=("$r"); else absent+=("$r"); fi
  done
  (( ${#absent[@]} == 0 )) || info "Dépôts inexistants ici (ignorés) : ${absent[*]}"
  (( ${#wanted[@]} == 0 )) || pm_enable "${wanted[@]}"
}
sm_enable() {   # sm_enable run|try dépôt... (RHEL)
  local mode=$1 a=() r; shift
  for r in "$@"; do a+=(--enable "$r"); done
  "$mode" subscription-manager repos "${SM_PROXY[@]}" "${a[@]}"
}

# ------------------------------ Proxy -----------------------------------------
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
cfg_escape() { local s=${1//\\/\\\\}; printf '%s' "${s//\"/\\\"}"; }
norm_proxy() { local u=$1; [[ $u == *://* ]] || u="http://$u"; printf '%s' "${u%/}"; }
proxy_hostport() { local h=${PROXY_URL#*://}; printf '%s' "${h%/}"; }
# net_test [proxy] : vrai si TEST_URL répond (en direct si aucun proxy n'est donné)
# http_code URL [proxy] : affiche le code HTTP obtenu (000 si injoignable), en direct si aucun proxy
http_code() {
  local args=(-s -o /dev/null -w '%{http_code}' --max-time "${NET_TIMEOUT:-8}")
  command -v curl >/dev/null 2>&1 || { echo 000; return; }
  if [[ -z $2 || $2 == "$U" ]]; then args+=(--noproxy '*'); else args+=(--proxy "$2"); fi
  if [[ -n $2 && $2 != "$U" && -n $PROXY_USER && $PROXY_USER != "$U" ]]; then   # identifiants via stdin, pas dans ps
    printf 'proxy-user = "%s"\n' "$(cfg_escape "$PROXY_USER:$PROXY_PASS")" | curl "${args[@]}" -K - "$1" 2>/dev/null
  else
    curl "${args[@]}" "$1" 2>/dev/null
  fi
}
# net_test [proxy] : vrai si TEST_URL répond
net_test() { local c; c=$(http_code "$TEST_URL" "$1"); [[ $c == [23]* ]]; }
# fedora_state N : 0 = version publiée, 1 = pas encore publiée, 2 = vérification impossible
fedora_state() {
  local c
  c=$(http_code "https://dl.fedoraproject.org/pub/fedora/linux/releases/$1/Everything/$ARCH/os/repodata/repomd.xml" "$PROXY_URL")
  case $c in [23]*) return 0 ;; 404) return 1 ;; *) return 2 ;; esac
}
suggest_proxy() {
  local p=${https_proxy:-${HTTPS_PROXY:-${http_proxy:-${HTTP_PROXY:-}}}}
  [[ -n $p ]] || p=$(sed -n 's/^proxy[[:space:]]*=[[:space:]]*//p' /etc/dnf/dnf.conf /etc/yum.conf 2>/dev/null | head -n 1)
  p=${p:-$DEFAULT_PROXY}
  [[ $p == *@* ]] && p="${p%%://*}://${p##*@}"     # retire d'éventuels identifiants
  printf '%s' "$p"
}

# ---------------------------- Validations -------------------------------------
valid_proxy() {
  local re='^(https?://)?([A-Za-z0-9._-]+|\[[0-9A-Fa-f:]+\]):[0-9]{1,5}/?$'
  [[ $1 =~ $re ]] && return 0
  echo "  Format attendu : hôte:port ou http://hôte:port (ex. proxy.exemple.local:8080)"; return 1
}
valid_cidr() {
  local re4='^([0-9]{1,3}\.){3}[0-9]{1,3}(/([0-9]|[12][0-9]|3[0-2]))?$' re6='^[0-9A-Fa-f:]+(/[0-9]{1,3})?$'
  [[ -z $1 || $1 =~ $re4 ]] && return 0
  [[ $1 == *:* && $1 =~ $re6 ]] && return 0
  echo "  Format attendu : 192.168.1.0/24 (vide = pas de restriction)"; return 1
}
valid_url() {
  local re='^https?://[^[:space:]]+$'
  [[ -z $1 || $1 =~ $re ]] && return 0
  echo "  Format attendu : http://... (« - » = aucun)"; return 1
}

# ----------------------------- Questions --------------------------------------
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

# ------------------------------ Libellés --------------------------------------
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
reboot_label() { case $1 in ask) echo "demander à la fin" ;; yes) echo "automatique (1 min)" ;; *) echo "non" ;; esac; }
repo_summary() {
  local s="EPEL"
  if [[ $FAMILY == fedora ]]; then
    s="Fedora"; [[ $ENABLE_MULTIMEDIA == 1 ]] && s+=", openh264"
  fi
  [[ $FAMILY == ol ]] && s+=" (Oracle + Fedora)"
  [[ $FAMILY == rhel || $EL -ge 8 ]] && s+=", CRB"
  [[ $ENABLE_REMI == 1 ]] && s+=", Remi"
  [[ $ENABLE_MICROSOFT == 1 ]] && s+=", Microsoft"
  [[ $ENABLE_MULTIMEDIA == 1 ]] && s+=", RPM Fusion"
  [[ $EXTRA_REPOS == 1 ]] && s+=" + dépôts étendus"
  printf '%s' "$s"
}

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
Système
      --profile P          desktop | server | auto (auto = selon graphical.target)
      --firmware MODE      no | check | apply   (défaut : no)
      --fedora-upgrade V   Fedora : mise à niveau vers « next » (N+1) ou un numéro (N+1 ou N+2)
      --fedora-upgrade-allowerasing   Autorise la suppression des paquets qui bloquent
      --auto-security      Correctifs de sécurité automatiques (dnf-automatic / yum-cron)
      --reboot / --no-reboot   Redémarrer ou non si nécessaire à la fin
Dépôts et logiciels
      --extra-repos        Dépôts étendus (EL : HA, temps réel, SAP, SCL, centosplus... ;
                           Fedora : dépôts tiers Fedora - Chrome, Steam, NVIDIA)
      --no-remi  --no-microsoft  --no-multimedia  --no-flatpak  --no-cockpit
      --cockpit-source CIDR  Cockpit (port 9090) accessible depuis ce réseau seulement
      --apps LISTE         Applications complémentaires, séparées par des virgules :
                           chrome edge vscode intune nvidia docker hashicorp gh
                           elrepo admin fail2ban   (ignorées si non applicables)
      --no-apps            Aucune application complémentaire
  -h, --help
EOF
}

# =============================== ARGUMENTS ===================================
need_arg() { (( $# >= 2 )) || die "L'option $1 attend une valeur."; }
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
      --auto-security)   AUTO_SECURITY=1 ;;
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
      --cockpit-source)  need_arg "$@"; COCKPIT_SOURCE=$2; shift ;;
      -h|--help)         usage; exit 0 ;;
      *)                 usage >&2; die "Option inconnue : $1" ;;
    esac
    shift
  done
  case $PROFILE in "$U"|auto|desktop|server) ;; *) die "Profil invalide : $PROFILE" ;; esac
  case $FIRMWARE in "$U"|no|check|apply) ;; *) die "Mode firmware invalide : $FIRMWARE (no, check ou apply)" ;; esac
  if ! is_unset PROXY_URL && [[ -n $PROXY_URL ]]; then valid_proxy "$PROXY_URL" >/dev/null || die "Proxy invalide : $PROXY_URL"; fi
  if ! is_unset COCKPIT_SOURCE; then valid_cidr "$COCKPIT_SOURCE" >/dev/null || die "Réseau invalide : $COCKPIT_SOURCE"; fi
  if ! is_unset PAC_URL; then valid_url "$PAC_URL" >/dev/null || die "URL PAC invalide : $PAC_URL"; fi
  case $FEDORA_TARGET in "$U"|0|no|next) ;; *[!0-9]*|"") die "Version Fedora invalide : $FEDORA_TARGET (next ou numéro)" ;; esac
  [[ $FEDORA_TARGET == no ]] && FEDORA_TARGET=0
  if ! is_unset APPS && [[ -n $APPS ]]; then
    local a
    for a in ${APPS//,/ }; do
      [[ " ${APP_KEYS[*]} " == *" $a "* ]] || die "Application inconnue : $a (valeurs : ${APP_KEYS[*]})"
    done
  fi
}

# ========================= DÉTECTION DU SYSTÈME ==============================
detect_system() {
  [[ -r $OS_RELEASE ]] || die "$OS_RELEASE introuvable : distribution non reconnue."
  # shellcheck source=/dev/null
  . "$OS_RELEASE"
  OS_ID=${ID:-inconnu}; OS_NAME=${PRETTY_NAME:-${NAME:-$OS_ID}}
  ARCH=$(uname -m)
  # Systèmes immuables : les paquets s'y ajoutent par rpm-ostree / bootc, pas par dnf.
  [[ -e $OSTREE_FLAG ]] && die "$OS_NAME est un système immuable (rpm-ostree / bootc : Silverblue, Kinoite, CoreOS, RHEL en mode image...) : non pris en charge."
  local el_m fc_m like=" ${ID_LIKE:-} " today
  el_m=$(rpm -E '%{?rhel}' 2>/dev/null); fc_m=$(rpm -E '%{?fedora}' 2>/dev/null)

  case $OS_ID in
    amzn)
      [[ ${VERSION_ID%%.*} == 2 ]] || die "Amazon Linux ${VERSION_ID:-?} : ni EL ni Fedora (dépôts propres à AWS), non pris en charge."
      FAMILY=amzn; el_m=7 ;;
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
    (( EL > 10 )) && note "EL$EL est plus récent que les versions testées (7 à 10) : traitement d'EL10 appliqué."
    REL="EL$EL"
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
  (( EL == 7 )) && note "EL7 : EPEL, Remi et RPM Fusion sont archivés, plus aucune mise à jour. Prévoir la migration (Leapp / ELevate)."

  DETECTED_PROFILE=server
  [[ $(systemctl get-default 2>/dev/null) == graphical.target ]] && DETECTED_PROFILE=desktop
  [[ $PROFILE == auto ]] && PROFILE=$DETECTED_PROFILE
  systemd-detect-virt -q 2>/dev/null && IS_VM=1
  return 0
}

# ============================== ASSISTANT ====================================
title() { printf '\n%s== %s ==%s\n' "$BOLD" "$*" "$NORM"; }

wizard_proxy() {
  local use def=o choice auth ask_auth=0 sugg
  is_unset PROXY_USER && ask_auth=1
  if ! is_unset PROXY_URL; then
    echo "  Proxy fixé par option : ${PROXY_URL:-aucun}"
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
        ask_text PROXY_URL "Adresse du proxy" "$sugg" valid_proxy
        PROXY_URL=$(norm_proxy "$PROXY_URL"); sugg=$PROXY_URL
        if (( ask_auth )); then
          ask_yn auth "Ce proxy demande-t-il un identifiant ?" n
          if (( auth )); then
            ask_text PROXY_USER "Identifiant" ""
            ask_secret PROXY_PASS "Mot de passe (masqué)"
          else
            PROXY_USER=""; PROXY_PASS=""
          fi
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
    is_unset NO_PROXY_LIST && ask_text NO_PROXY_LIST "Adresses joignables sans proxy (no_proxy)" "$DEFAULT_NO_PROXY"
    is_unset PERSIST_PROXY && ask_yn PERSIST_PROXY "Rendre le proxy permanent (dnf/yum, terminaux, subscription-manager) ?" n
  fi
  if [[ $PROFILE == desktop ]] && is_unset PAC_URL; then
    echo "  Interface graphique (GNOME/KDE) : proxy automatique par fichier PAC (« - » = ne rien changer)."
    ask_text PAC_URL "URL du fichier PAC" "$DEFAULT_PAC" valid_url
  fi
}

wizard_firmware() {
  if ! is_unset FIRMWARE; then echo "  Fixé par option : $(fw_label "$FIRMWARE")"; return; fi
  if (( IS_VM )); then echo "  Machine virtuelle : pas de firmware à mettre à jour."; FIRMWARE=no; return; fi
  echo "  fwupd met à jour BIOS/UEFI, SSD, stations d'accueil... depuis le service LVFS."
  ask_menu FIRMWARE "Mises à jour firmware :" 1 \
    "no|Ne rien faire" \
    "check|Lister les mises à jour disponibles, sans les appliquer" \
    "apply|Appliquer les mises à jour (redémarrage probable)"
}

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

wizard_apps() {
  if ! is_unset APPS; then echo "  Fixé par option : ${APPS:-aucune}"; return; fi
  local k i=0 rep n ok list=() sel=() parts=()
  for k in "${APP_KEYS[@]}"; do app_ok "$k" && list+=("$k"); done
  if (( ${#list[@]} == 0 )); then echo "  Aucune application proposée pour ce système."; APPS=""; return; fi
  echo "  Applications et dépôts complémentaires (numéros séparés par des espaces, Entrée = aucun) :"
  for k in "${list[@]}"; do i=$((i + 1)); printf '    %2d) %s%s\n' "$i" "$(app_label "$k")" "$(app_hint "$k")"; done
  while :; do
    read -r -p "  Choix : " rep || die "Saisie interrompue."
    IFS=' ,' read -r -a parts <<<"$rep"
    sel=(); ok=1
    for n in "${parts[@]}"; do
      if [[ $n =~ ^[0-9]+$ ]] && (( n >= 1 && n <= ${#list[@]} )); then sel+=("${list[n-1]}")
      else echo "  Numéro invalide : $n"; ok=0; break; fi
    done
    (( ok )) && break
  done
  APPS=$(IFS=,; printf '%s' "${sel[*]}")
}

wizard_options() {
  local custom extra=""
  [[ $PROFILE == desktop ]] && extra=", RPM Fusion + codecs, Flathub"
  local base='EPEL, '
  [[ $FAMILY == ol ]] && base='EPEL Oracle + Fedora, '
  [[ $FAMILY == fedora ]] && base=''
  echo "  Par défaut : ${base}Remi, Microsoft, Cockpit$extra ;"
  echo "  pas de dépôts étendus, pas de correctifs automatiques."
  ask_yn custom "Personnaliser ces choix ?" n
  (( custom )) || return 0
  is_unset ENABLE_REMI      && ask_yn ENABLE_REMI "Dépôt Remi (PHP...) ?" o
  is_unset ENABLE_MICROSOFT && ask_yn ENABLE_MICROSOFT "Dépôt Microsoft (Azure CLI, PowerShell, .NET) ?" o
  if [[ $PROFILE == desktop ]]; then
    is_unset ENABLE_MULTIMEDIA && ask_yn ENABLE_MULTIMEDIA "RPM Fusion + codecs multimédia (+ libdvdcss) ?" o
    is_unset ENABLE_FLATPAK    && ask_yn ENABLE_FLATPAK "Flatpak + Flathub ?" o
  fi
  local xlabel="Dépôts étendus (HA, temps réel, SAP, SCL, centosplus...) ?"
  [[ $FAMILY == fedora ]] && xlabel="Dépôts tiers proposés par Fedora (Chrome, Steam, NVIDIA) ?"
  is_unset EXTRA_REPOS    && ask_yn EXTRA_REPOS "$xlabel" n
  is_unset ENABLE_COCKPIT && ask_yn ENABLE_COCKPIT "Cockpit (administration web, port 9090) ?" o
  if [[ $ENABLE_COCKPIT == 1 ]] && is_unset COCKPIT_SOURCE; then
    ask_text COCKPIT_SOURCE "Réseau autorisé pour Cockpit (CIDR, vide = toute la zone)" "" valid_cidr
  fi
  is_unset AUTO_SECURITY && ask_yn AUTO_SECURITY "Appliquer automatiquement les correctifs de sécurité ($AUTOSEC_PKG) ?" n
  if is_unset REBOOT; then
    ask_menu REBOOT "Si un redémarrage est nécessaire à la fin :" 1 \
      "ask|Me demander" "no|Ne pas redémarrer" "yes|Redémarrer automatiquement (dans 1 min)"
  fi
}

# Mode sans question : accès direct si Internet répond, sinon proxy par défaut.
auto_proxy() {
  if net_test ""; then PROXY_URL=""; PROXY_SRC="auto : accès direct"
  elif [[ -n $DEFAULT_PROXY ]] && net_test "$DEFAULT_PROXY"; then PROXY_URL=$DEFAULT_PROXY; PROXY_SRC="auto : proxy par défaut"
  else PROXY_URL=$DEFAULT_PROXY; PROXY_SRC="auto, non vérifié"; note "Accès Internet non vérifié (ni direct, ni via $DEFAULT_PROXY)."; fi
}

apply_defaults() {
  is_unset PROXY_USER && PROXY_USER=""
  is_unset PROXY_URL && auto_proxy
  [[ -n $PROXY_URL ]] && PROXY_URL=$(norm_proxy "$PROXY_URL")
  if [[ -n $PROXY_URL && -n $PROXY_USER && -z $PROXY_PASS ]]; then
    note "Identifiant proxy « $PROXY_USER » sans mot de passe (variable PROXY_PASS vide)."
  fi
  is_unset NO_PROXY_LIST && NO_PROXY_LIST=$DEFAULT_NO_PROXY
  is_unset PERSIST_PROXY && PERSIST_PROXY=0
  is_unset PROFILE && PROFILE=$DETECTED_PROFILE
  is_unset PAC_URL && PAC_URL=""
  is_unset FIRMWARE && FIRMWARE=no
  if (( IS_VM )) && [[ $FIRMWARE != no ]]; then note "Machine virtuelle : firmware ignoré."; FIRMWARE=no; fi
  local d=0; [[ $PROFILE == desktop ]] && d=1
  is_unset ENABLE_MULTIMEDIA && ENABLE_MULTIMEDIA=$d
  is_unset ENABLE_FLATPAK    && ENABLE_FLATPAK=$d
  is_unset EXTRA_REPOS       && EXTRA_REPOS=0
  is_unset ENABLE_REMI       && ENABLE_REMI=1
  is_unset ENABLE_MICROSOFT  && ENABLE_MICROSOFT=1
  is_unset ENABLE_COCKPIT    && ENABLE_COCKPIT=1
  is_unset COCKPIT_SOURCE    && COCKPIT_SOURCE=""
  is_unset AUTO_SECURITY     && AUTO_SECURITY=0
  is_unset APPS              && APPS=""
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
  if is_unset REBOOT; then if (( INTERACTIVE )); then REBOOT=ask; else REBOOT=no; fi; fi
  return 0
}

recap() {
  local n c
  row() { printf '  %s%*s %s\n' "$1" $(( 24 - ${#1} )) "" "$2"; }   # ${#} compte les caractères (accents)
  row "Système" "$OS_NAME ($REL, $ARCH, $PM)$( (( IS_VM )) && echo ', VM')"
  row "Profil" "$(profile_label "$PROFILE")"
  row "Proxy" "${PROXY_URL:-aucun}${PROXY_USER:+ (identifiant : $PROXY_USER)}${PROXY_SRC:+ [$PROXY_SRC]}"
  [[ -n $PROXY_URL ]] && row "  sans proxy | permanent" "$NO_PROXY_LIST | $(yn "$PERSIST_PROXY")"
  row "Proxy PAC (graphique)" "${PAC_URL:-inchangé}"
  row "Firmware" "$(fw_label "$FIRMWARE")"
  row "Dépôts" "$(repo_summary)"
  [[ $PROFILE == desktop ]] && row "Codecs | Flatpak" "$(yn "$ENABLE_MULTIMEDIA") | $(yn "$ENABLE_FLATPAK")"
  c=$(yn "$ENABLE_COCKPIT")
  [[ $ENABLE_COCKPIT == 1 ]] && c+=", accès : ${COCKPIT_SOURCE:-toute la zone}"
  row "Cockpit" "$c"
  [[ $FAMILY == fedora ]] && row "Version Fedora" "$(fedora_target_label)"
  row "Applications" "${APPS:-aucune}"
  row "Correctifs automatiques" "$(yn "$AUTO_SECURITY")"
  row "Redémarrage final" "$(reboot_label "$REBOOT")"
  row "Mode" "$( (( DRY_RUN )) && echo 'SIMULATION (aucune modification)' || echo 'réel')"
  for n in "${NOTICES[@]}"; do printf '  ! %s\n' "$n"; done
}

wizard() {
  local go
  printf '\n%sConfigEL %s%s : %s (%s, %s)\n' "$BOLD" "$VERSION" "$NORM" "$OS_NAME" "$REL" "$ARCH"
  echo "Entrée = valeur proposée entre crochets. Ctrl+C = abandon (rien n'est encore modifié)."
  title "1/5 Profil"
  if is_unset PROFILE; then
    local def=2; [[ $DETECTED_PROFILE == desktop ]] && def=1
    echo "  Détecté : $(profile_label "$DETECTED_PROFILE")"
    ask_menu PROFILE "Type de machine :" "$def" \
      "desktop|Poste de travail (interface graphique, codecs, Flatpak)" "server|Serveur"
  else
    echo "  Fixé par option : $(profile_label "$PROFILE")"
  fi
  title "2/5 Proxy";          wizard_proxy
  title "3/5 Firmware et version du système"; wizard_firmware; wizard_fedora_upgrade
  title "4/5 Applications";   wizard_apps
  title "5/5 Autres options"; wizard_options
  apply_defaults
  title "Récapitulatif";      recap
  echo
  ask_yn go "Lancer la configuration$( (( DRY_RUN )) && echo ' (simulation)') ?" o
  (( go )) || { echo "Abandon : rien n'a été modifié."; exit 0; }
}

start_log() {
  mkdir -p "$LOG_DIR" && chmod 700 "$LOG_DIR"
  LOG_FILE="$LOG_DIR/configel-$(printf '%(%Y%m%d-%H%M%S)T' -1).log"
  { printf 'ConfigEL %s - %(%F %T)T\n' "$VERSION" -1; (( INTERACTIVE )) && recap; } > "$LOG_FILE"
  chmod 600 "$LOG_FILE"
  exec > >(tee -a "$LOG_FILE") 2>&1
  info "Journal : $LOG_FILE"
}

# ======================= APPLICATIONS COMPLÉMENTAIRES =========================
has_app() { [[ ,$APPS, == *",$1,"* ]]; }
app_label() {
  case $1 in
    chrome)    echo "Google Chrome" ;;
    edge)      echo "Microsoft Edge" ;;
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
  case $1 in
    chrome|edge) (( recent && x64 && desk )) ;;
    vscode)      (( recent && x64arm && desk )) ;;
    intune)      [[ $FAMILY == rhel ]] && (( (EL == 9 || EL == 10) && x64 && desk )) ;;
    nvidia)      (( recent && desk )) && has_gpu 0x10de ;;
    docker)      [[ $FAMILY != amzn ]] && (( recent && x64arm )) ;;
    hashicorp)   (( x64arm )) ;;
    elrepo)      [[ $FAMILY == rhel || $FAMILY == centos || $FAMILY == clone || $FAMILY == ol ]] && (( EL >= 8 )) ;;
    gh|admin|fail2ban) return 0 ;;
    *) return 1 ;;
  esac
}
app_hint() {
  case $1 in
    nvidia)   echo " - carte NVIDIA détectée" ;;
    intune)   echo " - RHEL 9/10, session GNOME" ;;
    fail2ban) [[ $PROFILE == server ]] && echo " - conseillé sur un serveur exposé" ;;
  esac
}
# Crée un dépôt s'il n'existe pas ; s'il existe déjà (même identifiant), l'active.
add_repo() {    # add_repo identifiant fichier contenu
  if grep -qxF -- "$1" <<<"$(known_repos)"; then pm_enable "$1"; return; fi
  write_file "/etc/yum.repos.d/$2" "$3" 644
}
# Ajoute un dépôt depuis un fichier .repo publié par l'éditeur.
pm_addrepo() {  # pm_addrepo URL nom_du_fichier
  if [[ -f /etc/yum.repos.d/$2 ]]; then info "Dépôt déjà présent : $2"; return 0; fi
  case $PM in
    dnf5) run dnf config-manager addrepo --from-repofile="$1" ;;
    dnf)  run dnf config-manager --add-repo "$1" ;;
    yum)  run yum_config_manager --add-repo "$1" ;;
  esac
}
app_chrome() {
  installed google-chrome-stable && { info "Déjà présent : Google Chrome"; return 0; }
  add_repo google-chrome google-chrome.repo "[google-chrome]
name=google-chrome
baseurl=https://dl.google.com/linux/chrome/rpm/stable/x86_64
enabled=1
gpgcheck=1
gpgkey=https://dl.google.com/linux/linux_signing_key.pub"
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
gpgkey=$MS_KEY"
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
gpgkey=$MS_KEY"
  run "${PMC[@]}" install code
}
app_intune() {
  app_edge                                          # Edge est un prérequis de l'inscription
  installed intune-portal && { info "Déjà présent : Microsoft Intune"; return 0; }
  if (( EL >= 10 )); then                           # RHEL 10 : nouvelle clé de signature Microsoft
    installed packages-microsoft-prod || add_repo microsoft-prod-rhel10 microsoft-prod-rhel10.repo "[microsoft-prod-rhel10]
name=Microsoft prod - RHEL 10
baseurl=https://packages.microsoft.com/rhel/10/prod
enabled=1
gpgcheck=1
gpgkey=https://packages.microsoft.com/rhel/10/prod/repodata/repomd.xml.key"
  else
    add_repo "microsoft-rhel$EL.0-prod" "microsoft-rhel$EL.0-prod.repo" "[microsoft-rhel$EL.0-prod]
name=Microsoft prod - RHEL $EL
baseurl=https://packages.microsoft.com/yumrepos/microsoft-rhel$EL.0-prod
enabled=1
gpgcheck=1
gpgkey=$MS_KEY"
  fi
  run "${PMC[@]}" install intune-portal && \
    note "Intune : l'utilisateur inscrit ensuite le poste depuis l'application « Microsoft Intune » (session GNOME)."
}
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
app_docker() {
  local d=rhel
  [[ $FAMILY == fedora ]] && d=fedora
  [[ $FAMILY == centos || $FAMILY == clone ]] && d=centos
  pm_addrepo "https://download.docker.com/linux/$d/docker-ce.repo" docker-ce.repo
  if run "${PMC[@]}" install --allowerasing docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin; then
    run systemctl enable --now docker
    note "Docker : ajouter les comptes autorisés au groupe docker (usermod -aG docker <compte>) ; ce groupe donne l'équivalent d'un accès root."
  fi
}
app_hashicorp() {
  local d=RHEL
  [[ $FAMILY == fedora ]] && d=fedora
  [[ $FAMILY == amzn ]] && d=AmazonLinux
  pm_addrepo "https://rpm.releases.hashicorp.com/$d/hashicorp.repo" hashicorp.repo
  info "Dépôt HashiCorp prêt : installer ensuite terraform, vault, packer... selon le besoin."
}
app_gh() {
  [[ $FAMILY == fedora ]] || pm_addrepo https://cli.github.com/packages/rpm/gh-cli.repo gh-cli.repo
  pkg_install gh
}
app_elrepo() {
  installed elrepo-release && { info "Déjà présent : elrepo-release"; return 0; }
  if pm_available elrepo-release; then run "${PMC[@]}" install elrepo-release     # extras Rocky / Alma
  else run "${PMC[@]}" install "https://www.elrepo.org/elrepo-release-$EL.el$EL.elrepo.noarch.rpm"; fi
  info "ELRepo : noyaux récents disponibles dans le dépôt elrepo-kernel (désactivé par défaut)."
}
app_admin() {
  local p=(bash-completion vim-enhanced tmux htop git rsync wget unzip lsof tcpdump bind-utils traceroute chrony)
  if (( EL == 7 )); then p+=(policycoreutils-python); else p+=(policycoreutils-python-utils); fi
  pkg_install "${p[@]}"
  run systemctl enable --now chronyd
}
app_fail2ban() {
  pkg_install fail2ban
  if (( DRY_RUN )) || installed fail2ban-server || installed fail2ban; then
    [[ -f /etc/fail2ban/jail.d/configel-sshd.local ]] || write_file /etc/fail2ban/jail.d/configel-sshd.local "# Généré par ConfigEL.sh
[sshd]
enabled = true" 644
    run systemctl enable --now fail2ban
  fi
}

# ============================== ÉTAPES =======================================
do_proxy() {
  step "Proxy"
  if [[ -z $PROXY_URL ]]; then
    unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY
    info "Aucun proxy."; return 0
  fi
  local eff=$PROXY_URL hp
  hp=$(proxy_hostport)
  [[ -n $PROXY_USER ]] && eff="${PROXY_URL%%://*}://$(urlencode "$PROXY_USER"):$(urlencode "$PROXY_PASS")@$hp"
  export http_proxy=$eff https_proxy=$eff HTTP_PROXY=$eff HTTPS_PROXY=$eff
  export no_proxy=$NO_PROXY_LIST NO_PROXY=$NO_PROXY_LIST
  [[ -z $PROXY_USER ]] && PMC+=(--setopt="proxy=$PROXY_URL")   # sinon : variables d'environnement seules
  if [[ $FAMILY == rhel ]]; then
    SM_PROXY=(--proxy="$hp")
    [[ -n $PROXY_USER ]] && SM_PROXY+=(--proxyuser="$PROXY_USER" --proxypassword="$PROXY_PASS")
  fi
  info "Proxy : $PROXY_URL${PROXY_USER:+ (identifiant $PROXY_USER)} | sans proxy : $NO_PROXY_LIST"
}

# CentOS en fin de vie : mirror.centos.org n'existe plus, on pointe vers vault.centos.org.
do_vault() {
  [[ -n $CENTOS_VAULT ]] || return 0
  local files
  files=$(grep -l 'mirror\(list\)\?\.centos\.org' /etc/yum.repos.d/*.repo 2>/dev/null)
  [[ -n $files ]] || { info "Dépôts CentOS déjà redirigés vers vault.centos.org."; return 0; }
  step "Dépôts CentOS archivés (vault.centos.org/$CENTOS_VAULT)"
  # shellcheck disable=SC2086  # liste de fichiers
  run sed -i -e '/^mirrorlist=.*centos\.org/s/^/#/' \
    -e 's|^#[[:space:]]*\(baseurl=https\{0,1\}://mirror\.centos\.org\)|\1|' \
    -e "s|https\{0,1\}://mirror\.centos\.org/altarch/[^/]*/|https://vault.centos.org/altarch/$CENTOS_VAULT/|" \
    -e "s|https\{0,1\}://mirror\.centos\.org/[^/]*/[^/]*/|https://vault.centos.org/$CENTOS_VAULT/|" $files
}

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
  if [[ -n $PROXY_URL ]] && (( PERSIST_PROXY )); then
    local hp; hp=$(proxy_hostport)
    pm_save --setopt="proxy=$PROXY_URL"
    write_file /etc/profile.d/configel-proxy.sh "# Généré par ConfigEL.sh $VERSION
export http_proxy=\"$PROXY_URL\" https_proxy=\"$PROXY_URL\" HTTP_PROXY=\"$PROXY_URL\" HTTPS_PROXY=\"$PROXY_URL\"
export no_proxy=\"$NO_PROXY_LIST\" NO_PROXY=\"$NO_PROXY_LIST\"" 644
    [[ $FAMILY == rhel ]] && run subscription-manager config --server.proxy_hostname="${hp%:*}" --server.proxy_port="${hp##*:}"
    [[ -n $PROXY_USER ]] && note "Identifiants du proxy non enregistrés sur disque : à ajouter à la main si dnf-automatic / yum-cron doit s'authentifier."
  fi
}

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
        ext=("ol${EL}_kvm_appstream" "ol${EL}_kvm_utils" "ol${EL}_distro_builder" "ol${EL}_MODRHCK")
      fi
      (( EXTRA_REPOS )) && base+=("${ext[@]}")
      enable_repos "${base[@]}"; CRB_DONE=1
      ;;
    amzn)
      info "Amazon Linux 2 : dépôts amzn2 conservés (EPEL via amazon-linux-extras)."
      ;;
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
      if (( EL == 7 )); then
        ext=(centosplus)
      else
        mapfile -t crb < <(known_repos | grep -iE "$CRB_RE")
        (( ${#crb[@]} )) && { base+=("${crb[@]}"); CRB_DONE=1; }
        ext=(plus highavailability resilientstorage nfv rt sap saphana)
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

do_epel() {
  [[ $FAMILY == fedora ]] && return 0      # EPEL et CRB n'existent que pour EL
  step "EPEL"
  case $FAMILY in
    amzn)
      if installed epel-release; then info "Déjà présent : epel-release"; else run amazon-linux-extras install -y epel; fi
      return 0 ;;
    ol)   # miroir Oracle + EPEL Fedora en complément (le miroir Oracle est incomplet)
      ensure_release "oracle-epel-release-el$EL" "oracle-epel-release-el$EL"
      enable_repos "ol${EL}_developer_EPEL" ;;
  esac
  install_fedora_epel
  if (( IS_STREAM && EL == 9 )) && ! installed epel-next-release; then    # recommandé par EPEL pour Stream 9
    if pm_available epel-next-release; then run "${PMC[@]}" install epel-next-release
    else run "${PMC[@]}" install https://dl.fedoraproject.org/pub/epel/epel-next-release-latest-9.noarch.rpm; fi
  fi
  if (( ! CRB_DONE && EL >= 8 )) && { (( DRY_RUN )) || command -v crb >/dev/null 2>&1; }; then
    try crb enable && CRB_DONE=1      # outil fourni par epel-release
  fi
  return 0
}

install_fedora_epel() {
  local by_name=0
  if installed epel-release; then info "Déjà présent : epel-release"; return 0; fi
  # Les clones fournissent epel-release dans « extras » ; RHEL et Oracle passent par l'URL Fedora.
  if [[ $FAMILY != rhel && $FAMILY != ol ]] && pm_available epel-release; then by_name=1; fi   # requête en lecture seule
  if (( EL >= 8 )); then
    if (( by_name )); then run "${PMC[@]}" install epel-release
    else run "${PMC[@]}" install "https://dl.fedoraproject.org/pub/epel/epel-release-latest-$EL.noarch.rpm"; fi
    return
  fi
  # EL7 : EPEL 7 est archivé sur archives.fedoraproject.org
  (( by_name )) && { run "${PMC[@]}" install epel-release; return; }
  try "${PMC[@]}" install "https://archives.fedoraproject.org/pub/archive/epel/7/$ARCH/Packages/e/epel-release-7-14.noarch.rpm" && return 0
  info "Création directe du dépôt EPEL 7 (archives)."
  # shellcheck disable=SC2016  # $basearch est une variable yum, pas bash
  write_file /etc/yum.repos.d/epel-archive.repo '[epel]
name=Extra Packages for Enterprise Linux 7 - $basearch (archive)
baseurl=https://archives.fedoraproject.org/pub/archive/epel/7/$basearch/
enabled=1
gpgcheck=1
gpgkey=https://archives.fedoraproject.org/pub/archive/epel/RPM-GPG-KEY-EPEL-7
       https://dl.fedoraproject.org/pub/epel/RPM-GPG-KEY-EPEL-7'
}

do_thirdparty() {
  step "Dépôts tiers"
  local ms="https://packages.microsoft.com/config"
  if [[ $FAMILY == fedora ]]; then
    (( ENABLE_REMI )) && ensure_release remi-release "https://rpms.remirepo.net/fedora/remi-release-$FEDORA_VER.rpm"
    if (( ENABLE_MICROSOFT )); then
      if installed packages-microsoft-prod; then info "Déjà présent : packages-microsoft-prod"
      elif ! try "${PMC[@]}" install "$ms/fedora/$FEDORA_VER/packages-microsoft-prod.rpm"; then
        info "Pas de configuration Microsoft pour Fedora $FEDORA_VER : celle de RHEL 9 est utilisée."
        run "${PMC[@]}" install "$ms/rhel/9/packages-microsoft-prod.rpm"
      fi
    fi
    if (( ENABLE_MULTIMEDIA )) || { has_app nvidia && app_ok nvidia; }; then
      ensure_release "rpmfusion-free-release rpmfusion-nonfree-release" \
        "https://mirrors.rpmfusion.org/free/fedora/rpmfusion-free-release-$FEDORA_VER.noarch.rpm" \
        "https://mirrors.rpmfusion.org/nonfree/fedora/rpmfusion-nonfree-release-$FEDORA_VER.noarch.rpm"
      pkg_install rpmfusion-free-release-tainted rpmfusion-nonfree-release-tainted   # libdvdcss...
    fi
  else
    (( ENABLE_REMI )) && ensure_release remi-release "https://rpms.remirepo.net/enterprise/remi-release-$EL.rpm"
    (( ENABLE_MICROSOFT )) && ensure_release packages-microsoft-prod "$ms/rhel/$EL/packages-microsoft-prod.rpm"
    if (( ENABLE_MULTIMEDIA )) || { has_app nvidia && app_ok nvidia; }; then
      ensure_release "rpmfusion-free-release rpmfusion-nonfree-release" --nogpgcheck \
        "https://mirrors.rpmfusion.org/free/el/rpmfusion-free-release-$EL.noarch.rpm" \
        "https://mirrors.rpmfusion.org/nonfree/el/rpmfusion-nonfree-release-$EL.noarch.rpm"
      pkg_install rpmfusion-free-release-tainted rpmfusion-nonfree-release-tainted   # libdvdcss...
    fi
  fi
  (( ENABLE_REMI || ENABLE_MICROSOFT || ENABLE_MULTIMEDIA )) || info "Aucun dépôt tiers demandé."
}

do_upgrade() {
  step "Mise à jour du système"
  if [[ $PM != yum ]]; then
    run "${PMC[@]}" upgrade --refresh
  else
    try yum -q clean expire-cache
    run "${PMC[@]}" upgrade
  fi
}

do_packages() {
  step "Installation des paquets"
  local p=("${EXTRA_PKGS[@]}")
  (( ENABLE_COCKPIT ))    && p+=("${COCKPIT_PKGS[@]}")
  [[ $FIRMWARE != no ]]   && p+=(fwupd)
  (( AUTO_SECURITY ))     && p+=("$AUTOSEC_PKG")
  (( ENABLE_FLATPAK ))    && p+=(flatpak)
  [[ $ENABLE_MULTIMEDIA == 1 && $FAMILY != fedora ]] && p+=("${MULTIMEDIA_PKGS[@]}")
  if (( ${#p[@]} )); then pkg_install "${p[@]}"; else info "Aucun paquet à installer."; fi
}

# Fedora : procédure multimédia RPM Fusion (ffmpeg complet, codecs, accélération vidéo).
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
}

# Contrôles de sécurité de base : signalés dans le bilan, rien n'est modifié.
do_checks() {
  local s
  if command -v getenforce >/dev/null 2>&1; then
    s=$(getenforce 2>/dev/null)
    [[ $s == Enforcing ]] || note "SELinux est en mode « ${s:-inconnu} » : le mode Enforcing est recommandé."
  fi
  systemctl is-active -q firewalld 2>/dev/null || note "Pare-feu firewalld inactif."
  s=$(timedatectl show -p NTP --value 2>/dev/null)
  [[ $s == no ]] && note "Synchronisation horaire désactivée (timedatectl set-ntp true)."
  return 0
}

do_flatpak() {
  (( ENABLE_FLATPAK )) || return 0
  step "Flatpak"
  if (( ! DRY_RUN )) && ! command -v flatpak >/dev/null 2>&1; then warn "flatpak absent : étape ignorée."; return 0; fi
  run flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
  if [[ $FAMILY == fedora ]] && flatpak remote-modify --help 2>&1 | grep -q -- --no-filter; then
    run flatpak remote-modify --no-filter --enable flathub      # retire le filtre Fedora sur Flathub
  fi
  local fu=(flatpak update -y)
  flatpak update --help 2>&1 | grep -q -- --noninteractive && fu+=(--noninteractive)
  run "${fu[@]}"
}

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
  if (( ! DRY_RUN )) && ! installed cockpit; then warn "Cockpit non installé (indisponible ?) : étape ignorée."; return 0; fi
  run systemctl enable --now cockpit.socket
  if ! systemctl is-active -q firewalld 2>/dev/null; then info "firewalld inactif : aucune règle ajoutée."; return 0; fi
  local zone fam=ipv4
  zone=$(firewall-cmd --get-default-zone 2>/dev/null || echo public)
  if [[ $zone == FedoraWorkstation && -n $COCKPIT_SOURCE ]]; then
    note "Zone FedoraWorkstation : les ports 1025-65535 y sont déjà ouverts, la restriction de Cockpit est sans effet tant que cette zone reste par défaut."
  fi
  if [[ -n $COCKPIT_SOURCE ]]; then
    [[ $COCKPIT_SOURCE == *:* ]] && fam=ipv6
    run firewall-cmd --permanent --zone="$zone" --remove-service=cockpit
    run firewall-cmd --permanent --zone="$zone" \
      --add-rich-rule="rule family=$fam source address=$COCKPIT_SOURCE service name=cockpit accept"
    [[ $zone == FedoraWorkstation ]] || info "Cockpit accessible uniquement depuis $COCKPIT_SOURCE (zone $zone)."
  else
    run firewall-cmd --permanent --zone="$zone" --add-service=cockpit
    info "Cockpit ouvert à toute la zone $zone (--cockpit-source pour restreindre)."
  fi
  run firewall-cmd --reload
}

do_autosec() {
  (( AUTO_SECURITY )) || return 0
  step "Correctifs de sécurité automatiques ($AUTOSEC_PKG)"
  [[ $FAMILY == centos ]] && note "CentOS ne publie pas d'errata de sécurité : $AUTOSEC_PKG n'appliquera rien en mode « security »."
  if [[ $PM == yum ]]; then
    ini_set /etc/yum/yum-cron.conf commands update_cmd security
    ini_set /etc/yum/yum-cron.conf commands apply_updates yes
  else          # dnf 4 et dnf5 lisent /etc/dnf/automatic.conf (dnf5 : surcharges seulement)
    ini_set /etc/dnf/automatic.conf commands upgrade_type security
    ini_set /etc/dnf/automatic.conf commands apply_updates yes
  fi
  run systemctl enable --now "$AUTOSEC_UNIT"
  if [[ -n $PROXY_URL ]] && (( ! PERSIST_PROXY )); then
    warn "$AUTOSEC_PKG ne passera pas par le proxy : relancer avec --persist-proxy."
  fi
}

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

# Fedora : téléchargement de la version suivante ; l'installation se fait au redémarrage (hors ligne).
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
  [[ $PM == dnf ]] && pkg_install dnf-plugin-system-upgrade        # dnf 4 ; intégré à dnf5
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

# ================================ MAIN =======================================
parse_args "$@"
(( EUID == 0 )) || die "Ce script doit être lancé en tant que root."
detect_system
pm_init
exec 9>/run/configel.lock
flock -n 9 || die "Une autre exécution de $SCRIPT_NAME est déjà en cours."
if is_unset INTERACTIVE; then if [[ -t 0 ]]; then INTERACTIVE=1; else INTERACTIVE=0; fi; fi

if (( INTERACTIVE )); then wizard; else apply_defaults; fi
start_log
(( INTERACTIVE )) || { step "Récapitulatif"; recap; }

do_proxy
do_vault
do_pm_config
do_distro_repos
do_epel
do_thirdparty
do_upgrade
do_packages
do_multimedia_fedora
do_apps
do_flatpak
do_firmware
do_cockpit
do_autosec
do_pac
do_fedora_upgrade
do_summary
