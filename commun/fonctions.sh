#!/usr/bin/env bash
# =============================================================================
#  commun/fonctions.sh - Fonctions communes à ConfigLinux.sh, ConfigEL.sh, ConfigDEB.sh
#                         et ConfigSUSE.sh
#  Source unique : modifier ici, puis lancer outils/commun.sh, qui les recopie dans les
#  scripts. Ce fichier ne s'exécute pas seul. Compatible bash 4.2 (EL7).
# =============================================================================
# shellcheck disable=SC2034,SC2154  # variables définies et utilisées par les scripts

info() { printf '%(%T)T [INFO]   %s\n' -1 "$*"; }

warn() { printf '%(%T)T [AVERT]  %s\n' -1 "$*" >&2; WARNINGS+=("$*"); }

die()  { printf '%(%T)T [ERREUR] %s\n' -1 "$*" >&2; exit 1; }

step() { printf '\n===== %s =====\n' "$*"; }

note() { NOTICES+=("$*"); }                 # remarque importante, sans effet sur le code retour

is_unset()  { [[ ${!1} == "$U" ]]; }                          # is_unset VAR : réglage pas encore choisi

shown() {
  local s="$*"
  if [[ -n $PROXY_PASS ]]; then
    s=${s//"--proxypassword=$PROXY_PASS"/--proxypassword=******}
    (( ${#PROXY_PASS} >= 4 )) && s=${s//"$PROXY_PASS"/******}
  fi
  printf '%s' "$s"
}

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

has_gpu() {
  local d v c
  for d in "$SYSFS_PCI"/*; do
    [[ -r $d/vendor && -r $d/class ]] || continue
    read -r v < "$d/vendor"; read -r c < "$d/class"
    [[ $v == "$1" && $c == 0x03* ]] && return 0
  done
  return 1
}

mktmp() { local f; f=$(mktemp) || return 1; TMP_FILES+=("$f"); printf -v "$1" '%s' "$f"; }

systemd_running() { [[ -d /run/systemd/system ]]; }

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

svc_start() {
  local u
  if (( DRY_RUN )) || systemd_running; then for u in "$@"; do try systemctl start "$u"; done; fi
  return 0
}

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

fw_apply() {
  if (( FW_CHANGED && FW_LIVE )); then run firewall-cmd --reload; fi
  FW_CHANGED=0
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

cfg_escape() {          # valeur entre guillemets pour « curl -K » ; un retour à la ligne y ajouterait une option
  local s=${1//\\/\\\\}
  s=${s//\"/\\\"}; s=${s//$'\n'/\\n}; printf '%s' "${s//$'\r'/\\r}"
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

need_arg() { (( $# >= 2 )) || die "L'option $1 attend une valeur."; }   # need_arg OPTION VALEUR...

osr_get() {
  local line v=""
  while IFS= read -r line || [[ -n $line ]]; do
    [[ $line == "$1="* ]] && v=${line#*=}
  done < "$OS_RELEASE"
  v=${v%$'\r'}
  if [[ $v == \"*\" || $v == \'*\' ]]; then v=${v:1:${#v}-2}; fi
  printf '%s' "$v"
}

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

title() { printf '\n%s== %s ==%s\n' "$BOLD" "$*" "$NORM"; }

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

has_app() { [[ ,$APPS, == *",$1,"* ]]; }                       # has_app CLÉ : application choisie

app_vlc()       { pkg_install vlc; }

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

on_interrupt() {
  echo
  if [[ $STAGE == questions ]]; then echo "Abandon : rien n'a été modifié."
  else printf '%(%T)T [ERREUR] %s\n' -1 "Interruption : configuration incomplète, relancer le script pour la terminer." >&2; fi
  exit 130
}

valid_php()     { [[ -z $1 || $1 =~ ^[5-9]\.[0-9]$ ]] || { echo "  Format attendu : X.Y (ex. 8.3)"; return 1; }; }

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

# key_read FICHIER DOSSIER : « empreinte état » de chaque clé principale du fichier, lue dans
# un trousseau provisoire (DOSSIER).
# key_verify FICHIER URL SORTIE [--armor] : une seule clé inconnue fait tout refuser. SORTIE
# reçoit les clés relues par gpg, jamais le fichier d'origine : il pourrait contenir en plus
# une clé que gpg ne sait pas lire mais que rpm accepterait. Clés expirées : laissées de côté.
# key_fetch URL SORTIE [--armor] : télécharge (HTTPS seulement) puis contrôle.
# import_key URL... (rpm) et flathub_add (Flatpak) : ajout après contrôle.
key_read() {
  gpg --batch --quiet --homedir "$2" --import "$1" >/dev/null 2>&1
  gpg --batch --homedir "$2" --with-colons --fingerprint 2>/dev/null |
    awk -F: '$1 == "pub" { v = $2; p = 1 } $1 == "fpr" && p { print $10, (v ~ /^[er]/ ? "expirée" : "valable"); p = 0 }'
}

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

key_fetch() {
  local t; mktmp t || return 1
  curl -q -fsSL --proto '=https' --proto-redir '=https' --retry 3 --max-time 60 -o "$t" "$1" || { warn "Clé introuvable : $1"; return 1; }
  key_verify "$t" "$1" "$2" "$3"
}

rpm_import() {
  local i
  for i in 1 2 3; do rpm --import "$1" 2>/dev/null && return 0; sleep 4; done
  run rpm --import "$1"
}

import_key() {
  local u k
  for u in "$@"; do
    if (( DRY_RUN )); then info "[simulation] clé contrôlée puis importée : $u"; continue; fi
    command -v gpg >/dev/null 2>&1 || pkg_install "$GPG_PKG"
    mktmp k && key_fetch "$u" "$k" --armor && rpm_import "$k" || return 1
  done
}

flathub_add() {
  local u=https://dl.flathub.org/repo/flathub.flatpakrepo t k v
  if (( DRY_RUN )); then run flatpak remote-add --if-not-exists flathub "$u"; return 0; fi
  mktmp t && mktmp k && mktmp v || return 1
  curl -q -fsSL --proto '=https' --proto-redir '=https' --retry 3 --max-time 60 -o "$t" "$u" || { warn "Flathub inaccessible : $u"; return 1; }
  sed -n 's/^GPGKey=//p' "$t" | base64 -d > "$k" 2>/dev/null
  key_verify "$k" "$u" "$v" && run flatpak remote-add --if-not-exists --from flathub "$t"
}

ssh_ports() {
  { sshd -T 2>/dev/null | sed -n 's/^port //p'; echo "${SSH_CONNECTION##* }"; } | grep -xE '[0-9]{1,5}' | sort -un
}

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

cockpit_check() {
  (( DRY_RUN || IS_CONTAINER )) && return 0
  systemctl is-active -q cockpit.socket 2>/dev/null || return 0
  [[ $(systemctl show -p Listen --value cockpit.socket 2>/dev/null) == *9090* ]] || return 0      # port changé par l'administrateur
  curl -q -fsS --noproxy '*' --max-time 20 -o /dev/null http://127.0.0.1:9090/ping 2>/dev/null ||
    warn "Cockpit est installé mais ne répond pas. Diagnostic : journalctl -u 'cockpit*'"
}
