#!/bin/bash
# Boot selection test (T81, docs/ab-layout.md): under OVMF, with a GPT disk that holds two copies of
# $NFX_BUILD/BOOTX64.EFI (slots "NFX A" and "NFX B"), drive the dev root shell over the serial console and check:
#   1. efiboot.sh adds both entries; BootNext = B boots B once, and the firmware deletes BootNext
#   2. BootOrder = A,B boots A
#   3. BootNext = B, then the watchdog feeder is killed: the TCO watchdog resets the box and it boots A
# Needs: qemu-system-x86 ovmf python3 dosfstools mtools (util-linux sfdisk).
set -uo pipefail
E=$NFX_BUILD/efiboot-test; rm -rf "$E"; mkdir -p "$E"
truncate -s 192M "$E/disk.img"
echo 'label: gpt
start=2048, type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B' | sfdisk -q "$E/disk.img"
mkfs.vfat -F 32 --offset 2048 -n NFXSLOTS "$E/disk.img" $(( (192 * 1024 * 1024 / 512 - 2048 - 34) / 2 )) > /dev/null
D="$E/disk.img@@1M"
mmd -i "$D" ::EFI ::EFI/BOOT ::EFI/nfx
mcopy -i "$D" "$NFX_BUILD/BOOTX64.EFI" ::EFI/BOOT/BOOTX64.EFI
mcopy -i "$D" "$NFX_BUILD/BOOTX64.EFI" ::EFI/nfx/a.efi
mcopy -i "$D" "$NFX_BUILD/BOOTX64.EFI" ::EFI/nfx/b.efi || { echo "test disk too small"; exit 1; }
mkdir -p "$E/cfgseed"; echo '$6$test$not-a-real-hash' > "$E/cfgseed/admin.pw"      # skip the first-boot setup
truncate -s 8M "$E/cfg.img"; mkfs.ext4 -q -F -L NFXCFG -d "$E/cfgseed" "$E/cfg.img"
cp /usr/share/OVMF/OVMF_VARS_4M.fd "$E/vars.fd"
if [ -w /dev/kvm ]; then ACC="-accel kvm -cpu host,+x2apic"; T=900; else ACC="-accel tcg -cpu max"; T=2400; fi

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

qemu-system-x86_64 -name nfx-efiboot $ACC -machine q35 -smp 2 -m 2048 -global ICH9-LPC.noreboot=off \
  -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd -drive if=pflash,format=raw,file="$E/vars.fd" \
  -drive file="$E/disk.img",format=raw,if=virtio \
  -device qemu-xhci -drive id=cfg,file="$E/cfg.img",format=raw,if=none -device usb-storage,drive=cfg,removable=on \
  -nic none -display none -monitor none -chardev socket,id=s,path="$E/s.sock",server=on,wait=on -serial chardev:s > "$E/qemu.out" 2>&1 &
QP=$!
X=/opt/install/efiboot.sh
python3 "$E/drive.py" "$E/s.sock" "$E/serial.log" $T <<EOF
wait|d) DEV BUILD
send|d
send|A=\$($X add 'NFX A' /dev/vda1 '\\EFI\\nfx\\a.efi'); B=\$($X add 'NFX B' /dev/vda1 '\\EFI\\nfx\\b.efi'); echo "IDS=\$A,\$B=SDI"; $X next \$B; $X list | sed 's/^/S1 /'; echo M\$((10+1))M; sleep 4; reboot
wait|M11M
wait|d) DEV BUILD
send|d
send|$X list | sed 's/^/S2 /'; A=\$($X find 'NFX A'); B=\$($X find 'NFX B'); $X order \$A,\$B; echo M\$((20+2))M; sleep 4; reboot
wait|M22M
wait|d) DEV BUILD
send|d
send|$X list | sed 's/^/S3 /'; $X next \$($X find 'NFX B'); echo M\$((30+3))M; sleep 4; reboot
wait|M33M
wait|d) DEV BUILD
send|d
send|$X list | sed 's/^/S4 /'; echo M\$((40+4))M; kill -9 \$(pidof watchdog)
wait|M44M
wait|d) DEV BUILD
send|d
send|$X list | sed 's/^/S5 /'; echo M\$((50+5))M
wait|M55M
EOF
rc=$?; kill $QP 2>/dev/null; wait $QP 2>/dev/null
tr -d '\r' < "$E/serial.log" | grep -a -E '^S[1-5] |IDS=[0-9A-F]' | grep -v -E 'sed|echo' > "$E/result.txt"
cat "$E/result.txt"
ids=$(tr -d '\r' < "$E/serial.log" | grep -a -o 'IDS=[0-9A-F]*,[0-9A-F]*=SDI' | head -1); ids=${ids#IDS=}; ids=${ids%=SDI}
A=${ids%,*}; B=${ids#*,}
cur() { grep "^$1 BootCurrent:" "$E/result.txt" | awk '{print $3}'; }
nxt() { grep "^$1 BootNext:" "$E/result.txt" | awk '{print $3}'; }
echo "A=$A B=$B; boot 2: $(cur S2) next '$(nxt S2)'; boot 3: $(cur S3); boot 4: $(cur S4); after watchdog reset: $(cur S5)"
[ $rc = 0 ] && [ -n "$A" ] && [ "$(cur S2)" = "$B" ] && [ -z "$(nxt S2)" ] && [ "$(cur S3)" = "$A" ] && [ "$(cur S4)" = "$B" ] && [ "$(cur S5)" = "$A" ] \
  && echo PASS || { echo FAIL; exit 1; }
