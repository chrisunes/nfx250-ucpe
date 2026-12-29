#!/bin/bash
# Install test (T70): boot $NFX_BUILD/BOOTX64.EFI (a DEV build: menu entry d opens a shell) in QEMU from a USB stick
# with an 8 GiB SATA disk attached, run install-disk.sh on that disk over the serial console, then boot again
# with the SATA disk only (fresh UEFI variables, so the firmware must find EFI/BOOT/BOOTX64.EFI by itself) and
# check that config and guest storage come from the disk.
# Needs: qemu-system-x86 ovmf python3.
set -uo pipefail
E=$NFX_BUILD/install-test; rm -rf "$E"; mkdir -p "$E/stick/EFI/BOOT" "$E/stick/nfx-config" "$E/stick/vyos"
cp "$NFX_BUILD/BOOTX64.EFI" "$E/stick/EFI/BOOT/"
echo kept > "$E/stick/nfx-config/marker"; echo '$6$test$not-a-real-hash' > "$E/stick/nfx-config/admin.pw";   # skips the first-boot setup (T44)
 echo guest > "$E/stick/vyos/marker"
truncate -s 8G "$E/disk.img"
if [ -w /dev/kvm ]; then ACC="-accel kvm -cpu host,+x2apic"; T=240; else ACC="-accel tcg -cpu max"; T=900; fi

run() { # $1 = name, $2.. = extra qemu args; drives the console with the steps on stdin (wait-for|send lines)
  n=$1; shift; cp /usr/share/OVMF/OVMF_VARS_4M.fd "$E/vars-$n.fd"
  qemu-system-x86_64 -name nfx-$n $ACC -machine q35 -smp 2 -m 2048 \
    -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd -drive if=pflash,format=raw,file="$E/vars-$n.fd" \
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
end = time.time() + T
for line in sys.stdin.read().splitlines():
    kind, _, arg = line.partition('|')
    if kind == 'wait':
        while arg.encode() not in buf:
            if time.time() > end: print('TIMEOUT waiting for', arg); sys.exit(1)
            time.sleep(0.5)
    elif kind == 'send':
        time.sleep(1); s.sendall(arg.encode() + b'\r')
time.sleep(1)
PY

I=/opt/install/install-disk.sh
run install -drive id=u,file=fat:rw:"$E/stick",format=raw,if=none -device qemu-xhci -device usb-storage,drive=u,removable=on <<EOF
wait|1) Enter VM serial console
send|d
wait|'exit' returns to the menu
send|$I list; $I install sdb --confirm "ERASE sdb"; echo NEG1=\$?; echo no | $I install sda; echo NEG2=\$?
wait|NEG2=
send|$I install sda --confirm "ERASE sda"; echo INSTALL-RC=\$?
wait|INSTALL-RC=
send|poweroff -f
EOF
r1=$?
run disk <<EOF
wait|1) Enter VM serial console
send|d
wait|'exit' returns to the menu
send|cat /cfg/marker /vm/vyos/marker; grep -E ' /(cfg|vm) ' /proc/mounts | cut -d' ' -f1-3; echo CHECK-DONE
wait|CHECK-DONE
send|poweroff -f
EOF
r2=$?
grep -a -E 'install-disk|NEG[12]=|INSTALL-RC=|sd[ab] ' "$E/install.log" | grep -v '^.*# ' | cut -c1-150
grep -a -E 'nfx-ucpe: (config|guest storage)|^kept|^guest|^/dev/sda|Kernel panic' "$E/disk.log" | cut -c1-150
sgdisk -v "$E/disk.img" | head -2
[ $r1 = 0 ] && [ $r2 = 0 ] \
  && grep -aq 'boot stick' "$E/install.log" && grep -aq 'NEG1=1' "$E/install.log" && grep -aq 'not confirmed, nothing written' "$E/install.log" \
  && grep -aq 'INSTALL-RC=0' "$E/install.log" \
  && grep -aq 'config: /dev/sda2 (NFXCFG)' "$E/disk.log" && grep -aq 'guest storage: /dev/sda3 (NFXVM)' "$E/disk.log" \
  && grep -aq '^kept' "$E/disk.log" && grep -aq '^guest' "$E/disk.log" && ! grep -aq 'Kernel panic' "$E/disk.log" \
  && echo PASS || { echo FAIL; exit 1; }
