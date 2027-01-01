#!/bin/bash
# Install test (T70, T82): boot $NFX_BUILD/BOOTX64.EFI (a DEV build: menu entry d opens a shell) in QEMU from a USB
# stick with an 8 GiB SATA disk attached, run install-disk.sh on that disk over the serial console (A/B layout), then
# with the SATA disk only: boot slot A through the UEFI entry the installer wrote, switch to slot B with BootNext and
# check that config and guest storage are the same, that the copied config is 0644 with the admin hash 0600 and
# that a boot puts widened modes back (T129: admin.pw 0600, ssh/ 0700, its files 0600), then boot with fresh UEFI variables (NFXESP fallback path).
# Needs: qemu-system-x86 ovmf python3.
set -uo pipefail
E=$NFX_BUILD/install-test; rm -rf "$E"; mkdir -p "$E/stick/EFI/BOOT" "$E/stick/nfx-config" "$E/stick/vyos"
cp "$NFX_BUILD/BOOTX64.EFI" "$E/stick/EFI/BOOT/"
echo kept > "$E/stick/nfx-config/marker"; echo '$6$test$not-a-real-hash' > "$E/stick/nfx-config/admin.pw";   # skips the first-boot setup (T44)
 echo guest > "$E/stick/vyos/marker"
mkdir "$E/stick/chr"; echo second > "$E/stick/chr/vyos.qcow2"; : > "$E/stick/chr/disk-image"   # a second guest (T134)
truncate -s 8G "$E/disk.img"
if [ -w /dev/kvm ]; then ACC="-accel kvm -cpu host,+x2apic"; T=240; else ACC="-accel tcg -cpu max"; T=900; fi

run() { # $1 = name, $2 = UEFI variable store (made fresh if missing), $3.. = extra qemu args; console steps on stdin
  n=$1; v=$2; shift 2; [ -f "$E/$v.fd" ] || cp /usr/share/OVMF/OVMF_VARS_4M.fd "$E/$v.fd"
  qemu-system-x86_64 -name nfx-$n $ACC -machine q35 -smp 2 -m 2048 \
    -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd -drive if=pflash,format=raw,file="$E/$v.fd" \
    -drive id=d,file="$E/disk.img",format=raw,if=none -device ide-hd,drive=d,bus=ide.0 "$@" \
    -nic none -display none -monitor none -chardev socket,id=s,path="$E/$n.sock",server=on,wait=on -serial chardev:s \
    > "$E/qemu-$n.out" 2>&1 &
  QP=$!
  python3 "$E/drive.py" "$E/$n.sock" "$E/$n.log" $T
  rc=$?; sleep 2; kill $QP 2>/dev/null; wait $QP 2>/dev/null; return $rc
}
# console driver: reads "wait|<text>" and "send|<line>" steps from stdin
cat > "$E/drive.py" <<'PY'
import socket, sys, threading, time
sock, log, T = sys.argv[1], sys.argv[2], int(sys.argv[3])
for _ in range(100):
    try: s = socket.socket(socket.AF_UNIX); s.connect(sock); break
    except OSError: time.sleep(0.2)
buf = bytearray(); out = open(log, 'wb')
def reader():   # keep draining the console, or QEMU stalls the guest's serial port
    while True:
        d = s.recv(4096)
        if not d: break
        buf.extend(d); out.write(d); out.flush()
threading.Thread(target=reader, daemon=True).start()
end = time.time() + T; mark = 0
for line in sys.stdin.read().splitlines():
    kind, _, arg = line.partition('|')
    if kind == 'wait':      # text that appears after the previous wait's match (a later boot's menu)
        while True:
            i = buf.find(arg.encode(), mark)
            if i >= 0: mark = i + len(arg); break
            if time.time() > end: print('TIMEOUT waiting for', arg); sys.exit(1)
            time.sleep(0.5)
    elif kind == 'send':
        time.sleep(1); s.sendall(arg.encode() + b'\r')
time.sleep(1)
PY

I=/opt/install/install-disk.sh
run install vars -drive id=u,file=fat:rw:"$E/stick",format=raw,if=none -device qemu-xhci -device usb-storage,drive=u,removable=on <<EOF
wait|1) Enter VM serial console
send|d
wait|'exit' returns to the menu
send|$I list; $I install sdb --confirm "ERASE sdb"; echo NEG1=\$?; echo no | $I install sda; echo NEG2=\$?
wait|NEG2=
send|$I install sda --confirm "ERASE sda" --version t82-test; echo INSTALL-RC=\$?
wait|INSTALL-RC=
send|/opt/install/efiboot.sh list | sed "s/^/EB /"; echo LIST-\$((2*21))
wait|LIST-42
send|poweroff -f
EOF
r1=$?
X=/opt/install/efiboot.sh
run disk vars <<EOF
wait|1) Enter VM serial console
send|d
wait|'exit' returns to the menu
send|cat /cfg/marker /vm/vyos/marker /vm/chr/vyos.qcow2; grep -E ' /(cfg|vm) ' /proc/mounts | cut -d' ' -f1-3; $I slots; echo "CUR-A=\$($X list | sed -n 's/^BootCurrent: //p') A=\$($X find 'NFX A') SLOT=\$(/opt/install/slot.sh current)"; $X next \$($X find 'NFX B'); stat -c 'MODE1 %a %n' /cfg/admin.pw /cfg/marker; chmod 755 /cfg/admin.pw; mkdir -p /cfg/ssh; echo k > /cfg/ssh/authorized_keys; chmod 755 /cfg/ssh /cfg/ssh/authorized_keys; echo SW-\$((3*21))
wait|SW-63
send|reboot
wait|1) Enter VM serial console
send|d
wait|'exit' returns to the menu
send|cat /cfg/marker /vm/vyos/marker; stat -c 'MODE2 %a %n' /cfg/admin.pw /cfg/ssh /cfg/ssh/authorized_keys /cfg/marker; $I slots; echo "CUR-B=\$($X list | sed -n 's/^BootCurrent: //p') B=\$($X find 'NFX B') SLOT=\$(/opt/install/slot.sh current)"; echo CHECK-\$((4*21))
wait|CHECK-84
send|poweroff -f
EOF
r2=$?
run fallback fresh <<EOF
wait|1) Enter VM serial console
send|d
wait|'exit' returns to the menu
send|cat /cfg/marker; grep -E ' /cfg ' /proc/mounts | cut -d' ' -f1; echo "FB-SLOT=\$(/opt/install/slot.sh current)"; echo FB-\$((5*21))
wait|FB-105
send|poweroff -f
EOF
r3=$?
grep -a -E 'install-disk|NEG[12]=|INSTALL-RC=|sd[ab] ' "$E/install.log" | grep -v '^.*# ' | cut -c1-150
grep -a -E '^EB |UEFI:' "$E/install.log" | cut -c1-150
grep -a -E 'nfx-ucpe: (config|guest storage)|^kept|^guest|^/dev/sda|Kernel panic|  slot |^CUR-' "$E/disk.log" | cut -c1-150
tr -d '\r' < "$E/disk.log" | grep -a -E '^MODE[12] |config: mode' | grep -v stat
grep -a -E '^kept|^/dev/sda|^FB-SLOT=' "$E/fallback.log" | sed 's/^/fallback: /'
ab() { tr -d '\r' < "$E/disk.log" | grep -a -o "^CUR-$1=[0-9A-F]* $1=[0-9A-F]*" | head -1; }
same() { set -- $(ab $1 | tr '=' ' '); [ -n "${2:-}" ] && [ "$2" = "${4:-}" ]; }
sgdisk -v "$E/disk.img" | head -2
[ $r1 = 0 ] && [ $r2 = 0 ] && [ $r3 = 0 ] \
  && grep -aq 'boot stick' "$E/install.log" && grep -aq 'NEG1=1' "$E/install.log" && grep -aq 'not confirmed, nothing written' "$E/install.log" \
  && grep -aq 'INSTALL-RC=0' "$E/install.log" \
  && grep -aq 'config: /dev/sda4 (NFXCFG)' "$E/disk.log" && grep -aq 'guest storage: /dev/sda5 (NFXVM)' "$E/disk.log" \
  && [ $(grep -ac '^kept' "$E/disk.log") -ge 2 ] && [ $(grep -ac '^guest' "$E/disk.log") -ge 2 ] && ! grep -aq 'Kernel panic' "$E/disk.log" \
  && grep -aq '^EB Boot[0-9A-F]*  NFX A' "$E/install.log" && grep -aq '^EB Boot[0-9A-F]*  NFX B' "$E/install.log" \
  && grep -aq '^second' "$E/disk.log" && same A && same B && grep -aq '^CUR-A=.* SLOT=A' "$E/disk.log" && grep -aq '^CUR-B=.* SLOT=B' "$E/disk.log" && grep -aq 'slot A .*version t82-test .*running, good' "$E/disk.log" && grep -aq 'slot B .*version t82-test .*running' "$E/disk.log" \
  && M=$(tr -d '\r' < "$E/disk.log") && echo "$M" | grep -aqx 'MODE1 600 /cfg/admin.pw' && echo "$M" | grep -aqx 'MODE1 644 /cfg/marker' \
  && echo "$M" | grep -aqx 'MODE2 600 /cfg/admin.pw' && echo "$M" | grep -aqx 'MODE2 700 /cfg/ssh' \
  && echo "$M" | grep -aqx 'MODE2 600 /cfg/ssh/authorized_keys' && echo "$M" | grep -aqx 'MODE2 644 /cfg/marker' \
  && grep -aq '^kept' "$E/fallback.log" && grep -aq '^/dev/sda4' "$E/fallback.log" \
  && echo PASS || { echo FAIL; exit 1; }
