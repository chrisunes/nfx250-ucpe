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
run() { n=$1; shift
  qemu-system-x86_64 -name nfx-$n $ACC -machine q35 -smp 2 -m 2048 \
    -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd -drive if=pflash,format=raw,file="$E/vars.fd" \
    -drive id=d,file="$E/disk.img",format=raw,if=none -device ide-hd,drive=d,bus=ide.0 "$@" \
    -nic none -display none -monitor none -chardev socket,id=s,path="$E/$n.sock",server=on,wait=on -serial chardev:s > "$E/qemu-$n.out" 2>&1 &
  QP=$!; python3 "$E/drive.py" "$E/$n.sock" "$E/$n.log" $T; rc=$?; sleep 2; kill $QP 2>/dev/null; wait $QP 2>/dev/null; return $rc; }

I=/opt/install/install-disk.sh; S=/opt/install/slot.sh; X=/opt/install/efiboot.sh
run install -drive id=u,file=fat:rw:"$E/stick",format=raw,if=none -device qemu-xhci -device usb-storage,drive=u,removable=on <<EOF
wait|d) DEV BUILD
send|d
wait|'exit' returns to the menu
send|$I install sda --confirm "ERASE sda" --version v1 --no-guest; echo IR-\$((1+1))
wait|IR-2
send|poweroff -f
EOF
r1=$?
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
r2=$?
L=$(tr -d '\r' < "$E/slots.log")
echo "$L" | grep -a -E '^P[1-4] |nfx-slot: |^  ! ' | grep -v -E 'echo|until' | cut -c1-170
[ $r1 = 0 ] && [ $r2 = 0 ] \
  && echo "$L" | grep -aq '^P1 cur=A good=A' \
  && echo "$L" | grep -aq '^P2 cur=B good=B ' && [ "$(echo "$L" | grep -a -o '^P2 .* first=[0-9A-F]* B=[0-9A-F]*' | sed 's/.*first=\([0-9A-F]*\) B=\([0-9A-F]*\)/\1=\2/' | awk -F= '{print ($1==$2)}')" = 1 ] \
  && echo "$L" | grep -aq '^P2   slot B .*running, good' \
  && echo "$L" | grep -aq '^P3 cur=B good=B failed=A reason=health check: guest login prompt not seen after 30 s' \
  && echo "$L" | grep -aq '! underlay upgrade to slot A failed: health check' \
  && echo "$L" | grep -aq '^P4 cur=B good=B failed=A reason=the trial boot of slot A never reached its health check' \
  && echo PASS || { echo FAIL; exit 1; }
