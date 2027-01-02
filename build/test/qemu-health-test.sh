#!/bin/bash
# Trial boot test (T92, P8): install the A/B layout to an 8 GiB disk in QEMU (as qemu-install-test.sh), then with
# the disk only and one UEFI variable store:
#   1. slot A runs; arm B: B boots on trial, passes its health check (no switch, no guest), is confirmed:
#      BootOrder B first, good=B
#   2. an installed guest that never comes up (a 100 MB guest disk; QEMU has no switch, so nothing starts it),
#      HEALTH_TIMEOUT=30; arm A: A boots on trial, fails, reboots by itself into B; failed=A with the reason,
#      shown in the menu
#   3. slot A's image overwritten with garbage; arm A: the firmware cannot boot it and boots B; failed=A
#      "never reached its health check"
# At the same time, on a copy of the installed disk, the guest console (T138), with a stand-in for the guest (QEMU has
# no switch, so no guest runs): si.sh, on a pty like QEMU's, with a CHR-like prompt text. Nobody types on it:
#   H1. it printed its prompt before anyone read, as RouterOS can: silent until it gets an Enter; B is confirmed
#   H2. it prints "login:" by itself, as VyOS does: A is confirmed, and no key was sent to it
#   H3. it hangs: takes every key, answers nothing: B fails after HEALTH_TIMEOUT and the box goes back to A
# Needs: qemu-system-x86 ovmf python3.
set -uo pipefail
E=$NFX_BUILD/health-test; rm -rf "$E"; mkdir -p "$E/stick/EFI/BOOT" "$E/stick/nfx-config" "$E/stick/vyos"
cp "$NFX_BUILD/BOOTX64.EFI" "$E/stick/EFI/BOOT/"
echo '$6$test$not-a-real-hash' > "$E/stick/nfx-config/admin.pw"      # skip the first-boot setup (T44)
truncate -s 8G "$E/disk.img"; cp /usr/share/OVMF/OVMF_VARS_4M.fd "$E/vars.fd"
if [ -w /dev/kvm ]; then ACC="-accel kvm -cpu host,+x2apic"; T=900; else ACC="-accel tcg -cpu max"; T=3000; fi

cat > "$E/drive.py" <<'PY'
import socket, sys, threading, time
sock, log, T = sys.argv[1], sys.argv[2], int(sys.argv[3])
for _ in range(100):
    try: s = socket.socket(socket.AF_UNIX); s.connect(sock); break
    except OSError: time.sleep(0.2)
buf = bytearray(); out = open(log, 'wb')
def reader():
    while True:
        d = s.recv(4096)
        if not d: break
        buf.extend(d); out.write(d); out.flush()
threading.Thread(target=reader, daemon=True).start()
end = time.time() + T; mark = 0
for line in sys.stdin.read().splitlines():
    kind, _, arg = line.partition('|')
    if kind == 'wait':
        while True:
            i = buf.find(arg.encode(), mark)
            if i >= 0: mark = i + len(arg); break
            if time.time() > end: print('TIMEOUT waiting for', arg); sys.exit(1)
            time.sleep(0.3)
    elif kind == 'send':
        time.sleep(3); s.sendall(arg.encode() + b'\r')
time.sleep(1)
PY
run() { n=$1; shift; d=${D:-$E/disk.img}; v=${V:-$E/vars.fd}
  qemu-system-x86_64 -name nfx-$n $ACC -machine q35 -smp 2 -m 2048 \
    -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd -drive if=pflash,format=raw,file="$v" \
    -drive id=d,file="$d",format=raw,if=none -device ide-hd,drive=d,bus=ide.0 "$@" \
    -nic none -display none -monitor none -chardev socket,id=s,path="$E/$n.sock",server=on,wait=on -serial chardev:s > "$E/qemu-$n.out" 2>&1 &
  QP=$!; python3 "$E/drive.py" "$E/$n.sock" "$E/$n.log" $T; rc=$?; sleep 2; kill $QP 2>/dev/null; wait $QP 2>/dev/null; return $rc; }

cat > "$E/stick/si.sh" <<'SI'
# si.sh <late|auto|hang>: stand-in for the guest's serial console; the keys it got go to /run/si.keys
mkfifo /run/si.i /run/si.o
script -q -c 'stty raw -echo; tty > /run/si.pts; exec sleep 9999' /dev/null < /run/si.i > /run/si.o 2>/dev/null &
exec 3> /run/si.i 4< /run/si.o
until [ -s /run/si.pts ]; do sleep 1; done; : > /run/si.keys; ln -s $(cat /run/si.pts) /run/vyos-console
[ $1 = auto ] && { sleep 3; printf 'Welcome\r\n\r\nvyos login: ' >&3; }
while :; do
  dd bs=1 count=1 <&4 2>/dev/null | od -An -tx1 >> /run/si.keys
  [ $1 = late ] && printf '\r\n\033[1;1H\033[H\033[J\033cMikroTik\r\r\nCHR Login: ' >&3
done
SI
I=/opt/install/install-disk.sh; S=/opt/install/slot.sh; X=/opt/install/efiboot.sh
run install -drive id=u,file=fat:rw:"$E/stick",format=raw,if=none -device qemu-xhci -device usb-storage,drive=u,removable=on <<EOF
wait|d) DEV BUILD
send|d
wait|'exit' returns to the menu
send|$I install sda --confirm "ERASE sda" --version v1 --no-guest; mkdir -p /run/v; mount \$(findfs LABEL=NFXVM) /run/v; cp /mnt/usb/si.sh /run/v/; umount /run/v; echo IR-\$((1+1))
wait|IR-2
send|poweroff -f
EOF
r1=$?
cp --sparse=always "$E/disk.img" "$E/disk2.img"; cp "$E/vars.fd" "$E/vars2.fd"
W="until grep -q -E 'confirmed|failed' /run/nfx.log; do sleep 1; done; sleep 1; echo"
R="cur=\$($S current) \$(cat /cfg/slot.state) enter=\$(grep -c 'sending Enter' /run/nfx.log) keys=\$(tr -d ' \\n' < /run/si.keys)"
D="$E/disk2.img" V="$E/vars2.fd" run guest > "$E/guest.out" 2>&1 <<EOF &
wait|d) DEV BUILD
send|d
wait|'exit' returns to the menu
send|echo HEALTH_TIMEOUT=100 > /cfg/health.conf; mkdir -p /vm/vyos; truncate -s 100M /vm/vyos/vyos.qcow2; $S arm B; reboot
wait|d) DEV BUILD
send|d
wait|'exit' returns to the menu
send|sh /vm/si.sh late & $W "H1 $R"; $S arm A; reboot
wait|d) DEV BUILD
send|d
wait|'exit' returns to the menu
send|sh /vm/si.sh auto & $W "H2 $R"; echo HEALTH_TIMEOUT=60 > /cfg/health.conf; $S arm B; reboot
wait|d) DEV BUILD
send|d
wait|'exit' returns to the menu
send|sh /vm/si.sh hang &
wait|d) DEV BUILD
send|d
wait|'exit' returns to the menu
send|echo "H3 cur=\$($S current) \$(cat /cfg/slot.state)"; echo E\$((4+5))E
wait|E9E
send|poweroff -f
EOF
GP=$!
run slots <<EOF
wait|d) DEV BUILD
send|d
wait|'exit' returns to the menu
send|echo "P1 cur=\$($S current) \$(cat /cfg/slot.state)"; $S arm B; reboot
wait|d) DEV BUILD
send|d
wait|'exit' returns to the menu
send|until grep -q -E 'confirmed|failed' /run/nfx.log; do sleep 2; done; echo "P2 cur=\$($S current) \$(cat /cfg/slot.state) first=\$($X list | sed -n 's/^BootOrder: *//p' | cut -d' ' -f1) B=\$($X find 'NFX B')"; $I slots | sed 's/^/P2 /'; echo HEALTH_TIMEOUT=30 > /cfg/health.conf; mkdir -p /vm/vyos; truncate -s 100M /vm/vyos/vyos.qcow2; $S arm A; reboot
wait|d) DEV BUILD
wait|d) DEV BUILD
send|d
wait|'exit' returns to the menu
send|echo "P3 cur=\$($S current) \$(cat /cfg/slot.state)"; mkdir -p /run/a; mount \$(findfs LABEL=NFXA) /run/a && head -c 4096 /dev/urandom > /run/a/EFI/nfx/nfx.efi; umount /run/a; sync; $S arm A; reboot
wait|d) DEV BUILD
send|d
wait|'exit' returns to the menu
send|sleep 5; echo "P4 cur=\$($S current) \$(cat /cfg/slot.state)"; echo E\$((4+5))E
wait|E9E
send|poweroff -f
EOF
r2=$?; wait $GP; r3=$?
G=$(tr -d '\r' < "$E/guest.log"); cat "$E/guest.out"
echo "$G" | grep -a -E '^H[1-3] |nfx-slot: |^  ! ' | grep -v -E 'echo|until' | cut -c1-170
L=$(tr -d '\r' < "$E/slots.log")
echo "$L" | grep -a -E '^P[1-4] |nfx-slot: |^  ! ' | grep -v -E 'echo|until' | cut -c1-170
[ $r1 = 0 ] && [ $r2 = 0 ] && [ $r3 = 0 ] \
  && echo "$G" | grep -aqx 'H1 cur=B good=B enter=1 keys=0d' \
  && echo "$G" | grep -aqx 'H2 cur=A good=A enter=0 keys=' \
  && echo "$G" | grep -aq '^H3 cur=A good=A failed=B reason=health check: guest login prompt not seen after 60 s' \
  && echo "$L" | grep -aq '^P1 cur=A good=A' \
  && echo "$L" | grep -aq '^P2 cur=B good=B ' && [ "$(echo "$L" | grep -a -o '^P2 .* first=[0-9A-F]* B=[0-9A-F]*' | sed 's/.*first=\([0-9A-F]*\) B=\([0-9A-F]*\)/\1=\2/' | awk -F= '{print ($1==$2)}')" = 1 ] \
  && echo "$L" | grep -aq '^P2   slot B .*running, good' \
  && echo "$L" | grep -aq '^P3 cur=B good=B failed=A reason=health check: guest login prompt not seen after 30 s' \
  && echo "$L" | grep -aq '! underlay upgrade to slot A failed: health check' \
  && echo "$L" | grep -aq '^P4 cur=B good=B failed=A reason=the trial boot of slot A never reached its health check' \
  && echo PASS || { echo FAIL; exit 1; }
