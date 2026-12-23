#!/bin/sh -p
# =============================================================================
#  ConfigBSD.sh - Post-installation de FreeBSD, d'OpenBSD et de NetBSD
#  Version 1.0 - 12/2026                                     A exécuter en root
#  Dépôt   : https://github.com/Piq21max/scriptEnterprise-Linux  (licence MIT)
#  Pendant des scripts Linux (ConfigEL.sh, ConfigDEB.sh, ConfigSUSE.sh) pour les BSD.
# -----------------------------------------------------------------------------
#  Systèmes pris en charge (dates dans support_info, section 7)
#    - FreeBSD 14 et 15, versions « RELEASE » (paquets de base ou ensembles classiques)
#    - OpenBSD : les deux dernières versions, seules corrigées par le projet
#    - NetBSD 10 et 11
#  Refusés (message explicite) : pare-feu et NAS administrés par leur interface
#    (OPNsense, pfSense, TrueNAS CORE...), dérivés de FreeBSD, DragonFly BSD, versions
#    de développement et versions sans support.
#
#  Utilisation
#    ./ConfigBSD.sh                  assistant : 5 étapes de questions, puis exécution
#    ./ConfigBSD.sh --yes [options]  sans question (Ansible, cloud-init)
#    ./ConfigBSD.sh -n [...]         simulation : affiche les actions sans rien modifier
#                                    (possible sans root)
#    ./ConfigBSD.sh --help           liste complète des options
#
#  Codes retour : 0 = OK | 1 = erreur bloquante | 2 = terminé avec avertissements
#                 130 = interrompu (Ctrl+C)
#  Journal      : /var/log/configbsd/configbsd-AAAAMMJJ-HHMMSS.log (droits 600)
#
#  Organisation du fichier
#     1. Configuration (valeurs à adapter)      8. Assistant interactif
#     2. Choix de l'utilisateur, état interne   9. Mises à jour
#     3. Outils généraux                       10. Pare-feu
#     4. Paquets et services                   11. Applications et versions
#     5. Réseau et proxy                       12. Autres étapes
#     6. Validation, options et aide           13. Bilan et programme principal
#     7. Détection du système
#
#  Principe (identique aux scripts Linux)
#    - Réglage « __unset__ » tant qu'il n'est pas choisi : option, sinon assistant,
#      sinon apply_defaults.
#    - Toute modification passe par run(), try() ou write_file(), qui respectent la
#      simulation (-n) et n'arrêtent jamais le script.
#    - Relançable : ce qui est déjà en place est détecté et sauté.
#    - La session SSH de l'administrateur n'est jamais coupée : règles SSH sans état,
#      contrôlées avant chargement ; configuration de sshd vérifiée après mise à jour.
#    - Mot de passe du proxy : jamais en argument (visible dans ps), ni sur disque.
#
#  Écriture : « sh » des trois BSD, sans bash (absent de leur système de base).
#    - Pas de tableaux ni de [[ ]]. « local » existe partout, une variable par ligne.
#    - OpenBSD : printf est un programme externe et un « here-document » passe par un
#      fichier de /tmp. Un secret ne passe donc que par emit(), jamais par printf.
#    - Options différentes d'un BSD à l'autre : ni « sed -i », ni « sha256 -c », ni « stat ».
# =============================================================================
# shellcheck shell=sh
# shellcheck disable=SC3043  # local : présent dans le sh des trois BSD
# shellcheck disable=SC2329  # fonctions appelées par leur nom : app_<clé>, valid_<type>, trap

SCRIPT_VERSION="1.0"

# ===================== 1. CONFIGURATION (valeurs à adapter) =================
DEFAULT_PROXY=""     # proposé par l'assistant ; utilisé par --yes si Internet ne répond pas en direct
DEFAULT_NO_PROXY="localhost,127.0.0.1,::1"      # OpenBSD : ftp ne connaît pas ces exceptions

# ===================== 2. CHOIX DE L'UTILISATEUR ============================
U="__unset__"
NL='
'
init_state() {
  PROXY_URL=${PROXY_URL-$U}      # variables d'environnement acceptées : PROXY_URL,
  PROXY_USER=${PROXY_USER-$U}    # PROXY_USER et PROXY_PASS (mot de passe : jamais
  PROXY_PASS=${PROXY_PASS-}      # en option, il serait visible dans ps)
  NO_PROXY_LIST=$U
  PERSIST_PROXY=$U
  UPGRADE_MODE=$U       # full | security | none
  AUTO_UPDATES=$U       # no | check | security | all (keep, interne : inchangées)
  AUTO_REBOOT=$U        # never | when-needed
  AUTO_TIME=$U          # HH:MM ; vide = 04:30
  FIREWALL=$U           # keep = laissé dans son état | enable = règles écrites et activées
  ADMIN_SOURCE=$U       # réseau autorisé pour les ports de supervision ; vide = tous
  OPEN_PORTS=$U         # ports TCP ouverts à tous, ex. 80,443
  HARDENING=$U          # réglages de durcissement publiés par chaque projet : 0 | 1
  FIRMWARE=$U           # no | apply : microcode du processeur (machine physique)
  GUEST_TOOLS=$U        # auto | no
  ZFS_CARE=$U           # FreeBSD : vérification et état des pools ZFS par periodic : 0 | 1
  APPS=$U
  PKG_GROUPS=$U
  PHP_VER=$U
  NODE_VER=$U
  PG_VER=$U
  JAVA_VERS=$U
  PYTHON_VERS=$U
  USER_PKGS=$U
  REBOOT=$U             # ask | no | yes
  INTERACTIVE=$U
  DRY_RUN=0
  # ----------------------------- État interne --------------------------------
  # OS_RELEASE, MARKS (racine des fichiers témoins) et TODAY ne sont lus que sans root :
  # ils servent aux tests, pour simuler un autre système.
  SSH_CONNECTION=${SSH_CONNECTION-}
  OS_RELEASE=${OS_RELEASE:-/etc/os-release}
  MARKS=${MARKS:-}
  LOG_DIR=/var/log/configbsd
  UPDATER=/usr/local/sbin/configbsd-update
  WORK="" LOCK="" LOG_FILE="" STAGE=questions START=$(date +%s)
  WARNINGS="" N_WARN=0 NOTICES=""
  OS="" REL="" MAJOR=0 MINOR=0 ARCH="" OS_LABEL="" PKGBASE=0 PORTS_REPO="" NO_SYSPATCH=0
  JAILED=0 HYPERVISOR="" REBOOT_NEEDED=0 SSH_SUSPECT=0 MON_PORTS="" PROXY_SRC="" PKG_READY=0
}
APP_KEYS="admin reseau sudo prometheus netdata nginx bruteforce"
ACCENTS="identifiant ou mot de passe du proxy avec un accent : pkg et pkgin l'encodent mal, le proxy le refusera. Utiliser un compte sans accent."

# ============================ 3. OUTILS GÉNÉRAUX =============================
# info : suivi | warn : avertissement (code retour 2) | die : arrêt (code 1) |
# step : titre d'étape | note : remarque reprise dans le bilan.
info() { printf '%s [INFO]   %s\n' "$(date +%T)" "$*"; }
warn() { printf '%s [AVERT]  %s\n' "$(date +%T)" "$*" >&2; WARNINGS="$WARNINGS - $*$NL"; N_WARN=$((N_WARN + 1)); }
die()  { printf '%s [ERREUR] %s\n' "$(date +%T)" "$*" >&2; exit 1; }
step() { printf '\n===== %s =====\n' "$*"; }
note() { NOTICES="$NOTICES$*$NL"; }
get()  { eval "printf '%s' \"\${$1}\""; }                  # get VAR : valeur (jamais pour un secret)
setv() { eval "$1=\$2"; }                                  # setv VAR VALEUR
is_unset() { eval "[ \"\${$1}\" = \"\$U\" ]"; }             # réglage pas encore choisi ?
default() { if is_unset "$1"; then setv "$1" "$2"; fi; }   # default VAR VALEUR
have() { command -v "$1" >/dev/null 2>&1; }                # commande présente ?
yn() { if [ "$1" = 1 ]; then echo oui; else echo non; fi; }
in_list() { case ",$2," in *",$1,"*) return 0 ;; esac; return 1; }        # in_list MOT a,b,c
has_app() { in_list "$1" "$APPS"; }
# emit TEXTE : écrit un secret sur la sortie standard avec une commande interne du shell :
# printf sauf sur OpenBSD, où il est externe (le secret apparaîtrait dans ps).
emit() {
  case $OS in
    OpenBSD) print -rn -- "$1" ;;
    *)       printf '%s' "$1" ;;
  esac
}
# run : exécute ; un échec devient un avertissement. try : étape facultative.
run() {
  if [ "$DRY_RUN" = 1 ]; then info "[simulation] $*"; return 0; fi
  local rc
  "$@" </dev/null; rc=$?
  [ "$rc" = 0 ] || warn "Échec (code $rc) : $*"
  return "$rc"
}
try() {
  if [ "$DRY_RUN" = 1 ]; then info "[simulation] $*"; return 0; fi
  local rc
  "$@" </dev/null; rc=$?
  [ "$rc" = 0 ] || info "Non abouti (code $rc) : $*"
  return "$rc"
}
# write_file CHEMIN CONTENU [DROITS] : remplacement atomique (fichier voisin, puis mv) ;
# l'original est gardé en .configbsd.bak à la première modification.
write_file() {
  local t
  if [ "$DRY_RUN" = 1 ]; then info "[simulation] écriture de $1"; return 0; fi
  mkdir -p "$(dirname "$1")" || { warn "Impossible de créer $(dirname "$1")"; return 1; }
  if [ -f "$1" ] && [ ! -e "$1.configbsd.bak" ]; then cp -p "$1" "$1.configbsd.bak"; fi
  t=$(mktemp "$1.XXXXXXXXXX") || { warn "Impossible d'écrire dans $(dirname "$1")"; return 1; }
  if printf '%s\n' "$2" > "$t" && chmod "${3:-644}" "$t" && mv -f "$t" "$1"; then return 0; fi
  rm -f "$t"; warn "Impossible d'écrire $1"; return 1
}
# set_kv FICHIER CLÉ VALEUR : ligne « clé=valeur » unique dans un fichier (sysctl.conf...).
set_kv() {
  local rest
  if [ -r "$1" ] && [ "$(grep -c "^[[:space:]]*$2[[:space:]]*=" "$1")" = 1 ] && grep -qxF "$2=$3" "$1"; then return 0; fi
  rest=$( [ -r "$1" ] && grep -v "^[[:space:]]*$2[[:space:]]*=" "$1")
  write_file "$1" "${rest:+$rest$NL}$2=$3"
}
# set_cron « MM HH * * * » COMMANDE : ligne du script dans la table cron de root, repérée
# par sa marque finale ; un premier argument vide la retire.
set_cron() {
  local cur
  if [ "$DRY_RUN" = 1 ]; then
    if [ -n "$1" ]; then info "[simulation] cron de root : $1 $2"; else info "[simulation] cron de root : ligne configbsd retirée"; fi
    return 0
  fi
  # Les trois lignes d'en-tête affichées par certains crontab ne doivent pas s'accumuler
  cur=$(crontab -l 2>/dev/null | grep -v -e "# configbsd$" -e '^# DO NOT EDIT THIS FILE' -e '^# (.* installed on ' -e '^# (Cron version')
  { [ -z "$cur" ] || printf '%s\n' "$cur"; [ -z "$1" ] || printf '%s %s # configbsd\n' "$1" "$2"; } | crontab - ||
    warn "Table cron de root non modifiée."
}
cleanup() {
  [ -z "$WORK" ] || rm -rf "$WORK"
  [ -z "$LOCK" ] || rm -rf "$LOCK"
}
# clean_env : ne garde que les variables utiles. PATH est imposé en root ; sans root
# (simulation, tests), PATH et les variables de test sont conservés.
clean_env() {
  local v
  local keep
  keep=" PATH PWD HOME TERM LANG LC_ALL LC_CTYPE TZ USER LOGNAME SHELL SSH_CONNECTION SUDO_USER DOAS_USER PROXY_URL PROXY_USER PROXY_PASS http_proxy https_proxy no_proxy HTTP_PROXY HTTPS_PROXY NO_PROXY "
  if [ "$(id -u)" = 0 ]; then
    PATH=/sbin:/bin:/usr/sbin:/usr/bin:/usr/local/sbin:/usr/local/bin:/usr/pkg/sbin:/usr/pkg/bin; export PATH
  else keep="$keep OS_RELEASE MARKS TODAY TMPDIR "; fi
  for v in $(env | sed -n 's/^\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p'); do
    case $keep in *" $v "*) ;; *) unset "$v" ;; esac
  done
  IFS=" 	$NL"
}

# =========================== 4. PAQUETS ET SERVICES ==========================
# pkg_setup : gestionnaire de paquets prêt et listes à jour (une seule fois).
#   FreeBSD : pkg, installé et vérifié par la commande de base | OpenBSD : /etc/installurl
#   NetBSD  : pkgin, installé avec pkg_add depuis le dépôt binaire du projet
pkg_setup() {
  [ "$PKG_READY" = 0 ] || return 0
  PKG_READY=1
  local url
  case $OS in
    FreeBSD)
      pkg -N >/dev/null 2>&1 || run pkg bootstrap -y || return 1
      run pkg update ;;
    OpenBSD)
      if [ "$DRY_RUN" = 0 ] && ! grep -q '^http' /etc/installurl 2>/dev/null; then
        write_file /etc/installurl "https://cdn.openbsd.org/pub/OpenBSD"
      fi ;;
    NetBSD)
      url="https://cdn.NetBSD.org/pub/pkgsrc/packages/NetBSD/$(uname -p)/$MAJOR.$MINOR/All"
      if ! have pkgin; then
        PKG_PATH=$url; export PKG_PATH
        run pkg_add pkgin; unset PKG_PATH
        have pkgin || [ "$DRY_RUN" = 1 ] || return 1
      fi
      if ! grep -qs '^[^#]' /usr/pkg/etc/pkgin/repositories.conf; then write_file /usr/pkg/etc/pkgin/repositories.conf "$url"; fi
      netbsd_https
      run pkgin -y update ;;
  esac
}
# netbsd_https : les paquets de NetBSD ne sont pas signés ; seul HTTPS (certificat contrôlé par
# pkgin) les protège. Le dépôt officiel configuré en clair (http, ftp : cas de certaines
# installations) passe en HTTPS ; un autre dépôt en clair est gardé, mais signalé.
netbsd_https() {
  local f
  local new
  f="$MARKS/usr/pkg/etc/pkgin/repositories.conf"
  [ -r "$f" ] || return 0
  new=$(sed -E 's#^[[:space:]]*(http|ftp)://(cdn|ftp)\.[Nn]et(BSD|bsd)\.org/#https://cdn.NetBSD.org/#' "$f")
  if [ "$new" != "$(cat "$f")" ]; then
    write_file "$f" "$new" && info "Dépôt officiel de NetBSD : passage en HTTPS."
  fi
  if printf '%s\n' "$new" | grep -Eq '^[[:space:]]*(http|ftp)://'; then
    warn "Dépôt NetBSD en clair dans $f : ses paquets, non signés, peuvent être modifiés en route."
  fi
}
# installed NOM : paquet installé ? Sur OpenBSD, « nom--variante » est ramené au nom, et
# « nom%branche » cherche cette branche ; NetBSD comprend lui-même « nom>=1<2 ».
installed() {
  local n
  n=${1%%--*}
  case $OS in
    FreeBSD) pkg info -e "$n" ;;
    OpenBSD) case $n in
        *%*) pkg_info -q | grep -q "^${n%%\%*}-${n#*%}\." ;;
        *)   pkg_info -q -e "$n-*" ;;
      esac ;;
    *)       pkg_info -q -e "$n" ;;
  esac >/dev/null 2>&1
}
# pm_cmd : commande d'installation du système, sans question.
pm_cmd() { case $OS in FreeBSD) echo "pkg install -y" ;; OpenBSD) echo "pkg_add -I" ;; NetBSD) echo "pkgin -y install" ;; esac; }
# pkg_install NOM... : une transaction, puis paquet par paquet si elle échoue (un nom
# absent ferait échouer les autres) ; ce qui manque à la fin est listé. Code 1 dans ce cas.
pkg_install() {
  local p
  local todo
  local missing
  local cmd
  todo="" missing=""; cmd=$(pm_cmd)
  # shellcheck disable=SC2086  # commande et options
  if [ "$DRY_RUN" = 1 ]; then run $cmd "$@"; return 0; fi
  for p in "$@"; do installed "$p" || todo="$todo $p"; done
  if [ -z "$todo" ]; then info "Déjà présents : $*"; return 0; fi
  # shellcheck disable=SC2086  # commande et liste de paquets, découpage voulu
  if ! $cmd $todo </dev/null; then
    info "Installation paquet par paquet."
    for p in $todo; do installed "$p" || $cmd "$p" </dev/null; done
  fi
  for p in $todo; do installed "$p" || missing="$missing $p"; done
  [ -z "$missing" ] || { info "Indisponibles pour $OS_LABEL (ignorés) :$missing"; return 1; }
}
# svc_enable NOM [VARIABLE] : service activé au démarrage et démarré maintenant.
#   NetBSD : le script de démarrage d'un paquet est à copier soi-même dans /etc/rc.d.
svc_enable() {
  local v
  v=${2:-$1}
  case $OS in
    FreeBSD)
      set_rc "${v}_enable=YES"
      if [ "$DRY_RUN" = 1 ] || ! service "$1" status >/dev/null 2>&1; then run service "$1" start; fi ;;
    OpenBSD)
      if [ "$DRY_RUN" = 1 ] || ! rcctl get "$1" status >/dev/null 2>&1; then run rcctl enable "$1"; fi
      if [ "$DRY_RUN" = 1 ] || ! rcctl check "$1" >/dev/null 2>&1; then run rcctl start "$1"; fi ;;
    NetBSD)
      if [ ! -x "/etc/rc.d/$1" ] && [ -f "/usr/pkg/share/examples/rc.d/$1" ]; then
        run install -m 555 "/usr/pkg/share/examples/rc.d/$1" "/etc/rc.d/$1"
      fi
      set_kv "/etc/rc.conf.d/$1" "$v" YES
      if [ "$DRY_RUN" = 1 ] || ! service "$1" status >/dev/null 2>&1; then run service "$1" start; fi ;;
  esac
}
set_rc() { sysrc -c "$1" >/dev/null 2>&1 || run sysrc "$1"; }      # FreeBSD : rc.conf, si besoin seulement

# =========================== 5. RÉSEAU ET PROXY ==============================
# Où chaque outil de base lit le proxy et son identifiant :
#   ftp (OpenBSD, NetBSD), syspatch, pkg_add d'OpenBSD : http_proxy, identifiant dans l'adresse
#   libfetch (pkg, fetch, pkgin) et freebsd-update : HTTP_PROXY, sinon http_proxy, et
#   l'identifiant à part dans HTTP_PROXY_AUTH ; dans l'adresse, freebsd-update le prendrait
#   pour le nom du proxy et NetBSD ne décoderait pas les %XX.
norm_proxy() { local p; p=${1#http://}; printf 'http://%s' "${p%/}"; }
hide_cred() { case $1 in *@*) printf '***@%s' "${1##*@}" ;; *) printf '%s' "$1" ;; esac; }
# pct TEXTE : chaque octet en %XX ; aucun caractère spécial ne peut alors gêner.
pct() { emit "$1" | od -An -v -tx1 | tr -d ' \n' | sed 's/../%&/g'; }
# proxy_cred : le proxy a-t-il un identifiant ?
proxy_cred() { [ -n "$PROXY_USER" ] && [ "$PROXY_USER" != "$U" ]; }
# cred_ascii : FreeBSD et NetBSD (bibliothèque libfetch, processeurs Intel et AMD) encodent mal
# les caractères accentués de l'identifiant : le proxy répond 407 malgré un mot de passe juste.
cred_ascii() {
  case $OS:$ARCH in FreeBSD:amd64|FreeBSD:i386|NetBSD:amd64|NetBSD:i386) ;; *) return 0 ;; esac
  proxy_cred || return 0
  [ -z "$(emit "$PROXY_USER$PROXY_PASS" | LC_ALL=C tr -d '\001-\177')" ]
}
# export_proxy ADRESSE : proxy (ou aucun si vide) pour toutes les commandes suivantes.
export_proxy() {
  unset HTTP_PROXY HTTPS_PROXY NO_PROXY HTTP_PROXY_AUTH http_proxy https_proxy no_proxy      # HTTP_PROXY primerait sur FreeBSD
  [ -n "$1" ] || return 0
  http_proxy=$1
  if proxy_cred; then
    if [ "$OS" != OpenBSD ]; then HTTP_PROXY=$1; HTTP_PROXY_AUTH="basic:*:$PROXY_USER:$PROXY_PASS"; export HTTP_PROXY HTTP_PROXY_AUTH; fi
    if [ "$OS" != FreeBSD ]; then http_proxy="http://$(pct "$PROXY_USER"):$(pct "$PROXY_PASS")@${1#http://}"; fi
  fi
  https_proxy=$http_proxy; no_proxy=$DEFAULT_NO_PROXY
  is_unset NO_PROXY_LIST || no_proxy=$NO_PROXY_LIST
  export http_proxy https_proxy no_proxy
}
# net_test ADRESSE : Internet répond-il par ce proxy (directement si vide) ? Certificat contrôlé.
net_test() {
  (
    export_proxy "$1"
    case $OS in
      FreeBSD) fetch -q -T 8 -o /dev/null https://download.freebsd.org/ ;;
      OpenBSD) ftp -V -M -w 8 -o /dev/null https://cdn.openbsd.org/pub/OpenBSD/timestamp ;;
      NetBSD)  ftp -V -q 8 -o /dev/null https://cdn.NetBSD.org/pub/NetBSD/ ;;
    esac
  ) >/dev/null 2>&1 </dev/null
}
# suggest_proxy : proxy déjà présent dans l'environnement, sinon DEFAULT_PROXY.
suggest_proxy() {
  local p
  p=${https_proxy:-${HTTPS_PROXY:-${http_proxy:-${HTTP_PROXY:-$DEFAULT_PROXY}}}}
  p=${p#*://}; printf '%s' "${p##*@}"               # retire d'éventuels identifiants
}

# =================== 6. VALIDATION, QUESTIONS, OPTIONS ET AIDE ===============
# matches VALEUR EXPRESSION : contrôle d'une saisie (une seule ligne ; vide accepté).
matches() {
  case $1 in "") return 0 ;; *"$NL"*) return 1 ;; esac
  printf '%s\n' "$1" | grep -Eq "$2"
}
bad() { echo "  Format attendu : $1"; return 1; }
valid_proxy()   { matches "$1" '^(http://)?([A-Za-z0-9._-]+|\[[0-9A-Fa-f:]+\]):[0-9]{1,5}/?$' || bad "hôte:port, ex. proxy.exemple.local:8080 (proxy joint en http seulement)"; }
valid_noproxy() { matches "$1" '^[A-Za-z0-9.*:/_-]+(,[A-Za-z0-9.*:/_-]+)*$' || bad "localhost,127.0.0.1,.exemple.local"; }
valid_cidr() {
  matches "$1" '^((25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])\.){3}(25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])(/([0-9]|[12][0-9]|3[0-2]))?$' && return 0
  case $1 in *:*) matches "$1" '^[0-9A-Fa-f:]+(/([0-9]{1,2}|1[01][0-9]|12[0-8]))?$' && return 0 ;; esac
  bad "192.168.1.0/24 (vide = pas de restriction)"
}
valid_ports()   { matches "$1" '^[0-9]{1,5}(,[0-9]{1,5})*$' || bad "80,443"; }
valid_php()     { matches "$1" '^[5-9]\.[0-9]$' || bad "X.Y (ex. 8.4)"; }
valid_num()     { matches "$1" '^[0-9]{1,3}$' || bad "un nombre (ex. 18)"; }
valid_numlist() { matches "$1" '^[0-9]{1,2}(,[0-9]{1,2})*$' || bad "17,21"; }
valid_pylist()  { matches "$1" '^3\.[0-9]{1,2}(,3\.[0-9]{1,2})*$' || bad "3.12,3.13"; }
valid_time()    { matches "$1" '^([01][0-9]|2[0-3]):[0-5][0-9]$' || bad "HH:MM (ex. 03:30)"; }
valid_pkgs()    { matches "$1" '^[A-Za-z0-9][A-Za-z0-9_.+%/-]*(,[A-Za-z0-9][A-Za-z0-9_.+%/-]*)*$' || bad "noms séparés par des virgules (ex. nginx,git)"; }

ask_yn() {      # ask_yn VAR "Question" o|n
  local rep
  while :; do
    if [ "$3" = o ]; then printf '  %s [O/n] ' "$2"; else printf '  %s [o/N] ' "$2"; fi
    read -r rep || die "Saisie interrompue."
    case ${rep:-$3} in
      o|O|oui|OUI|y|Y|yes) setv "$1" 1; return 0 ;;
      n|N|non|NON|no)      setv "$1" 0; return 0 ;;
    esac
    echo "  Répondre o (oui) ou n (non)."
  done
}
ask_text() {    # ask_text VAR "Question" défaut [validation]   (« - » = valeur vide)
  local rep
  while :; do
    printf '  %s%s : ' "$2" "${3:+ [$3]}"
    read -r rep || die "Saisie interrompue."
    rep=${rep:-$3}; [ "$rep" != "-" ] || rep=""
    if [ -z "$4" ] || "$4" "$rep"; then setv "$1" "$rep"; return 0; fi
  done
}
# ask_secret "Question" : mot de passe dans PROXY_PASS. Aucun « read » de BSD n'est
# silencieux : l'écho du terminal est coupé, et rétabli même en cas d'interruption.
ask_secret() {
  local saved
  saved=$(stty -g 2>/dev/null)
  trap 'stty "$saved" 2>/dev/null; echo; echo "Abandon : rien n'\''a été modifié."; exit 130' INT TERM HUP
  printf '  %s : ' "$1"
  stty -echo 2>/dev/null
  IFS= read -r PROXY_PASS || PROXY_PASS=""
  stty "$saved" 2>/dev/null; echo
  trap on_interrupt INT TERM HUP
}
ask_menu() {    # ask_menu VAR "Question" n°_par_défaut "clé|libellé"...
  local var
  local def
  local i
  local rep
  local c
  var=$1; def=$3; echo "  $2"; shift 3
  i=0; for c in "$@"; do i=$((i + 1)); echo "    $i) ${c#*"|"}"; done
  while :; do
    printf '  Choix [%s] : ' "$def"
    read -r rep || die "Saisie interrompue."
    i=0; for c in "$@"; do i=$((i + 1)); if [ "${rep:-$def}" = "$i" ]; then setv "$var" "${c%%"|"*}"; return 0; fi; done
    echo "  Choix invalide."
  done
}
# pick_multi VAR "Invite" "clé|libellé"... : choix multiple par numéros.
pick_multi() {
  local var
  local rep
  local sel
  local i
  local n
  local c
  local ok
  var=$1; echo "  $2 (numéros séparés par des espaces, Entrée = aucun) :"; shift 2
  i=0; for c in "$@"; do i=$((i + 1)); printf '    %2d) %s\n' "$i" "${c#*"|"}"; done
  while :; do
    printf '  Choix : '; read -r rep || die "Saisie interrompue."
    sel=""; ok=1
    for n in $(printf '%s' "$rep" | tr ',' ' ' | tr -cd '0-9 '); do
      i=0; ok=0
      for c in "$@"; do i=$((i + 1)); if [ "$n" = "$i" ]; then sel="$sel${sel:+,}${c%%"|"*}"; ok=1; fi; done
      [ "$ok" = 1 ] || { echo "  Numéro invalide : $n"; break; }
    done
    [ "$ok" = 0 ] || break
  done
  setv "$var" "$sel"
}

usage() {
  cat <<EOT
Usage : ConfigBSD.sh [options]        (sans option : assistant interactif)

Mode
  -i, --interactive        Pose les questions (défaut si lancé depuis un terminal)
  -y, --yes                Aucune question : options + valeurs par défaut
  -n, --dry-run            Simulation : affiche les actions sans rien modifier
Proxy
  -p, --proxy URL          Proxy HTTP, ex. proxy.exemple.local:8080
      --no-proxy           Pas de proxy
      --proxy-user NOM     Identifiant (mot de passe : variable PROXY_PASS ou question)
      --no-proxy-for LISTE Adresses sans proxy (sans effet sur OpenBSD)
      --persist-proxy      Proxy permanent (/etc/profile), sans identifiant seulement
Mises à jour
      --upgrade MODE       full (défaut) : système et tous les paquets | security :
                           système et paquets vulnérables (FreeBSD ; ailleurs, comme full) |
                           none ; --no-upgrade = none
      --auto-updates MODE  Ensuite, chaque jour (cron) : check | security | all |
                           no (désactive) ; défaut : inchangées
      --auto-security      = --auto-updates security ; --no-auto-updates = no
      --auto-reboot MODE   never (défaut) | when-needed
      --auto-time HH:MM    Heure (défaut : 04:30)
Sécurité
      --firewall MODE      keep (défaut : laissé dans son état) | enable : règles écrites et
                           activées (pf, ou npf sur NetBSD), SSH autorisé, le reste fermé
      --open LISTE         Ports TCP à ouvrir à tous, ex. 80,443 (avec --firewall enable)
      --admin-source CIDR  Réseau autorisé pour la supervision (9100, 19999)
      --hardening          Réglages de durcissement publiés par le projet (FreeBSD, NetBSD)
Logiciels
      --apps LISTE         $(echo "$APP_KEYS" | tr ' ' ',')
      --no-apps            Aucune application complémentaire
      --groups LISTE       development, security, server-tools
      --php X.Y  --nodejs N  --postgresql N  --java LISTE  --python LISTE
      --packages LISTE     Paquets supplémentaires, noms du système (nginx,git)
Machine
      --firmware MODE      no (défaut) | apply : microcode du processeur
      --guest-tools MODE   auto (défaut) | no : agent de l'hyperviseur détecté
      --no-zfs             FreeBSD : sans vérification périodique des pools ZFS
      --reboot / --no-reboot   Redémarrer ou non si nécessaire à la fin
  -V, --version | -h, --help

Codes retour : 0 OK | 1 erreur | 2 avertissements | 130 interrompu
EOT
}
# parse_args ARGS... : lit les options, puis vérifie toutes les valeurs.
parse_args() {
  local o
  local v
  while [ $# -gt 0 ]; do
    case $1 in
      -p|--proxy|--proxy-user|--no-proxy-for|--upgrade|--auto-updates|--auto-reboot|--auto-time|--firewall|--open|--admin-source|\
      --apps|--groups|--php|--nodejs|--postgresql|--java|--python|--packages|--firmware|--guest-tools)
        [ $# -ge 2 ] || die "L'option $1 attend une valeur."
        o=$1; v=$2; shift ;;
      *) o=$1; v="" ;;
    esac
    case $o in
      -i|--interactive)  INTERACTIVE=1 ;;
      -y|--yes)          INTERACTIVE=0 ;;
      -n|--dry-run)      DRY_RUN=1 ;;
      -p|--proxy)        PROXY_URL=$v ;;
      --no-proxy)        PROXY_URL="" ;;
      --proxy-user)      PROXY_USER=$v ;;
      --no-proxy-for)    NO_PROXY_LIST=$v ;;
      --persist-proxy)   PERSIST_PROXY=1 ;;
      --upgrade)         UPGRADE_MODE=$v ;;
      --no-upgrade)      UPGRADE_MODE=none ;;
      --auto-updates)    AUTO_UPDATES=$v ;;
      --auto-security)   AUTO_UPDATES=security ;;
      --no-auto-updates) AUTO_UPDATES=no ;;
      --auto-reboot)     AUTO_REBOOT=$v ;;
      --auto-time)       AUTO_TIME=$v ;;
      --firewall)        FIREWALL=$v ;;
      --open)            OPEN_PORTS=$v ;;
      --admin-source)    ADMIN_SOURCE=$v ;;
      --hardening)       HARDENING=1 ;;
      --apps)            APPS=$v ;;
      --no-apps)         APPS="" ;;
      --groups)          PKG_GROUPS=$v ;;
      --php)             PHP_VER=$v ;;
      --nodejs)          NODE_VER=$v ;;
      --postgresql)      PG_VER=$v ;;
      --java)            JAVA_VERS=$v ;;
      --python)          PYTHON_VERS=$v ;;
      --packages)        USER_PKGS=$v ;;
      --firmware)        FIRMWARE=$v ;;
      --guest-tools)     GUEST_TOOLS=$v ;;
      --no-guest-tools)  GUEST_TOOLS=no ;;
      --no-zfs)          ZFS_CARE=0 ;;
      --reboot)          REBOOT=yes ;;
      --no-reboot)       REBOOT=no ;;
      -V|--version)      echo "ConfigBSD.sh $SCRIPT_VERSION"; exit 0 ;;
      -h|--help)         usage; exit 0 ;;
      *)                 usage >&2; die "Option inconnue : $1" ;;
    esac
    shift
  done
  # réglages à valeurs fixes
  for o in UPGRADE_MODE:full,security,none AUTO_UPDATES:no,check,security,all AUTO_REBOOT:never,when-needed \
           FIREWALL:keep,enable FIRMWARE:no,apply GUEST_TOOLS:auto,no; do
    v=$(get "${o%%:*}")
    is_unset "${o%%:*}" || { [ -n "$v" ] && in_list "$v" "${o#*:}"; } || die "Valeur invalide pour ${o%%:*} : $v (valeurs : ${o#*:})"
  done
  if ! is_unset PROXY_URL; then valid_proxy "$PROXY_URL" >/dev/null || die "Proxy invalide : $(hide_cred "$PROXY_URL") (hôte:port, sans identifiant : voir --proxy-user)"; fi
  for o in ADMIN_SOURCE:valid_cidr NO_PROXY_LIST:valid_noproxy OPEN_PORTS:valid_ports PHP_VER:valid_php NODE_VER:valid_num PG_VER:valid_num \
           JAVA_VERS:valid_numlist PYTHON_VERS:valid_pylist USER_PKGS:valid_pkgs AUTO_TIME:valid_time; do
    is_unset "${o%%:*}" || "${o#*:}" "$(get "${o%%:*}")" >/dev/null || die "Valeur invalide pour ${o%%:*} : $(get "${o%%:*}")"
  done
  if ! is_unset APPS; then
    valid_pkgs "$APPS" >/dev/null || die "Liste d'applications invalide."
    for v in $(echo "$APPS" | tr ',' ' '); do in_list "$v" "$(echo "$APP_KEYS" | tr ' ' ',')" || die "Application inconnue : $v (valeurs : $APP_KEYS)"; done
  fi
  if ! is_unset PKG_GROUPS; then
    valid_pkgs "$PKG_GROUPS" >/dev/null || die "Liste de groupes invalide."
    for v in $(echo "$PKG_GROUPS" | tr ',' ' '); do in_list "$v" development,security,server-tools || die "Groupe inconnu : $v (development, security, server-tools)"; done
  fi
  # Mot de passe ou identifiant de plusieurs lignes : refusé, il pourrait détourner une commande
  case "$PROXY_USER$PROXY_PASS" in *"$NL"*) die "Identifiant ou mot de passe du proxy : retour à la ligne interdit." ;; esac
}

# ========================= 7. DÉTECTION DU SYSTÈME ===========================
# support_info SYSTÈME VERSION : fin de support AAAAMMJJ (vide = inconnue).
# Sources (12/2026) : freebsd.org/security, openbsd.org/faq/faq5.html, netbsd.org/changes.
# OpenBSD ne publie pas de date : une version s'arrête à la sortie de la deuxième suivante.
support_info() {
  case "$1 $2" in
    "FreeBSD 14.4") echo 20261231 ;;
    "FreeBSD 14.5") echo 20270630 ;;
    "FreeBSD 15.1") echo 20270331 ;;
    "FreeBSD 15.2") echo 20270930 ;;
    "FreeBSD 14."[0-3]|"FreeBSD 15.0") echo 20260930 ;;
    "FreeBSD 14") echo 20281130 ;;                   # branches
    "FreeBSD 15") echo 20291231 ;;
  esac
}
osr_get() { sed -n "s/^$1=//p" "$OS_RELEASE" 2>/dev/null | tail -n 1 | tr -d "\"'"; }      # lu, jamais exécuté
# detect_appliance : pare-feu et NAS bâtis sur FreeBSD, dont l'interface web régénère la
# configuration. uname ne les distingue pas : fichiers témoins.
detect_appliance() {
  local f
  for f in "/usr/local/opnsense/version/core|OPNsense" "/etc/pfSense-rc|pfSense" "/usr/local/share/pfSense|pfSense" \
           "/data/freenas-v1.db|TrueNAS CORE" "/conf/config.xml|Pare-feu ou NAS administré par interface web" \
           "/cf/conf/config.xml|Pare-feu ou NAS administré par interface web"; do
    if [ -e "$MARKS${f%%"|"*}" ]; then die "${f#*"|"} s'administre par sa propre interface, qui écraserait ces réglages. Non pris en charge."; fi
  done
}
# is_pkgbase : système de base installé en paquets ? (même test que freebsd-update, qui
# refuse alors de fonctionner). pkg -N évite d'installer pkg par ce simple test.
is_pkgbase() { pkg -N >/dev/null 2>&1 && pkg which /usr/bin/uname >/dev/null 2>&1; }
detect_system() {
  local id
  local v
  local end
  local today
  today=${TODAY:-$(date +%Y%m%d)}
  OS=$(uname -s); REL=$(uname -r); ARCH=$(uname -m)
  case $OS in
    FreeBSD)
      detect_appliance
      id=$(osr_get ID)                           # fichier créé au démarrage : absent d'un jail neuf
      case ${id:-freebsd} in freebsd) ;; *) die "$(osr_get NAME) est un dérivé de FreeBSD, avec ses propres dépôts et mises à jour. Non pris en charge." ;; esac
      v=$(freebsd-version -u 2>/dev/null); v=${v:-$REL}
      case $v in *-RELEASE*) ;; *) die "FreeBSD $v : version de développement. Seules les versions RELEASE reçoivent des correctifs binaires." ;; esac
      v=${v%%-*} ;;
    OpenBSD)
      v=$(sysctl -n kern.version 2>/dev/null | head -n 1)
      case $v in
        *-current*|*-beta*) die "OpenBSD $REL : version de développement. Non prise en charge." ;;
        *-stable*) NO_SYSPATCH=1; note "Noyau OpenBSD compilé depuis les sources (-stable) : syspatch ne s'y applique pas." ;;
      esac
      v=$REL ;;
    NetBSD)
      case $REL in *_BETA*|*_RC*|*.99.*) die "NetBSD $REL : version de développement. Non prise en charge." ;; esac
      v=${REL%%_*} ;;
    DragonFly) die "DragonFly BSD : paquets non signés et dernière version de mai 2025. Non pris en charge." ;;
    Linux) die "Système Linux : utiliser ConfigLinux.sh." ;;
    *) die "$OS : système non pris en charge (FreeBSD, OpenBSD et NetBSD seulement)." ;;
  esac
  MAJOR=${v%%.*}; MINOR=${v#*.}; MINOR=${MINOR%%.*}
  case $MAJOR$MINOR in ""|*[!0-9]*) die "$OS : version illisible ($v)." ;; esac
  OS_LABEL="$OS $MAJOR.$MINOR"
  case $OS in
    FreeBSD)
      [ "$MAJOR" -ge 14 ] || die "$OS_LABEL n'est plus maintenue : migrer vers FreeBSD 14 ou 15."
      end=$(support_info FreeBSD "$MAJOR")
      if [ -n "$end" ] && [ "$today" -gt "$end" ]; then die "La branche FreeBSD $MAJOR n'est plus maintenue : migrer vers la suivante."; fi
      end=$(support_info FreeBSD "$MAJOR.$MINOR")
      if [ -n "$end" ] && [ "$today" -gt "$end" ]; then note "$OS_LABEL ne reçoit plus de correctifs : passer à la version suivante de la branche $MAJOR (docs.freebsd.org, « Updating and Upgrading »)."; fi
      if is_pkgbase; then PKGBASE=1; fi
      if grep -qs 'FreeBSD-ports:' /etc/pkg/FreeBSD.conf || [ "$MAJOR" -ge 15 ]; then PORTS_REPO=FreeBSD-ports; else PORTS_REPO=FreeBSD; fi
      [ "$(sysctl -n security.jail.jailed 2>/dev/null)" != 1 ] || { JAILED=1; note "Jail détecté : noyau, pare-feu, heure et agent invité laissés à l'hôte."; } ;;
    OpenBSD)
      [ "$MAJOR$MINOR" -ge 79 ] || die "$OS_LABEL n'est plus maintenue : OpenBSD ne corrige que ses deux dernières versions."
      [ "$MAJOR$MINOR" -ne 79 ] || note "OpenBSD 7.9 reçoit encore les correctifs du système, mais plus ceux des paquets : prévoir sysupgrade vers la 8.0."
      case $ARCH in amd64|arm64|i386) ;; *) NO_SYSPATCH=1; note "OpenBSD ne publie pas de correctifs binaires pour $ARCH." ;; esac ;;
    NetBSD)
      [ "$MAJOR" -ge 10 ] || die "$OS_LABEL n'est plus maintenue : migrer vers NetBSD 10 ou 11."
      note "NetBSD ne signe pas ses paquets : leur authenticité repose sur le seul HTTPS." ;;
  esac
  detect_virt
}
# detect_virt : HYPERVISOR = kvm, vmware, oracle, xen, microsoft, other ou vide.
detect_virt() {
  local v
  [ "$JAILED" = 0 ] || return 0
  case $OS in
    FreeBSD) v=$(sysctl -n kern.vm_guest 2>/dev/null) ;;
    OpenBSD) v="$(sysctl -n hw.vendor 2>/dev/null) $(sysctl -n hw.product 2>/dev/null)" ;;
    NetBSD)  v=$(sysctl -n machdep.hypervisor 2>/dev/null) ;;
  esac
  case $(printf '%s' "$v" | tr '[:upper:]' '[:lower:]') in
    *vmware*) HYPERVISOR=vmware ;;
    *vbox*|*virtualbox*|*innotek*) HYPERVISOR=oracle ;;
    *xen*) HYPERVISOR=xen ;;
    hv|*hyper-v*|*microsoft*virtual*) HYPERVISOR=microsoft ;;
    *kvm*|*qemu*) HYPERVISOR=kvm ;;
    none|""|" ") ;;
    *bhyve*|*parallels*|*nvmm*|*generic*) HYPERVISOR=other ;;
  esac
}

# ======================== 8. ASSISTANT INTERACTIF ============================
# Cinq étapes ; seuls les réglages encore « __unset__ » sont demandés. Rien n'est modifié
# avant la confirmation qui suit le récapitulatif.
title() { printf '\n== %s ==\n' "$*"; }
wizard_proxy() {
  local use
  local def
  local auth
  local sugg
  local choice
  def=o
  if ! is_unset PROXY_URL; then
    echo "  Proxy fixé par option : ${PROXY_URL:-aucun}"
    if [ -n "$PROXY_URL" ] && [ -z "$PROXY_PASS" ] && ! is_unset PROXY_USER && [ -n "$PROXY_USER" ]; then ask_secret "Mot de passe de $PROXY_USER (masqué)"; fi
  else
    printf '  Test de l'\''accès direct à Internet... '
    if net_test ""; then echo "OK : Internet répond sans proxy."; def=n; else echo "impossible."; fi
    ask_yn use "Utiliser un proxy ?" "$def"
    [ "$use" = 1 ] || PROXY_URL=""
    sugg=$(suggest_proxy)
    while [ "$use" = 1 ]; do
      ask_text PROXY_URL "Adresse du proxy (« - » ou vide = aucun)" "$sugg" valid_proxy
      [ -n "$PROXY_URL" ] || { PROXY_USER=""; PROXY_PASS=""; break; }
      PROXY_URL=$(norm_proxy "$PROXY_URL"); sugg=${PROXY_URL#http://}
      ask_yn auth "Ce proxy demande-t-il un identifiant ?" n
      if [ "$auth" = 1 ]; then ask_text PROXY_USER "Identifiant" ""; ask_secret "Mot de passe (masqué)"
      else PROXY_USER=""; PROXY_PASS=""; fi
      cred_ascii || echo "  Attention : $ACCENTS"
      printf '  Test du proxy... '
      if net_test "$PROXY_URL"; then echo "OK"; break; fi
      echo "échec."
      ask_menu choice "Que faire ?" 1 "retry|Ressaisir" "keep|Garder ce proxy quand même" "none|Continuer sans proxy"
      case $choice in keep) break ;; none) PROXY_URL=""; PROXY_USER=""; PROXY_PASS=""; break ;; esac
    done
  fi
  [ -n "$PROXY_URL" ] || return 0
  if ! is_unset PROXY_USER && [ -n "$PROXY_USER" ]; then PERSIST_PROXY=0; echo "  Proxy avec identifiant : utilisé pendant le script seulement."; fi
  if is_unset PERSIST_PROXY; then ask_yn PERSIST_PROXY "Rendre le proxy permanent (/etc/profile) ?" n; fi
}
wizard_updates() {
  if is_unset UPGRADE_MODE; then
    ask_menu UPGRADE_MODE "Mise à jour pendant la configuration :" 1 "full|Complète : système et tous les paquets (recommandé)" \
      "security|Système et paquets vulnérables (FreeBSD ; ailleurs, comme complète)" "none|Aucune"
  fi
  if is_unset AUTO_UPDATES; then
    ask_menu AUTO_UPDATES "Mises à jour automatiques ensuite, chaque jour :" 1 "keep|Ne rien changer" \
      "check|Vérifier et signaler par courriel à root" "security|Installer les correctifs de sécurité" "all|Installer toutes les mises à jour" "no|Désactiver"
  fi
  case $AUTO_UPDATES in
    security|all) if is_unset AUTO_REBOOT; then ask_menu AUTO_REBOOT "Redémarrage après une mise à jour automatique :" 1 "never|Jamais" "when-needed|Si nécessaire (noyau)"; fi ;;
  esac
  case $AUTO_UPDATES in
    check|security|all) if is_unset AUTO_TIME; then ask_text AUTO_TIME "Heure (HH:MM)" "04:30" valid_time; fi ;;
  esac
}
wizard_apps() {
  local k
  if ! is_unset APPS; then echo "  Applications fixées par option : ${APPS:-aucune}"
  else
    set --
    for k in $APP_KEYS; do if app_ok "$k"; then set -- "$@" "$k|$(app_label "$k")"; fi; done
    pick_multi APPS "Applications" "$@"
  fi
  if is_unset PKG_GROUPS; then
    pick_multi PKG_GROUPS "Groupes de paquets" "development|Développement (git, cmake, gmake...)" \
      "security|Sécurité (lynis, AIDE)" "server-tools|Outils serveur (rsync, tmux, ncdu...)"
  fi
}
wizard_versions() {
  local want
  ask_yn want "Choisir des versions ou d'autres paquets (PHP, Node.js, PostgreSQL, Java, Python...) ?" n
  [ "$want" = 1 ] || return 0
  if is_unset PHP_VER; then ask_text PHP_VER "PHP, version X.Y (ex. 8.4)" "" valid_php; fi
  if is_unset NODE_VER; then ask_text NODE_VER "Node.js, version majeure (ex. 24)" "" valid_num; fi
  if is_unset PG_VER; then ask_text PG_VER "PostgreSQL (ex. 18)" "" valid_num; fi
  if is_unset JAVA_VERS; then ask_text JAVA_VERS "Java (ex. 21)" "" valid_numlist; fi
  if is_unset PYTHON_VERS; then ask_text PYTHON_VERS "Python supplémentaires (ex. 3.13)" "" valid_pylist; fi
  if is_unset USER_PKGS; then ask_text USER_PKGS "Autres paquets (ex. nginx,git)" "" valid_pkgs; fi
}
wizard_security() {
  if [ "$JAILED" = 0 ] && is_unset FIREWALL; then
    ask_menu FIREWALL "Pare-feu :" 1 "keep|Le laisser dans son état" "enable|L'activer : SSH autorisé, le reste fermé"
  fi
  if [ "$FIREWALL" = enable ] && is_unset OPEN_PORTS; then ask_text OPEN_PORTS "Autres ports TCP à ouvrir à tous (ex. 80,443, vide = aucun)" "" valid_ports; fi
  if is_unset ADMIN_SOURCE && { has_app prometheus || has_app netdata || [ "$FIREWALL" = enable ]; }; then
    ask_text ADMIN_SOURCE "Réseau d'administration, seul autorisé pour la supervision (CIDR, vide = tous)" "" valid_cidr
  fi
  if [ "$OS" != OpenBSD ] && is_unset HARDENING; then ask_yn HARDENING "Appliquer les réglages de durcissement de $OS (processus des autres utilisateurs masqués...) ?" n; fi
  if [ -z "$HYPERVISOR" ] && [ "$JAILED" = 0 ] && is_unset FIRMWARE; then
    ask_menu FIRMWARE "Microcode du processeur :" 1 "no|Ne rien faire" "apply|Installer les correctifs du fabricant"
  fi
  if is_unset REBOOT; then
    ask_menu REBOOT "Si un redémarrage est nécessaire à la fin :" 1 "ask|Me demander" "no|Ne pas redémarrer" "yes|Redémarrer automatiquement (dans 1 min)"
  fi
}
# apply_defaults : valeur par défaut de chaque réglage non choisi, puis dépendances.
apply_defaults() {
  local d
  default PROXY_USER ""
  if is_unset PROXY_URL; then                       # sans question : direct, sinon proxy par défaut
    if net_test ""; then PROXY_URL=""; PROXY_SRC="accès direct"
    else
      PROXY_URL=$(suggest_proxy); PROXY_SRC="auto, non vérifié"
      if [ -n "$PROXY_URL" ] && net_test "$(norm_proxy "$PROXY_URL")"; then PROXY_SRC="auto"
      else note "Accès à Internet non vérifié : préciser --proxy hôte:port si un proxy est nécessaire."; fi
    fi
  fi
  if [ -n "$PROXY_URL" ]; then PROXY_URL=$(norm_proxy "$PROXY_URL"); else PROXY_USER=""; PROXY_PASS=""; fi
  if [ -n "$PROXY_USER" ] && [ -z "$PROXY_PASS" ]; then note "Identifiant proxy « $PROXY_USER » sans mot de passe (variable PROXY_PASS vide)."; fi
  cred_ascii || note "$ACCENTS"
  for d in "NO_PROXY_LIST:$DEFAULT_NO_PROXY" PERSIST_PROXY:0 UPGRADE_MODE:full AUTO_UPDATES:keep AUTO_REBOOT:never AUTO_TIME: \
           FIREWALL:keep ADMIN_SOURCE: OPEN_PORTS: HARDENING:0 FIRMWARE:no GUEST_TOOLS:auto ZFS_CARE:1 APPS: PKG_GROUPS: \
           PHP_VER: NODE_VER: PG_VER: JAVA_VERS: PYTHON_VERS: USER_PKGS:; do
    default "${d%%:*}" "${d#*:}"
  done
  case $AUTO_UPDATES in
    no|keep) if [ "$AUTO_REBOOT" != never ] || [ -n "$AUTO_TIME" ]; then note "--auto-reboot et --auto-time ignorés : préciser aussi --auto-updates."; fi
             AUTO_REBOOT=never; AUTO_TIME="" ;;
    check)   if [ "$AUTO_REBOOT" != never ]; then note "--auto-reboot ignoré : rien n'est installé en mode « check »."; AUTO_REBOOT=never; fi ;;
  esac
  AUTO_TIME=${AUTO_TIME:-04:30}
  if [ "$JAILED" = 1 ]; then
    if [ "$FIREWALL" = enable ]; then note "Jail : --firewall enable ignoré."; FIREWALL=keep; fi
    HARDENING=0; ZFS_CARE=0; AUTO_REBOOT=never
  fi
  if [ -n "$HYPERVISOR" ] || [ "$JAILED" = 1 ]; then
    if [ "$FIRMWARE" = apply ]; then note "Machine virtuelle ou jail : microcode laissé à l'hôte."; FIRMWARE=no; fi
  fi
  [ -n "$HYPERVISOR" ] || GUEST_TOOLS=no
  if has_app bruteforce && [ "$FIREWALL" != enable ]; then note "« bruteforce » n'agit qu'avec --firewall enable : ignoré."; fi
  if [ -n "$OPEN_PORTS" ] && [ "$FIREWALL" != enable ]; then note "--open n'agit qu'avec --firewall enable : ignoré."; fi
  if is_unset REBOOT; then if [ "$INTERACTIVE" = 1 ]; then REBOOT=ask; else REBOOT=no; fi; fi
}
# row LIBELLÉ VALEUR : colonnes alignées (les octets de suite UTF-8 ne comptent pas).
row() {
  local w
  w=$(printf %s "$1" | LC_ALL=C tr -d '\200-\277' | wc -c); w=$((24 - w))
  printf '  %s%*s %s\n' "$1" "$w" "" "$2"
}
recap() {
  row "Système" "$OS_LABEL ($ARCH)$( [ "$PKGBASE" = 1 ] && echo ', base en paquets')${HYPERVISOR:+, VM $HYPERVISOR}$( [ "$JAILED" = 1 ] && echo ', jail')"
  row "Proxy" "${PROXY_URL:-aucun}${PROXY_USER:+ (identifiant : $PROXY_USER)}${PROXY_SRC:+ [$PROXY_SRC]}"
  [ -z "$PROXY_URL" ] || row "  sans proxy | permanent" "$NO_PROXY_LIST | $(yn "$PERSIST_PROXY")"
  row "Mise à jour maintenant" "$UPGRADE_MODE"
  case $AUTO_UPDATES in
    keep) row "Mises à jour auto." "inchangées" ;;
    no)   row "Mises à jour auto." "désactivées" ;;
    *)    row "Mises à jour auto." "$AUTO_UPDATES, $AUTO_TIME, redémarrage : $( [ "$AUTO_REBOOT" = never ] && echo jamais || echo 'si nécessaire')" ;;
  esac
  row "Pare-feu" "$( [ "$FIREWALL" = enable ] && echo "activé ; ports ouverts à tous : SSH${OPEN_PORTS:+,$OPEN_PORTS}" || echo 'état inchangé')"
  row "Supervision : accès" "${ADMIN_SOURCE:-toutes les adresses}"
  [ "$OS" = OpenBSD ] || row "Durcissement" "$(yn "$HARDENING")"
  row "Microcode" "$FIRMWARE"
  row "Agent invité" "$GUEST_TOOLS"
  row "Applications" "${APPS:-aucune}"
  row "Groupes" "${PKG_GROUPS:-aucun}"
  row "Versions" "${PHP_VER:+PHP $PHP_VER }${NODE_VER:+Node.js $NODE_VER }${PG_VER:+PostgreSQL $PG_VER }${JAVA_VERS:+Java $JAVA_VERS }${PYTHON_VERS:+Python $PYTHON_VERS }${USER_PKGS:+paquets $USER_PKGS}"
  row "Redémarrage final" "$REBOOT"
  row "Mode" "$( [ "$DRY_RUN" = 1 ] && echo 'SIMULATION (aucune modification)' || echo 'réel')"
  printf '%s' "$NOTICES" | sed 's/^/  ! /'
}
wizard() {
  local go
  printf '\nConfigBSD %s : %s (%s)\n' "$SCRIPT_VERSION" "$OS_LABEL" "$ARCH"
  echo "Entrée = valeur proposée. Ctrl+C = abandon (rien n'est encore modifié)."
  title "1/5 Proxy";                  wizard_proxy
  title "2/5 Mises à jour";           wizard_updates
  title "3/5 Applications";           wizard_apps
  title "4/5 Versions et paquets";    wizard_versions
  title "5/5 Sécurité et redémarrage"; wizard_security
  apply_defaults
  title "Récapitulatif";              recap
  echo
  ask_yn go "Lancer la configuration$( [ "$DRY_RUN" = 1 ] && echo ' (simulation)') ?" o
  [ "$go" = 1 ] || { echo "Abandon : rien n'a été modifié."; exit 0; }
}

# =========================== 9. MISES À JOUR =================================
# guard_ssh_before / guard_ssh_after : une mise à jour du système de base en paquets a déjà
# remplacé un /etc/pam.d/sshd personnalisé et coupé l'accès SSH (FreeBSD, bogue 296383).
# Les fichiers sont copiés avant, comparés après ; en cas d'écart, pas de redémarrage.
guard_ssh_before() {
  run mkdir -p "$LOG_DIR/avant"
  try cp -Rp /etc/ssh /etc/pam.d "$LOG_DIR/avant/"
}
guard_ssh_after() {
  [ "$DRY_RUN" = 0 ] || return 0
  local f
  for f in ssh/sshd_config pam.d/sshd; do
    if [ -f "$LOG_DIR/avant/$f" ] && ! cmp -s "$LOG_DIR/avant/$f" "/etc/$f"; then
      SSH_SUSPECT=1; warn "/etc/$f a changé pendant la mise à jour : le comparer à $LOG_DIR/avant/$f avant de fermer cette session ou de redémarrer."
    fi
  done
  sshd_ok || { SSH_SUSPECT=1; warn "Configuration de sshd invalide (sshd -t) : la corriger avant de fermer cette session ou de redémarrer."; }
}
# sshd_ok : configuration de sshd valide, ou sshd jamais lancé (pas encore de clé d'hôte).
sshd_ok() { ls /etc/ssh/ssh_host_*_key >/dev/null 2>&1 || return 0; "$(command -v sshd || echo /usr/sbin/sshd)" -t >/dev/null 2>&1; }
# upgrade_base : correctifs du système de base, sans jamais changer de version.
upgrade_base() {
  local i
  local rc
  case $OS in
    FreeBSD)
      if [ "$JAILED" = 1 ] && [ "$PKGBASE" = 0 ]; then info "Jail : système de base laissé à l'hôte."; return 0; fi
      if [ "$DRY_RUN" = 1 ] || bectl check >/dev/null 2>&1; then try bectl create "configbsd-$(date +%Y%m%d-%H%M%S)"; fi      # retour arrière (ZFS)
      guard_ssh_before
      if [ "$PKGBASE" = 1 ]; then run pkg upgrade -y -r FreeBSD-base
      else run env PAGER=cat freebsd-update --not-running-from-cron fetch install; fi
      guard_ssh_after ;;
    OpenBSD)
      if [ "$NO_SYSPATCH" = 1 ]; then info "syspatch ne s'applique pas à ce système."; return 0; fi
      if [ "$DRY_RUN" = 1 ]; then run syspatch; return 0; fi
      # Code 2 : rien à installer, ou syspatch vient de se mettre à jour lui-même (à relancer)
      i=0
      while [ "$i" -lt 3 ] && [ -n "$(syspatch -c 2>/dev/null)" ]; do
        syspatch </dev/null; rc=$?; i=$((i + 1))
        case $rc in 0) REBOOT_NEEDED=1 ;; 2) ;; *) warn "syspatch a échoué (code $rc)."; break ;; esac
      done
      try fw_update ;;
    NetBSD) info "NetBSD ne publie pas de correctifs binaires entre deux versions : seuls les paquets sont mis à jour." ;;
  esac
}
do_upgrade() {
  if [ "$UPGRADE_MODE" = none ]; then info "Mise à jour : non demandée (--upgrade none)."; return 0; fi
  step "Mise à jour ($UPGRADE_MODE)"
  upgrade_base
  case $OS in
    FreeBSD)
      if [ "$UPGRADE_MODE" = security ]; then
        try pkg audit -F -q                       # code 1 : paquet vulnérable trouvé, pas un échec
        run pkg upgrade -y -v -r "$PORTS_REPO"
      else run pkg upgrade -y -r "$PORTS_REPO"; fi ;;
    OpenBSD) run pkg_add -Iu ;;
    NetBSD)  run pkgin -y upgrade ;;
  esac
}
# do_autoupdates : petit programme (UPDATER) lancé chaque jour par la table cron de root ;
# sa sortie est envoyée à root par courriel. Ne change jamais de version du système.
do_autoupdates() {
  local body
  local reb
  case $AUTO_UPDATES in
    keep) return 0 ;;
    no)   step "Mises à jour automatiques : désactivation"
          set_cron "" ""; [ ! -e "$UPDATER" ] || run rm -f "$UPDATER"; return 0 ;;
  esac
  step "Mises à jour automatiques : $AUTO_UPDATES, $AUTO_TIME"
  reb=""
  case $OS:$AUTO_UPDATES in
    FreeBSD:check)
      if [ "$PKGBASE" = 1 ]; then body="pkg update -q; pkg upgrade -n -q"; else body="freebsd-update cron; pkg update -q; pkg upgrade -n -q"; fi
      body="$body
pkg audit -F -q || true" ;;
    FreeBSD:*)
      if [ "$PKGBASE" = 1 ]; then
        body="B=$LOG_DIR/avant; mkdir -p \"\$B\"; cp -Rp /etc/ssh /etc/pam.d \"\$B/\"
pkg update -q; pkg upgrade -y -q -r FreeBSD-base
cmp -s \"\$B/pam.d/sshd\" /etc/pam.d/sshd || { echo \"/etc/pam.d/sshd a changé (original : \$B/pam.d/sshd) : redémarrage automatique suspendu.\"; NOREBOOT=1; }"
      elif [ "$JAILED" = 1 ]; then body="pkg update -q"
      else body="PAGER=cat freebsd-update cron install       # attente aléatoire d'une heure au plus
pkg update -q"; fi
      if [ "$AUTO_UPDATES" = security ]; then body="$body
pkg audit -F -q >/dev/null; pkg upgrade -y -q -v -r $PORTS_REPO"
      else body="$body
pkg upgrade -y -q -r $PORTS_REPO"; fi
      # shellcheck disable=SC2016  # développé par le programme écrit, pas ici
      reb='[ "$(freebsd-version -k)" = "$(uname -r)" ]' ;;
    OpenBSD:check) body="syspatch -c; pkg_add -Iun" ;;
    OpenBSD:*)
      body="LATER=0
if [ -n \"\$(syspatch -c)\" ]; then syspatch; [ \$? != 2 ] || syspatch; LATER=1; fi
pkg_add -Iu"
      # shellcheck disable=SC2016
      reb='[ "$LATER" = 0 ]' ;;
    NetBSD:check)  body="pkgin -y update >/dev/null; pkgin -n upgrade; pkg_admin fetch-pkg-vulnerabilities; pkg_admin audit" ;;
    NetBSD:*)      body="pkgin -y update >/dev/null; pkgin -y upgrade" ;;
  esac
  if [ "$AUTO_REBOOT" = when-needed ]; then
    if [ -z "$reb" ]; then note "NetBSD : rien à redémarrer après une mise à jour de paquets ; --auto-reboot sans effet."
    else body="$body
# Redémarrage si nécessaire, jamais si sshd ne pourrait pas repartir
if [ -z \"\$NOREBOOT\" ] && ! $reb; then
  if sshd -t; then shutdown -r +5 'Mises à jour automatiques : redémarrage'; else echo 'sshd -t en échec : redémarrage suspendu.'; fi
fi"; fi
  fi
  if [ -n "$PROXY_URL" ]; then
    if [ "$PERSIST_PROXY" = 1 ] && [ -z "$PROXY_USER" ]; then body="http_proxy=$PROXY_URL https_proxy=$PROXY_URL no_proxy='$NO_PROXY_LIST'; export http_proxy https_proxy no_proxy
$body"
    else warn "Les mises à jour automatiques ne connaîtront pas le proxy (--persist-proxy, sans identifiant)."; fi
  fi
  write_file "$UPDATER" "#!/bin/sh -p
# Généré par ConfigBSD.sh $SCRIPT_VERSION : mises à jour automatiques ($AUTO_UPDATES), lancées par cron.
PATH=/sbin:/bin:/usr/sbin:/usr/bin:/usr/local/sbin:/usr/local/bin:/usr/pkg/sbin:/usr/pkg/bin; export PATH
NOREBOOT=
$body" 755 || return 0
  set_cron "${AUTO_TIME#*:} ${AUTO_TIME%:*} * * *" "$UPDATER"
}

# ============================= 10. PARE-FEU ==================================
# Règles : SSH ouvert, ports demandés ouverts, supervision limitée à ADMIN_SOURCE, ICMP
# utile, tout le reste fermé en entrée ; sorties libres.
# SSH « sans état » dans les deux sens : un filtre à états ne connaît pas les connexions
# ouvertes avant son activation et couperait la session en cours.
ssh_ports() {
  local p
  p=$( { "$(command -v sshd || echo /usr/sbin/sshd)" -T 2>/dev/null | awk '$1 == "port" {print $2}'
         [ -z "$SSH_CONNECTION" ] || echo "$SSH_CONNECTION" | awk '{print $4}'; } | grep -E '^[0-9]+$' | sort -u | tr '\n' ' ')
  echo "${p:-22}"
}
pf_rules() {
  local p
  local ssh
  local list
  ssh=$(ssh_ports); list=""
  for p in $ssh; do list="$list${list:+, }$p"; done
  echo "# Généré par ConfigBSD.sh $SCRIPT_VERSION. Contrôler : pfctl -nf /etc/pf.conf ; recharger : pfctl -f /etc/pf.conf"
  echo "set skip on lo$( [ "$OS" = FreeBSD ] && echo 0)"
  [ -z "$ADMIN_SOURCE" ] || echo "table <admin> persist { $ADMIN_SOURCE }"
  has_app bruteforce && echo "table <bruteforce> persist"
  echo "block in all"
  echo "pass out all"
  if [ -n "$ADMIN_SOURCE" ]; then
    echo "# SSH depuis le réseau d'administration : toujours accepté"
    echo "pass in quick proto tcp from <admin> to any port { $list } no state"
    echo "pass out quick proto tcp from any port { $list } to <admin> no state"
  fi
  if has_app bruteforce; then
    echo "# SSH ailleurs : plus de 10 connexions par minute = adresse bloquée une heure (cron)"
    echo "block in quick proto tcp from <bruteforce> to any port { $list }"
    echo "pass in quick proto tcp to any port { $list } flags any keep state (max-src-conn-rate 10/60, overload <bruteforce>)"
  else
    echo "# SSH : sans état, pour ne pas couper une session ouverte avant ces règles"
    echo "pass in quick proto tcp to any port { $list } no state"
    echo "pass out quick proto tcp from any port { $list } to any no state"
  fi
  [ -z "$OPEN_PORTS" ] || echo "pass in proto tcp to any port { $(echo "$OPEN_PORTS" | sed 's/,/, /g') }"
  for p in $MON_PORTS; do echo "pass in proto tcp from $( [ -n "$ADMIN_SOURCE" ] && echo '<admin>' || echo any) to any port $p"; done
  echo "pass in inet proto icmp icmp-type { echoreq, unreach, timex, paramprob }"
  echo "pass inet6 proto icmp6 all allow-opts"
  echo "pass in inet6 proto udp from fe80::/10 port 547 to any port 546      # réponses DHCPv6"
}
npf_rules() {
  local p
  echo "# Généré par ConfigBSD.sh $SCRIPT_VERSION. Contrôler : npfctl validate ; recharger : npfctl reload"
  echo "group default {"
  echo "  pass final on lo0 all"
  echo "  block in all"
  echo "  # SSH : sans état, pour ne pas couper une session ouverte avant ces règles"
  for p in $(ssh_ports); do
    echo "  pass in final proto tcp to any port $p"
    echo "  pass out final proto tcp from any port $p"
  done
  echo "  pass stateful out final all"
  for p in $(echo "$OPEN_PORTS" | tr ',' ' '); do echo "  pass stateful in final proto tcp to any port $p"; done
  for p in $MON_PORTS; do echo "  pass stateful in final proto tcp from ${ADMIN_SOURCE:-any} to any port $p"; done
  echo "  pass in final family inet4 proto icmp all"
  echo "  pass in final family inet6 proto ipv6-icmp all"
  echo "  pass in final family inet6 proto udp from fe80::/10 port 547 to any port 546"
  echo "}"
}
# pf_ours FICHIER : règles absentes, écrites par ce script, ou d'origine (OpenBSD) ? Des
# règles posées par un administrateur ne sont jamais remplacées.
pf_ours() {
  [ -s "$1" ] || return 0
  grep -q '^# Généré par ConfigBSD.sh' "$1" && return 0
  [ "$OS" = OpenBSD ] || return 1
  [ "$(sed -e 's/#.*//' "$1" | tr -d ' \t' | grep -v '^$' | grep -vc -e '^setskiponlo$' -e '^blockreturn$' -e '^pass$' \
       -e '^blockreturninon!lo0prototcptoport6000:6010$' -e '^blockreturnoutlogproto{tcpudp}user_pbuild$')" = 0 ]
}
# fw_active : le pare-feu du système (pf, npf) filtre-t-il en ce moment ?
fw_active() {
  if [ "$OS" = NetBSD ]; then npfctl show 2>/dev/null | grep -q 'filtering:[[:space:]]*active'
  else pfctl -s info 2>/dev/null | grep -q '^Status: Enabled'; fi
}
# fw_load FICHIER : charge les règles sans vider les connexions en cours, puis active le
# filtre s'il ne l'est pas déjà (le demander deux fois est une erreur pour pfctl et npfctl).
fw_load() {
  if [ "$OS" = NetBSD ]; then npfctl reload "$1" && { fw_active || npfctl start; }
  else pfctl -q -f "$1" && { fw_active || pfctl -q -e; }; fi
}
# fw_back FICHIER : retour à l'état d'avant. FICHIER est la configuration du système, pas
# encore remplacée à ce moment ; le dossier de travail, lui, disparaît si la session est coupée.
fw_back() {
  case $OS:$FW_WAS in
    FreeBSD:0) pfctl -q -d ;;
    NetBSD:0)  npfctl stop ;;
    NetBSD:*)  npfctl reload "$1" ;;
    *)         pfctl -q -f "$1" ;;
  esac
}
# do_firewall : écrit, contrôle, charge, puis seulement rend permanent. En mode assistant,
# l'administrateur confirme depuis une seconde connexion ; sans réponse en 3 minutes,
# l'état d'avant est rétabli tout seul.
do_firewall() {
  [ "$FIREWALL" = enable ] || return 0
  step "Pare-feu"
  local conf
  local new
  local ok
  local dog
  conf=/etc/pf.conf; [ "$OS" != NetBSD ] || conf=/etc/npf.conf
  if [ "$OS" = NetBSD ]; then new=$(npf_rules); else new=$(pf_rules); fi
  if [ "$DRY_RUN" = 1 ]; then printf '%s\n' "$new" | sed 's/^/    /'; info "[simulation] écriture de $conf, contrôle, chargement, activation"; return 0; fi
  if [ "$OS" = FreeBSD ]; then
    if [ "$(sysrc -n firewall_enable 2>/dev/null)" = YES ] || [ "$(sysrc -n ipfilter_enable 2>/dev/null)" = YES ]; then
      warn "Un autre pare-feu (ipfw ou ipfilter) est activé : pf non configuré."; return 0
    fi
    kldload -n pf || { warn "Module pf introuvable : pare-feu non activé."; return 0; }
  fi
  if ! pf_ours "$conf"; then warn "$conf contient vos propres règles : conservées, pare-feu inchangé."; return 0; fi
  printf '%s\n' "$new" > "$WORK/regles"
  if [ "$OS" = NetBSD ]; then npfctl validate "$WORK/regles" >/dev/null; else pfctl -nf "$WORK/regles"; fi ||
    { warn "Règles refusées par le système : pare-feu inchangé."; return 0; }
  # État d'avant
  FW_WAS=0; if fw_active; then FW_WAS=1; fi
  [ -r "$conf" ] || [ "$FW_WAS" = 0 ] || { warn "$conf illisible : pare-feu inchangé."; return 0; }
  fw_load "$WORK/regles" || { warn "Chargement refusé : état précédent rétabli."; fw_back "$conf"; return 0; }
  if [ "$INTERACTIVE" = 1 ]; then
    ( trap '' HUP; sleep 180; [ -e "$WORK/confirme" ] || fw_back "$conf" ) >/dev/null 2>&1 </dev/null &
    dog=$!
    echo "  Règles actives, pas encore permanentes. Ouvrir maintenant une SECONDE connexion SSH."
    echo "  Sans réponse d'ici 3 minutes, l'état précédent est rétabli."
    ask_yn ok "La seconde connexion fonctionne-t-elle ?" n
    if [ "$ok" != 1 ]; then kill "$dog" 2>/dev/null; fw_back "$conf"; warn "Pare-feu : état précédent rétabli, rien n'a été enregistré."; return 0; fi
    : > "$WORK/confirme"; kill "$dog" 2>/dev/null
    fw_load "$WORK/regles"                           # au cas où le délai venait d'expirer
  fi
  write_file "$conf" "$new" 600 || return 0
  case $OS in
    FreeBSD) set_rc pf_enable=YES; set_rc pflog_enable=YES ;;
    NetBSD)  set_kv /etc/rc.conf.d/npf npf YES ;;
  esac
  info "Pare-feu actif et permanent ; règles dans $conf."
  if has_app bruteforce && [ "$OS" != NetBSD ]; then
    write_file /usr/local/sbin/configbsd-expire "#!/bin/sh -p
# Généré par ConfigBSD.sh : débloque les adresses SSH bloquées depuis plus d'une heure.
exec /sbin/pfctl -q -t bruteforce -T expire 3600 2>/dev/null" 755
    crontab -l 2>/dev/null | grep -q configbsd-expire || { crontab -l 2>/dev/null; echo "*/10 * * * * /usr/local/sbin/configbsd-expire"; } | crontab -
  fi
}

# ======================= 11. APPLICATIONS ET VERSIONS ========================
app_label() {
  case $1 in
    admin)      echo "Outils d'administration (bash, vim, git, htop, rsync, curl, jq...)" ;;
    reseau)     echo "Outils réseau (nmap, mtr, iperf3, socat)" ;;
    sudo)       echo "sudo" ;;
    prometheus) echo "Prometheus node_exporter (supervision, port 9100)" ;;
    netdata)    echo "Netdata (supervision temps réel, port 19999)" ;;
    nginx)      echo "nginx (serveur web ; ouvrir les ports avec --open 80,443)" ;;
    bruteforce) echo "Limitation des connexions SSH par pf (avec le pare-feu)" ;;
  esac
}
app_ok() {        # l'application existe-t-elle sur ce système ?
  case $1 in
    netdata)    [ "$OS" = FreeBSD ] ;;
    bruteforce) [ "$OS" != NetBSD ] && [ "$JAILED" = 0 ] ;;
    sudo)       [ "$OS" != OpenBSD ] ;;
    *)          return 0 ;;
  esac
}
app_admin() {
  case $OS in      # déjà dans le système de base : tmux (OpenBSD, NetBSD), fstat (équivalent de lsof)
    FreeBSD) pkg_install bash vim tmux git htop rsync curl wget jq tree unzip lsof ;;
    OpenBSD) pkg_install bash vim-- git htop rsync-- curl wget jq tree unzip-- ;;
    NetBSD)  pkg_install bash vim git htop rsync curl wget jq tree unzip ;;
  esac
}
app_reseau() {
  case $OS in
    FreeBSD) pkg_install nmap mtr-nox11 iperf3 socat bind-tools ;;
    OpenBSD) pkg_install nmap mtr-- iperf3 socat ;;
    NetBSD)  pkg_install nmap mtr iperf3 socat ;;
  esac
}
app_sudo() { pkg_install sudo && note "sudo : autoriser les administrateurs avec visudo (rien n'est accordé d'office)."; }
app_prometheus() { pkg_install node_exporter && { svc_enable node_exporter; mon_open "node_exporter" 9100; }; }
app_netdata() { pkg_install netdata && { svc_enable netdata; mon_open "Netdata, sans authentification" 19999; }; }
app_nginx() { pkg_install nginx && svc_enable nginx; }
app_bruteforce() { :; }                              # règles écrites par pf_rules
mon_open() {      # mon_open LIBELLÉ PORT : port de supervision, ouvert par do_firewall
  MON_PORTS="$MON_PORTS $2"
  note "$1 : port $2, $( [ "$FIREWALL" = enable ] && echo "ouvert à ${ADMIN_SOURCE:-tous (--admin-source pour restreindre)}" || echo 'non filtré par ce script (--firewall enable)')."
}
do_apps() {
  local k
  [ -n "$APPS$PKG_GROUPS" ] || return 0
  step "Applications"
  for k in $(echo "$APPS" | tr ',' ' '); do
    if app_ok "$k"; then info "-> $(app_label "$k")"; "app_$k"; else info "$(app_label "$k") : n'existe pas sur $OS, ignoré."; fi
  done
  for k in $(echo "$PKG_GROUPS" | tr ',' ' '); do
    case $k in
      development)  pkg_install git cmake gmake; [ "$OS" != FreeBSD ] || pkg_install pkgconf ;;
      security)     pkg_install lynis aide ;;
      server-tools) pkg_install rsync"$( [ "$OS" = OpenBSD ] && echo --)" ncdu ;;
    esac
  done
}
# do_versions : noms des paquets versionnés, différents sur chaque BSD.
do_versions() {
  local v
  [ -n "$PHP_VER$NODE_VER$PG_VER$JAVA_VERS$PYTHON_VERS$USER_PKGS" ] || return 0
  step "Versions et paquets supplémentaires"
  if [ -n "$PHP_VER" ]; then
    v=$(echo "$PHP_VER" | tr -d .)
    case $OS in FreeBSD) pkg_install "php$v" "php$v-extensions" ;; OpenBSD) pkg_install "php%$PHP_VER" ;; NetBSD) pkg_install "php$v" "php$v-fpm" ;; esac
  fi
  if [ -n "$NODE_VER" ]; then
    case $OS in
      FreeBSD) pkg_install "node$NODE_VER" "npm-node$NODE_VER" ;;
      OpenBSD) pkg_install node; note "OpenBSD ne fournit qu'une version de Node.js : vérifier avec node --version." ;;
      NetBSD)  pkg_install "nodejs>=$NODE_VER<$((NODE_VER + 1))" ;;
    esac
  fi
  if [ -n "$PG_VER" ]; then
    case $OS in
      OpenBSD) pkg_install postgresql-server; note "OpenBSD ne fournit qu'une version de PostgreSQL ; initialisation : /usr/local/share/doc/pkg-readmes/postgresql-server." ;;
      *)       pkg_install "postgresql$PG_VER-server" "postgresql$PG_VER-client"
               note "PostgreSQL $PG_VER : $( [ "$OS" = FreeBSD ] && echo 'sysrc postgresql_enable=YES, service postgresql initdb, puis start' || echo 'activer pgsql dans /etc/rc.conf.d (initialisation au premier démarrage)')." ;;
    esac
  fi
  for v in $(echo "$JAVA_VERS" | tr ',' ' '); do if [ "$OS" = OpenBSD ]; then pkg_install "jdk%$v"; else pkg_install "openjdk$v"; fi; done
  if [ -n "$PYTHON_VERS" ] && [ "$OS" = OpenBSD ]; then
    pkg_install python%3; note "OpenBSD ne fournit qu'une version de Python 3 : vérifier avec python3 --version."
  else
    for v in $(echo "$PYTHON_VERS" | tr ',' ' '); do pkg_install "python$(echo "$v" | tr -d .)"; done
  fi
  # shellcheck disable=SC2046  # liste de paquets, découpage voulu
  [ -z "$USER_PKGS" ] || pkg_install $(echo "$USER_PKGS" | tr ',' ' ')
}

# =========================== 12. AUTRES ÉTAPES ===============================
do_proxy() {
  step "Proxy"
  local cur
  export_proxy "$PROXY_URL"
  if [ -z "$PROXY_URL" ]; then info "Aucun proxy."; return 0; fi
  info "Proxy : $PROXY_URL${PROXY_USER:+ (identifiant $PROXY_USER)}"
  [ "$PERSIST_PROXY" = 1 ] || return 0
  if [ -n "$PROXY_USER" ]; then note "Proxy avec identifiant : rien n'est rendu permanent (le mot de passe serait lisible)."; return 0; fi
  cur=$( [ -r /etc/profile ] && grep -v '# configbsd$' /etc/profile)
  write_file /etc/profile "${cur:+$cur$NL}http_proxy=\"$PROXY_URL\" https_proxy=\"$PROXY_URL\" no_proxy=\"$NO_PROXY_LIST\"; export http_proxy https_proxy no_proxy # configbsd"
}
# do_time : horloge synchronisée par le démon du système de base (actif d'origine sur OpenBSD).
do_time() {
  [ "$JAILED" = 0 ] || return 0
  step "Synchronisation de l'heure"
  case $OS in
    FreeBSD)
      if service chronyd status >/dev/null 2>&1; then info "chronyd est déjà actif."; return 0; fi
      set_rc ntpd_sync_on_start=YES; svc_enable ntpd ;;
    *) svc_enable ntpd ;;
  esac
}
# do_guest_tools : agent de l'hyperviseur (arrêt propre, adresse IP, sauvegardes cohérentes).
do_guest_tools() {
  [ "$GUEST_TOOLS" = auto ] || return 0
  step "Agent invité ($HYPERVISOR)"
  case $OS:$HYPERVISOR in
    FreeBSD:kvm)    pkg_install qemu-guest-agent && { set_rc qemu_guest_agent_enable=YES
                      service qemu-guest-agent status >/dev/null 2>&1 || try service qemu-guest-agent start ||
                        note "Agent QEMU installé mais pas démarré : l'activer aussi dans les options de la VM, puis la redémarrer."; } ;;
    FreeBSD:vmware) pkg_install open-vm-tools-nox11 && svc_enable vmware-guestd vmware_guestd ;;
    FreeBSD:oracle) pkg_install virtualbox-ose-additions-nox11-72 && { set_rc vboxguest_enable=YES; set_rc vboxservice_enable=YES; REBOOT_NEEDED=1; } ;;
    FreeBSD:xen)    pkg_install xe-guest-utilities && svc_enable xenguest ;;
    OpenBSD:kvm)    pkg_install qemu-ga && { try rcctl enable qemu_ga; rcctl check qemu_ga >/dev/null 2>&1 || try rcctl start qemu_ga
                      note "Agent QEMU sur OpenBSD : dans Proxmox, régler le type de l'agent de la VM sur ISA."; } ;;
    NetBSD:vmware)  pkg_install open-vm-tools && svc_enable vmtools ;;
    *) info "Rien à ajouter : les pilotes sont dans le système de base." ;;
  esac
}
# do_firmware : microcode du processeur, sur machine physique seulement.
do_firmware() {
  [ "$FIRMWARE" = apply ] || return 0
  step "Microcode du processeur"
  case $OS in
    FreeBSD) pkg_install cpu-microcode && { set_rc microcode_update_enable=YES; try service microcode_update start; } ;;
    OpenBSD) run fw_update; note "Microcode : chargé au prochain démarrage." ;;
    NetBSD)  info "Non automatisé sur NetBSD : voir le paquet intel-microcode-netbsd." ;;
  esac
}
# do_hardening : liste de l'écran « System Hardening » de l'installateur de FreeBSD, limitée
# aux réglages réversibles à chaud ; NetBSD : security.curtain. OpenBSD : rien à ajouter.
do_hardening() {
  [ "$HARDENING" = 1 ] || return 0
  step "Durcissement"
  local k
  local list
  case $OS in
    FreeBSD) list="security.bsd.see_other_uids=0 security.bsd.see_other_gids=0 security.bsd.see_jail_proc=0 security.bsd.unprivileged_read_msgbuf=0 security.bsd.unprivileged_proc_debug=0 kern.randompid=1" ;;
    NetBSD)  list="security.curtain=1" ;;
    *) info "OpenBSD est durci d'origine : rien à changer."; return 0 ;;
  esac
  for k in $list; do
    set_kv /etc/sysctl.conf "${k%%=*}" "${k#*=}"
    if [ "$OS" = NetBSD ]; then try sysctl -w "$k"; else try sysctl "$k"; fi
  done
  note "Durcissement : un utilisateur ne voit plus les processus des autres ; un agent de supervision sans droits root les voit aussi moins."
}
# do_zfs : état quotidien et vérification des pools tous les 35 jours (periodic, FreeBSD).
do_zfs() {
  [ "$OS" = FreeBSD ] && [ "$ZFS_CARE" = 1 ] || return 0
  [ -n "$(zpool list -H -o name 2>/dev/null)" ] || return 0
  step "Surveillance ZFS"
  set_kv /etc/periodic.conf daily_status_zfs_enable '"YES"'
  set_kv /etc/periodic.conf daily_scrub_zfs_enable '"YES"'
}

# ==================== 13. BILAN ET PROGRAMME PRINCIPAL =======================
do_checks() {
  sshd_ok || { [ "$DRY_RUN" = 1 ] || { SSH_SUSPECT=1; warn "Configuration de sshd invalide (sshd -t)."; }; }
  [ "$DRY_RUN" = 0 ] && [ "$JAILED" = 0 ] || return 0
  case $OS in
    FreeBSD)
      if [ "$(freebsd-version -k 2>/dev/null)" != "$REL" ]; then REBOOT_NEEDED=1; fi
      fw_active || [ "$(sysrc -n firewall_enable 2>/dev/null)" = YES ] || note "Aucun pare-feu actif (--firewall enable)."
      pkg audit -q 2>/dev/null | head -n 5 | sed 's/^/  Paquet vulnérable : /' ;;
    NetBSD) fw_active || note "Aucun pare-feu actif (--firewall enable)." ;;
  esac
}
do_summary() {
  local rep
  step "Bilan"
  info "Durée : $(( $(date +%s) - START )) s | journal : $LOG_FILE"
  do_checks
  printf '%s' "$NOTICES" | while IFS= read -r r; do info "Remarque : $r"; done
  if [ "$N_WARN" -gt 0 ]; then printf '\n%s avertissement(s) :\n%s' "$N_WARN" "$WARNINGS"; else info "Terminé sans avertissement."; fi
  [ "$REBOOT_NEEDED" = 1 ] || return 0
  info "Redémarrage nécessaire pour appliquer les mises à jour (noyau)."
  if [ "$SSH_SUSPECT" = 1 ]; then warn "Redémarrage suspendu : vérifier d'abord l'accès SSH (voir ci-dessus)."; return 0; fi
  if [ "$REBOOT" = ask ] && [ "$INTERACTIVE" = 1 ] && [ "$DRY_RUN" = 0 ]; then
    ask_yn rep "Redémarrer maintenant ?" n; [ "$rep" = 0 ] || REBOOT=yes
  fi
  if [ "$REBOOT" = yes ]; then run shutdown -r +1 "ConfigBSD : redémarrage"; else info "Commande à lancer pour redémarrer : shutdown -r now"; fi
}
on_interrupt() {
  echo
  if [ "$STAGE" = questions ]; then echo "Abandon : rien n'a été modifié."
  else echo "Interruption : configuration incomplète, relancer le script pour la terminer." >&2; fi
  exit 130
}
# take_lock : une seule exécution à la fois. Aucune commande de verrou n'existe sur les trois
# BSD ; mkdir est atomique partout. Un verrou dont le processus a disparu est repris.
take_lock() {
  local pid
  local d
  d=/var/run/configbsd.lock
  if ! mkdir "$d" 2>/dev/null; then
    pid=$(cat "$d/pid" 2>/dev/null)
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then die "Une autre exécution est déjà en cours (processus $pid)."; fi
    rm -rf "$d"; mkdir "$d" || die "Verrou impossible : $d"
  fi
  LOCK=$d; echo $$ > "$d/pid"
}
# execute : toutes les étapes, dans l'ordre. Lancée dans un tube vers le journal ; son code
# retour passe par un fichier du dossier privé.
execute() {
  if [ "$INTERACTIVE" != 1 ]; then step "Récapitulatif"; recap; fi
  do_proxy
  step "Gestionnaire de paquets"
  pkg_setup || warn "Gestionnaire de paquets indisponible : les paquets ne seront pas installés."
  do_upgrade
  do_time
  do_guest_tools
  do_apps
  do_versions
  do_firmware
  do_hardening
  do_zfs
  do_autoupdates
  do_firewall
  do_summary
  if [ "$N_WARN" -gt 0 ]; then echo 2 > "$WORK/rc"; else echo 0 > "$WORK/rc"; fi
}
# Tout est dans des fonctions, appelées à la dernière ligne : un fichier tronqué ne peut pas
# être exécuté à moitié.
main() {
  umask 022
  clean_env
  init_state
  parse_args "$@"
  detect_system
  if [ "$(id -u)" = 0 ]; then WORK=$(mktemp -d /var/run/configbsd.XXXXXXXXXX)
  else
    [ "$DRY_RUN" = 1 ] || die "Ce script doit être lancé en tant que root (ou en simulation avec -n)."
    WORK=$(mktemp -d "${TMPDIR:-/tmp}/configbsd.XXXXXXXXXX")
  fi
  [ -d "$WORK" ] || die "Dossier de travail impossible à créer."
  trap cleanup EXIT
  trap on_interrupt INT TERM HUP
  if [ "$(id -u)" = 0 ]; then take_lock; fi
  if is_unset INTERACTIVE; then if [ -t 0 ]; then INTERACTIVE=1; else INTERACTIVE=0; fi; fi
  if [ "$INTERACTIVE" = 1 ]; then wizard; else apply_defaults; fi
  if [ "$(id -u)" = 0 ]; then
    mkdir -p "$LOG_DIR" && chmod 700 "$LOG_DIR"
    LOG_FILE="$LOG_DIR/configbsd-$(date +%Y%m%d-%H%M%S).log"
    ( umask 077; : > "$LOG_FILE" )
  else LOG_FILE=/dev/null; info "Simulation sans les droits root : pas de journal."; fi
  echo 1 > "$WORK/rc"                                # reste à 1 si l'exécution est interrompue
  if [ "$INTERACTIVE" = 1 ]; then recap >> "$LOG_FILE"; fi
  STAGE=execution                                    # ici : « execute » tourne dans un sous-shell
  execute 2>&1 | tee -i -a "$LOG_FILE"
  return "$(cat "$WORK/rc")"
}
{ main "$@"; exit $?; }      # accolades : coupée n'importe où, cette ligne est une erreur de syntaxe
