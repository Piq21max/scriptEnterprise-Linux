#!/usr/bin/env bash
# =============================================================================
#  tests/vm.sh - Démarre une vraie machine virtuelle et y déroule tests/real-vm.sh
#  Utilisation : vm.sh IMAGE SOMMES RÉFÉRENCE [bios|uefi] [proxmox]
#    IMAGE     : adresse de l'image « cloud » officielle ; « * » = dernière qui correspond
#    SOMMES    : fichier de sommes de contrôle publié avec elle (vérifié avant démarrage)
#    RÉFÉRENCE : commit dont le lanceur télécharge les scripts
#  Ce que les conteneurs ne montrent pas : systemd, pare-feu, SELinux ou AppArmor, agent de
#  l'hyperviseur, redémarrage. La machine a deux réseaux, 10.0.2.0/24 (« administration ») et
#  10.9.9.0/24 (« autre ») : on vérifie de l'extérieur que les consoles ne répondent que sur
#  le premier. Demande KVM et qemu ; prévu pour les machines jetables de GitHub Actions.
# =============================================================================
set -o pipefail
IMAGE=$1 SUMS=$2 REF=$3 FW=${4:-bios} EXTRA=$5
HERE=$(cd "$(dirname "$0")" && pwd); W=${RUNNER_TEMP:-/tmp}/vm; mkdir -p "$W"; cd "$W" || exit 1
fail=0
ok() { echo "  OK     $1"; }
ko() { echo "  ÉCHEC  $1"; echo "::error::$1"; fail=1; }
arret() { ko "$1"; echo "--- console"; tail -n 60 console.log 2>/dev/null; exit 1; }
get() { curl -q -fsSL --proto '=https' --retry 5 --retry-delay 5 "$@"; }

echo "== Image"
if [[ $IMAGE == *'*'* ]]; then           # dernière image du dossier qui correspond au motif
  base=${IMAGE%/*}/ pat=${IMAGE##*/}; re=${pat//./\\.}; re=${re//\*/[^\"\/<> ]*}
  base=$(get -o index -w '%{url_effective}' "$base") || arret "dossier illisible : $base"
  IMAGE=$base$(grep -oE "$re" index | sort -uV | tail -n 1); SUMS=${SUMS//BASE\//$base}
  if [[ $SUMS == *'*'* ]]; then pat=${SUMS##*/}; re=${pat//./\\.}; re=${re//\*/[^\"\/<> ]*}; SUMS=$base$(grep -oE "$re" index | sort -uV | tail -n 1); fi
fi
f=${IMAGE##*/}; echo "$IMAGE"
get -o "$f" "$IMAGE" || arret "image non téléchargée"
get -o sommes "$SUMS" || arret "sommes non téléchargées : $SUMS"
want=$(grep -F "$f" sommes | grep -oE '[0-9a-f]{128}|[0-9a-f]{64}' | head -n 1)
[[ -n $want ]] || want=$(grep -oE '^[0-9a-f]{64}' sommes | head -n 1)
if (( ${#want} == 128 )); then have=$(sha512sum < "$f"); else have=$(sha256sum < "$f"); fi
if [[ -n $want && ${have%% *} == "$want" ]]; then ok "image conforme à la somme publiée"; else arret "image différente de la somme publiée"; fi

echo "== Démarrage ($FW)"
[[ -f cle ]] || ssh-keygen -q -t ed25519 -N '' -f cle
cat > user-data <<EOF
#cloud-config
users:
  - name: essai
    sudo: ALL=(ALL) NOPASSWD:ALL
    shell: /bin/bash
    lock_passwd: true
    ssh_authorized_keys: ["$(<cle.pub)"]
EOF
printf 'instance-id: essai\nlocal-hostname: machine-essai\n' > meta-data
cat > network <<'EOF'
version: 2
ethernets:
  enp0s2: {match: {macaddress: "52:54:00:00:00:01"}, dhcp4: true}
  enp0s3: {match: {macaddress: "52:54:00:00:00:02"}, dhcp4: true}
EOF
cloud-localds -N network seed.iso user-data meta-data || arret "cloud-localds"
qemu-img create -q -f qcow2 -F qcow2 -b "$f" disque.qcow2 40G || arret "qemu-img"
bios=()
if [[ $FW == uefi ]]; then
  cp /usr/share/OVMF/OVMF_VARS_4M.fd vars.fd
  # shellcheck disable=SC2054  # virgules voulues : options de qemu
  bios=(-drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd -drive if=pflash,format=raw,file=vars.fd)
fi
demarre() {
  qemu-system-x86_64 -name essai -machine q35,accel=kvm -cpu host -smp 4 -m 6144 "${bios[@]}" \
    -drive file=disque.qcow2,if=virtio,cache=unsafe -drive file=seed.iso,if=virtio,format=raw,readonly=on \
    -netdev user,id=n0,net=10.0.2.0/24,hostfwd=tcp:127.0.0.1:2201-:22,hostfwd=tcp:127.0.0.1:9091-:9090,hostfwd=tcp:127.0.0.1:1991-:19999 \
    -device virtio-net-pci,netdev=n0,mac=52:54:00:00:00:01 \
    -netdev user,id=n1,net=10.9.9.0/24,hostfwd=tcp:127.0.0.1:2202-:22,hostfwd=tcp:127.0.0.1:9092-:9090,hostfwd=tcp:127.0.0.1:1992-:19999 \
    -device virtio-net-pci,netdev=n1,mac=52:54:00:00:00:02 \
    -device virtio-serial -chardev socket,path=agent.sock,server=on,wait=off,id=agent \
    -device virtserialport,chardev=agent,name=org.qemu.guest_agent.0 -device virtio-rng-pci \
    -display none -serial file:console.log -daemonize -pidfile qemu.pid
}
S=(-i cle -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=8 -o BatchMode=yes)
vm() { ssh "${S[@]}" -p 2201 essai@127.0.0.1 "$@"; }
attend() { local i; for i in $(seq 1 60); do vm true 2>/dev/null && return 0; sleep 5; done; return 1; }
demarre || arret "qemu"
attend || arret "la machine ne répond pas en SSH"
vm 'cloud-init status --wait' 2>/dev/null | tail -n 1
# shellcheck disable=SC2016  # développé dans la machine, pas ici
ok "machine démarrée : $(vm '. /etc/os-release; echo "$PRETTY_NAME, noyau $(uname -r)"')"
if ssh "${S[@]}" -p 2202 essai@127.0.0.1 true; then ok "joignable aussi par l'autre réseau"; else ko "second réseau absent : les essais de pare-feu ne prouveraient rien"; fi

tar -C "$HERE/.." -cf - ConfigLinux.sh tests/real-vm.sh | vm 'mkdir -p essai && tar -xf - -C essai' || arret "copie"
etape() {      # etape NOM : une étape de real-vm.sh, en root dans la machine
  echo "== Étape « $1 » dans la machine"
  vm "sudo bash essai/tests/real-vm.sh $1 $REF" || { ko "étape « $1 »"; [[ $1 == proxmox ]] && exit 1; }
}
redemarre() {
  local b; b=$(vm cat /proc/sys/kernel/random/boot_id); vm 'sudo systemctl reboot' 2>/dev/null; sleep 15
  attend || arret "la machine ne revient pas après le redémarrage"
  if [[ $(vm cat /proc/sys/kernel/random/boot_id) != "$b" ]]; then ok "redémarrage réussi, SSH répond"; else ko "la machine n'a pas redémarré"; fi
}
if [[ $EXTRA == proxmox ]]; then etape proxmox; redemarre; fi
etape avant

dehors() {     # dehors LIBELLÉ : contrôles depuis l'extérieur
  echo "== Depuis l'extérieur ($1)"
  if [[ $EXTRA != proxmox ]]; then
    if curl -q -ksS --max-time 10 -o /dev/null https://127.0.0.1:9091/; then ok "Cockpit répond au réseau d'administration"; else
      ko "Cockpit ne répond pas au réseau d'administration"; vm "sudo journalctl -b --no-pager -u 'cockpit*' | grep -viE 'dependency|repeated' | head -n 25; grep -E '^(passwd|group):' /etc/nsswitch.conf; ls -l /etc/nsswitch.conf; authselect current; ls /usr/lib64/libnss_systemd*"; fi
    if curl -q -ksS --max-time 6 -o /dev/null https://127.0.0.1:9092/ 2>/dev/null; then ko "Cockpit répond à un autre réseau"; else ok "Cockpit fermé aux autres réseaux"; fi
    if curl -q -sS --max-time 10 -o /dev/null http://127.0.0.1:1991/; then ok "Netdata répond au réseau d'administration"; else ko "Netdata ne répond pas au réseau d'administration"; fi
    if curl -q -sS --max-time 6 -o /dev/null http://127.0.0.1:1992/ 2>/dev/null; then ko "Netdata répond à un autre réseau"; else ok "Netdata fermé aux autres réseaux"; fi
  fi
  if ssh "${S[@]}" -p 2202 essai@127.0.0.1 true; then ok "SSH ouvert depuis l'autre réseau"; else ko "SSH coupé depuis l'autre réseau"; fi
  # La liaison reste ouverte le temps de la réponse : qemu la perd si elle se ferme trop tôt
  if [[ $({ echo '{"execute":"guest-ping"}'; sleep 4; } | timeout 10 socat - UNIX-CONNECT:agent.sock) == *return* ]]; then ok "agent QEMU : répond à l'hyperviseur"; else ko "agent QEMU muet"; fi
}
dehors "avant redémarrage"
redemarre
etape apres
dehors "après redémarrage"

echo "== Attaque par force brute sur SSH, depuis l'autre réseau"
for i in $(seq 1 12); do ssh "${S[@]}" -p 2202 "intrus$i@127.0.0.1" true 2>/dev/null; done; sleep 5
if ssh "${S[@]}" -p 2202 essai@127.0.0.1 true 2>/dev/null; then ko "fail2ban n'a pas bloqué l'adresse attaquante"; vm 'sudo fail2ban-client status sshd; sudo tail -n 20 /var/log/fail2ban.log'
else ok "fail2ban : adresse attaquante bloquée"; fi
if vm true; then ok "l'administrateur garde son accès"; else ko "l'administrateur est bloqué lui aussi"; fi
kill "$(<qemu.pid)" 2>/dev/null
if (( fail )); then echo "Résultat : échec."; else echo "Résultat : réussi."; fi
exit "$fail"
