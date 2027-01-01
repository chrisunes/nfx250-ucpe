#!/bin/bash
# SSH test (T126): boot $NFX_BUILD/BOOTX64.EFI (a DEV build, for the menu's shell) under OVMF with QEMU user
# networking as the mgmt LAN (DHCP; the build host is 10.0.2.2 and serves a key list; guest port 22 is forwarded
# to a local port). ssh.sh must: refuse to start with no key; fetch keys by URL keeping only key lines, with the
# same SHA256 fingerprint ssh-keygen shows; start key-only dropbear on the DHCP address; a login lands in the
# menu (a command is not run), password logins and stream forwarding are refused; "off" removes listener and
# address; a timeout does the same; "always" survives a restart through "ssh.sh boot" with the same host key;
# a removed key can no longer start it. The test key pair is made here for this run only.
# Needs: qemu-system-x86 ovmf python3 openssh-client.
set -uo pipefail
E=$NFX_BUILD/ssh-test; rm -rf "$E"; mkdir -p "$E/stick/EFI/BOOT" "$E/stick/nfx-config" "$E/www"
cp "$NFX_BUILD/BOOTX64.EFI" "$E/stick/EFI/BOOT/"
echo '$6$test$not-a-real-hash' > "$E/stick/nfx-config/admin.pw"      # skip the first-boot setup (T44)
ssh-keygen -q -t ed25519 -N '' -C t126-test -f "$E/key"
FP=$(ssh-keygen -l -f "$E/key.pub" | cut -d' ' -f2)
{ echo "# not a key"; echo "ssh-ed25519 !!!bad"; cat "$E/key.pub"; } > "$E/www/keys"
PORT=$(( 20000 + RANDOM % 10000 )); SP=$(( 30000 + RANDOM % 10000 ))
python3 -m http.server $PORT --bind 127.0.0.1 --directory "$E/www" > "$E/http.log" 2>&1 & HP=$!
cp /usr/share/OVMF/OVMF_VARS_4M.fd "$E/vars.fd"
if [ -w /dev/kvm ]; then ACC="-accel kvm -cpu host,+x2apic"; T=300; else ACC="-accel tcg -cpu max"; T=1200; fi
SSH="ssh -p $SP -i $E/key -o UserKnownHostsFile=$E/kh -o ConnectTimeout=10 -o BatchMode=yes"

cat > "$E/drive.py" <<'PY'
import socket, subprocess, sys, threading, time
sock, log, hlog, T = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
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
    elif kind == 'host':   # a command on the build host; its output goes to the host log, tagged
        tag, _, cmd = arg.partition('|')
        r = subprocess.run(['bash', '-c', cmd], capture_output=True, text=True, timeout=60)
        for l in (r.stdout + r.stderr).splitlines(): hout.write(f'{tag} {l}\n')
        hout.write(f'{tag} rc={r.returncode}\n'); hout.flush()
time.sleep(1)
PY

qemu-system-x86_64 -name nfx-ssh $ACC -machine q35 -smp 2 -m 2048 \
  -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd -drive if=pflash,format=raw,file="$E/vars.fd" \
  -device qemu-xhci -drive id=u,file=fat:rw:"$E/stick",format=raw,if=none -device usb-storage,drive=u,removable=on \
  -nic user,model=e1000e,hostfwd=tcp:127.0.0.1:$SP-10.0.2.15:22 -display none -monitor none \
  -chardev socket,id=s,path="$E/s.sock",server=on,wait=on -serial chardev:s > "$E/qemu.out" 2>&1 &
QP=$!
S=/opt/vm/ssh.sh
L22="\$(netstat -ltn | grep -c ':22 ')"; IN="\$(ip addr show mgmt | grep -c 'inet ')"
python3 "$E/drive.py" "$E/s.sock" "$E/serial.log" "$E/host.log" $T <<EOF
wait|d) DEV BUILD
send|d
wait|'exit' returns to the menu
send|brctl addbr mgmt; brctl addif mgmt eth0; ip link set eth0 up; ip link set mgmt up; sleep 2; echo B\$((1+1))B
wait|B2B
send|echo "U \$(/opt/vf/unitmac.sh 0x20) \$(/opt/vf/unitmac.sh 3) \$(/opt/vf/unitmac.sh source)"; S=$S; \$S on 0 0; echo "K0 rc=\$? l22=$L22 inet=$IN"; \$S key fetch http://10.0.2.2:$PORT/keys; while read -r k; do echo "K1 \$(\$S key fp "\$k")"; \$S key add "\$k"; done < /run/ssh-fetched; \$S key fp 'ssh-ed25519 !!!bad'; echo "K2 rc=\$? inet=$IN"; echo B\$((2+1))B
wait|B3B
send|S=$S; \$S on 0 0; echo "K3 rc=\$? l22=$L22 inet=$IN conf=\$(ls /cfg/ssh.conf 2>/dev/null | wc -l)"; \$S status | sed 's/^/K4 /'; echo B\$((3+1))B
wait|B4B
host|H1|(sleep 4; echo 4; sleep 3; echo q) | timeout 40 $SSH -tt -o StrictHostKeyChecking=accept-new root@127.0.0.1
host|H2|timeout 30 $SSH root@127.0.0.1 'cat /etc/passwd' < /dev/null
host|H3|timeout 30 ssh -p $SP -o UserKnownHostsFile=$E/kh -o PubkeyAuthentication=no -o PreferredAuthentications=password,keyboard-interactive -o BatchMode=yes -o ConnectTimeout=10 root@127.0.0.1 true
host|H4|timeout 30 $SSH -W 127.0.0.1:22 root@127.0.0.1 < /dev/null
send|S=$S; \$S off; sleep 1; echo "K5 l22=$L22 inet=$IN dropbear=\$(ps | grep -c '[d]ropbear -r')"; echo B\$((4+1))B
wait|B5B
host|H5|timeout 15 $SSH root@127.0.0.1 true < /dev/null
send|S=$S; NFX_SSH_TICK=3 \$S on 0 2; echo "K6 l22=$L22"; sleep 10; echo "K7 l22=$L22 inet=$IN"; \$S status | sed 's/^/K8 /'; echo B\$((5+1))B
wait|B6B
send|S=$S; \$S on 1 0; echo "K9 conf=\$(cat /cfg/ssh.conf | tr '\n' ' ')"; \$S stop-timeout; echo "K10 l22=$L22 inet=$IN"; \$S boot; echo "K11 l22=$L22 inet=$IN"; echo B\$((6+1))B
wait|B7B
host|H6|timeout 30 $SSH -o StrictHostKeyChecking=yes root@127.0.0.1 true < /dev/null
send|S=$S; \$S off; echo "K12 conf=\$(ls /cfg/ssh.conf 2>/dev/null | wc -l) l22=$L22 inet=$IN"; \$S key list | sed 's/^/K13 /'; \$S key del 1; \$S on 0 0; echo "K14 rc=\$? l22=$L22"; echo B\$((7+1))B
wait|B8B
EOF
rc=$?; kill $QP $HP 2>/dev/null; wait $QP $HP 2>/dev/null
L=$(tr -d '\r' < "$E/serial.log"); H=$(tr -d '\r' < "$E/host.log")
echo "$L" | grep -a -E '^(K[0-9]+|U) |^nfx-(ssh|mgmt): |downloaded|no SSH key' | grep -v 'echo'
echo "$H" | grep -a -E '^H[1-6] (rc=|.*(nfx-ucpe  up|Enter VM|root:x|denied|prohibited|refused|failed|Log out))' | cut -c1-140
c() { echo "$L" | grep -aqE "$1" || { echo "missing: $1"; return 1; }; }
h() { echo "$H" | grep -aqE "$1" || { echo "missing: $1"; return 1; }; }
f() { echo "$L" | grep -aqxF "$1" || { echo "missing: $1"; return 1; }; }   # fingerprints hold + and /
[ $rc = 0 ] && c '^U (02:4e:[0-9a-f]{2}:[0-9a-f]{2}:[0-9a-f]{2}):20 \1:03 hash$' && c '^K0 rc=1 l22=0 inet=0' && c '^1 key\(s\) downloaded' && f "K1 $FP" && c '^K2 rc=1 inet=0' \
  && c '^K3 rc=0 l22=1 inet=1 conf=0' && c '^K4 SSH on at 10\.0\.2\.15, until reboot; 1 key' \
  && h '^H1 .*nfx-ucpe  up' && h '^H1 .*Underlay log' && h '^H1 rc=0' && ! echo "$H" | grep -aq '^H2 root:x' \
  && h '^H3 .*Permission denied' && h '^H3 rc=255' && h '^H4 .*(prohibited|failed)' \
  && c '^K5 l22=0 inet=0 dropbear=0' && h '^H5 rc=255' && c '^K6 l22=1' && c '^K7 l22=0 inet=0' && c '^K8 SSH off' \
  && c 'nfx-ssh: SSH off \(timeout\)' && c '^K9 conf=SSH_BOOT=1 SSH_TIMEOUT=0' && c '^K10 l22=0 inet=0' && c '^K11 l22=1 inet=1' \
  && h '^H6 rc=0' && c '^K12 conf=0 l22=0 inet=0' && f "K13 1 ssh-ed25519 $FP t126-test" && c '^K14 rc=1 l22=0' \
  && echo PASS || { echo FAIL; exit 1; }
