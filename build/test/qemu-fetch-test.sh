#!/bin/bash
# Guest image download test (T40): boot $NFX_BUILD/BOOTX64.EFI (a DEV build) under OVMF with QEMU user networking
# as the mgmt LAN (it has a DHCP server; the build host is 10.0.2.2 there and serves a small test "ISO" over HTTP).
# In the dev shell the mgmt bridge is made as /init makes it for the I210, then fetch.sh must: take an address
# by DHCP, download, accept the right sha256 and refuse a wrong one, record /cfg/guest.conf, and leave the
# underlay with no mgmt address and no DNS servers afterwards. A zip with one raw .img (as MikroTik CHR comes) must
# become a qcow2 disk that counts as installed although it is small (T134). mgmt.sh (T125): no address before anyone holds
# it, the address stays while one of two holders is left (udhcpc running), goes with the last one (udhcpc
# gone); a bad static setting is refused, a static address with gateway and DNS works for a download and goes
# away again.
# Admin -> g -> a (T135): a URL that arrived damaged is typed again, a sha256 that is too short is counted and asked for
# again, an empty one is fetched from <url>.sha256 and used only after a yes.
# Needs: qemu-system-x86 ovmf python3 openssl.
set -uo pipefail
E=$NFX_BUILD/fetch-test; rm -rf "$E"; mkdir -p "$E/stick/EFI/BOOT" "$E/stick/nfx-config" "$E/www"
cp "$NFX_BUILD/BOOTX64.EFI" "$E/stick/EFI/BOOT/"
echo '$6$test$not-a-real-hash' > "$E/stick/nfx-config/admin.pw"      # skip the first-boot setup (T44)
# a 1 MiB file with an ISO 9660 signature at 32769, the only thing fetch.sh looks at
head -c 1048576 /dev/urandom > "$E/www/test.iso"; printf CD001 | dd of="$E/www/test.iso" bs=1 seek=32769 conv=notrunc 2>/dev/null
# a 1 MiB raw disk with a boot sector signature, zipped
python3 - "$E/www" <<'PY'
import sys, zipfile
d = bytearray(1 << 20); d[510:512] = b'\x55\xaa'
zipfile.ZipFile(sys.argv[1] + '/disk.img.zip', 'w', zipfile.ZIP_DEFLATED).writestr('disk-1.0.img', bytes(d))
PY
ZSUM=$(sha256sum "$E/www/disk.img.zip" | cut -d' ' -f1); echo "$ZSUM  disk.img.zip" > "$E/www/disk.img.zip.sha256"
PW="t$(head -c 9 /dev/urandom | base64 | tr -dc 'A-Za-z0-9')"; PWH=$(openssl passwd -6 "$PW")   # throwaway, this test only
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
send|echo "R0 inet=\$(ip addr show mgmt | grep -c 'inet ')"; M=/opt/vm/mgmt.sh; \$M up t1; sed 's/^/R1 /' /run/resolv.conf; ip route | sed 's/^/R2 /'; \$M up t2; \$M down t1; echo "R4 inet=\$(ip addr show mgmt | grep -c 'inet ') udhcpc=\$(ps | grep -c '[u]dhcpc') held=\$(cat /run/mgmt.holders)"; \$M down t2; echo "R3 inet=\$(ip addr show mgmt | grep -c 'inet ') dns=\$(ls /run/resolv.conf 2>/dev/null | wc -l) udhcpc=\$(ps | grep -c '[u]dhcpc')"; echo B\$((2+1))B
wait|B3B
send|$G $F $U $BAD; echo "BADRC=\$? files=\$(ls /run/gt | wc -l)"; echo B\$((3+1))B
wait|B4B
send|$G $F $U $SUM; echo "GOODRC=\$?"; ls /run/gt | sed 's/^/F /'; sed 's/^/C /' /cfg/guest.conf; echo "AFTER inet=\$(ip addr show mgmt | grep -c 'inet ') dns=\$(ls /run/resolv.conf 2>/dev/null | wc -l) route=\$(ip route | grep -c default)"; echo B\$((4+1))B
wait|B5B
send|Z="$F http://10.0.2.2:$PORT/disk.img.zip $ZSUM --guest chr"; NFX_GUEST_DIR=/run/gz \$Z; echo "ZRC=\$?"; . /opt/vm/guest.sh; echo "Z \$(ls /run/gz | tr '\n' ' ')\$(guest_state /run/gz) \$(head -c 3 /run/gz/vyos.qcow2) \$(sed -n 1p /cfg/guest.conf)"; NFX_GUEST_DIR=/run/gz \$Z; echo "Z2RC=\$?"; echo B\$((6+1))B
wait|B7B
send|M=/opt/vm/mgmt.sh; \$M set static 300.1.1.1/24 >/dev/null; echo "S0 rc=\$?"; \$M set static 10.0.2.50/24 10.0.2.2 10.0.2.3; echo "S1 rc=\$?"; \$M up st; echo "S2 \$(ip addr show mgmt | grep -o 'inet [0-9./]*') | \$(ip route | grep default | cut -d' ' -f1-3) | \$(cat /run/resolv.conf)"; wget -q -O /dev/null http://10.0.2.2:$PORT/test.iso; echo "S3 rc=\$?"; \$M status | sed 's/^/S5 /'; \$M down st; echo "S4 inet=\$(ip addr show mgmt | grep -c 'inet ') dns=\$(ls /run/resolv.conf 2>/dev/null | wc -l)"; \$M set dhcp; echo B\$((5+1))B
wait|B6B
send|echo '$PWH' > /cfg/admin.pw; exit
wait|1) Enter VM serial console
send|3
wait|Admin password:
send|$PW
wait|g) Guest OS
send|g
wait|a) Add a guest
send|a
wait|Name for this guest
send|chr2
wait|empty cancels:
send|http://10.0.2.2:$PORT/dk.img.zip
wait|    host  10.0.2.2:$PORT
wait|Is every character right?
send|n
wait|empty cancels:
send|http://10.0.2.2:$PORT/disk.img.zip
wait|Is every character right?
send|y
wait|c: cancel:
send|${ZSUM%?}
wait|63 digits arrived, 64 are needed
wait|c: cancel:
send|${ZSUM%?}x
wait|not all of them hex digits
wait|c: cancel:
send|
wait|Found: $ZSUM
wait|Is it the same there?
send|n
wait|c: cancel:
send|
wait|Is it the same there?
send|y
wait|sha256 verified
wait|1) chr2
wait|empty = back:
EOF
rc=$?; kill $QP $HP 2>/dev/null; wait $QP $HP 2>/dev/null
L=$(tr -d '\r' < "$E/serial.log")
echo "$L" | grep -a -E '^(R[0-4]|S[0-5]|BADRC|GOODRC|F|C|AFTER) |^nfx-(vm|mgmt): ' | grep -v 'echo'
[ $rc = 0 ] && echo "$L" | grep -aq '^R0 inet=0' && echo "$L" | grep -aq '^R1 nameserver ' && echo "$L" | grep -aq '^R2 default via ' \
  && echo "$L" | grep -aq '^R4 inet=1 udhcpc=1 held=t2' && echo "$L" | grep -aq '^R3 inet=0 dns=0 udhcpc=0' \
  && echo "$L" | grep -aq '^S0 rc=1' && echo "$L" | grep -aq '^S1 rc=0' \
  && echo "$L" | grep -aq '^S2 inet 10.0.2.50/24 | default via 10.0.2.2 | nameserver 10.0.2.3' && echo "$L" | grep -aq '^S3 rc=0' \
  && echo "$L" | grep -aq '^S5 mode static 10.0.2.50/24; address 10.0.2.50/24; held by: st' && echo "$L" | grep -aq '^S4 inet=0 dns=0' \
  && echo "$L" | grep -aq 'sha256 does not match' && echo "$L" | grep -aq '^BADRC=1 files=0' \
  && echo "$L" | grep -aq '^GOODRC=0' && echo "$L" | grep -aq '^F test.iso' && echo "$L" | grep -aq "^C GUEST_SHA256=$SUM" \
  && echo "$L" | grep -aq '^ZRC=0' && echo "$L" | grep -aq '^Z disk-image vyos.qcow2 installed QFI GUEST_OS=chr' && echo "$L" | grep -aq '^Z2RC=1' \
  && echo "$L" | grep -aq '^C GUEST_KIND=iso' && echo "$L" | grep -aq '^AFTER inet=0 dns=0 route=0' \
  && echo PASS || { echo FAIL; exit 1; }
