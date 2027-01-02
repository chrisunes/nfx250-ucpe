#!/bin/bash
# Front-panel lamp test (T140, T145): the repo's own fled.sh, vm-up.sh, linkwatch.sh's guest check, vm-down's guest call and /init's line that starts the
# switch chain, run with busybox in a private namespace. Stand-ins: the FPGA register is a file (devmem), QEMU is a
# sleeping process, and the switch and port setup is left out (switch-up.sh's and vf-up.sh's own last lines run).
#   1. a normal boot: ALM off, MST green
#   2. the guest's QEMU fails at boot: ALM red; the guest then starts: ALM off, MST green; it dies: ALM amber
#   3. vm-up.sh gives up before QEMU (no guest storage): ALM red, and off once the guest runs
#   4. a switch or port fault: ALM red, and it stays red when the guest starts; "alm ok ports" takes back a port
#      fault and nothing else
#   5. two starts at once (the boot's and Admin -> 1, seen on the box): one QEMU, no alarm, the monitor FIFOs of the one that
#      runs are left alone; a start that was killed does not block the next, and a running guest does not hold the lock
#   6. every start shows a booting guest (ALM amber, MST blinking) from the start of vm-up.sh until the guest's driver is up;
#      so does a reboot from inside the guest; a start that came to nothing leaves no "booting" behind; red wins
# Needs: the image's busybox ($NFX_BUILD/br/target, build/buildroot.sh), unshare with user namespaces. No root.
set -uo pipefail
BB=$NFX_BUILD/br/target/bin/busybox
REPO=$(cd "$(dirname "$0")/../.." && pwd)
if [ "${1:-}" != in ]; then exec unshare -rmpf --mount-proc "$0" in; fi
W=$(mktemp -d); mount -t tmpfs t "$W"; R=$W/root; mkdir -p "$R"/{bin,dev,proc,run,tmp,cfg,vm/vyos,sys/bus/pci/devices/0000:01:00.0,sys/fs/cgroup,sys/class/net/vmgmt,stub,q/lib,q/bin,q/share,opt}
cp "$BB" "$R/bin/busybox" || exit 1; for a in $("$R/bin/busybox" --list); do ln -sf busybox "$R/bin/$a"; done
mount --rbind /dev "$R/dev"; mount -t proc p "$R/proc"
for d in bcm vm vf install; do cp -r "$REPO/rootfs/opt/$d" "$R/opt/"; done; chmod -R u+x "$R/opt"
echo 0xb063 > "$R/sys/bus/pci/devices/0000:01:00.0/device"; truncate -s 100M "$R/vm/vyos/vyos.qcow2"
S() { printf '#!/bin/sh\n%s\n' "$2" > "$R/$1"; chmod 755 "$R/$1"; }
rm -f "$R"/bin/{devmem,tunctl,ip,brctl,findfs,unshare,pidof}
S bin/devmem 'f=/run/reg-$1; if [ -n "$3" ]; then printf "0x%08X\n" $(($3)) > $f; else cat $f 2>/dev/null || echo 0xFFFFFFFF; fi'
for c in tunctl ip brctl pidof; do S bin/$c 'exit 0'; done; S bin/findfs 'exit 1'
S bin/unshare 'while [ "${1#-}" != "$1" ]; do shift; done; exec "$@"'
S opt/vf/unitmac.sh 'echo 02:00:00:00:00:01'; S opt/vm/mgmt.sh 'exit 0'; S opt/vm/mon.sh 'cat /run/guest-status 2>/dev/null; exit 0'; S opt/bcm/pled.sh 'exit 0'
# "QEMU" (started through the bundled musl loader): fails while /run/qemu-broken exists
S q/lib/ld-musl-x86_64.so.1 'case "$*" in *-pidfile*) ;; *) exit 0;; esac
echo x >> /run/qemu-count; [ -e /run/qemu-fifo ] || ls -i /run/vyos-mon.in > /run/qemu-fifo; [ -e /run/qemu-slow ] && sleep 2; [ -e /run/qemu-hang ] && exec sleep 600
[ -s /run/vyos.pid ] && kill -0 $(cat /run/vyos.pid) && { echo "cannot create PID file"; exit 1; }
[ -e /run/qemu-broken ] && { echo "qemu: injected fault"; exit 1; }
while [ $# -gt 0 ]; do [ "$1" = -pidfile ] && p=$2; shift; done
setsid sleep 600 > /dev/null 2>&1 < /dev/null & echo $! > $p; echo "char device redirected to /dev/pts/99 (label serial0)"'
# the switch chain: what runs after the switch and the ports are set up
{ echo '#!/bin/sh'; echo '[ -e /run/switch-broken ] && exit 1'; echo '[ -e /run/port-broken ] && /opt/bcm/fled.sh alm major'
  sed -n '/^# guest (R19): start it/,$p' "$REPO/rootfs/opt/vf/vf-up.sh"; } > "$R/opt/vf/vf-up.sh"
{ echo '#!/bin/sh'; echo '[ -n "$CHAIN_VF" ] && exec /opt/vf/vf-up.sh'; echo '[ -e /run/switch-broken ] && exit 1'; echo '[ -e /run/port-broken ] && /opt/bcm/fled.sh alm major'
  sed -n '/^# guest (R19): start it/,$p' "$REPO/rootfs/opt/bcm/switch-up.sh"; } > "$R/opt/bcm/switch-up.sh"
grep -F '/opt/bcm/switch-up.sh ||' "$REPO/rootfs/init" > "$R/stub/boot"; echo wait >> "$R/stub/boot"
[ "$(wc -l < "$R/stub/boot")" = 2 ] || { echo "FAIL: /init's switch chain line not found"; exit 1; }
chmod 755 "$R"/opt/*/*.sh
run() { chroot "$R" /bin/env -i PATH=/bin Q=/q UMTU=1500 CHAIN_VF="${CHAIN_VF:-}" /bin/sh -c "$1" > "$W/out" 2>&1; }
boot() { run 'for p in $(cat /run/vyos.pid 2>/dev/null); do kill $p; done'; rm -rf "${R:?}"/run/*; : > "$R/run/ports.map"; echo 0x00020066 > "$R/run/reg-0xfc800088"
  for x in "$@"; do : > "$R/run/$x"; done; run "$(cat "$R/stub/boot")"; }
{ echo 'log() { echo "$*" >> /run/nfx.log; }'; sed -n '/^gup() /p; /^gpoll() {/,/gpoll.lock & }$/p' "$REPO/rootfs/opt/vf/linkwatch.sh"; echo 'G=$(gup); gpoll; wait'; } > "$R/stub/poll"
[ "$(grep -c '^g.*() ' "$R/stub/poll")" = 2 ] || { echo "FAIL: linkwatch.sh's gup and gpoll not found"; exit 1; }
# what "info virtio-status" says of the guest's mgmt NIC: no driver, or driver up; then linkwatch.sh's check runs
poll() { case ${1:-} in up) printf 'status:\n\tVIRTIO_CONFIG_S_DRIVER_OK: Driver setup and ready\n' > "$R/run/guest-status";; no) printf 'status:\n' > "$R/run/guest-status";; esac; run "$(cat "$R/stub/poll")"; }
fail=0
# started <what> <ALM once up>: booting first, and still after a check that finds no driver; then up
started() { b=amber; [ $2 = red ] && b=red; want "$1" $b blink; poll no; want "    no driver yet" $b blink; poll up; want "    up" $2 green; }
want() { v=$(cat "$R/run/reg-0xfc800088"); a=off; [ $((v & 0x80000)) != 0 ] && a=amber; [ $((v & 0x40000)) != 0 ] && a=red; m=off; [ $((v & 0x100000)) != 0 ] && m=green; [ $((v & 0x200000)) != 0 ] && m=blink
  if [ "$a $m" = "$2 $3" ]; then r=ok; else r="WRONG, want ALM $2 MST $3"; fail=1; fi; printf '%-58s ALM %-5s MST %-5s %s\n' "$1" $a $m "$r"; }
# vm-up.sh looks for the guest storage in /proc/mounts as " /vm "
mount --bind "$R/vm" "$R/vm"
up='/opt/vm/vm-up.sh'; die='kill $(cat /run/vyos.pid); rm -f /run/guest-status; sleep 1; /opt/bcm/fled.sh guest'
for CHAIN_VF in "" 1; do c=$([ -n "$CHAIN_VF" ] && echo "vf-up" || echo "switch-up")
  boot;                             started "$c: normal boot" off
  boot qemu-broken;                 want "$c: QEMU fails at boot" red off
  rm "$R/run/qemu-broken"; run "$up"; started "$c:   the guest starts afterwards" off
  run "$die";                        want "$c:   the guest dies" amber off
  : > "$R/run/qemu-broken"; run "$up"; want "$c:   started by hand, QEMU fails" red off
  rm "$R/run/qemu-broken"; run "$up"; started "$c:   started by hand, runs" off
  boot port-broken;                 started "$c: port setup fault, guest runs" red
  run "$die; $up";                   started "$c:   guest restarted, port fault still there" red
  run "/opt/bcm/fled.sh alm major ports; /opt/bcm/fled.sh alm ok ports"; want "$c:   another port fault, gone again; the first stays" red green
  boot switch-broken;               want "$c: switch fault" red off
done
boot; run "/opt/bcm/fled.sh alm major ports; $die; $up"; started "ports fail, guest restarted" red
run "/opt/bcm/fled.sh alm ok ports"; want "  ports set up again" off green
umount "$R/vm"; : > "$R/run/reg-0xfc800088"; boot;  want "no guest storage at boot" red off
mount --bind "$R/vm" "$R/vm"; run "$up";             started "  storage there, the guest starts" off
is() { if [ "$2" = "$3" ]; then echo "  $1: ok"; else echo "  $1: WRONG, got '$2', want '$3'"; fail=1; fi; }
boot; run "$die"; rm -f "$R"/run/qemu-{count,fifo}; : > "$R/run/qemu-slow"; run "$up & sleep 1; $up; echo loser=\$?; wait"; cp "$W/out" "$W/two"
started "two starts at once" off; is "QEMU started" "$(wc -l < "$R/run/qemu-count")" 1
is "monitor FIFO is still the running guest's" "$(chroot "$R" /bin/ls -i /run/vyos-mon.in)" "$(cat "$R/run/qemu-fifo")"
is "the second one says so and returns 0" "$(grep -c -e 'already under way' -e 'loser=0' "$W/two")" 2
run 'flock -n /run/vm-up.lock true; echo rc=$?'; is "lock free while the guest runs" "$(cat "$W/out")" rc=0
run "$die"; : > "$R/run/qemu-hang"; run "$up & sleep 3; kill -9 \$!"; rm "$R/run/qemu-hang"; run "$up"
started "after a start that was killed" off
boot; poll up; poll no; want "reboot from inside the guest" amber blink; poll up; want "    up again" off green
run '/opt/bcm/fled.sh alm major ports'; poll no; want "port fault while the guest boots" red blink; run '/opt/bcm/fled.sh alm ok ports'; want "    fault gone, still booting" amber blink
echo 1 > "$R/run/fled.boot"; cut -d. -f1 /proc/uptime | { read u; [ $u -gt 700 ] || echo $((u - 700)) > "$R/run/fled.boot"; }; poll; poll; want "not up after 10 minutes" amber blink
is "said once in the log" "$(grep -c 'not up after 10 minutes' "$R/run/nfx.log")" 1; poll up; want "    up after all" off green
: > "$R/run/guest-status"; poll; want "no answer from the monitor: nothing changes" off green
run "$die"; : > "$R/run/qemu-slow"; run "$up & sleep 1; $up; /opt/bcm/fled.sh guest; cp /run/reg-0xfc800088 /run/snap; wait"; cp "$R/run/reg-0xfc800088" "$R/run/end"; cp "$R/run/snap" "$R/run/reg-0xfc800088"
want "during vm-up.sh, after a losing start and a check" amber blink; cp "$R/run/end" "$R/run/reg-0xfc800088"; started "    the start itself" off
run "$die"; : > "$R/run/qemu-hang"; run "$up & sleep 1; kill -9 \$!"; want "start killed" amber blink; rm "$R/run/qemu-hang"; poll; want "    the next check clears it" amber off
# the lamp script must never hold the start lock: a start that met it would give up without a word
run 'rm -f /run/vm-up.pid; (i=0; while [ $i -lt 150 ]; do echo 1 > /run/fled.boot; /opt/bcm/fled.sh guest; i=$((i+1)); done) & n=0; i=0; while [ $i -lt 300 ]; do ( exec 8> /run/vm-up.lock; flock -n 8 ) || n=$((n+1)); i=$((i+1)); done; wait; echo busy=$n'; is "start lock never taken by the lamp script" "$(cat "$W/out")" busy=0
S bin/pidof 'exit 1'; boot; want "no linkwatch.sh (bridge datapath): up at once" off green; S bin/pidof 'exit 0'
rm "$R/vm/vyos/vyos.qcow2"; boot; want "no guest installed" amber off
[ $fail = 0 ] && echo PASS || { echo "last output: $(tail -3 "$W/out")"; echo FAIL; exit 1; }
