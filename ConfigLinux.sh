#!/bin/bash -p
# =============================================================================
#  ConfigLinux.sh - Point d'entrée unique : reconnaît le système, prépare le réseau,
#                   vérifie puis lance le script adapté
#  Version 2026.12.1                                        A exécuter en root
#  Dépôt   : https://github.com/Piq21max/scriptEnterprise-Linux  (licence MIT)
# -----------------------------------------------------------------------------
#  Script lancé selon le système
#    famille Red Hat (Fedora, RHEL, Alma, Rocky, Oracle, Amazon...) : ConfigEL.sh
#    Debian, Ubuntu et dérivés, Proxmox                             : ConfigDEB.sh
#    SUSE Linux Enterprise et openSUSE                              : ConfigSUSE.sh
#  Chacun reste utilisable seul. Ce lanceur ne modifie rien sur le système.
#
#  Utilisation
#    ./ConfigLinux.sh                 assistant
#    ./ConfigLinux.sh --yes [options] sans question ; options transmises au script
#    ./ConfigLinux.sh -n [...]        simulation (possible sans root)
#    ./ConfigLinux.sh --check         trouve et vérifie le script, sans le lancer
#    ./ConfigLinux.sh --help
#
#  Codes retour : ceux du script lancé (0 = OK | 1 = erreur | 2 = avertissements |
#                 130 = interrompu), et 3 = vérification de sécurité refusée.
#
#  Sécurité (raisons détaillées : docs/adr/ADR-011-lanceur.md)
#    - Rien n'est lancé sans que son empreinte SHA-256 soit celle inscrite ici (section 1).
#      La provenance du fichier (réseau, clé USB, proxy) n'a donc pas à être fiable.
#    - Le fichier est d'abord copié dans un dossier privé (droits 700, hors de /tmp),
#      vérifié là, puis lancé depuis là : il ne peut pas changer entre les deux.
#    - Téléchargement en HTTPS seulement, sans redirection, certificat toujours contrôlé,
#      taille limitée, configuration personnelle de curl et de wget ignorée.
#    - Environnement remis à zéro : ni BASH_ENV, ni LD_PRELOAD, ni fonctions importées ;
#      seules les variables de la liste ENV_KEEP passent au script lancé.
#    - Mot de passe du proxy : jamais en argument (visible dans ps), ni sur disque, ni affiché.
#    - Refuse d'être lu depuis un tube (curl | bash) : un téléchargement coupé serait
#      exécuté à moitié. Tout le code est dans des fonctions, appelées à la dernière ligne.
# =============================================================================

# shellcheck disable=SC2034,SC2329  # variables et fonctions utilisées par leur nom (SUM_*, valid_proxy, trap)
if [[ ! -f ${BASH_SOURCE[0]:-} ]]; then
  echo "ConfigLinux.sh doit être enregistré dans un fichier avant d'être lancé (pas de « curl | bash »)." >&2
  exit 3
fi
# Mode privilégié de bash : BASH_ENV et les fonctions héritées sont ignorées, même si le
# script a été lancé par « bash ConfigLinux.sh ».
if [[ $- != *p* ]]; then exec /bin/bash -p -- "${BASH_SOURCE[0]}" "$@"; fi

# ===================== 1. CONFIGURATION ET EMPREINTES =======================
readonly SCRIPT_VERSION="2026.12.1"          # = étiquette « v2026.12.1 » du dépôt
readonly SOURCE_URL="https://raw.githubusercontent.com/Piq21max/scriptEnterprise-Linux"
# « version empreinte » de chaque script. Écrites par outils/empreintes.sh : ne pas les
# modifier à la main.
readonly SUM_ConfigEL="8.8 ead65a8e58eed8e64e2549b8f26f9732f35cfb35a959a5d3b30b24440f0f9208"
readonly SUM_ConfigDEB="1.1 10a52c31863d1ba1306cf64c4eaa195acbf711ffc83301c33922ab7b263ddbf9"
readonly SUM_ConfigSUSE="1.0 dee79ad8bf3522dfdc7e3516eefac08329e6281866c74972d8ee4f158df87a4f"
DEFAULT_PROXY=""     # proxy proposé, et utilisé par --yes si Internet ne répond pas en direct
readonly TEST_URL="https://raw.githubusercontent.com/"
readonly MAX_KB=2048                         # taille maximale acceptée d'un script
# Seules variables transmises au script lancé
readonly ENV_KEEP="PATH HOME TERM LANG LANGUAGE LC_ALL LC_CTYPE LC_MESSAGES TZ USER LOGNAME SHELL
  SSH_CONNECTION SUDO_USER SUDO_UID SUDO_GID PROXY_URL PROXY_USER PROXY_PASS UBUNTU_PRO_TOKEN
  http_proxy https_proxy no_proxy HTTP_PROXY HTTPS_PROXY NO_PROXY"

# ============================ 2. ÉTAT INTERNE ================================
readonly U="__unset__"
SELF_DIR="" WORK="" CHILD="" CHILD_FILE="" CHILD_VERSION="" EXPECTED="" ORIGIN="" OS_NAME=""
MODE=run              # run | check | help
SOURCE=auto           # auto | local (--offline) | download (--download)
REF="v$SCRIPT_VERSION" USER_SHA="" INTERACTIVE="" DRY_RUN=0
ARGS=()               # options transmises au script lancé
WARNINGS=(); NOTICES=()

# ============================ 3. OUTILS GÉNÉRAUX =============================
info() { printf '%(%T)T [INFO]   %s\n' -1 "$*"; }
warn() { printf '%(%T)T [AVERT]  %s\n' -1 "$*" >&2; WARNINGS+=("$*"); }
die()  { printf '%(%T)T [ERREUR] %s\n' -1 "$*" >&2; exit 1; }
step() { printf '\n===== %s =====\n' "$*"; }
is_unset()  { [[ ${!1} == "$U" ]]; }                          # is_unset VAR : réglage pas encore choisi
need_arg() { (( $# >= 2 )) || die "L'option $1 attend une valeur."; }   # need_arg OPTION VALEUR...
# refuse MESSAGE : arrêt pour raison de sécurité (code 3), tracé dans le journal système.
refuse() {
  printf '%(%T)T [SÉCURITÉ] %s\n' -1 "$*" >&2
  audit "refus : $*"
  exit 3
}
# audit TEXTE : une ligne dans le journal du système (journalctl -t configlinux).
audit() {
  (( EUID == 0 )) && command -v logger >/dev/null 2>&1 && logger -t configlinux -- "$* (lancé par ${SUDO_USER:-root})" 2>/dev/null
  return 0
}
cleanup() { [[ -z $WORK ]] || rm -rf -- "$WORK"; }
# clean_env : ne garde que ENV_KEEP. Sans root (simulation, tests), PATH, TMPDIR et
# OS_RELEASE sont conservés ; en root, PATH est imposé et OS_RELEASE ignoré.
clean_env() {
  local v keep=" ${ENV_KEEP//$'\n'/ } "
  if (( EUID == 0 )); then PATH=/usr/sbin:/usr/bin:/sbin:/bin
  else keep+="OS_RELEASE TMPDIR "; fi
  while IFS= read -r v; do
    [[ $keep == *" $v "* ]] || unset -v "$v" 2>/dev/null || export -n "${v?}"
  done < <(compgen -e)
  export PATH
  unset -v CDPATH GLOBIGNORE; IFS=$' \t\n'
}
# open_to_all CHEMIN : modifiable par tous les utilisateurs ? Dans le doute (stat absent ou en
# échec), répond oui : un contrôle impossible ne doit jamais passer pour un contrôle réussi.
open_to_all() { local m; m=$(stat -L -c %a -- "$1" 2>/dev/null); [[ ! $m =~ ^[0-7]+$ ]] || (( 8#$m & 2 )); }
# make_workdir : dossier privé. /run (root seul, vidé au redémarrage) plutôt que /tmp.
make_workdir() {
  local base=${TMPDIR:-/tmp}
  if (( EUID == 0 )); then
    base=/run
    if [[ ! -d $base || ! -O $base || -L $base ]] || open_to_all "$base"; then base=/root; fi
  fi
  WORK=$(mktemp -d "$base/configlinux.XXXXXXXXXX") || die "Impossible de créer un dossier de travail dans $base."
  [[ -d $WORK && -O $WORK && ! -L $WORK ]] || refuse "Dossier de travail douteux : $WORK"
  chmod 700 "$WORK"
}

# ============================ 4. RÉSEAU ET PROXY =============================
cfg_escape() {          # valeur entre guillemets pour « curl -K » ; un retour à la ligne y ajouterait une option
  local s=${1//\\/\\\\}
  s=${s//\"/\\\"}; s=${s//$'\n'/\\n}; printf '%s' "${s//$'\r'/\\r}"
}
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
norm_proxy() { local u=$1; [[ $u == *://* ]] || u="http://$u"; printf '%s' "${u%/}"; }
proxy_hostport() { local h=${PROXY_URL#*://}; printf '%s' "${h%/}"; }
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
hide_cred() {
  local s=""
  [[ $1 == *@* ]] || { printf '%s' "$1"; return; }
  [[ $1 == *://* ]] && s="${1%%://*}://"
  printf '%s***@%s' "$s" "${1##*@}"
}
# saved_proxy : proxy déjà enregistré pour dnf / yum, apt ou zypper (vide si aucun).
saved_proxy() {
  sed -n -e 's/^proxy *= *\(..*\)$/\1/p' -e 's/^Acquire::https\{0,1\}::[Pp]roxy *"\(.*\)";.*/\1/p' \
    -e 's/^HTTPS\{0,1\}_PROXY="\(..*\)"$/\1/p' \
    /etc/dnf/dnf.conf /etc/yum.conf /etc/apt/apt.conf /etc/apt/apt.conf.d/* /etc/sysconfig/proxy 2>/dev/null | head -n 1
}
suggest_proxy() {
  local p=${https_proxy:-${HTTPS_PROXY:-${http_proxy:-${HTTP_PROXY:-}}}}
  [[ -n $p ]] || p=$(saved_proxy)
  p=${p:-$DEFAULT_PROXY}
  [[ $p == *@* ]] && p="${p%%://*}://${p##*@}"     # retire d'éventuels identifiants
  printf '%s' "$p"
}
valid_proxy() {
  local re='^(https?://)?([A-Za-z0-9._-]+|\[[0-9A-Fa-f:]+\]):[0-9]{1,5}/?$'
  [[ -z $1 || $1 =~ $re ]] && return 0
  echo "  Format attendu : hôte:port ou http://hôte:port (ex. proxy.exemple.local:8080)"; return 1
}
# net_test PROXY : l'hébergement des scripts répond-il (directement si PROXY est vide) ?
net_test() {
  local c
  if command -v curl >/dev/null 2>&1; then c=$(http_code "$TEST_URL" "$1"); [[ $c == [23]* ]]; return; fi
  command -v wget >/dev/null 2>&1 || return 1
  wget_cmd "$1" -q --spider --tries=1 --timeout=8 --max-redirect=0 "$TEST_URL" 2>/dev/null
  [[ $? == [08] ]]                                  # 8 : le serveur a répondu (redirection)
}
# wget_cmd PROXY OPTIONS... : proxy donné par l'environnement de cette seule commande. HTTPS
# est garanti par l'adresse (constante) et par le refus des redirections : --https-only de
# wget ne s'applique pas à un fichier seul.
wget_cmd() {
  local px=$1; shift
  if [[ -z $px ]]; then wget --no-config --no-proxy "$@"; return; fi
  [[ -n $PROXY_USER ]] && px="${px%%://*}://$(urlencode "$PROXY_USER"):$(urlencode "$PROXY_PASS")@$(proxy_hostport)"
  https_proxy=$px wget --no-config "$@"
}
# fetch URL FICHIER : téléchargement strict. curl, ou wget s'il manque (Debian minimale).
fetch() {
  local a rc px=$PROXY_URL; is_unset PROXY_URL && px=""
  ( ulimit -f "$MAX_KB"                             # limite tenue même si le serveur tait la taille
    if command -v curl >/dev/null 2>&1; then
      a=(-q --proto '=https' --tlsv1.2 -fsS --max-redirs 0 --max-filesize $(( MAX_KB * 1024 ))
         --connect-timeout 15 --max-time 180 --retry 2 -o "$2")
      if [[ -z $px ]]; then curl "${a[@]}" --noproxy '*' "$1"
      elif [[ -z $PROXY_USER ]]; then curl "${a[@]}" --proxy "$px" "$1"
      else printf 'proxy-user = "%s"\n' "$(cfg_escape "$PROXY_USER:$PROXY_PASS")" | curl "${a[@]}" --proxy "$px" -K - "$1"; fi
    elif command -v wget >/dev/null 2>&1; then
      wget_cmd "$px" -nv --max-redirect=0 --tries=2 --timeout=30 -O "$2" "$1"
    else echo "Ni curl ni wget." >&2; exit 127; fi )
  rc=$?
  case $rc in
    0) return 0 ;;
    127) warn "curl et wget sont absents : installer l'un des deux, ou copier $CHILD.sh à côté de ce lanceur." ;;
    22|8) warn "Fichier refusé par le serveur ou par le proxy : $1" ;;
    60|77) warn "Certificat HTTPS refusé. Si le proxy déchiffre le trafic, installer d'abord le certificat racine de l'entreprise dans le système." ;;
    *) warn "Téléchargement impossible (code $rc) : $1" ;;
  esac
  return 1
}

# ======================== 5. QUESTIONS (assistant) ===========================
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
# prepare_network : règle PROXY_URL, PROXY_USER et PROXY_PASS, transmis au script lancé,
# qui ne repose alors pas la question.
prepare_network() {
  local use def=o auth choice sugg
  step "Réseau"
  if ! is_unset PROXY_URL; then                     # option --proxy / --no-proxy ou variable
    if [[ -n $PROXY_URL ]]; then
      valid_proxy "$PROXY_URL" >/dev/null || die "Proxy invalide : $(hide_cred "$PROXY_URL") (hôte:port, sans identifiant : voir --proxy-user)"
      PROXY_URL=$(norm_proxy "$PROXY_URL")
      if [[ -n $PROXY_USER && -z $PROXY_PASS ]] && (( INTERACTIVE )); then ask_secret PROXY_PASS "Mot de passe de $PROXY_USER (masqué)"; fi
    fi
    if net_test "$PROXY_URL"; then info "Proxy imposé : ${PROXY_URL:-aucun} ; Internet répond."
    else warn "Proxy imposé : ${PROXY_URL:-aucun} ; Internet ne répond pas."; fi
    return 0
  fi
  if (( ! INTERACTIVE )); then
    if net_test ""; then info "Accès direct à Internet."; return 0; fi
    sugg=$(suggest_proxy)
    if [[ -n $sugg ]] && valid_proxy "$sugg" >/dev/null && net_test "$(norm_proxy "$sugg")"; then
      PROXY_URL=$(norm_proxy "$sugg"); info "Internet répond par le proxy $PROXY_URL."; return 0
    fi
    warn "Internet ne répond pas : préciser --proxy hôte:port si un proxy est nécessaire."
    return 0
  fi
  if net_test ""; then
    info "Internet répond sans proxy."; def=n
    [[ $MODE == run ]] || return 0                  # --check, --script-help : pas de question inutile
  else info "Internet ne répond pas en direct."; fi
  ask_yn use "Utiliser un proxy ?" "$def"
  PROXY_URL=""; (( use )) || { PROXY_USER=""; PROXY_PASS=""; return 0; }
  sugg=$(suggest_proxy)
  while :; do
    ask_text PROXY_URL "Adresse du proxy (« - » ou vide = aucun)" "$sugg" valid_proxy
    [[ -n $PROXY_URL ]] || { PROXY_USER=""; PROXY_PASS=""; return 0; }
    PROXY_URL=$(norm_proxy "$PROXY_URL"); sugg=$PROXY_URL
    ask_yn auth "Ce proxy demande-t-il un identifiant ?" "$( [[ -n $PROXY_USER ]] && echo o || echo n)"
    if (( auth )); then ask_text PROXY_USER "Identifiant" "$PROXY_USER"; ask_secret PROXY_PASS "Mot de passe (masqué)"
    else PROXY_USER=""; PROXY_PASS=""; fi
    if net_test "$PROXY_URL"; then info "Internet répond par ce proxy."; return 0; fi
    echo "  Internet ne répond pas par ce proxy."
    ask_menu choice "Que faire ?" 1 "retry|Ressaisir" "keep|Garder ce proxy quand même" "none|Continuer sans proxy"
    case $choice in
      keep) return 0 ;;
      none) PROXY_URL=""; PROXY_USER=""; PROXY_PASS=""; return 0 ;;
    esac
  done
}

# ========================= 6. RECONNAISSANCE DU SYSTÈME ======================
osr_get() {
  local line v=""
  while IFS= read -r line || [[ -n $line ]]; do
    [[ $line == "$1="* ]] && v=${line#*=}
  done < "$OS_RELEASE"
  v=${v%$'\r'}
  if [[ $v == \"*\" || $v == \'*\' ]]; then v=${v:1:${#v}-2}; fi
  printf '%s' "$v"
}
# detect_child : choisit le script (CHILD). Le détail (version, support, systèmes refusés)
# est l'affaire du script lancé, qui se vérifie lui-même.
detect_child() {
  case $(uname -s) in
    *BSD|DragonFly) die "$(uname -sr) : utiliser ConfigBSD.sh (docs/configbsd.md du dépôt)." ;;
  esac
  OS_RELEASE=${OS_RELEASE:-/etc/os-release}
  [[ -r $OS_RELEASE ]] || OS_RELEASE=/usr/lib/os-release
  [[ -r $OS_RELEASE ]] || die "Fichier os-release introuvable : distribution non reconnue."
  local id like tools t
  id=$(osr_get ID); id=${id,,}; like=" $(osr_get ID_LIKE) "; OS_NAME=$(osr_get PRETTY_NAME)
  OS_NAME=${OS_NAME//[^[:print:]]/}; OS_NAME=${OS_NAME:-${id:-inconnu}}
  case $id in
    fedora|rhel|centos|ol|almalinux|rocky|scientific|amzn) CHILD=ConfigEL ;;
    debian|ubuntu)                                         CHILD=ConfigDEB ;;
    sles|sled|sles_sap|sle_hpc|opensuse-*)                 CHILD=ConfigSUSE ;;
    alpine) die "$OS_NAME : utiliser les modèles du dossier conteneurs/ du dépôt (en machine virtuelle : cloud-init)." ;;
    *) case $like in
         *" suse "*|*" opensuse "*)               CHILD=ConfigSUSE ;;
         *" debian "*|*" ubuntu "*)               CHILD=ConfigDEB ;;
         *" rhel "*|*" fedora "*|*" centos "*)    CHILD=ConfigEL ;;
         *) die "Distribution non prise en charge : $OS_NAME (ni Red Hat, ni Debian, ni SUSE, ni dérivée)." ;;
       esac ;;
  esac
  # Garde-fou : le gestionnaire de paquets attendu est bien là
  case $CHILD in ConfigEL) tools="dnf yum dnf5 rpm-ostree" ;; ConfigDEB) tools=apt-get ;; ConfigSUSE) tools="zypper transactional-update" ;; esac
  for t in $tools; do command -v "$t" >/dev/null 2>&1 && return 0; done
  die "$OS_NAME : aucun gestionnaire de paquets attendu (${tools// /, }) ; système incohérent."
}

# ====================== 7. OBTENTION ET VÉRIFICATION =========================
# sha_of FICHIER : empreinte SHA-256 en minuscules (vide si le calcul échoue).
sha_of() { local h; h=$(sha256sum < "$1" 2>/dev/null) && printf '%s' "${h%% *}"; }
# get_child : copie privée du script, depuis le dossier du lanceur sinon par le réseau.
get_child() {
  local v=SUM_$CHILD got
  read -r CHILD_VERSION EXPECTED <<<"${!v}"
  [[ -z $USER_SHA ]] || EXPECTED=$USER_SHA
  [[ $EXPECTED =~ ^[0-9a-f]{64}$ ]] || refuse "Empreinte de référence de $CHILD.sh absente ou mal formée."
  command -v sha256sum >/dev/null 2>&1 || refuse "sha256sum (coreutils) est absent : vérification impossible."
  CHILD_FILE="$WORK/$CHILD.sh"
  if [[ $SOURCE != download && -f $SELF_DIR/$CHILD.sh ]]; then
    ORIGIN="$SELF_DIR/$CHILD.sh"
    cp -- "$ORIGIN" "$CHILD_FILE" || die "Copie impossible : $ORIGIN"
  elif [[ $SOURCE == local ]]; then die "$CHILD.sh absent de $SELF_DIR (mode --offline)."
  else
    ORIGIN="$SOURCE_URL/$REF/$CHILD.sh"
    info "Téléchargement : $ORIGIN"
    fetch "$ORIGIN" "$CHILD_FILE" || die "$CHILD.sh n'a pas pu être téléchargé. Autre solution : le copier à côté de ce lanceur."
  fi
  chmod 500 "$CHILD_FILE"
  got=$(sha_of "$CHILD_FILE")
  if [[ $got != "$EXPECTED" ]]; then
    printf '  attendue : %s\n  obtenue  : %s\n' "$EXPECTED" "${got:-calcul impossible}" >&2
    refuse "Empreinte incorrecte : $ORIGIN n'est pas le fichier prévu par cette version. Rien n'a été lancé.
  Causes possibles : autre version, fichier modifié ou téléchargement altéré. Reprendre le lanceur et les
  scripts d'une même version ; pour un script que vous avez modifié vous-même : --sha256 EMPREINTE."
  fi
}

# ========================= 8. LANCEMENT DU SCRIPT ============================
# run_child : environnement vide (env -i), rempli par un descripteur de fichier ; aucune
# valeur n'apparaît donc dans la liste des processus. Le script reste au premier plan.
run_child() {
  local v rc keep=$ENV_KEEP
  (( EUID == 0 )) || keep+=" OS_RELEASE TMPDIR"
  is_unset PROXY_URL && unset -v PROXY_URL PROXY_USER PROXY_PASS
  trap ':' INT TERM HUP                             # signaux : traités par le script lancé
  # shellcheck disable=SC2016  # développé par le bash lancé, pas ici
  env -i /bin/bash -pc 'while IFS= read -r -d "" kv <&8; do export "$kv"; done; exec 8<&-; umask 022; exec /bin/bash -p -- "$0" "$@"' \
    "$CHILD_FILE" "$@" 8< <(for v in $keep; do [[ -z ${!v+x} ]] || printf '%s=%s\0' "$v" "${!v}"; done)
  rc=$?
  trap - INT TERM HUP
  return "$rc"
}

# ============================ 9. AIDE ET OPTIONS =============================
usage() {
  cat <<EOT
Usage : ${BASH_SOURCE[0]##*/} [options]

Reconnaît le système, prépare le réseau, vérifie puis lance ConfigEL.sh, ConfigDEB.sh
ou ConfigSUSE.sh. Sans option : assistant interactif.

Options du lanceur
      --check              Trouve et vérifie le script adapté, sans le lancer
      --offline            N'utilise que le script placé à côté de ce lanceur
      --download           Télécharge le script, même s'il est à côté de ce lanceur
      --sha256 EMPREINTE   Empreinte à exiger à la place de celle du lanceur (script que
                           vous avez vous-même modifié et relu)
      --ref RÉFÉRENCE      Étiquette, branche ou commit à télécharger (défaut : $REF) ;
                           l'empreinte reste exigée
      --script-help        Aide complète du script adapté à cette machine
  -V, --version            Versions et empreintes
  -h, --help

Options lues ici puis transmises
  -i, --interactive | -y, --yes | -n, --dry-run
  -p, --proxy URL | --no-proxy | --proxy-user NOM
      Mot de passe du proxy : variable PROXY_PASS ou question, jamais en option.

Toute autre option est transmise au script, par exemple :
  --profile server --apps admin,fail2ban --upgrade security --auto-security

Codes retour : 0 OK | 1 erreur | 2 avertissements | 3 vérification refusée | 130 interrompu
EOT
}
versions() {
  local n v
  echo "ConfigLinux.sh $SCRIPT_VERSION"
  for n in ConfigEL ConfigDEB ConfigSUSE; do v=SUM_$n; printf '  %-14s %-6s sha256 %s\n' "$n.sh" "${!v% *}" "${!v#* }"; done
}
parse_args() {
  while (( $# )); do
    case $1 in
      --check)       MODE=check ;;
      --script-help) MODE=help ;;
      --offline)     SOURCE=local ;;
      --download)    SOURCE=download ;;
      --sha256)      need_arg "$@"; USER_SHA=${2,,}; shift
                     [[ $USER_SHA =~ ^[0-9a-f]{64}$ ]] || die "--sha256 attend 64 caractères hexadécimaux." ;;
      --ref)         need_arg "$@"; REF=$2; shift
                     [[ $REF =~ ^[A-Za-z0-9][A-Za-z0-9._/-]*$ && $REF != *..* ]] || die "Référence invalide : $REF" ;;
      -V|--version)  versions; exit 0 ;;
      -h|--help)     usage; exit 0 ;;
      # lues ici, et transmises
      -i|--interactive) INTERACTIVE=1; ARGS+=("$1") ;;
      -y|--yes)      INTERACTIVE=0; ARGS+=("$1") ;;
      -n|--dry-run)  DRY_RUN=1; ARGS+=("$1") ;;
      -p|--proxy)    need_arg "$@"; PROXY_URL=$2; shift ;;
      --no-proxy)    PROXY_URL="" ;;
      --proxy-user)  need_arg "$@"; PROXY_USER=$2; shift ;;
      *)             ARGS+=("$1") ;;
    esac
    shift
  done
  if [[ -z $INTERACTIVE ]]; then if [[ -t 0 ]]; then INTERACTIVE=1; else INTERACTIVE=0; fi; fi
}

# ========================== 10. PROGRAMME PRINCIPAL ==========================
main() {
  set -o pipefail; umask 077
  (( BASH_VERSINFO[0] * 100 + BASH_VERSINFO[1] >= 402 )) || die "bash 4.2 ou plus récent est nécessaire."
  clean_env
  PROXY_URL=${PROXY_URL-$U}; PROXY_USER=${PROXY_USER-}; PROXY_PASS=${PROXY_PASS-}
  export -n PROXY_URL PROXY_USER PROXY_PASS UBUNTU_PRO_TOKEN      # pas transmis à curl, sed...
  parse_args "$@"
  SELF_DIR=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd) || die "Dossier du lanceur introuvable."
  if (( EUID == 0 )); then
    if open_to_all "$SELF_DIR/${BASH_SOURCE[0]##*/}"; then
      refuse "Ce lanceur est modifiable par tous les utilisateurs (chmod o-w ${BASH_SOURCE[0]})."
    fi
  elif (( ! DRY_RUN )) && [[ $MODE == run ]]; then
    die "A lancer en root (sudo), ou en simulation avec -n."
  fi
  trap cleanup EXIT; trap 'echo; echo "Abandon : rien n'\''a été modifié."; exit 130' INT TERM HUP
  case $PROXY_USER$PROXY_PASS in *[[:cntrl:]]*) refuse "Identifiant ou mot de passe du proxy : retour à la ligne ou caractère de contrôle interdit." ;; esac
  detect_child
  step "ConfigLinux $SCRIPT_VERSION"
  info "Système : $OS_NAME ($(uname -m)) ; script adapté : $CHILD.sh"
  if [[ $MODE == run || ! -f $SELF_DIR/$CHILD.sh || $SOURCE == download ]]; then
    prepare_network
  fi
  step "Vérification"
  make_workdir
  get_child
  info "Empreinte SHA-256 conforme : $CHILD.sh $( [[ -n $USER_SHA ]] && echo '(empreinte fournie par --sha256)' || echo "$CHILD_VERSION") $EXPECTED"
  case $MODE in
    check) echo; echo "$CHILD.sh est vérifié et prêt. Rien n'a été lancé."; return 0 ;;
    help)  run_child --help; return ;;
  esac
  audit "lancement de $CHILD.sh $CHILD_VERSION sha256=$EXPECTED simulation=$DRY_RUN"
  run_child "${ARGS[@]}"
  local rc=$?
  audit "fin de $CHILD.sh, code $rc"
  return "$rc"
}

{ main "$@"; exit $?; }      # accolades : coupée n'importe où, cette ligne est une erreur de syntaxe
