#!/bin/sh
# =============================================================================
#  tests/real-bsd.sh - ConfigBSD.sh sur un VRAI BSD (machine virtuelle jetable)
#  Installation RÉELLE : seulement dans une machine virtuelle d'essai, en root.
#
#  Utilisation : real-bsd.sh avant [options supplémentaires...]
#                real-bsd.sh proxy ADRESSE   (identifiant « essai », mot de passe dans PROXY_PASS)
#                real-bsd.sh apres           (après redémarrage de la machine)
#  La machine est pilotée par SSH : si le pare-feu coupait SSH, l'essai s'arrêterait là.
# =============================================================================
STAGE=$1; shift
cd "$(dirname "$0")/.." || exit 1
OS=$(uname -s); OUT=/var/tmp/configbsd-essai; mkdir -p "$OUT"
N=0
ok() { echo "  OK     $1"; }
ko() { echo "  ÉCHEC  $1"; N=$((N + 1)); }
t()  { if [ "$2" = 0 ]; then ok "$1"; else ko "$1"; fi; }      # t LIBELLÉ CODE
# passe NOM options... : lance le script ; ni avertissement (code 2), ni erreur du shell
passe() {
  nom=$1; shift
  /bin/sh -p ./ConfigBSD.sh "$@" > "$OUT/$nom.log" 2>&1 </dev/null; rc=$?
  if [ "$rc" = 0 ]; then ok "$nom : code 0"; else ko "$nom : code $rc"; grep -B 12 'AVERT' "$OUT/$nom.log"; fi
  if grep -nE 'ConfigBSD\.sh(\[[0-9]+\])?: |: not found|: no closing|parameter not set' "$OUT/$nom.log"; then ko "$nom : erreur du shell"; fi
}
regles() { if [ "$OS" = NetBSD ]; then npfctl show; else pfctl -s rules; fi 2>&1; }
actif() { if [ "$OS" = NetBSD ]; then npfctl show 2>/dev/null | grep -q 'filtering:[[:space:]]*active'; else pfctl -s info 2>/dev/null | grep -q '^Status: Enabled'; fi; }
# retour LIBELLÉ : session coupée pendant la confirmation du pare-feu. Les nouvelles règles
# (reconnues à leur port 47123) doivent disparaître et le filtre retrouver son état d'avant.
retour() {
  a=non; if actif; then a=oui; fi
  # shellcheck disable=SC2016  # texte du petit script, à ne pas développer ici
  { sed -e '$d' -e 's/sleep 180/sleep 10/' ConfigBSD.sh
    echo 'init_state; OS=$(uname -s); ARCH=$(uname -m); APPS=""; OPEN_PORTS=47123; ADMIN_SOURCE=""; FIREWALL=enable; INTERACTIVE=1
WORK=$(mktemp -d /var/run/configbsd.XXXXXXXXXX); trap cleanup EXIT; trap on_interrupt INT TERM HUP; do_firewall 2>&1 | cat'; } > "$OUT/retour.sh"
  ( sleep 40 | /bin/sh "$OUT/retour.sh" ) > "$OUT/retour.log" 2>&1 </dev/null &
  sleep 6
  if actif && regles | grep -q 47123; then ok "$1 : nouvelles règles actives, confirmation attendue"; else ko "$1 : règles non chargées"; cat "$OUT/retour.log"; fi
  pkill -HUP -f "$OUT/retour.sh"; sleep 12
  b=non; if actif; then b=oui; fi
  if [ "$a" != "$b" ]; then ko "$1 : filtre actif avant : $a, après : $b"
  elif [ "$b" = oui ] && regles | grep -q 47123; then ko "$1 : nouvelles règles toujours là"
  else ok "$1 : session coupée, état d'avant rétabli (filtre actif : $b)"; fi
}
pare_feu() {      # règles chargées et filtre actif
  regles > "$OUT/regles.txt"; actif; t "pare-feu actif" $?
  grep -qE 'port.* (= )?(22|ssh)' "$OUT/regles.txt"; t "SSH autorisé dans les règles chargées" $?
}
service_actif() {
  case $OS in OpenBSD) rcctl check "$1" ;; *) service "$1" status ;; esac >/dev/null 2>&1; t "service $1 actif" $?
}
# net MOTDEPASSE ADRESSE : test du proxy fait par l'assistant (net_test), seul : toutes les
# fonctions du script, sans sa dernière ligne qui lance main.
net() {
  # shellcheck disable=SC2016  # texte du petit script, à ne pas développer ici
  { sed '$d' ConfigBSD.sh; echo 'init_state; OS=$(uname -s); PROXY_USER=essai; net_test "$1"'; } > "$OUT/net.sh"
  PROXY_PASS=$1 /bin/sh "$OUT/net.sh" "http://$2"
}
fin() { echo; if [ "$N" = 0 ]; then echo "Résultat : réussi."; exit 0; fi; echo "Résultat : $N échec(s)."; exit 1; }

echo "== $(uname -srm), étape « $STAGE »"
case $STAGE in
  avant)
    # Commandes du démarrage rapide du README : téléchargement et contrôle de l'empreinte
    u=https://raw.githubusercontent.com/Piq21max/scriptEnterprise-Linux/main/LICENSE
    ( cd "$OUT" && rm -f LICENSE && if [ "$OS" = FreeBSD ]; then fetch "$u"; else ftp "$u"; fi ) </dev/null >/dev/null 2>&1
    cmp LICENSE "$OUT/LICENSE"; t "README : téléchargement avec les outils du système" $?
    b=$(sed -n 's/^B=\([0-9a-f]*\).*/\1/p' README.md)
    if [ "$(sha256 -q ConfigBSD.sh)" = "$b" ]; then ok "README : empreinte de ConfigBSD.sh"; else ko "README : empreinte de ConfigBSD.sh"; fi
    retour "pare-feu d'origine"
    set -- --apps admin,reseau,sudo,prometheus,netdata,nginx,bruteforce --groups development,security,server-tools \
      --php 8.4 --nodejs 24 --postgresql 18 --java 21 --python 3.13 --auto-updates all --auto-reboot when-needed \
      --auto-time 03:05 --firewall enable --open 80,443 --hardening --packages figlet,paquet-inexistant --no-reboot "$@"
    passe simulation -n --yes "$@"
    passe installation --yes "$@"
    cat "$OUT/installation.log"
    if grep 'Indisponibles' "$OUT/installation.log" | grep -v ': paquet-inexistant$'; then ko "nom de paquet inconnu"; else ok "tous les noms de paquets existent"; fi
    passe relance --yes --no-upgrade --nodejs 24 --java 21 --python 3.13 --apps admin,prometheus --firewall enable --open 80,443 --auto-updates all --auto-time 03:05 --no-reboot
    if grep -q "Déjà présents" "$OUT/relance.log" && ! grep -qE "Installation paquet|Indisponibles|^Installing|\] installing|to be INSTALLED" "$OUT/relance.log"; then ok "relance : tout est reconnu, rien n'est réinstallé"
    else ko "relance : paquets réinstallés"; tail -n 60 "$OUT/relance.log"; fi
    case $OS in FreeBSD) v='openjdk17' ;; OpenBSD) v='jdk%17' ;; *) v='nodejs>=20<21' ;; esac
    ( sed '$d' ConfigBSD.sh; echo "init_state; OS=$OS; ! installed '$v'" ) > "$OUT/version.sh"; /bin/sh "$OUT/version.sh"; t "autre version ($v) non confondue avec celle installée" $?
    pare_feu; cat "$OUT/regles.txt"
    retour "pare-feu du script"; pare_feu
    if [ "$OS" = NetBSD ]; then
      ! grep -v -e '^#' -e '^https://' -e '^$' /usr/pkg/etc/pkgin/repositories.conf; t "dépôt de paquets en HTTPS seulement" $?
    fi
    for c in bash git jq nmap; do command -v $c >/dev/null 2>&1; t "commande $c" $?; done
    service_actif node_exporter
    n=$(crontab -l 2>/dev/null | grep -c '# configbsd$'); [ "$n" = 1 ] && r=0 || r=1; t "une seule ligne cron (trouvé : $n)" "$r"
    /bin/sh -n /usr/local/sbin/configbsd-update; t "programme quotidien : syntaxe" $?
    cat /usr/local/sbin/configbsd-update
    # Lancé pour de bon, sans redémarrer ni attendre (« freebsd-update cron » attend jusqu'à une heure)
    sed -e 's/shutdown -r/echo REDEMARRAGE/' -e 's/freebsd-update cron/freebsd-update --not-running-from-cron fetch/' /usr/local/sbin/configbsd-update > "$OUT/quotidien.sh"
    /bin/sh -p "$OUT/quotidien.sh" > "$OUT/quotidien.log" 2>&1 </dev/null; rc=$?
    tail -n 15 "$OUT/quotidien.log"; case $rc in 0|1) r=0 ;; *) r=1 ;; esac; t "programme quotidien : code $rc" "$r"
    if grep -nE ': not found|syntax error' "$OUT/quotidien.log"; then ko "programme quotidien : erreur du shell"; fi
    f=$(ls -d /var/run/configbsd* 2>/dev/null); [ -z "$f" ] && r=0 || r=1; t "aucun dossier de travail oublié $f" "$r" ;;
  proxy)
    net "$PROXY_PASS" "$1"; t "test du proxy : identifiant juste accepté" $?
    ! net faux "$1"; t "test du proxy : identifiant faux refusé" $?
    rm -rf /var/db/freebsd-update/*                 # oblige freebsd-update à tout redemander
    passe proxy --yes --upgrade full --no-apps --packages cowsay -p "$1" --proxy-user essai
    cat "$OUT/proxy.log"
    case $OS in FreeBSD) pkg info -e cowsay ;; OpenBSD) pkg_info -q -e 'cowsay-*' ;; NetBSD) pkg_info -q -e cowsay ;; esac >/dev/null 2>&1
    t "paquet installé par le proxy" $?
    if grep -rqF -- "$PROXY_PASS" "$OUT" /var/log/configbsd; then ko "mot de passe écrit dans un journal"; else ok "mot de passe absent des journaux"; fi ;;
  apres)
    uptime
    pare_feu
    service_actif node_exporter
    crontab -l 2>/dev/null | grep '# configbsd$'; t "ligne cron conservée" $? ;;
esac
fin
