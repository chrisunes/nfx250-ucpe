#!/bin/bash
# Air-gap test (T127, R20): boot $NFX_BUILD/BOOTX64.EFI, a RELEASE build (no dev marker), under OVMF with the
# mgmt NIC at 0000:08:00.0 (behind the 8th PCIe root port, where /init looks for the I210) on QEMU user
# networking, and capture every frame on that link (filter-dump). A frame counts as the underlay's when it does
# not come from QEMU's user network (52:55:0a:00:.., 52:56:00:00:.. for its IPv6 RAs): /init gives the port a MAC of its own (T131). The NIC has no option ROM, so the firmware
# cannot send either. Checked, driving only the console menu as an owner would:
#   1. from power-on until 60 s after the menu is up: no frame from the underlay's MAC;
#   2. Admin -> 8 (root shell): no IPv4 address but loopback, no IPv6 address, no TCP/UDP/Unix listener;
#   3. Admin -> h -> keys from a URL: two keys offered, the one declined is not stored, the accepted one is;
#   4. SSH on (until reboot, no timeout): a login from the build host lands in the menu; off: no address, no
#      listener again;
#   5. SSH on with a 1-minute timeout: 75 s later no address and no listener;
#   6. then 45 s with no frame from the underlay's MAC; while SSH was on, frames were sent (the capture works).
# The admin password is a random test value made here. Needs: qemu-system-x86 ovmf python3 openssh-client openssl.
set -uo pipefail
E=$NFX_BUILD/airgap-test; rm -rf "$E"; mkdir -p "$E/stick/EFI/BOOT" "$E/stick/nfx-config" "$E/www"
cp "$NFX_BUILD/BOOTX64.EFI" "$E/stick/EFI/BOOT/"
PW=$(head -c 12 /dev/urandom | base64 | tr -dc A-Za-z0-9 | head -c 14)
openssl passwd -6 -salt "$(head -c 6 /dev/urandom | base64 | tr -dc A-Za-z0-9 | head -c 8)" "$PW" > "$E/stick/nfx-config/admin.pw"
ssh-keygen -q -t ed25519 -N '' -C t127-keep -f "$E/key"; ssh-keygen -q -t ed25519 -N '' -C t127-decline -f "$E/other"
FK=$(ssh-keygen -l -f "$E/key.pub" | cut -d' ' -f2); FO=$(ssh-keygen -l -f "$E/other.pub" | cut -d' ' -f2)
cat "$E/other.pub" "$E/key.pub" > "$E/www/keys"
MAC=52:54:00:12:71:27
PORT=$(( 20000 + RANDOM % 10000 )); SP=$(( 30000 + RANDOM % 10000 ))
python3 -m http.server $PORT --bind 127.0.0.1 --directory "$E/www" > "$E/http.log" 2>&1 & HP=$!
cp /usr/share/OVMF/OVMF_VARS_4M.fd "$E/vars.fd"
if [ -w /dev/kvm ]; then ACC="-accel kvm -cpu host,+x2apic"; T=600; else ACC="-accel tcg -cpu max"; T=1800; fi
SSH="ssh -p $SP -i $E/key -o UserKnownHostsFile=$E/kh -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 -o BatchMode=yes"
RP=""; for i in 1 2 3 4 5 6 7 8; do RP="$RP -device pcie-root-port,id=rp$i,bus=pcie.0,chassis=$i,addr=0x1$i"; done

cat > "$E/drive.py" <<'PY'
import socket, subprocess, sys, threading, time
sock, log, hlog, T, pcap = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4]), sys.argv[5]
mac = bytes.fromhex(sys.argv[6].replace(':', ''))
SLIRP = (bytes.fromhex('52550a00'), bytes.fromhex('52560000'))   # QEMU's user network (IPv4 and IPv6 side)
for _ in range(100):
    try: s = socket.socket(socket.AF_UNIX); s.connect(sock); break
    except OSError: time.sleep(0.2)
buf = bytearray(); out = open(log, 'wb'); hout = open(hlog, 'w')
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
    elif kind == 'sleep':
        time.sleep(float(arg))
    elif kind == 'mark':   # frames from the underlay's MAC in the capture so far (QEMU writes each frame at once)
        time.sleep(1); d = open(pcap, 'rb').read(); o = 24; own = 0
        while o + 16 <= len(d):
            incl = int.from_bytes(d[o+8:o+12], 'little'); own += d[o+22:o+26] not in SLIRP; o += 16 + incl
        hout.write(f'MARK {arg} {own}\n')
    elif kind == 'host':
        tag, _, cmd = arg.partition('|')
        r = subprocess.run(['bash', '-c', cmd], capture_output=True, text=True, timeout=90)
        for l in (r.stdout + r.stderr).splitlines(): hout.write(f'{tag} {l}\n')
        hout.write(f'{tag} rc={r.returncode}\n')
    hout.flush()
time.sleep(1)
PY

qemu-system-x86_64 -name nfx-airgap $ACC -machine q35 -smp 2 -m 2048 \
  -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd -drive if=pflash,format=raw,file="$E/vars.fd" \
  -device qemu-xhci -drive id=u,file=fat:rw:"$E/stick",format=raw,if=none -device usb-storage,drive=u,removable=on \
  $RP -netdev user,id=n,hostfwd=tcp:127.0.0.1:$SP-10.0.2.15:22 -device e1000e,netdev=n,mac=$MAC,bus=rp8,romfile= \
  -object filter-dump,id=cap,netdev=n,file="$E/mgmt.pcap" \
  -display none -monitor none -chardev socket,id=s,path="$E/s.sock",server=on,wait=on -serial chardev:s > "$E/qemu.out" 2>&1 &
QP=$!
CHK="echo \"A\$1 inet=\$(ip -o -4 addr | grep -vc ' lo ') inet6=\$(ip -o -6 addr 2>/dev/null | wc -l) tcp=\$(netstat -ltn | grep -c LISTEN) udp=\$(netstat -lun | grep -c '^udp') unix=\$(netstat -lx | grep -c LISTEN) mgmt=\$(ls -d /sys/class/net/mgmt 2>/dev/null | wc -l)\""
python3 "$E/drive.py" "$E/s.sock" "$E/serial.log" "$E/host.log" $T "$E/mgmt.pcap" $MAC <<EOF
wait|1) Enter VM serial console
sleep|60
mark|w1end
send|3
wait|Admin password:
send|$PW
wait|b) Back
send|8
wait|returns to the menu
send|chk() { $CHK; }; chk 1; grep -c . /cfg/ssh/authorized_keys 2>/dev/null | sed 's/^/AK0 /'; echo Q\$((1+1))Q
wait|Q2Q
send|exit
wait|b) Back
send|h
wait|empty: back >
send|4
wait|empty cancels:
send|http://10.0.2.2:$PORT/keys
wait|Add this key? y/N:
send|n
wait|Add this key? y/N:
send|y
wait|empty: back >
send|5
wait|empty: back >
send|1
wait|after a reboot? y/N:
send|
wait|0 = never [0]:
send|
wait|SSH on at
wait|empty: back >
mark|onstart
host|H1|(sleep 4; echo 4; sleep 3; echo q) | timeout 40 $SSH -tt root@127.0.0.1
mark|onend
send|2
wait|Turn SSH off? y/N:
send|y
wait|empty: back >
send|1
wait|after a reboot? y/N:
send|n
wait|0 = never [0]:
send|1
wait|for 1 min
wait|empty: back >
sleep|75
send|
wait|b) Back
send|8
wait|returns to the menu
send|chk() { $CHK; }; chk 3; /opt/vm/ssh.sh status | sed 's/^/ST /'; /opt/vm/ssh.sh key list | sed 's/^/KL /'; grep -a 'nfx-ssh\|nfx-mgmt' /run/nfx.log | sed 's/^/LG /'; echo Q\$((2+1))Q
wait|Q3Q
mark|w2start
sleep|45
mark|w2end
send|exit
wait|b) Back
EOF
rc=$?; kill $QP $HP 2>/dev/null; wait $QP $HP 2>/dev/null
L=$(tr -d '\r' < "$E/serial.log"); H=$(cat "$E/host.log")
# frames from the underlay's MAC per window: each mark counted them in the capture as it was then (frame
# timestamps are not used: filter-dump's clock is not the host's)
python3 - "$E/mgmt.pcap" "$E/host.log" $MAC > "$E/frames.txt" <<'PY'
import sys
pcap, hlog, mac = sys.argv[1], sys.argv[2], bytes.fromhex(sys.argv[3].replace(':', ''))
m = {l.split()[1]: int(l.split()[2]) for l in open(hlog) if l.startswith('MARK ')}
d = open(pcap, 'rb').read(); o = 24; own = tot = 0; types = set()
while o + 16 <= len(d):
    incl = int.from_bytes(d[o+8:o+12], 'little'); p = d[o+16:o+16+incl]; o += 16 + incl; tot += 1
    if p[6:10] not in (bytes.fromhex('52550a00'), bytes.fromhex('52560000')): own += 1; types.add(p[12:14].hex())
print(f"W1 own={m['w1end']}")
print(f"ON own={m['onend'] - m['onstart']}")
print(f"W2 own={m['w2end'] - m['w2start']}")
print(f"ALL own={own} total={tot} types={sorted(types)}")
PY
cat "$E/frames.txt"
echo "$L" | grep -a -E '^(A[13]|AK0|ST|KL|LG) ' | grep -v 'echo'
echo "$H" | grep -a -E '^H1 (rc=|.*(nfx-ucpe  up|Log out))'
echo "$L" | grep -aE "SHA256:" | grep -av 'echo' | head -4
F=$(cat "$E/frames.txt")
c() { echo "$L" | grep -aqE "$1" || { echo "missing: $1"; return 1; }; }
grep -aq "$PW" "$E/serial.log" && { echo "FAIL: password echoed"; exit 1; }
[ $rc = 0 ] && echo "$F" | grep -q '^W1 own=0$' && echo "$F" | grep -q '^W2 own=0$' && ! echo "$F" | grep -q '^ON own=0$' \
  && c '^A1 inet=0 inet6=0 tcp=0 udp=0 unix=0 mgmt=1' && c '^A3 inet=0 inet6=0 tcp=0 udp=0 unix=0 mgmt=1' \
  && c '^ST SSH off; 1 key' && echo "$L" | grep -aqxF "KL 1 ssh-ed25519 $FK t127-keep" && ! echo "$L" | grep -aqF "KL 2" \
  && c 'nfx-ssh: SSH off \(turned off in the menu\)' && c 'nfx-ssh: SSH off \(timeout\)' \
  && echo "$H" | grep -aq '^H1 .*nfx-ucpe  up' && echo "$H" | grep -aq '^H1 rc=0' \
  && echo PASS || { echo FAIL; exit 1; }
