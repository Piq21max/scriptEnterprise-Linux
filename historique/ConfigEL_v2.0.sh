#!/usr/bin/env bash
# =============================================================================
#  ConfigEL.sh - Post-installation Enterprise Linux 8 / 9 / 10
#  RHEL, AlmaLinux, Rocky Linux, Oracle Linux, CentOS Stream (x86_64, aarch64)
#  A exécuter en root.                                      Version 2.0 - 12/2026
#
#  Usage : ./ConfigEL.sh [options]          (./ConfigEL.sh --help pour le détail)
#  Codes retour : 0 = OK | 1 = erreur bloquante | 2 = terminé avec avertissements
#  Journal : /var/log/configel/configel-AAAAMMJJ-HHMMSS.log
#
#  Le proxy de l'interface graphique (fichier PAC dans GNOME ou KDE) reste à
#  régler à part : ce script ne gère que le proxy des outils en ligne de commande.
# =============================================================================
set -uo pipefail

# ----------------------------- CONFIGURATION ---------------------------------
# Valeurs par défaut, modifiables ici ou via les options de la ligne de commande.
PROXY_URL="${PROXY_URL-}"  # vide = pas de proxy
NO_PROXY_LIST="localhost,127.0.0.1,::1"
PERSIST_PROXY=0      # 1 = écrit aussi le proxy dans /etc/dnf/dnf.conf
PROFILE="auto"       # auto | desktop | server  (auto = selon graphical.target)
EXTRA_REPOS=0        # 1 = active aussi HA, RT, SAP, NFV, Satellite... (inutile sur un poste)
ENABLE_REMI=1
ENABLE_MICROSOFT=1   # packages.microsoft.com (Azure CLI, PowerShell, .NET...)
ENABLE_COCKPIT=1
COCKPIT_SOURCE=""    # ex. 192.168.1.0/24 : Cockpit accessible uniquement depuis ce réseau
FIRMWARE=0           # 1 = mises à jour firmware via fwupd (jamais en VM)
AUTO_SECURITY=0      # 1 = dnf-automatic applique seul les correctifs de sécurité
DRY_RUN=0

# Modules Cockpit : ajouter cockpit-podman, cockpit-machines (tire libvirt)... si besoin
COCKPIT_PKGS=(cockpit cockpit-storaged cockpit-packagekit)
# Paquets supplémentaires communs, ex. (bash-completion vim-enhanced tmux git)
EXTRA_PKGS=()
# Profil poste de travail uniquement
MULTIMEDIA_PKGS=(
  gstreamer1-plugins-base gstreamer1-plugins-good gstreamer1-plugins-good-extras
  gstreamer1-plugins-bad-free gstreamer1-plugins-bad-free-extras
  gstreamer1-plugins-ugly-free gstreamer1-plugins-bad-freeworld
  gstreamer1-plugins-ugly gstreamer1-libav gstreamer1-plugin-mpg123 libdvdcss
)

# -------------------------------- OUTILS -------------------------------------
readonly SCRIPT_NAME=${0##*/}
readonly OS_RELEASE=${OS_RELEASE:-/etc/os-release}
readonly LOG_DIR=/var/log/configel
WARNINGS=()
REBOOT_NEEDED=0
IS_VM=0
START=$SECONDS

info() { printf '%(%T)T [INFO]   %s\n' -1 "$*"; }
warn() { printf '%(%T)T [AVERT]  %s\n' -1 "$*" >&2; WARNINGS+=("$*"); }
die()  { printf '%(%T)T [ERREUR] %s\n' -1 "$*" >&2; exit 1; }
step() { printf '\n===== %s =====\n' "$*"; }
installed() { rpm -q "$@" &>/dev/null; }

# Exécute une commande ; un échec est consigné sans interrompre le script.
run() {
  if (( DRY_RUN )); then info "[simulation] $*"; return 0; fi
  "$@"; local rc=$?
  (( rc == 0 )) || warn "Échec (code $rc) : $*"
  return "$rc"
}

# Une seule transaction dnf ; les paquets absents des dépôts sont ignorés puis listés.
pkg_install() {
  local p missing=()
  run "${DNF[@]}" install --skip-broken "$@"
  (( DRY_RUN )) && return 0
  for p in "$@"; do
    [[ $p == -* || $p == *[/*]* ]] && continue
    installed "$p" || missing+=("$p")
  done
  (( ${#missing[@]} == 0 )) || info "Indisponibles pour EL$EL (ignorés) : ${missing[*]}"
}

# Installe un paquet de définition de dépôt seulement s'il manque (aucun téléchargement inutile).
# Usage : ensure_release "<paquet(s) à vérifier>" <arguments de dnf install...>
ensure_release() {
  local check=$1; shift
  # shellcheck disable=SC2086  # découpage voulu : plusieurs noms possibles
  if installed $check; then info "Déjà présent : $check"; return 0; fi
  run "${DNF[@]}" install "$@"
}

# Active en un seul appel ceux des dépôts demandés qui existent sur cette machine.
enable_repos() {
  local r known wanted=() absent=()
  known=$(sed -n 's/^[[:space:]]*\[\([^]]*\)\][[:space:]]*$/\1/p' /etc/yum.repos.d/*.repo 2>/dev/null)
  for r in "$@"; do
    if grep -qxF -- "$r" <<<"$known"; then wanted+=("$r"); else absent+=("$r"); fi
  done
  (( ${#absent[@]} == 0 )) || info "Dépôts inexistants ici (ignorés) : ${absent[*]}"
  (( ${#wanted[@]} == 0 )) || run dnf config-manager --set-enabled "${wanted[@]}"
}

usage() {
  cat <<EOF
Usage : $SCRIPT_NAME [options]
  -p, --proxy URL          Proxy HTTP(S) (défaut : ${PROXY_URL:-aucun}) ; --proxy "" = aucun
      --persist-proxy      Écrit aussi le proxy dans /etc/dnf/dnf.conf
      --profile P          auto | desktop | server            (défaut : auto)
      --extra-repos        Active aussi HA, RT, SAP, NFV, Satellite...
      --cockpit-source CIDR  N'autorise Cockpit (port 9090) que depuis ce réseau
      --no-cockpit         N'installe pas Cockpit
      --no-remi            N'ajoute pas le dépôt Remi
      --no-microsoft       N'ajoute pas le dépôt Microsoft
      --firmware           Applique les mises à jour firmware (fwupd, hors VM)
      --auto-security      Correctifs de sécurité automatiques (dnf-automatic)
  -n, --dry-run            Affiche les actions sans rien modifier
  -h, --help               Affiche cette aide
EOF
}

# ------------------------------ ARGUMENTS ------------------------------------
while (( $# )); do
  case $1 in
    -p|--proxy)       PROXY_URL=${2-}; shift ;;
    --persist-proxy)  PERSIST_PROXY=1 ;;
    --profile)        PROFILE=${2-}; shift ;;
    --extra-repos)    EXTRA_REPOS=1 ;;
    --cockpit-source) COCKPIT_SOURCE=${2-}; shift ;;
    --no-cockpit)     ENABLE_COCKPIT=0 ;;
    --no-remi)        ENABLE_REMI=0 ;;
    --no-microsoft)   ENABLE_MICROSOFT=0 ;;
    --firmware)       FIRMWARE=1 ;;
    --auto-security)  AUTO_SECURITY=1 ;;
    -n|--dry-run)     DRY_RUN=1 ;;
    -h|--help)        usage; exit 0 ;;
    *)                usage >&2; die "Option inconnue : $1" ;;
  esac
  shift
done
case $PROFILE in auto|desktop|server) ;; *) die "Profil invalide : $PROFILE" ;; esac

# ---------------------------- PRÉ-REQUIS -------------------------------------
(( EUID == 0 )) || die "Ce script doit être lancé en tant que root."
exec 9>/run/configel.lock
flock -n 9 || die "Une autre exécution de $SCRIPT_NAME est déjà en cours."
mkdir -p "$LOG_DIR"
LOG_FILE="$LOG_DIR/configel-$(printf '%(%Y%m%d-%H%M%S)T' -1).log"
exec > >(tee -a "$LOG_FILE") 2>&1
(( DRY_RUN )) && info "MODE SIMULATION : aucune modification ne sera faite."

# ------------------------- DÉTECTION DU SYSTÈME ------------------------------
step "Détection du système"
[[ -r $OS_RELEASE ]] || die "$OS_RELEASE introuvable."
# shellcheck source=/dev/null
. "$OS_RELEASE"
OS_ID=${ID:-inconnu}
EL=${VERSION_ID:-0}; EL=${EL%%.*}
ARCH=$(uname -m)

case $OS_ID in
  rhel|almalinux|rocky|ol|centos) ;;
  fedora) die "Fedora n'est pas gérée par ce script (Enterprise Linux uniquement)." ;;
  *)
    [[ " ${ID_LIKE:-} " == *" rhel "* || " ${ID_LIKE:-} " == *" centos "* ]] \
      || die "Distribution non prise en charge : ${PRETTY_NAME:-$OS_ID}"
    warn "Dérivé EL non testé (${PRETTY_NAME:-$OS_ID}) : traité comme AlmaLinux / Rocky." ;;
esac
[[ $EL =~ ^[0-9]+$ ]] || die "Version introuvable dans $OS_RELEASE."
if (( EL < 8 )); then
  die "EL$EL non pris en charge : CentOS 7 est en fin de vie depuis le 30/06/2024 (dépôts archivés ; EPEL 7, SCL et Nux Dextop arrêtés). Migrer vers EL9 (Leapp ou ELevate)."
fi
if (( EL > 10 )); then warn "EL$EL est plus récent que les versions testées (8 à 10)."; fi

if [[ $PROFILE == auto ]]; then
  if [[ $(systemctl get-default 2>/dev/null) == graphical.target ]]; then PROFILE=desktop; else PROFILE=server; fi
fi
if systemd-detect-virt -q 2>/dev/null; then IS_VM=1; fi
info "Système : ${PRETTY_NAME:-$OS_ID} | EL$EL | $ARCH | profil $PROFILE | VM=$IS_VM"

# --------------------------------- PROXY -------------------------------------
step "Proxy"
DNF=(dnf -y)
if [[ -n $PROXY_URL ]]; then
  [[ $PROXY_URL == *://* ]] || PROXY_URL="http://$PROXY_URL"   # tolère « proxy.exemple.local:8080 »
  export http_proxy=$PROXY_URL https_proxy=$PROXY_URL HTTP_PROXY=$PROXY_URL HTTPS_PROXY=$PROXY_URL
  export no_proxy=$NO_PROXY_LIST NO_PROXY=$NO_PROXY_LIST
  DNF+=(--setopt="proxy=$PROXY_URL")
  info "Proxy : $PROXY_URL"
  if [[ $OS_ID == rhel ]]; then        # subscription-manager a sa propre configuration
    hp=${PROXY_URL#*://}; hp=${hp##*@}; hp=${hp%%/*}
    if [[ $hp == *:* ]]; then
      run subscription-manager config --server.proxy_hostname="${hp%:*}" --server.proxy_port="${hp##*:}"
    fi
  fi
else
  info "Aucun proxy."
fi

# ------------------------------ DNF ------------------------------------------
step "Configuration de dnf"
installed dnf-plugins-core || run "${DNF[@]}" install dnf-plugins-core
# Nettoie les doublons laissés par la v1 (echo >> à chaque exécution)
run sed -i '/^fastestmirror=true$/d' /etc/dnf/dnf.conf
DNF_OPTS=(--setopt=max_parallel_downloads=10)
if [[ -n $PROXY_URL ]]; then
  DNF_OPTS+=(--setopt=fastestmirror=False)   # derrière un proxy, la mesure de latence est faussée
  (( PERSIST_PROXY )) && DNF_OPTS+=(--setopt="proxy=$PROXY_URL")
else
  DNF_OPTS+=(--setopt=fastestmirror=True)
fi
run dnf config-manager --save "${DNF_OPTS[@]}"

# ------------------------ DÉPÔTS DE LA DISTRIBUTION ---------------------------
step "Dépôts de la distribution"
case $OS_ID in
  rhel)
    if ! subscription-manager identity &>/dev/null; then
      warn "RHEL non enregistré : dépôts Red Hat non activés (subscription-manager register)."
    else
      # CRB seul d'abord : EPEL en dépend, il ne doit pas échouer à cause d'un module optionnel
      run subscription-manager repos --enable "codeready-builder-for-rhel-$EL-$ARCH-rpms"
      if (( EXTRA_REPOS )); then
        args=()
        for r in supplementary highavailability resilientstorage rt sap-netweaver sap-solutions; do
          args+=(--enable "rhel-$EL-for-$ARCH-$r-rpms")
        done
        args+=(--enable "satellite-client-6-for-rhel-$EL-$ARCH-rpms")
        run subscription-manager repos "${args[@]}"
      fi
    fi ;;
  ol)
    repos=("ol${EL}_baseos_latest" "ol${EL}_appstream" "ol${EL}_addons" "ol${EL}_codeready_builder")
    (( EXTRA_REPOS )) && repos+=("ol${EL}_kvm_appstream" "ol${EL}_kvm_utils" "ol${EL}_distro_builder" "ol${EL}_MODRHCK")
    enable_repos "${repos[@]}" ;;
  *)  # AlmaLinux, Rocky Linux, CentOS Stream et dérivés
    if (( EL == 8 )); then repos=(powertools PowerTools); else repos=(crb); fi
    (( EXTRA_REPOS )) && repos+=(plus highavailability resilientstorage nfv rt sap saphana)
    enable_repos extras "${repos[@]}" ;;
esac

# --------------------------------- EPEL --------------------------------------
step "EPEL"
EPEL_URL="https://dl.fedoraproject.org/pub/epel/epel-release-latest-$EL.noarch.rpm"
case $OS_ID in
  ol)   # Oracle fournit son miroir EPEL : ne pas le doubler avec celui de Fedora
    ensure_release "oracle-epel-release-el$EL" "oracle-epel-release-el$EL"
    enable_repos "ol${EL}_developer_EPEL" ;;
  rhel)
    ensure_release epel-release "$EPEL_URL" ;;
  *)
    if ! installed epel-release; then
      if (( DRY_RUN )) || "${DNF[@]}" -q list --available epel-release &>/dev/null; then
        run "${DNF[@]}" install epel-release
      else
        run "${DNF[@]}" install "$EPEL_URL"
      fi
    else
      info "Déjà présent : epel-release"
    fi ;;
esac

# ------------------------------ DÉPÔTS TIERS ---------------------------------
step "Dépôts tiers"
(( ENABLE_REMI )) && ensure_release remi-release \
  "https://rpms.remirepo.net/enterprise/remi-release-$EL.rpm"
(( ENABLE_MICROSOFT )) && ensure_release packages-microsoft-prod \
  "https://packages.microsoft.com/config/rhel/$EL/packages-microsoft-prod.rpm"
if [[ $PROFILE == desktop ]]; then
  ensure_release "rpmfusion-free-release rpmfusion-nonfree-release" --nogpgcheck \
    "https://mirrors.rpmfusion.org/free/el/rpmfusion-free-release-$EL.noarch.rpm" \
    "https://mirrors.rpmfusion.org/nonfree/el/rpmfusion-nonfree-release-$EL.noarch.rpm"
  # Dépôts « tainted » (libdvdcss...) : nécessitent RPM Fusion ci-dessus
  ensure_release "rpmfusion-free-release-tainted rpmfusion-nonfree-release-tainted" \
    rpmfusion-free-release-tainted rpmfusion-nonfree-release-tainted
else
  info "Profil serveur : RPM Fusion et codecs ignorés."
fi

# ---------------------------- MISE À JOUR ------------------------------------
step "Mise à jour du système"
run "${DNF[@]}" upgrade --refresh

# ------------------------------ PAQUETS --------------------------------------
step "Installation des paquets"
PKGS=("${EXTRA_PKGS[@]}")
(( ENABLE_COCKPIT )) && PKGS+=("${COCKPIT_PKGS[@]}")
(( FIRMWARE ))       && PKGS+=(fwupd)
(( AUTO_SECURITY ))  && PKGS+=(dnf-automatic)
[[ $PROFILE == desktop ]] && PKGS+=(flatpak "${MULTIMEDIA_PKGS[@]}")
if (( ${#PKGS[@]} )); then pkg_install "${PKGS[@]}"; else info "Aucun paquet à installer."; fi

# ------------------------------ FLATPAK --------------------------------------
if [[ $PROFILE == desktop ]]; then
  step "Flatpak"
  if (( DRY_RUN )) || command -v flatpak &>/dev/null; then
    run flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
    run flatpak update -y --noninteractive
  else
    warn "flatpak absent : étape ignorée."
  fi
fi

# ------------------------------ FIRMWARE -------------------------------------
if (( FIRMWARE )); then
  step "Firmware"
  if (( IS_VM )); then
    info "Machine virtuelle : mise à jour firmware ignorée."
  elif (( DRY_RUN )); then
    info "[simulation] fwupdmgr refresh puis update"
  elif ! command -v fwupdmgr &>/dev/null; then
    warn "fwupdmgr absent : mise à jour firmware ignorée."
  else
    run fwupdmgr refresh --force --assume-yes
    fwupdmgr get-updates --assume-yes --no-unreported-check &>/dev/null; rc=$?
    case $rc in
      0) run fwupdmgr update --assume-yes --no-reboot-check && REBOOT_NEEDED=1 ;;
      2) info "Aucune mise à jour firmware disponible." ;;
      *) warn "fwupdmgr get-updates a échoué (code $rc)." ;;
    esac
  fi
fi

# ------------------------------ COCKPIT --------------------------------------
if (( ENABLE_COCKPIT )); then
  step "Cockpit"
  run systemctl enable --now cockpit.socket
  if systemctl is-active -q firewalld 2>/dev/null; then
    zone=$(firewall-cmd --get-default-zone 2>/dev/null || echo public)
    if [[ -n $COCKPIT_SOURCE ]]; then
      fam=ipv4; [[ $COCKPIT_SOURCE == *:* ]] && fam=ipv6
      run firewall-cmd --permanent --zone="$zone" --remove-service=cockpit
      run firewall-cmd --permanent --zone="$zone" \
        --add-rich-rule="rule family=$fam source address=$COCKPIT_SOURCE service name=cockpit accept"
      info "Cockpit accessible uniquement depuis $COCKPIT_SOURCE (zone $zone)."
    else
      run firewall-cmd --permanent --zone="$zone" --add-service=cockpit
      info "Cockpit ouvert à toute la zone $zone : préférer --cockpit-source <réseau admin>."
    fi
    run firewall-cmd --reload
  else
    info "firewalld inactif : aucune règle de pare-feu ajoutée."
  fi
fi

# ------------------------ CORRECTIFS AUTOMATIQUES ----------------------------
if (( AUTO_SECURITY )); then
  step "Correctifs de sécurité automatiques"
  [[ $OS_ID == centos ]] && warn "CentOS Stream ne publie pas d'errata de sécurité : dnf-automatic n'appliquera rien."
  run sed -i -e 's/^upgrade_type[[:space:]]*=.*/upgrade_type = security/' \
             -e 's/^apply_updates[[:space:]]*=.*/apply_updates = yes/' /etc/dnf/automatic.conf
  run systemctl enable --now dnf-automatic.timer
  if [[ -n $PROXY_URL ]] && (( ! PERSIST_PROXY )); then
    warn "dnf-automatic ne connaîtra pas le proxy : relancer avec --persist-proxy."
  fi
fi

# -------------------------------- BILAN --------------------------------------
step "Bilan"
if (( ! DRY_RUN )); then
  dnf needs-restarting -r &>/dev/null || REBOOT_NEEDED=1
fi
info "Durée : $(( SECONDS - START )) s | journal : $LOG_FILE"
(( REBOOT_NEEDED )) && info "ATTENTION : redémarrage nécessaire (noyau, glibc, systemd ou firmware mis à jour)."
if (( ${#WARNINGS[@]} )); then
  printf '\n%d avertissement(s) :\n' "${#WARNINGS[@]}"
  printf ' - %s\n' "${WARNINGS[@]}"
  exit 2
fi
info "Terminé sans avertissement."
