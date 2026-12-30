#!/bin/bash
# Guest image download test (T40): boot $NFX_BUILD/BOOTX64.EFI (a DEV build) under OVMF with QEMU user networking
# as the mgmt LAN (it has a DHCP server; the build host is 10.0.2.2 there and serves a small test "ISO" over HTTP).
# In the dev shell the mgmt bridge is made as /init makes it for the I210, then fetch.sh must: take an address
# by DHCP, download, accept the right sha256 and refuse a wrong one, record /cfg/guest.conf, and leave the
# underlay with no mgmt address and no DNS servers afterwards.
# Needs: qemu-system-x86 ovmf python3.
set -uo pipefail
E=$NFX_BUILD/fetch-test; rm -rf "$E"; mkdir -p "$E/stick/EFI/BOOT" "$E/stick/nfx-config" "$E/www"
cp "$NFX_BUILD/BOOTX64.EFI" "$E/stick/EFI/BOOT/"
echo '$6$test$not-a-real-hash' > "$E/stick/nfx-config/admin.pw"      # skip the first-boot setup (T44)
# a 1 MiB file with an ISO 9660 signature at 32769, the only thing fetch.sh looks at
head -c 1048576 /dev/urandom > "$E/www/test.iso"; printf CD001 | dd of="$E/www/test.iso" bs=1 seek=32769 conv=notrunc 2>/dev/null
SUM=$(sha256sum "$E/www/test.iso" | cut -d' ' -f1); BAD=$(echo $SUM | tr 0-9a-f 1-9a-f0)
PORT=$(( 20000 + RANDOM % 20000 ))
python3 -m http.server $PORT --bind 127.0.0.1 --directory "$E/www" > "$E/http.log" 2>&1 & HP=$!
cp /usr/share/OVMF/OVMF_VARS_4M.fd "$E/vars.fd"
if [ -w /dev/kvm ]; then ACC="-accel kvm -cpu host,+x2apic"; T=300; else ACC="-accel tcg -cpu max"; T=1200; fi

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

qemu-system-x86_64 -name nfx-fetch $ACC -machine q35 -smp 2 -m 2048 \
  -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd -drive if=pflash,format=raw,file="$E/vars.fd" \
  -device qemu-xhci -drive id=u,file=fat:rw:"$E/stick",format=raw,if=none -device usb-storage,drive=u,removable=on \
  -nic user,model=e1000e -display none -monitor none -chardev socket,id=s,path="$E/s.sock",server=on,wait=on -serial chardev:s \
  > "$E/qemu.out" 2>&1 &
QP=$!
F=/opt/vm/fetch.sh; G="NFX_GUEST_DIR=/run/gt"; U=http://10.0.2.2:$PORT/test.iso
python3 "$E/drive.py" "$E/s.sock" "$E/serial.log" $T <<EOF
wait|d) DEV BUILD
send|d
wait|'exit' returns to the menu
send|brctl addbr mgmt; brctl addif mgmt eth0; ip link set eth0 up; ip link set mgmt up; sleep 2; echo B\$((1+1))B
wait|B2B
send|/opt/vm/dhcp.sh on; sed 's/^/R1 /' /run/resolv.conf; ip route | sed 's/^/R2 /'; /opt/vm/dhcp.sh off; echo "R3 inet=\$(ip addr show mgmt | grep -c 'inet ') dns=\$(ls /run/resolv.conf 2>/dev/null | wc -l)"; echo B\$((2+1))B
wait|B3B
send|$G $F $U $BAD; echo "BADRC=\$? files=\$(ls /run/gt | wc -l)"; echo B\$((3+1))B
wait|B4B
send|$G $F $U $SUM; echo "GOODRC=\$?"; ls /run/gt | sed 's/^/F /'; sed 's/^/C /' /cfg/guest.conf; echo "AFTER inet=\$(ip addr show mgmt | grep -c 'inet ') dns=\$(ls /run/resolv.conf 2>/dev/null | wc -l) route=\$(ip route | grep -c default)"; echo B\$((4+1))B
wait|B5B
EOF
rc=$?; kill $QP $HP 2>/dev/null; wait $QP $HP 2>/dev/null
L=$(tr -d '\r' < "$E/serial.log")
echo "$L" | grep -a -E '^(R[123]|BADRC|GOODRC|F|C|AFTER) |^nfx-vm: (mgmt|fetch|guest image|downloading)' | grep -v 'echo'
[ $rc = 0 ] && echo "$L" | grep -aq '^R1 nameserver ' && echo "$L" | grep -aq '^R2 default via ' && echo "$L" | grep -aq '^R3 inet=0 dns=0' \
  && echo "$L" | grep -aq 'sha256 does not match' && echo "$L" | grep -aq '^BADRC=1 files=0' \
  && echo "$L" | grep -aq '^GOODRC=0' && echo "$L" | grep -aq '^F test.iso' && echo "$L" | grep -aq "^C GUEST_SHA256=$SUM" \
  && echo "$L" | grep -aq '^C GUEST_KIND=iso' && echo "$L" | grep -aq '^AFTER inet=0 dns=0 route=0' \
  && echo PASS || { echo FAIL; exit 1; }
