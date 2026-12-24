#!/usr/bin/env bash
# =============================================================================
#  ConfigSUSE.sh - Post-installation de SUSE Linux Enterprise et d'openSUSE
#  Version 1.0 - 12/2026                                     A exécuter en root
#  Dépôt   : https://github.com/Piq21max/scriptEnterprise-Linux  (licence MIT)
#  Pendant de ConfigEL.sh (Red Hat) et de ConfigDEB.sh (Debian, Ubuntu).
# -----------------------------------------------------------------------------
#  Systèmes pris en charge (dates dans support_info, section 9)
#    - SUSE Linux Enterprise 15 SP7, 16.0, 16.1 : support général
#    - SUSE Linux Enterprise 15 SP4 à SP6       : support par abonnement LTSS
#    - openSUSE Leap 16.0 et 16.1               : support communautaire
#    - openSUSE Tumbleweed                      : publication continue
#  Refusés (message explicite) : versions sans aucun support (Leap 15.6 compris),
#    SLES 12, systèmes immuables (SL Micro, Leap Micro, MicroOS, mode immuable de
#    Leap 16.1 : les paquets s'y ajoutent avec transactional-update).
#
#  Utilisation
#    ./ConfigSUSE.sh                  assistant : 7 étapes de questions, puis exécution
#    ./ConfigSUSE.sh --yes [options]  sans question (Ansible, AutoYaST, Agama)
#    ./ConfigSUSE.sh -n [...]         simulation : affiche les actions sans rien modifier
#    ./ConfigSUSE.sh --help           liste complète des options
#
#  Codes retour : 0 = OK | 1 = erreur bloquante | 2 = terminé avec avertissements
#                 130 = interrompu (Ctrl+C)
#  Journal      : /var/log/configsuse/configsuse-AAAAMMJJ-HHMMSS.log (droits 600)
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
#  Principe (identique aux deux autres scripts)
#    - Réglage « __unset__ » tant qu'il n'est pas choisi : option, sinon assistant,
#      sinon apply_defaults.
#    - Toute modification passe par run(), try() ou write_file(), qui respectent la
#      simulation (-n) et n'arrêtent jamais le script.
#    - Relançable : ce qui est déjà en place est détecté et sauté.
#    - Signatures toujours contrôlées : la clé d'un éditeur est importée avant l'ajout
#      de son dépôt ; un dépôt inutilisable est désactivé.
#    - SELinux (SLE 16, Leap 16) et AppArmor (SLE 15) ne sont jamais assouplis.
#    - Sur Btrfs, snapper photographie le système avant et après chaque installation :
#      le bilan rappelle comment revenir en arrière.
#    - Les fonctions communes aux trois scripts viennent de commun/fonctions.sh et y
#      sont recopiées par outils/commun.sh : les modifier là-bas, pas ici.
# =============================================================================
# shellcheck disable=SC2329  # fonctions appelées par leur nom : app_<clé>, valid_<type>, trap
set -o pipefail   # échec d'un tube = échec de la commande
umask 022         # droits prévisibles, même si root a un umask restrictif (clés et dépôts lisibles par apt, dnf)
PATH=$PATH:/usr/sbin:/sbin   # « su » sans tiret les oublie sur Debian

readonly SCRIPT_VERSION="1.0"

# ===================== 1. CONFIGURATION (valeurs à adapter) =================
DEFAULT_PROXY=""     # proposé par l'assistant ; utilisé par --yes si Internet ne répond pas en direct
DEFAULT_PAC=""       # PAC proposé pour l'interface graphique (GNOME, KDE)
DEFAULT_NO_PROXY="localhost,127.0.0.1,::1"
TEST_URL="https://download.opensuse.org/"                      # sert à tester l'accès Internet
COCKPIT_PKGS=(cockpit cockpit-storaged cockpit-packagekit)
EXTRA_PKGS=()        # paquets communs supplémentaires, ex. (vim tmux git)
# Codecs multimédia (poste de travail openSUSE, dépôt Packman)
PACKMAN=https://ftp.gwdg.de/pub/linux/misc/packman/suse
MULTIMEDIA_PKGS=(ffmpeg gstreamer-plugins-good gstreamer-plugins-bad gstreamer-plugins-ugly gstreamer-plugins-libav vlc-codecs)

# ===================== 2. CHOIX DE L'UTILISATEUR ============================
readonly U="__unset__"
PROXY_URL=${PROXY_URL-$U}      # variables d'environnement acceptées : PROXY_URL,
PROXY_USER=${PROXY_USER-$U}    # PROXY_USER et PROXY_PASS (mot de passe : jamais
PROXY_PASS=${PROXY_PASS-}      # en option, il serait visible dans ps)
export -n PROXY_PASS           # secret non transmis aux programmes lancés
NO_PROXY_LIST=$U
PERSIST_PROXY=$U
PAC_URL=$U
PROFILE=$U            # desktop | server
FIRMWARE=$U           # no | check | apply
GUEST_TOOLS=$U        # auto | no
MODULES=$U            # SLE : Package Hub et modules (conteneurs, développement...)
ENABLE_MICROSOFT=$U
ENABLE_MULTIMEDIA=$U
ENABLE_FLATPAK=$U
ENABLE_COCKPIT=$U
FIREWALL=$U           # keep = ouvrir les ports si firewalld est installé | enable = installer et activer
ADMIN_SOURCE=$U       # réseau autorisé pour les consoles web ; vide = toutes les adresses
UPGRADE_MODE=$U       # full | patch | security | none
UPGRADE_EXCLUDE=$U
AUTO_UPDATES=$U       # no | check | download | security | all (keep, interne : inchangées)
AUTO_REBOOT=$U        # never | when-needed
AUTO_TIME=$U          # HH:MM ; vide = 06:00
REBOOT=$U             # ask | no | yes
APPS=$U
PKG_GROUPS=$U
FLATPAKS=$U
NODE_VER=$U
PG_VER=$U
JAVA_VERS=$U
PYTHON_VERS=$U
USER_PKGS=$U
LOCK_PKGS=$U
INTERACTIVE=$U
DRY_RUN=0

# ------------------------------ État interne ---------------------------------
# OS_RELEASE, ZYPP_DIR, TODAY, SYSFS_PCI, SYSFS_DMI, ROOT_OPTS et CONTAINER_FLAGS
# peuvent être surchargés par l'environnement pour simuler un autre système.
readonly SCRIPT_NAME=${0##*/}
readonly OS_RELEASE=${OS_RELEASE:-/etc/os-release}
readonly ZYPP_DIR=${ZYPP_DIR:-/etc/zypp/repos.d}
readonly SYSFS_PCI=${SYSFS_PCI:-/sys/bus/pci/devices}
readonly SYSFS_DMI=${SYSFS_DMI:-/sys/class/dmi/id}
readonly CONTAINER_FLAGS=${CONTAINER_FLAGS:-/run/.containerenv:/.dockerenv}
readonly MS_KEY=https://packages.microsoft.com/keys/microsoft.asc
readonly MS_KEY2=https://packages.microsoft.com/keys/microsoft-2025.asc     # dépôts créés depuis avril 2025
readonly GPG_PKG=gpg2
readonly UPDATER=/usr/local/sbin/configsuse-update                          # mises à jour automatiques
readonly APP_KEYS=(chrome edge brave vscode office remmina vlc keepassxc nvidia
                   podman docker grafana netdata gh admin reseau fail2ban)
readonly FLATPAK_CATALOG=("com.slack.Slack|Slack" "us.zoom.Zoom|Zoom" "org.signal.Signal|Signal"
  "com.bitwarden.desktop|Bitwarden" "org.keepassxc.KeePassXC|KeePassXC" "com.spotify.Client|Spotify"
  "com.obsproject.Studio|OBS Studio" "com.getpostman.Postman|Postman"
  "io.dbeaver.DBeaverCommunity|DBeaver Community" "org.libreoffice.LibreOffice|LibreOffice")
LOG_DIR=/var/log/configsuse
LOCK_FILE=/run/configsuse.lock
WARNINGS=(); NOTICES=()
REBOOT_NEEDED=0; IS_VM=0; PROXY_SRC=""; START=$SECONDS
FAMILY=""; REL=""; VER=0; PHASE=""; PHASE_END=""; REGISTERED=0
HYPERVISOR=""; IS_CONTAINER=0; SVC_DEFERRED=(); SVC_MANUAL=(); TMP_LOCKS=(); TMP_FILES=()
FW_STATE=""; FW_LIVE=0; FW_CHANGED=0; FW_CMD=(); FW_ZONE=""; AUDIT_START=""
BOLD=""; NORM=""
if [[ -t 1 ]]; then BOLD=$'\e[1m'; NORM=$'\e[0m'; fi

# ============================ 3. OUTILS GÉNÉRAUX =============================
# info : suivi | warn : avertissement (code retour 2) | die : arrêt (code 1) |
# step : titre d'étape | note : remarque reprise dans le bilan.
info() { printf '%(%T)T [INFO]   %s\n' -1 "$*"; }
warn() { printf '%(%T)T [AVERT]  %s\n' -1 "$*" >&2; WARNINGS+=("$*"); }
die()  { printf '%(%T)T [ERREUR] %s\n' -1 "$*" >&2; exit 1; }
step() { printf '\n===== %s =====\n' "$*"; }
note() { NOTICES+=("$*"); }                 # remarque importante, sans effet sur le code retour
is_unset()  { [[ ${!1} == "$U" ]]; }                          # is_unset VAR : réglage pas encore choisi
installed() { rpm -q "$@" >/dev/null 2>&1; }                  # installed PAQUET... : tous installés ?
# shown ARGS : texte d'une commande prêt à afficher, mot de passe du proxy masqué.
shown() {
  local s="$*"
  if [[ -n $PROXY_PASS ]]; then
    s=${s//"--proxypassword=$PROXY_PASS"/--proxypassword=******}
    (( ${#PROXY_PASS} >= 4 )) && s=${s//"$PROXY_PASS"/******}
  fi
  printf '%s' "$s"
}
# run : exécute ; un échec devient un avertissement. try : étape facultative.
run() {
  if (( DRY_RUN )); then info "[simulation] $(shown "$@")"; return 0; fi
  "$@"; local rc=$?
  (( rc == 0 )) || warn "Échec (code $rc) : $(shown "$@")"
  return "$rc"
}
try() {
  if (( DRY_RUN )); then info "[simulation] $(shown "$@")"; return 0; fi
  "$@"; local rc=$?
  (( rc == 0 )) || info "Non abouti (code $rc) : $(shown "$@")"
  return "$rc"
}
# write_file CHEMIN CONTENU [DROITS] : respecte la simulation, garde l'original.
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
# has_gpu 0x10de : carte graphique de ce fabricant présente ?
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
  release_locks
}
# release_locks : retire les verrous temporaires posés par --upgrade-exclude.
release_locks() {
  (( ${#TMP_LOCKS[@]} == 0 )) || run zyp removelock "${TMP_LOCKS[@]}" >/dev/null
  TMP_LOCKS=()
}

# ========== 4. PAQUETS (zypper), DÉPÔTS, SERVICES, PARE-FEU ==================
# zyp ARGS : zypper sans question. Ses codes 100 à 103 et 106 ne sont pas des échecs
# (102 : redémarrage nécessaire ; 103 : zypper mis à jour, à relancer ; 106 : un dépôt
# ignoré) ; 107 : paquet installé, mais son script de fin a échoué.
zyp() {
  zypper --non-interactive "$@"; local rc=$?
  case $rc in
    102) REBOOT_NEEDED=1; return 0 ;;
    100|101|103|106) return 0 ;;
    107) note "Un script de fin d'installation a échoué (détail dans le journal), paquets installés."; return 0 ;;
  esac
  return "$rc"
}
# pm_available NOM : paquet (ou « pattern:NOM ») proposé par un dépôt actif ?
pm_available() {
  local t=package n=$1; [[ $n == pattern:* ]] && { t=pattern; n=${n#*:}; }
  zypper --non-interactive --quiet --no-refresh search --match-exact --type "$t" "$n" >/dev/null 2>&1
}
# pkg_install PAQUET[=version]... : zypper refuse toute la demande si un nom est
# inconnu : les absents sont écartés avant, puis listés. Un échec est retenté
# une fois, puis paquet par paquet : un conflit de dépendances ne prive pas des autres.
pkg_install() {
  local p ok=() missing=() rc=0
  local cmd=(zyp install --auto-agree-with-licenses)
  if (( DRY_RUN )); then run "${cmd[@]}" "$@"; return 0; fi
  for p in "$@"; do
    if installed "$p" || pm_available "${p%%[=<>]*}"; then ok+=("$p"); else missing+=("$p"); fi
  done
  if (( ${#ok[@]} )) && ! try "${cmd[@]}" "${ok[@]}"; then
    try zyp --quiet refresh
    if (( ${#ok[@]} == 1 )); then run "${cmd[@]}" "${ok[@]}" || rc=1
    elif ! try "${cmd[@]}" "${ok[@]}"; then      # un seul paquet en conflit bloque les autres
      info "Installation paquet par paquet."
      for p in "${ok[@]}"; do run "${cmd[@]}" "$p" || rc=1; done
    fi
  fi
  if (( ${#missing[@]} )); then info "Indisponibles pour $REL (ignorés) : ${missing[*]}"; rc=1; fi
  return "$rc"
}
# url_ok URL : vrai si l'URL répond.
url_ok() { local c; c=$(http_code "$1" "$PROXY_URL"); [[ $c == [23]* ]]; }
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
repo_known() { grep -qsF -- "${1%/}" "$ZYPP_DIR"/*.repo; }        # adresse déjà déclarée ?
# repo_check IDENTIFIANT : charge ce seul dépôt ; s'il échoue deux fois, il est
# désactivé (actif, il gênerait chaque commande zypper).
repo_check() {
  (( DRY_RUN )) && return 0
  local out i
  for i in 1 2; do
    out=$(zypper --non-interactive refresh --force "$1" 2>&1) && return 0
    (( i == 1 )) && sleep 5
  done
  warn "Dépôt inutilisable pour $REL, désactivé : $1. Cause : $(grep -v '^[[:space:]]*$' <<<"$out" | tail -n 4 | tr '\n' ' ' | cut -c1-300)"
  run zyp modifyrepo --disable "$1"
  return 1
}
# add_repo IDENTIFIANT ADRESSE URL_CLÉ [PRIORITÉ] [ligne supplémentaire] : dépôt d'un
# éditeur ; clé importée d'abord, signature des paquets contrôlée.
add_repo() {
  if repo_known "$2"; then info "Dépôt déjà présent : $2"; return 0; fi
  if ! url_ok "${2%/}/repodata/repomd.xml"; then note "$1 : l'éditeur ne publie pas pour $REL ; ignoré."; return 1; fi
  import_key "$3" || { warn "Dépôt $1 non ajouté : sa clé n'a pas pu être contrôlée."; return 1; }
  write_file "$ZYPP_DIR/$1.repo" "# Généré par ConfigSUSE.sh
[$1]
name=$1
baseurl=$2
type=rpm-md
enabled=1
autorefresh=1
gpgcheck=1
gpgkey=$3${4:+
priority=$4}" 644 && repo_check "$1"
}

# ---- Services (systemd) et pare-feu (firewalld) -------------------------------
systemd_running() { [[ -d /run/systemd/system ]]; }
# svc_enable UNITÉ... : active au démarrage ; démarre tout de suite si systemd tourne.
svc_enable() {
  if (( ! DRY_RUN )) && ! command -v systemctl >/dev/null 2>&1; then
    SVC_MANUAL+=("$@"); return 0                 # signalés une seule fois dans le bilan
  fi
  if (( DRY_RUN )) || systemd_running; then run systemctl enable --now "$@"
  else run systemctl enable "$@" && SVC_DEFERRED+=("$@"); fi
}
svc_disable() {
  if (( DRY_RUN )) || systemd_running; then run systemctl disable --now "$@"
  else run systemctl disable "$@"; fi
}
# svc_start UNITÉ... : services « statiques », à démarrer seulement.
svc_start() {
  local u
  if (( DRY_RUN )) || systemd_running; then for u in "$@"; do try systemctl start "$u"; done; fi
  return 0
}
# fw_init : firewall-cmd si firewalld tourne, firewall-offline-cmd s'il est arrêté.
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
# fw_open LIBELLÉ SERVICE|PORT/PROTO : ouvre l'accès, limité à ADMIN_SOURCE s'il est défini.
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
fw_apply() {
  if (( FW_CHANGED && FW_LIVE )); then run firewall-cmd --reload; fi
  FW_CHANGED=0
}

# =========================== 5. RÉSEAU ET PROXY ==============================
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
cfg_escape() {          # valeur entre guillemets pour « curl -K » ; un retour à la ligne y ajouterait une option
  local s=${1//\\/\\\\}
  s=${s//\"/\\\"}; s=${s//$'\n'/\\n}; printf '%s' "${s//$'\r'/\\r}"
}
norm_proxy() { local u=$1; [[ $u == *://* ]] || u="http://$u"; printf '%s' "${u%/}"; }
proxy_hostport() { local h=${PROXY_URL#*://}; printf '%s' "${h%/}"; }
# http_code URL [PROXY] : code HTTP obtenu (000 si injoignable) ; identifiants par
# l'entrée de curl, pas par ps.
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
net_test() { local c; c=$(http_code "$TEST_URL" "$1"); [[ $c == [23]* ]]; }      # accès Internet ?
# saved_proxy : proxy enregistré dans /etc/sysconfig/proxy (vide si aucun).
saved_proxy() {
  local f=/etc/sysconfig/proxy
  grep -qs '^PROXY_ENABLED="yes"' "$f" || return 0
  sed -n 's/^HTTPS\?_PROXY="\(.\{1,\}\)"$/\1/p' "$f" | head -n 1
}
hide_cred() {
  local s=""
  [[ $1 == *@* ]] || { printf '%s' "$1"; return; }
  [[ $1 == *://* ]] && s="${1%%://*}://"
  printf '%s***@%s' "$s" "${1##*@}"
}
suggest_proxy() {
  local p=${https_proxy:-${HTTPS_PROXY:-${http_proxy:-${HTTP_PROXY:-}}}}
  [[ -n $p ]] || p=$(saved_proxy)
  p=${p:-$DEFAULT_PROXY}
  [[ $p == *@* ]] && p="${p%%://*}://${p##*@}"     # retire d'éventuels identifiants
  printf '%s' "$p"
}

# ======================== 6. VALIDATION DES SAISIES ==========================
valid_proxy() {
  local re='^(https?://)?([A-Za-z0-9._-]+|\[[0-9A-Fa-f:]+\]):[0-9]{1,5}/?$'
  [[ -z $1 || $1 =~ $re ]] && return 0
  echo "  Format attendu : hôte:port ou http://hôte:port (ex. proxy.exemple.local:8080)"; return 1
}
valid_cidr() {
  local o='(25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])' re4 re6
  re4="^($o\\.){3}$o(/([0-9]|[12][0-9]|3[0-2]))?\$"
  re6='^[0-9A-Fa-f:]+(/([0-9]{1,2}|1[01][0-9]|12[0-8]))?$'
  [[ -z $1 || $1 =~ $re4 ]] && return 0
  [[ $1 == *:* && $1 =~ $re6 ]] && return 0
  echo "  Format attendu : 192.168.1.0/24 (vide = pas de restriction)"; return 1
}
valid_num()     { [[ -z $1 || $1 =~ ^[0-9]{1,3}$ ]] || { echo "  Format attendu : un nombre (ex. 17)"; return 1; }; }
valid_numlist() { [[ -z $1 || $1 =~ ^[0-9]{1,2}(,[0-9]{1,2})*$ ]] || { echo "  Format attendu : 17,21"; return 1; }; }
valid_pylist()  { [[ -z $1 || $1 =~ ^3\.[0-9]{1,2}(,3\.[0-9]{1,2})*$ ]] || { echo "  Format attendu : 3.11,3.12"; return 1; }; }
valid_time()    { [[ -z $1 || $1 =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] || { echo "  Format attendu : HH:MM (ex. 03:30)"; return 1; }; }
valid_noproxy() {
  local re='^[][A-Za-z0-9.*:/_-]+(,[][A-Za-z0-9.*:/_-]+)*$'
  [[ -z $1 || $1 =~ $re ]] && return 0
  echo "  Format attendu : localhost,127.0.0.1,.exemple.local,10.0.0.0/8"; return 1
}
valid_list() {   # liste séparée par des virgules : paquets, groupes, identifiants Flatpak
  local re='^[A-Za-z0-9^@][A-Za-z0-9_.+:*~@-]*(,[A-Za-z0-9^@][A-Za-z0-9_.+:*~@-]*)*$'
  [[ -z $1 || $1 =~ $re ]] || { echo "  Format attendu : noms séparés par des virgules (ex. nginx,git-2.43*)"; return 1; }
}
valid_url() {
  local re='^https?://[^][:space:]'"'"'"\\[]+$'
  [[ -z $1 || $1 =~ $re ]] && return 0
  echo "  Format attendu : http://... (« - » = aucun)"; return 1
}
valid_pkgs() {   # paquets, version possible : nginx,git=2.51*
  [[ -z $1 || $1 =~ ^[A-Za-z0-9][A-Za-z0-9.+_:~*=-]*(,\ *[A-Za-z0-9][A-Za-z0-9.+_:~*=-]*)*$ ]] || { echo "  Format attendu : nginx,git=2.51*"; return 1; }
}

# ===================== 7. QUESTIONS DE L'ASSISTANT ==========================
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
yn() { if [[ $1 == 1 ]]; then echo oui; else echo non; fi; }
profile_label() { case $1 in desktop) echo "poste de travail" ;; server) echo "serveur" ;; *) echo "$1" ;; esac; }
fw_label() { case $1 in no) echo "aucune action" ;; check) echo "lister sans appliquer" ;; apply) echo "appliquer" ;; *) echo "$1" ;; esac; }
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
    full)     if [[ $FAMILY == tumbleweed ]]; then echo "complète (zypper dup)"; else echo "complète (zypper update)"; fi ;;
    patch)    echo "correctifs publiés (zypper patch)" ;;
    security) echo "correctifs de sécurité seulement" ;;
    none)     echo "aucune" ;;
    *)        echo "$1" ;;
  esac
}
phase_label() {
  case $PHASE in
    general) echo "support général jusqu'au $PHASE_END" ;;
    ltss)    echo "LTSS (abonnement) jusqu'au $PHASE_END" ;;
    core)    echo "LTSS Core (abonnement) jusqu'au $PHASE_END" ;;
    rolling) echo "publication continue" ;;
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
      --persist-proxy      Proxy permanent (/etc/sysconfig/proxy)
      --pac URL            Fichier PAC pour l'interface graphique (GNOME, KDE)
Système
      --profile P          desktop | server | auto (auto = selon graphical.target)
      --firmware MODE      no | check | apply   (défaut : no)
      --guest-tools MODE   auto | no : outils de l'hyperviseur détecté (défaut : auto)
      --firewall MODE      keep (défaut : règles ajoutées si firewalld est installé) |
                           enable (installe et active firewalld, SSH autorisé d'abord)
      --reboot / --no-reboot   Redémarrer ou non si nécessaire à la fin
Mises à jour
      --upgrade MODE       full (défaut : zypper update, ou dup sur Tumbleweed) | patch
                           (correctifs publiés) | security | none ; --no-upgrade = none
      --upgrade-exclude LISTE   Paquets tenus à l'écart de cette mise à jour, ex. kernel-*
      --auto-updates MODE  Ensuite, chaque jour (minuteur systemd) : check | download |
                           security | all | no (désactive) ; défaut : inchangées
      --auto-security      = --auto-updates security ; --no-auto-updates = no
      --auto-reboot MODE   never (défaut) | when-needed
      --auto-time HH:MM    Heure (défaut : 06:00)
Dépôts et logiciels
      --no-modules         SLE : sans Package Hub ni modules complémentaires
      --no-microsoft  --no-multimedia  --no-flatpak  --no-cockpit
      --admin-source CIDR  Consoles web (Cockpit 9090, Netdata 19999, Grafana 3000)
                           accessibles depuis ce réseau seulement
      --apps LISTE         Applications, séparées par des virgules (ignorées si non applicables) :
$(printf '%s\n' "${APP_KEYS[@]}" | paste -sd' ' | fold -s -w 52 | sed 's/^/                             /')
      --no-apps            Aucune application complémentaire
      --flatpaks LISTE     Applications Flathub (alias : slack zoom signal bitwarden...)
Groupes et versions
      --groups LISTE       development, virtualization, security, server-tools
      --nodejs N           Node.js (ex. 22)           --postgresql N   PostgreSQL (ex. 17)
      --java LISTE         ex. 17,21                  --python LISTE   ex. 3.12
      --packages LISTE     Paquets supplémentaires, version possible (nginx,git=2.51*)
      --lock LISTE         Paquets à figer (zypper addlock) ; --hold, --versionlock : alias
  -h, --help

SUSE Linux Enterprise : enregistrer d'abord la machine (SUSEConnect -r CODE, ou RMT).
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
      --no-modules)      MODULES=0 ;;
      --no-microsoft)    ENABLE_MICROSOFT=0 ;;
      --no-multimedia)   ENABLE_MULTIMEDIA=0 ;;
      --no-flatpak)      ENABLE_FLATPAK=0 ;;
      --no-cockpit)      ENABLE_COCKPIT=0 ;;
      --apps)            need_arg "$@"; APPS=${2// /}; shift ;;
      --no-apps)         APPS="" ;;
      --flatpaks)        need_arg "$@"; FLATPAKS=${2// /}; shift ;;
      --groups)          need_arg "$@"; PKG_GROUPS=${2// /}; shift ;;
      --nodejs)          need_arg "$@"; NODE_VER=$2; shift ;;
      --postgresql)      need_arg "$@"; PG_VER=$2; shift ;;
      --java)            need_arg "$@"; JAVA_VERS=${2// /}; shift ;;
      --python)          need_arg "$@"; PYTHON_VERS=${2// /}; shift ;;
      --packages)        need_arg "$@"; USER_PKGS=${2// /}; shift ;;
      --lock|--hold|--versionlock) need_arg "$@"; LOCK_PKGS=${2// /}; shift ;;
      -h|--help)         usage; exit 0 ;;
      *)                 usage >&2; die "Option inconnue : $1" ;;
    esac
    shift
  done
  local o name fn vals
  # réglages à valeurs fixes
  for o in "PROFILE:auto desktop server" "FIRMWARE:no check apply" "GUEST_TOOLS:auto no" "FIREWALL:keep enable" \
           "UPGRADE_MODE:full patch security none" "AUTO_UPDATES:no check download security all" "AUTO_REBOOT:never when-needed"; do
    name=${o%%:*}; vals=${o#*:}
    is_unset "$name" || [[ -n ${!name} && " $vals " == *" ${!name} "* ]] || die "Valeur invalide pour $name : ${!name} (valeurs : $vals)"
  done
  if ! is_unset PROXY_URL && [[ -n $PROXY_URL ]]; then valid_proxy "$PROXY_URL" >/dev/null || die "Proxy invalide : $(hide_cred "$PROXY_URL") (hôte:port, sans identifiant : voir --proxy-user)"; fi
  for o in "ADMIN_SOURCE:valid_cidr" "PAC_URL:valid_url" "NO_PROXY_LIST:valid_noproxy" "NODE_VER:valid_num" \
           "PG_VER:valid_num" "JAVA_VERS:valid_numlist" "PYTHON_VERS:valid_pylist" \
           "PKG_GROUPS:valid_list" "FLATPAKS:valid_list" "USER_PKGS:valid_pkgs" "LOCK_PKGS:valid_list" \
           "UPGRADE_EXCLUDE:valid_list" "AUTO_TIME:valid_time"; do
    name=${o%%:*}; fn=${o#*:}
    is_unset "$name" || "$fn" "${!name}" >/dev/null || die "Valeur invalide pour $name : ${!name}"
  done
  local a
  if ! is_unset APPS; then
    for a in ${APPS//,/ }; do [[ " ${APP_KEYS[*]} " == *" $a "* ]] || die "Application inconnue : $a (valeurs : ${APP_KEYS[*]})"; done
  fi
  if ! is_unset PKG_GROUPS; then
    for a in ${PKG_GROUPS//,/ }; do [[ -n $(group_pkgs "$a") ]] || die "Groupe inconnu : $a (development, virtualization, security, server-tools)"; done
  fi
}

# ================= 9. DÉTECTION DU SYSTÈME ET DE SON SUPPORT =================
# osr_get CLÉ : valeur dans os-release ; le fichier est lu, jamais exécuté.
osr_get() {
  local line v=""
  while IFS= read -r line || [[ -n $line ]]; do
    [[ $line == "$1="* ]] && v=${line#*=}
  done < "$OS_RELEASE"
  v=${v%$'\r'}
  if [[ $v == \"*\" || $v == \'*\' ]]; then v=${v:1:${#v}-2}; fi
  printf '%s' "$v"
}
# support_info FAMILLE VERSION : « fin_générale fin_LTSS fin_LTSS_Core » (- = aucune).
# Sources (12/2026) : suse.com/lifecycle, en.opensuse.org/Lifetime (Leap : 24 mois par
# version). A compléter à chaque nouvelle version.
support_info() {
  case "$1 $2" in
    "sle 15.4")  echo "2023-12-31 2026-12-31 -" ;;
    "sle 15.5")  echo "2024-12-31 2027-12-31 -" ;;
    "sle 15.6")  echo "2025-12-31 2028-12-31 -" ;;
    "sle 15.7")  echo "2031-07-31 2034-07-31 2037-12-31" ;;
    "sle 16.0")  echo "2027-11-30 2030-11-30 -" ;;
    "sle 16.1")  echo "2028-11-30 2031-11-30 -" ;;
    "leap 16.0") echo "2027-10-31 - -" ;;
    "leap 16.1") echo "2028-11-30 - -" ;;
  esac
}
# detect_system : FAMILY (sle | leap | tumbleweed), VERSION_ID, VER (1507, 1600 ;
# 9999 pour Tumbleweed), PHASE de support, ARCH, profil, virtualisation.
detect_system() {
  [[ -r $OS_RELEASE ]] || die "$OS_RELEASE introuvable : distribution non reconnue."
  local id like today gen ltss core opts m o
  id=$(osr_get ID); like=" $(osr_get ID_LIKE) "; VERSION_ID=$(osr_get VERSION_ID)
  id=${id,,}; OS_ID=${id:-inconnu}; OS_NAME=$(osr_get PRETTY_NAME); OS_NAME=${OS_NAME:-$OS_ID}
  ARCH=$(uname -m)
  case $OS_ID in
    sles|sled|sles_sap|sle_hpc|sle-bci) FAMILY=sle ;;
    opensuse-leap)       FAMILY=leap ;;
    opensuse-tumbleweed|opensuse-slowroll) FAMILY=tumbleweed ;;
    *micro*|*aeon*|*kalpa*) die "$OS_NAME est un système immuable (transactional-update) : non pris en charge." ;;
    *) if [[ $like == *" rhel "* || $like == *" fedora "* || $OS_ID == fedora || $OS_ID == rhel ]]; then die "$OS_NAME : famille Red Hat, utiliser ConfigEL.sh."
       elif [[ $OS_ID == debian || $like == *" debian "* || $like == *" ubuntu "* ]]; then die "$OS_NAME : système à paquets deb, utiliser ConfigDEB.sh."
       else die "Distribution non prise en charge : $OS_NAME (ni SUSE Linux Enterprise, ni openSUSE)."; fi ;;
  esac
  # Mode immuable de Leap 16.1 / SLE 16.1 : annoncé par VARIANT_ID, ou racine en lecture seule
  [[ $(osr_get VARIANT_ID) == *transactional* ]] && die "$OS_NAME en mode immuable (transactional-update) : non pris en charge."
  opts=${ROOT_OPTS-}
  if [[ -z ${ROOT_OPTS+x} ]]; then         # sans awk, absent des systèmes minimaux
    while read -r _ m _ o _; do [[ $m == / ]] && opts=$o; done < /proc/mounts
  fi
  [[ ,$opts, == *,ro,* ]] && die "$OS_NAME : racine en lecture seule (mode immuable, transactional-update) : non pris en charge."
  if [[ $FAMILY == tumbleweed ]]; then
    VER=9999; PHASE=rolling; REL="openSUSE Tumbleweed"
  else
    read -r gen ltss core <<<"$(support_info "$FAMILY" "$VERSION_ID")"
    [[ -n $gen ]] || die "$OS_NAME : version sans aucun support ou pas encore répertoriée."
    VER=$(( ${VERSION_ID%%.*} * 100 + ${VERSION_ID#*.} ))
    if [[ $FAMILY == sle ]]; then REL="SLE $VERSION_ID"; else REL="Leap $VERSION_ID"; fi
    today=${TODAY:-$(date +%F)}
    if [[ ! $today > $gen ]]; then PHASE=general; PHASE_END=$gen
    elif [[ $ltss != - && ! $today > $ltss ]]; then PHASE=ltss; PHASE_END=$ltss
    elif [[ $core != - && ! $today > $core ]]; then PHASE=core; PHASE_END=$core
    else die "$OS_NAME n'a plus aucun support, même par abonnement : migrer vers une version maintenue."; fi
  fi
  if [[ $FAMILY == sle ]]; then
    [[ -s ${SCC_FILE:-/etc/zypp/credentials.d/SCCcredentials} ]] && REGISTERED=1
    [[ $PHASE == general ]] || note "$OS_NAME ne reçoit de correctifs qu'avec l'abonnement LTSS (SUSEConnect -p SLES-LTSS/$VERSION_ID/$ARCH -r CODE) ; sinon, passer au SP7."
  fi
  DETECTED_PROFILE=server
  [[ $(systemctl get-default 2>/dev/null) == graphical.target ]] && DETECTED_PROFILE=desktop
  [[ $PROFILE == auto ]] && PROFILE=$DETECTED_PROFILE
  detect_virt
  return 0
}
# detect_virt : HYPERVISOR, IS_VM et IS_CONTAINER.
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

# ======================== 10. ASSISTANT INTERACTIF ===========================
# Sept étapes ; seuls les réglages encore « __unset__ » sont demandés.
title() { printf '\n%s== %s ==%s\n' "$BOLD" "$*" "$NORM"; }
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
    is_unset PERSIST_PROXY && ask_yn PERSIST_PROXY "Rendre le proxy permanent (/etc/sysconfig/proxy) ?" n
  fi
  if [[ $PROFILE == desktop ]] && is_unset PAC_URL; then
    ask_text PAC_URL "URL d'un fichier PAC pour GNOME / KDE (vide = ne rien changer)" "$DEFAULT_PAC" valid_url
  fi
}
wizard_support() {
  echo "  $OS_NAME : $(phase_label)."
  if [[ $FAMILY == sle ]] && (( ! REGISTERED )); then
    echo "  Machine non enregistrée : aucune mise à jour possible (SUSEConnect -r CODE, avant ou après ce script)."
  fi
  return 0
}
wizard_firmware() {
  if ! is_unset FIRMWARE; then echo "  Fixé par option : $(fw_label "$FIRMWARE")"; return; fi
  if (( IS_VM || IS_CONTAINER )); then echo "  Machine virtuelle ou conteneur : pas de firmware à mettre à jour."; FIRMWARE=no; return; fi
  echo "  fwupd met à jour BIOS/UEFI, SSD, stations d'accueil... depuis le service LVFS."
  ask_menu FIRMWARE "Mises à jour firmware :" 1 \
    "no|Ne rien faire" \
    "check|Lister les mises à jour disponibles, sans les appliquer" \
    "apply|Appliquer les mises à jour (redémarrage probable)"
}
wizard_guest() {
  (( IS_VM && ! IS_CONTAINER )) || return 0
  if ! is_unset GUEST_TOOLS; then echo "  Outils invité fixés par option : $GUEST_TOOLS"; return; fi
  local yes
  echo "  Machine virtuelle : $(guest_label)."
  ask_yn yes "Installer et activer ces outils d'intégration (arrêt propre, IP, horloge, presse-papiers) ?" o
  if (( yes )); then GUEST_TOOLS=auto; else GUEST_TOOLS=no; fi
}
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
wizard_apps() {
  local k items=() extra
  if ! is_unset APPS; then echo "  Applications fixées par option : ${APPS:-aucune}"
  else
    for k in "${APP_KEYS[@]}"; do app_ok "$k" && items+=("$k|$(app_label "$k")"); done
    pick_multi APPS "Applications et dépôts complémentaires" "${items[@]}"
  fi
  [[ $PROFILE == desktop && $ENABLE_FLATPAK != 0 ]] || return 0
  if ! is_unset FLATPAKS; then echo "  Flatpak fixés par option : ${FLATPAKS:-aucun}"; return; fi
  echo
  pick_multi FLATPAKS "Applications Flatpak (Flathub)" "${FLATPAK_CATALOG[@]}"
  ask_text extra "Autres identifiants Flathub (ex. org.gimp.GIMP)" "" valid_list
  [[ -n $extra ]] && FLATPAKS+="${FLATPAKS:+,}${extra// /}"
  return 0
}
wizard_groups() {
  if ! is_unset PKG_GROUPS; then echo "  Groupes fixés par option : ${PKG_GROUPS:-aucun}"
  else
    pick_multi PKG_GROUPS "Groupes de paquets" "development|Développement (gcc, make, git, cmake...)" \
      "virtualization|Virtualisation KVM (libvirt)" "security|Sécurité (lynis, AIDE, ClamAV, audit...)" \
      "server-tools|Outils serveur (nginx, rsync, tmux...)"
  fi
  local want=0
  echo
  ask_yn want "Choisir des versions précises (Node.js, PostgreSQL, Java, Python, verrouillage...) ?" n
  (( want )) || return 0
  echo "  Entrée = garder la version de la distribution."
  is_unset NODE_VER    && ask_text NODE_VER "Node.js, version majeure (ex. 22, 24)" "" valid_num
  is_unset PG_VER      && ask_text PG_VER "PostgreSQL (ex. 16, 17)" "" valid_num
  is_unset JAVA_VERS   && ask_text JAVA_VERS "Java (ex. 17,21)" "" valid_numlist
  is_unset PYTHON_VERS && ask_text PYTHON_VERS "Python supplémentaires (ex. 3.12)" "" valid_pylist
  is_unset USER_PKGS   && ask_text USER_PKGS "Autres paquets, version possible (ex. nginx,git=2.51*)" "" valid_pkgs
  is_unset LOCK_PKGS   && ask_text LOCK_PKGS "Paquets à figer (ex. nginx,kernel-default)" "" valid_list
  return 0
}
wizard_updates() {
  if is_unset UPGRADE_MODE; then
    ask_menu UPGRADE_MODE "Mise à jour du système pendant la configuration :" 1 "full|Complète : tous les paquets (recommandé)" \
      "patch|Correctifs publiés par SUSE (zypper patch)" "security|Correctifs de sécurité seulement" "none|Aucune"
  fi
  if [[ $UPGRADE_MODE != none ]] && is_unset UPGRADE_EXCLUDE; then
    ask_text UPGRADE_EXCLUDE "Paquets à tenir à l'écart de cette mise à jour (ex. kernel-*, Entrée = aucun)" "" valid_list
  fi
  if is_unset AUTO_UPDATES; then
    local cur=()
    auto_active && cur=("keep|Déjà actives : ne rien changer")
    ask_menu AUTO_UPDATES "Mises à jour automatiques ensuite, chaque jour :" 1 "${cur[@]}" "no|Aucune" \
      "check|Vérifier et signaler seulement" "download|Télécharger sans installer" \
      "security|Installer les correctifs de sécurité" "all|Installer toutes les mises à jour"
  fi
  if [[ $AUTO_UPDATES == security || $AUTO_UPDATES == all ]] && is_unset AUTO_REBOOT; then
    ask_menu AUTO_REBOOT "Redémarrage après une mise à jour automatique :" 1 "never|Jamais" "when-needed|Si nécessaire (noyau, glibc...)"
  fi
  if [[ $AUTO_UPDATES != no && $AUTO_UPDATES != keep ]] && is_unset AUTO_TIME; then
    ask_text AUTO_TIME "Heure (HH:MM)" "06:00" valid_time
  fi
  return 0
}
wizard_options() {
  local custom
  echo "  Par défaut : $( [[ $FAMILY == sle ]] && echo 'Package Hub et modules, ')dépôt Microsoft, Cockpit$( [[ $PROFILE == desktop ]] && echo ', codecs, Flathub') ;"
  echo "  pare-feu firewalld laissé dans son état."
  ask_yn custom "Personnaliser ces choix ?" n
  (( custom )) || return 0
  [[ $FAMILY == sle ]] && is_unset MODULES && ask_yn MODULES "Package Hub et modules complémentaires ?" o
  is_unset ENABLE_MICROSOFT && ask_yn ENABLE_MICROSOFT "Dépôt Microsoft (PowerShell, .NET) ?" o
  if [[ $PROFILE == desktop ]]; then
    [[ $FAMILY != sle ]] && is_unset ENABLE_MULTIMEDIA && ask_yn ENABLE_MULTIMEDIA "Codecs multimédia (dépôt Packman) ?" o
    [[ -n $FLATPAKS && $FLATPAKS != "$U" ]] && ENABLE_FLATPAK=1
    is_unset ENABLE_FLATPAK && ask_yn ENABLE_FLATPAK "Flatpak + Flathub ?" o
  fi
  is_unset ENABLE_COCKPIT && ask_yn ENABLE_COCKPIT "Cockpit (administration web, port 9090) ?" o
  if is_unset FIREWALL; then
    ask_menu FIREWALL "Pare-feu firewalld :" 1 "keep|Le laisser dans son état (ports ajoutés à ses règles)" "enable|L'installer et l'activer (SSH autorisé d'abord)"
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
  for o in "NO_PROXY_LIST:$DEFAULT_NO_PROXY" PERSIST_PROXY:0 PAC_URL: FIRMWARE:no GUEST_TOOLS:auto MODULES:1 \
           ENABLE_MICROSOFT:1 "ENABLE_MULTIMEDIA:$d" "ENABLE_FLATPAK:$d" ENABLE_COCKPIT:1 FIREWALL:keep ADMIN_SOURCE: \
           UPGRADE_MODE:full UPGRADE_EXCLUDE: AUTO_REBOOT:never AUTO_TIME: APPS: PKG_GROUPS: FLATPAKS: NODE_VER: \
           PG_VER: JAVA_VERS: PYTHON_VERS: USER_PKGS: LOCK_PKGS:; do
    is_unset "${o%%:*}" && printf -v "${o%%:*}" '%s' "${o#*:}"
  done
  if (( IS_VM || IS_CONTAINER )) && [[ $FIRMWARE != no ]]; then note "Machine virtuelle ou conteneur : firmware ignoré."; FIRMWARE=no; fi
  (( IS_VM && ! IS_CONTAINER )) || GUEST_TOOLS=no
  [[ -n $FLATPAKS ]] && ENABLE_FLATPAK=1
  if [[ $FAMILY == sle ]]; then ENABLE_MULTIMEDIA=0; else MODULES=0; fi     # Packman : openSUSE seulement
  if [[ $FAMILY == tumbleweed && ( $UPGRADE_MODE == patch || $UPGRADE_MODE == security ) ]]; then
    note "Tumbleweed ne se met à jour qu'en entier : --upgrade $UPGRADE_MODE remplacé par full."; UPGRADE_MODE=full
  fi
  if is_unset AUTO_UPDATES; then AUTO_UPDATES=no; auto_active && AUTO_UPDATES=keep; fi
  if [[ $FAMILY == tumbleweed && $AUTO_UPDATES == security ]]; then
    note "Tumbleweed ne publie pas de correctifs séparés : mises à jour automatiques limitées au téléchargement."; AUTO_UPDATES=download
  fi
  if [[ $AUTO_UPDATES == no || $AUTO_UPDATES == keep ]]; then
    [[ $AUTO_REBOOT == never && -z $AUTO_TIME ]] || note "--auto-reboot et --auto-time ignorés : préciser aussi --auto-updates."
    AUTO_REBOOT=never; AUTO_TIME=""
  elif [[ $AUTO_REBOOT != never && $AUTO_UPDATES != security && $AUTO_UPDATES != all ]]; then
    note "--auto-reboot ignoré : rien n'est installé automatiquement en mode « $AUTO_UPDATES »."; AUTO_REBOOT=never
  fi
  if is_unset REBOOT; then if (( INTERACTIVE )); then REBOOT=ask; else REBOOT=no; fi; fi
  return 0
}
recap() {
  local n auto
  row() { local w; w=$(printf %s "$1" | LC_ALL=C tr -d '\200-\277' | wc -c)
          printf '  %s%*s %s\n' "$1" $(( 24 - w )) "" "$2"; }
  row "Système" "$OS_NAME ($REL, $ARCH, zypper)$( (( IS_VM )) && echo ", VM ${HYPERVISOR}")$( (( IS_CONTAINER )) && echo ', conteneur')"
  row "Support" "$(phase_label)"
  [[ $FAMILY == sle ]] && row "Enregistrement SUSE" "$( (( REGISTERED )) && echo oui || echo non) ; Package Hub et modules : $(yn "$MODULES")"
  row "Profil" "$(profile_label "$PROFILE")"
  row "Proxy" "${PROXY_URL:-aucun}${PROXY_USER:+ (identifiant : $PROXY_USER)}${PROXY_SRC:+ [$PROXY_SRC]}"
  [[ -n $PROXY_URL ]] && row "  sans proxy | permanent" "$NO_PROXY_LIST | $(yn "$PERSIST_PROXY")"
  [[ -n $PAC_URL ]] && row "Proxy PAC (graphique)" "$PAC_URL"
  row "Firmware" "$(fw_label "$FIRMWARE")"
  (( IS_VM && ! IS_CONTAINER )) && row "Outils invité" "$( [[ $GUEST_TOOLS == auto ]] && guest_label || echo non)"
  row "Dépôt Microsoft" "$(yn "$ENABLE_MICROSOFT")"
  [[ $PROFILE == desktop ]] && row "Codecs | Flatpak" "$(yn "$ENABLE_MULTIMEDIA") | $(yn "$ENABLE_FLATPAK")"
  row "Cockpit" "$(yn "$ENABLE_COCKPIT")"
  row "Pare-feu firewalld" "$( [[ $FIREWALL == enable ]] && echo 'installé et activé' || echo 'état inchangé') ; consoles : ${ADMIN_SOURCE:-toutes les adresses}"
  row "Applications" "${APPS:-aucune}"
  [[ -n $FLATPAKS ]] && row "Flatpak (Flathub)" "$FLATPAKS"
  row "Groupes de paquets" "${PKG_GROUPS:-aucun}"
  row "Versions" "$(versions_summary)"
  row "Mise à jour maintenant" "$(upgrade_label "$UPGRADE_MODE")${UPGRADE_EXCLUDE:+ (sauf $UPGRADE_EXCLUDE)}"
  auto=$(auto_label "$AUTO_UPDATES")
  if [[ $AUTO_UPDATES != no && $AUTO_UPDATES != keep ]]; then
    auto+=", ${AUTO_TIME:-06:00}"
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
  printf '\n%sConfigSUSE %s%s : %s (%s, %s)\n' "$BOLD" "$SCRIPT_VERSION" "$NORM" "$OS_NAME" "$REL" "$ARCH"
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
  LOG_FILE="$LOG_DIR/configsuse-$(printf '%(%Y%m%d-%H%M%S)T' -1).log"
  { printf 'ConfigSUSE %s - %(%F %T)T\n' "$SCRIPT_VERSION" -1; (( INTERACTIVE )) && recap; } > "$LOG_FILE"
  chmod 600 "$LOG_FILE"
  exec > >(tee -a "$LOG_FILE") 2>&1
  info "Journal : $LOG_FILE"
}

# ===================== 11. APPLICATIONS COMPLÉMENTAIRES ======================
# Ajouter une application : clé dans APP_KEYS, app_label, app_ok et app_<clé>.
has_app() { [[ ,$APPS, == *",$1,"* ]]; }                       # has_app CLÉ : application choisie
app_label() {
  case $1 in
    chrome)    echo "Google Chrome" ;;
    edge)      echo "Microsoft Edge" ;;
    brave)     echo "Brave (navigateur)" ;;
    vscode)    echo "Visual Studio Code" ;;
    office)    echo "Bureautique : LibreOffice (FR) + Thunderbird" ;;
    remmina)   echo "Remmina (bureau à distance RDP / VNC)" ;;
    vlc)       echo "VLC (lecteur multimédia)" ;;
    keepassxc) echo "KeePassXC (gestionnaire de mots de passe)" ;;
    nvidia)    echo "Pilote NVIDIA (carte détectée)" ;;
    podman)    echo "Outils conteneurs Podman (buildah, skopeo, podman-compose)" ;;
    docker)    echo "Docker (paquets SUSE)" ;;
    grafana)   echo "Grafana (dépôt officiel, port 3000)" ;;
    netdata)   echo "Netdata (supervision temps réel, dépôt officiel, port 19999)" ;;
    gh)        echo "GitHub CLI (gh)" ;;
    admin)     echo "Outils d'administration (vim, tmux, htop, git, tcpdump...)" ;;
    reseau)    echo "Outils réseau (nmap, wireshark, mtr, iperf3...)" ;;
    fail2ban)  echo "Fail2ban (blocage des attaques SSH)" ;;
    *)         echo "$1" ;;
  esac
}
app_ok() {
  local desk=0 x64=0 x64arm=0
  [[ $PROFILE == desktop ]] && desk=1
  [[ $ARCH == x86_64 ]] && x64=1
  [[ $ARCH == x86_64 || $ARCH == aarch64 ]] && x64arm=1
  case $1 in
    chrome|edge)  (( desk && x64 )) ;;
    brave|vscode) (( desk && x64arm )) ;;
    office|remmina|vlc|keepassxc) (( desk )) ;;
    nvidia)       (( desk && x64arm )) && [[ $FAMILY != sle ]] && has_gpu 0x10de ;;
    grafana|netdata|gh) (( x64arm )) ;;
    podman|docker|admin|reseau|fail2ban) return 0 ;;
    *) return 1 ;;
  esac
}
app_chrome() {
  installed google-chrome-stable && { info "Déjà présent : Google Chrome"; return 0; }
  add_repo google-chrome https://dl.google.com/linux/chrome/rpm/stable/x86_64 https://dl.google.com/linux/linux_signing_key.pub &&
    pkg_install google-chrome-stable
}
app_edge() {
  installed microsoft-edge-stable && { info "Déjà présent : Microsoft Edge"; return 0; }
  add_repo microsoft-edge https://packages.microsoft.com/yumrepos/edge "$MS_KEY" && pkg_install microsoft-edge-stable
}
app_vscode() {
  installed code && { info "Déjà présent : Visual Studio Code"; return 0; }
  add_repo vscode https://packages.microsoft.com/yumrepos/vscode "$MS_KEY" && pkg_install code
}
app_brave() {
  add_repo brave-browser "https://brave-browser-rpm-release.s3.brave.com/$ARCH" https://brave-browser-rpm-release.s3.brave.com/brave-core.asc &&
    pkg_install brave-browser
}
app_office()    { pkg_install libreoffice libreoffice-writer libreoffice-calc libreoffice-impress libreoffice-l10n-fr MozillaThunderbird MozillaThunderbird-translations-common; }
app_remmina()   { pkg_install remmina remmina-plugin-rdp remmina-plugin-vnc remmina-plugin-secret; }
app_vlc()       { pkg_install vlc; }
app_keepassxc() { pkg_install keepassxc; }
# Pilote NVIDIA : dépôt de NVIDIA pour openSUSE, fourni par le paquet openSUSE-repos-*-NVIDIA.
app_nvidia() {
  local p=openSUSE-repos-Leap-NVIDIA; [[ $FAMILY == tumbleweed ]] && p=openSUSE-repos-Tumbleweed-NVIDIA
  if pkg_install "$p"; then
    note "NVIDIA : dépôt ajouté ; choisir le pilote adapté à la carte avec zypper install-new-recommends --repo NVIDIA, puis redémarrer (Secure Boot : clé à enrôler)."
  fi
}
app_podman() {
  local p=(podman buildah skopeo podman-compose)
  [[ $ENABLE_COCKPIT == 1 ]] && p+=(cockpit-podman)
  pkg_install "${p[@]}"
}
app_docker() {
  pkg_install docker docker-buildx docker-compose
  if (( DRY_RUN )) || installed docker; then
    svc_enable docker
    note "Docker : le groupe docker donne l'équivalent d'un accès root."
  fi
}
app_gh() {
  if (( ! DRY_RUN )) && pm_available gh; then pkg_install gh; return; fi
  add_repo gh-cli https://cli.github.com/packages/rpm https://cli.github.com/packages/githubcli-archive-keyring.asc && pkg_install gh
}
app_grafana() {
  add_repo grafana https://rpm.grafana.com https://rpm.grafana.com/gpg.key || return 0
  if pkg_install grafana; then
    svc_enable grafana-server; fw_open "Grafana (port 3000)" 3000/tcp
    note "Grafana : http://<adresse>:3000, compte admin / admin à changer dès la première connexion."
  fi
}
app_netdata() {
  local d="opensuse/$VERSION_ID"
  [[ $FAMILY == tumbleweed ]] && d=opensuse/tumbleweed
  add_repo netdata "https://repository.netdata.cloud/repos/stable/$d/$ARCH" https://repository.netdata.cloud/netdatabot.gpg.key || return 0
  if pkg_install netdata; then
    svc_enable netdata; fw_open "Netdata (port 19999)" 19999/tcp
    note "Netdata : http://<adresse>:19999, sans authentification$( [[ -n $ADMIN_SOURCE ]] && echo ", réservé à $ADMIN_SOURCE" || echo ' : limiter l'\''accès (--admin-source)')."
  fi
}
app_admin() {
  pkg_install bash-completion vim tmux htop git rsync wget unzip lsof tcpdump bind-utils traceroute chrony
  if (( DRY_RUN )) || installed chrony; then svc_enable chronyd; fi
}
app_reseau() {
  local p=(nmap ncat mtr iperf whois socat wireshark)
  [[ $PROFILE == desktop ]] && p+=(wireshark-ui-qt)
  pkg_install "${p[@]}"
}
# ssh_ports : ports où sshd écoute, et celui de la session en cours.
ssh_ports() {
  { sshd -T 2>/dev/null | sed -n 's/^port //p'; echo "${SSH_CONNECTION##* }"; } | grep -xE '[0-9]{1,5}' | sort -un
}
app_fail2ban() {
  local ports; ports=$(ssh_ports | paste -sd, -)       # sans cela, seul le port 22 serait bloqué
  pkg_install fail2ban
  if (( DRY_RUN )) || installed fail2ban; then
    [[ -f /etc/fail2ban/jail.d/configsuse-sshd.local ]] || write_file /etc/fail2ban/jail.d/configsuse-sshd.local "# Généré par ConfigSUSE.sh
[sshd]
enabled = true
port = ${ports:-ssh}
backend = systemd" 644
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
# group_pkgs GROUPE : paquets et motifs (pattern:) d'un groupe (vide = inconnu).
group_pkgs() {
  case $1 in
    development)    echo "pattern:devel_basis git cmake gdb" ;;
    virtualization) echo "pattern:kvm_server pattern:kvm_tools" ;;
    security)       echo "lynis aide clamav audit" ;;
    server-tools)   echo "nginx rsync tmux logrotate ncdu" ;;
  esac
}
versions_summary() {
  local v=()
  [[ -n $NODE_VER ]]    && v+=("Node.js $NODE_VER")
  [[ -n $PG_VER ]]      && v+=("PostgreSQL $PG_VER")
  [[ -n $JAVA_VERS ]]   && v+=("Java ${JAVA_VERS//,/\/}")
  [[ -n $PYTHON_VERS ]] && v+=("Python ${PYTHON_VERS//,/\/}")
  [[ -n $USER_PKGS ]]   && v+=("paquets $USER_PKGS")
  [[ -n $LOCK_PKGS ]]   && v+=("figés : $LOCK_PKGS")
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
# ver_java : OpenJDK de la distribution ; versions absentes signalées par pkg_install.
ver_java() {
  local v p=()
  for v in ${JAVA_VERS//,/ }; do
    if (( v == 8 )); then p+=(java-1_8_0-openjdk-devel); else p+=("java-$v-openjdk-devel"); fi
  done
  pkg_install "${p[@]}"
  note "Java : choisir la version par défaut avec update-alternatives --config java."
}
ver_python() {          # 3.12 -> python312
  local v p=()
  for v in ${PYTHON_VERS//,/ }; do p+=("python${v/./}" "python${v/./}-pip"); done
  pkg_install "${p[@]}"
}
do_versions() {
  [[ -n $NODE_VER$PG_VER$JAVA_VERS$PYTHON_VERS$USER_PKGS$LOCK_PKGS ]] || return 0
  step "Versions des logiciels"
  local l=()
  [[ -n $NODE_VER ]] && pkg_install "nodejs$NODE_VER" "npm$NODE_VER"
  if [[ -n $PG_VER ]] && pkg_install "postgresql$PG_VER-server" "postgresql$PG_VER"; then
    note "PostgreSQL $PG_VER : la base est créée au premier démarrage (systemctl enable --now postgresql)."
  fi
  [[ -n $JAVA_VERS ]]   && ver_java
  [[ -n $PYTHON_VERS ]] && ver_python
  if [[ -n $USER_PKGS ]]; then IFS=, read -r -a l <<<"$USER_PKGS"; pkg_install "${l[@]}"; fi
  if [[ -n $LOCK_PKGS ]]; then
    IFS=, read -r -a l <<<"$LOCK_PKGS"
    run zyp addlock "${l[@]}" && note "Paquets figés : $LOCK_PKGS (zypper locks / removelock pour les gérer)."
  fi
  return 0
}

# ========================= 13. ÉTAPES D'EXÉCUTION ============================
# do_proxy : proxy pour toutes les commandes (variables d'environnement, que zypper et
# curl suivent). Un ancien proxy de /etc/sysconfig/proxy est signalé.
do_proxy() {
  step "Proxy"
  local eff=$PROXY_URL hp saved k f=/etc/sysconfig/proxy
  saved=$(saved_proxy)
  if [[ -z $PROXY_URL ]]; then
    unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY
    [[ -n $saved ]] && note "Proxy $(hide_cred "$saved") enregistré dans $f : le retirer (PROXY_ENABLED=\"no\") s'il n'existe plus, zypper l'utiliserait."
    info "Aucun proxy."; return 0
  fi
  hp=$(proxy_hostport)
  [[ -n $PROXY_USER ]] && eff="${PROXY_URL%%://*}://$(urlencode "$PROXY_USER"):$(urlencode "$PROXY_PASS")@$hp"
  export http_proxy=$eff https_proxy=$eff HTTP_PROXY=$eff HTTPS_PROXY=$eff
  export no_proxy=$NO_PROXY_LIST NO_PROXY=$NO_PROXY_LIST
  info "Proxy : $PROXY_URL${PROXY_USER:+ (identifiant $PROXY_USER)} | sans proxy : $NO_PROXY_LIST"
  if (( PERSIST_PROXY )) && [[ -n $PROXY_USER ]]; then
    note "Proxy avec identifiant : rien n'est rendu permanent (le mot de passe serait lisible)."
  elif (( PERSIST_PROXY )); then
    if (( ! DRY_RUN )) && [[ ! -f $f ]]; then printf 'PROXY_ENABLED="no"\nHTTP_PROXY=""\nHTTPS_PROXY=""\nNO_PROXY=""\n' > "$f"; fi
    for k in 'PROXY_ENABLED|yes' "HTTP_PROXY|$PROXY_URL" "HTTPS_PROXY|$PROXY_URL" "NO_PROXY|$NO_PROXY_LIST"; do
      run sed -i "s|^${k%%|*}=.*|${k%%|*}=\"${k#*|}\"|" "$f"
    done
  fi
}
do_bootstrap() {
  step "Préparation de zypper"
  if ! (( DRY_RUN )) && [[ $FAMILY == sle ]] && ! zypper --non-interactive repos >/dev/null 2>&1; then
    warn "Aucun dépôt : enregistrer cette machine (SUSEConnect -r CODE), puis relancer le script."
  fi
  run zyp refresh
  installed curl || run zyp install curl
  # Système minimal sans awk : zypper choisirait sinon busybox-gawk pour une dépendance,
  # version réduite qui bloque ensuite l'installation du vrai gawk.
  if ! command -v awk >/dev/null 2>&1; then run zyp install gawk; fi
}
# do_modules (SLE enregistrée) : Package Hub (paquets communautaires validés par SUSE)
# et, sur SLE 15, les modules où se trouvent conteneurs, outils et bureau.
do_modules() {
  (( MODULES )) || return 0
  step "Package Hub et modules SUSE"
  if (( ! REGISTERED )); then note "Machine non enregistrée auprès de SUSE : Package Hub et modules ignorés (SUSEConnect -r CODE)."; return 0; fi
  local m l=()
  if (( VER < 1600 )); then
    l=(sle-module-desktop-applications sle-module-server-applications sle-module-development-tools sle-module-containers sle-module-python3)
  fi
  for m in "${l[@]}" PackageHub; do try SUSEConnect -p "$m/$VERSION_ID/$ARCH"; done
  run zyp refresh
}
do_thirdparty() {
  step "Dépôts tiers"
  local d f="$ZYPP_DIR/microsoft-prod.repo"
  if (( ENABLE_MICROSOFT )); then
    d="opensuse/${VERSION_ID%%.*}"; [[ $FAMILY == sle ]] && d="sles/${VERSION_ID%%.*}"
    if [[ $FAMILY == tumbleweed ]]; then note "Dépôt Microsoft : non publié pour Tumbleweed ; ignoré."
    elif [[ -f $f ]]; then info "Déjà présent : dépôt Microsoft"
    elif (( VER < 1600 )); then add_repo microsoft-prod "https://packages.microsoft.com/$d/prod" "$MS_KEY"
    else add_repo microsoft-prod "https://packages.microsoft.com/$d/prod" "$MS_KEY2"; fi
  fi
  if (( ENABLE_MULTIMEDIA )); then
    d=openSUSE_Tumbleweed; [[ $FAMILY == leap ]] && d=openSUSE_Leap_$VERSION_ID
    add_repo packman "$PACKMAN/$d/Essentials" "$PACKMAN/$d/Essentials/repodata/repomd.xml.key" 90
  fi
  return 0
}
# do_upgrade : exclusions par verrous temporaires. « patch » s'arrête après s'être mis à
# jour lui-même (code 103) : il est alors relancé une fois.
do_upgrade() {
  if [[ $UPGRADE_MODE == none ]]; then info "Mise à jour du système : non demandée (--upgrade none)."; return 0; fi
  step "Mise à jour du système ($(upgrade_label "$UPGRADE_MODE"))"
  local l=() p known cmd
  if [[ -n $UPGRADE_EXCLUDE ]]; then
    IFS=, read -r -a l <<<"$UPGRADE_EXCLUDE"; known=$(zypper --non-interactive locks 2>/dev/null)
    for p in "${l[@]}"; do [[ $known == *"| $p "* ]] || TMP_LOCKS+=("$p"); done
    (( ${#TMP_LOCKS[@]} == 0 )) || run zyp addlock "${TMP_LOCKS[@]}"
  fi
  case $UPGRADE_MODE in
    full)     cmd=(update); [[ $FAMILY == tumbleweed ]] && cmd=(dist-upgrade) ;;
    patch)    cmd=(patch --with-interactive) ;;
    security) cmd=(patch --with-interactive --category security) ;;
  esac
  cmd+=(--auto-agree-with-licenses)
  run zyp "${cmd[@]}"
  [[ $UPGRADE_MODE == full ]] || run zyp "${cmd[@]}"
  release_locks
}
do_packages() {
  step "Installation des paquets"
  local p=("${EXTRA_PKGS[@]}")
  (( ENABLE_COCKPIT ))  && p+=("${COCKPIT_PKGS[@]}")
  [[ $FIRMWARE != no ]] && p+=(fwupd)
  (( ENABLE_FLATPAK ))  && p+=(flatpak)
  [[ $FIREWALL == enable ]] && p+=(firewalld)
  if (( ${#p[@]} )); then pkg_install "${p[@]}"; fi
  if (( ENABLE_MULTIMEDIA )) && { (( DRY_RUN )) || repo_known "$PACKMAN"; }; then
    # Les paquets multimédia déjà présents passent à la version complète de Packman
    try zyp dist-upgrade --from packman --allow-vendor-change --auto-agree-with-licenses
    pkg_install "${MULTIMEDIA_PKGS[@]}"
  fi
  return 0
}
# do_firewall : --firewall enable. SSH est autorisé AVANT l'activation (ports lus dans
# la configuration de sshd), pour ne pas couper une session distante.
do_firewall() {
  [[ $FIREWALL == enable ]] || return 0
  step "Pare-feu firewalld"
  if (( IS_CONTAINER )); then note "Conteneur : pare-feu non activé (celui de l'hôte s'applique)."; return 0; fi
  if (( ! DRY_RUN )) && ! command -v firewall-offline-cmd >/dev/null 2>&1; then warn "firewalld absent : pare-feu non activé."; return 0; fi
  if systemctl is-active -q firewalld 2>/dev/null; then info "firewalld est déjà actif."; return 0; fi
  local port ports=()
  mapfile -t ports < <(ssh_ports)
  (( ${#ports[@]} )) || ports=(22)
  for port in "${ports[@]}"; do run firewall-offline-cmd --add-port="$port/tcp" || { warn "SSH non autorisé : pare-feu laissé inactif."; return 0; }; done
  svc_enable firewalld
}
do_guest_tools() {
  [[ $GUEST_TOOLS == auto ]] || return 0
  step "Outils d'intégration : $(guest_label)"
  local desk=0 p=(); [[ $PROFILE == desktop ]] && desk=1
  case $HYPERVISOR in
    kvm|qemu|bochs) p=(qemu-guest-agent); (( desk )) && p+=(spice-vdagent) ;;
    vmware)    p=(open-vm-tools); (( desk )) && p+=(open-vm-tools-desktop) ;;
    microsoft) p=(hyper-v) ;;
    xen)       p=(xen-tools-domU) ;;
    oracle)    p=(virtualbox-guest-tools) ;;
    parallels) note "Parallels : installer Parallels Tools depuis le menu Actions de Parallels Desktop."; return 0 ;;
    *) info "Aucun outil à ajouter pour cet hyperviseur."; return 0 ;;
  esac
  pkg_install "${p[@]}"
  if (( DRY_RUN )) || installed "${p[0]}"; then
    case ${p[0]} in
      qemu-guest-agent) svc_start qemu-guest-agent ;;
      open-vm-tools)    svc_enable vmtoolsd ;;
    esac
  fi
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
  fw_open "Cockpit (port 9090)" cockpit
  fw_apply
}

auto_active() { systemctl is-enabled -q configsuse-update.timer 2>/dev/null; }
# do_autoupdates : un petit programme (UPDATER) lancé chaque jour par un minuteur systemd.
#   check : signaler | download : télécharger | security : correctifs de sécurité | all : tout
do_autoupdates() {
  local act="" dir=/etc/systemd/system
  case $AUTO_UPDATES in
    keep) info "Mises à jour automatiques déjà actives : inchangées (--no-auto-updates pour les désactiver)."; return 0 ;;
    no)   auto_active || return 0
          step "Mises à jour automatiques : désactivation"; svc_disable configsuse-update.timer; return 0 ;;
    check)    act="patch-check"; [[ $FAMILY == tumbleweed ]] && act="list-updates" ;;
    download) act="update --download-only --auto-agree-with-licenses"; [[ $FAMILY == tumbleweed ]] && act="dist-upgrade --download-only --auto-agree-with-licenses" ;;
    security) act="patch --with-interactive --category security --auto-agree-with-licenses" ;;
    all)      act="update --auto-agree-with-licenses"; [[ $FAMILY == tumbleweed ]] && act="dist-upgrade --auto-agree-with-licenses" ;;
  esac
  step "Mises à jour automatiques : $(auto_label "$AUTO_UPDATES")"
  write_file "$UPDATER" "#!/bin/bash
# Généré par ConfigSUSE.sh : mise à jour quotidienne (configsuse-update.timer).
# Codes 100 à 103 et 106 de zypper : information, pas échec.
z() { zypper --non-interactive \"\$@\"; local rc=\$?; case \$rc in 100|101|102|103|106) return 0 ;; esac; return \$rc; }
z refresh || exit 1
z $act; rc=\$?$( [[ $AUTO_UPDATES == security ]] && printf '\nz %s || rc=$?      # second passage : zypper se met parfois à jour seul au premier' "$act")
$( [[ $AUTO_REBOOT == when-needed ]] && printf '%s\n' 'zypper --non-interactive needs-rebooting >/dev/null 2>&1; [[ $? == 102 ]] && shutdown -r +5 "Mises à jour automatiques : redémarrage"')
exit \$rc" 755 || return 0
  write_file "$dir/configsuse-update.service" "# Généré par ConfigSUSE.sh
[Unit]
Description=Mises à jour automatiques ($AUTO_UPDATES)
Wants=network-online.target
After=network-online.target
[Service]
Type=oneshot
ExecStart=$UPDATER" 644
  write_file "$dir/configsuse-update.timer" "# Généré par ConfigSUSE.sh
[Unit]
Description=Mises à jour automatiques, chaque jour
[Timer]
OnCalendar=*-*-* ${AUTO_TIME:-06:00}:00
Persistent=true$( [[ -z $AUTO_TIME ]] && printf '\nRandomizedDelaySec=1h')
[Install]
WantedBy=timers.target" 644
  if (( DRY_RUN )) || systemd_running; then run systemctl daemon-reload; fi
  svc_enable configsuse-update.timer
  info "Rapports : journalctl -u configsuse-update.service"
  if [[ -n $PROXY_URL ]] && { [[ -n $PROXY_USER ]] || (( ! PERSIST_PROXY )); }; then
    warn "Les mises à jour automatiques ne connaîtront pas le proxy : le configurer dans /etc/sysconfig/proxy (ou --persist-proxy)."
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
  (( ${#SVC_DEFERRED[@]} )) && note "systemd inactif (chroot, conteneur) : services activés, démarrés au prochain démarrage : ${SVC_DEFERRED[*]}."
  (( ${#SVC_MANUAL[@]} )) && note "systemctl absent : services à activer à la main : ${SVC_MANUAL[*]}."
  if [[ -n $AUDIT_START && -r /var/log/audit/audit.log ]]; then
    n=$(tail -c +"$((AUDIT_START + 1))" /var/log/audit/audit.log 2>/dev/null | grep -cE 'type=AVC.*(denied|DENIED)')
    (( n )) && warn "SELinux ou AppArmor a bloqué $n action(s) pendant l'exécution. Diagnostic : ausearch -m AVC -ts today"
  fi
  if (( ! IS_CONTAINER )); then
    if command -v getenforce >/dev/null 2>&1; then
      s=$(getenforce 2>/dev/null)
      [[ $s == Enforcing || $VER -lt 1600 ]] || note "SELinux est en mode « ${s:-inconnu} » : le mode Enforcing est recommandé."
    fi
    systemctl is-active -q firewalld 2>/dev/null || note "Aucun pare-feu actif (--firewall enable pour activer firewalld)."
    if command -v snapper >/dev/null 2>&1 && snapper --no-dbus list >/dev/null 2>&1; then
      note "Retour arrière possible (Btrfs) : snapper list, puis snapper rollback NUMÉRO et redémarrage."
    fi
  fi
  s=$(timedatectl show -p NTP --value 2>/dev/null)
  [[ $s == no ]] && note "Synchronisation horaire désactivée (timedatectl set-ntp true)."
  return 0
}
needs_reboot() { (( ! IS_CONTAINER )) && { zypper --non-interactive needs-rebooting >/dev/null 2>&1; [[ $? == 102 ]]; }; }

# ========================= 14. BILAN ET REDÉMARRAGE ==========================
do_summary() {
  local n r code=0 cmd=(shutdown -r +1 "ConfigSUSE : redémarrage")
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
    LOG_DIR=$(mktemp -d "${TMPDIR:-/tmp}/configsuse-XXXXXXXX") || die "Dossier temporaire impossible à créer."
    LOCK_FILE="$LOG_DIR/verrou"             # dossier privé : un nom prévisible dans /tmp pourrait être piégé
    info "Simulation sans les droits root : journal dans $LOG_DIR."
  fi
  trap on_interrupt INT TERM
  trap cleanup EXIT
  detect_system
  exec 9>"$LOCK_FILE"
  if command -v flock >/dev/null 2>&1; then
    flock -n 9 || die "Une autre exécution de $SCRIPT_NAME est déjà en cours."
  fi
  if is_unset INTERACTIVE; then if [[ -t 0 ]]; then INTERACTIVE=1; else INTERACTIVE=0; fi; fi

  if (( INTERACTIVE )); then wizard; else apply_defaults; fi
  start_log
  STAGE=execution                           # à partir d'ici, une interruption laisse un état partiel
  (( DRY_RUN )) || AUDIT_START=$(stat -c %s /var/log/audit/audit.log 2>/dev/null)   # repère des refus
  (( INTERACTIVE )) || { step "Récapitulatif"; recap; }

  do_proxy
  do_bootstrap
  do_modules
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
