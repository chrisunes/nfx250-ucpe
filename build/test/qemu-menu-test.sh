#!/bin/bash
# Menu test (T43, T44, T48): boot $NFX_BUILD/BOOTX64.EFI in QEMU with a USB config area and drive the serial menu:
# the first boot runs the first-boot setup, which sets a password (a random test value made here) and is not
# shown again once one exists; a wrong password is refused after a
# delay, VM hardware refuses too much RAM and keeps a valid setting in /cfg/vm.conf across a reboot.
# The VM gets 6 GiB so that the 3 GiB underlay reserve leaves room for a 1 GiB guest.
# Needs: qemu-system-x86 ovmf python3.
set -uo pipefail
E=$NFX_BUILD/menu-test; rm -rf "$E"; mkdir -p "$E/esp/EFI/BOOT"
cp "$NFX_BUILD/BOOTX64.EFI" "$E/esp/EFI/BOOT/"
truncate -s 16M "$E/cfg.img"; mkfs.ext4 -q -F -L NFXCFG "$E/cfg.img"
if [ -w /dev/kvm ]; then ACC="-accel kvm -cpu host,+x2apic"; T=240; else ACC="-accel tcg -cpu max"; T=900; fi
PW="t$(head -c 9 /dev/urandom | base64 | tr -dc 'A-Za-z0-9')"   # throwaway, this test only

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
    if kind == 'wait':          # wait for text that appears after the last wait
        while True:
            i = buf.find(arg.encode(), mark)
            if i >= 0: mark = i + len(arg); break
            if time.time() > end: print('TIMEOUT waiting for', arg); sys.exit(1)
            time.sleep(0.3)
    elif kind == 'send':
        time.sleep(1); s.sendall(arg.encode() + b'\r')
    elif kind == 'key':         # raw keys, no CR; \e = Esc, \s = space (e.g. key|\e[B = arrow down)
        time.sleep(0.5); s.sendall(arg.replace('\\e', '\x1b').replace('\\s', ' ').encode())
time.sleep(1)
PY

run() { n=$1; cp /usr/share/OVMF/OVMF_VARS_4M.fd "$E/vars.fd"
  qemu-system-x86_64 -name nfx-menu $ACC -machine q35 -smp 2 -m 6144 \
    -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd -drive if=pflash,format=raw,file="$E/vars.fd" \
    -drive file=fat:rw:"$E/esp",format=raw,if=virtio \
    -device qemu-xhci -drive id=cfg,file="$E/cfg.img",format=raw,if=none -device usb-storage,drive=cfg,removable=on \
    -nic none -display none -monitor none -chardev socket,id=s,path="$E/$n.sock",server=on,wait=on -serial chardev:s > "$E/qemu-$n.out" 2>&1 &
  QP=$!; python3 "$E/drive.py" "$E/$n.sock" "$E/$n.log" $T; rc=$?; sleep 1; kill $QP 2>/dev/null; wait $QP 2>/dev/null; return $rc; }

run a <<EOF
wait|first-boot setup
wait|Start the setup now?
send|
wait|New admin password
send|$PW
wait|Repeat it
send|$PW
wait|Admin password set.
wait|2/6 Guest OS
wait|Download a guest image by URL now?
send|n
wait|Admin -> g later
wait|Run port discovery now
send|n
wait|Change the VM hardware now
send|n
wait|5/6 Switch and guest
wait|Install now?
send|n
wait|Setup done.
wait|1) Enter VM serial console
send|3
wait|Admin password:
send|$PW
wait|3) VM hardware
send|g
wait|No guest storage
wait|3) VM hardware
send|3
wait|vCPUs [
send|2
wait|Threads per core
send|2
wait|RAM in MB
send|999999
wait|optics feed
send|0
wait|Refused:
wait|3) VM hardware
send|3
wait|vCPUs [
send|2
wait|Threads per core
send|1
wait|RAM in MB
send|1024
wait|optics feed
send|1
wait|Saved.
wait|b) Back
send|b
wait|1) Enter VM serial console
send|3
wait|Admin password:
send|wrong-password
wait|Wrong password.
send|3
wait|Admin password:
send|$PW
wait|b) Back
send|8
wait|returns to the menu
send|cat /cfg/vm.conf; ls -l /cfg/admin.pw; echo SHELL-DONE
wait|SHELL-DONE
send|poweroff -f
EOF
r1=$?
run b <<EOF
wait|1) Enter VM serial console
send|3
wait|Admin password:
send|$PW
wait|b) Back
send|3
wait|Guest now:
send|
send|
send|
send|
wait|b) Back
send|p
wait|Port datapath
key|\e[B
key|\e[B
key|\s
wait|* = changed
key|q
wait|Unsaved changes
key|s
wait|Saved.
wait|b) Back
send|p
wait|Port datapath
key|t
key|v
key|j
key|j
key|\s
key|s
wait|Saved.
key|\e
wait|b) Back
send|p
wait|Port datapath
key|q
wait|b) Back
send|n
wait|empty keeps it:
send|s
wait|Address/prefix
send|192.0.2.999/24
wait|Gateway
send|
wait|DNS servers
send|
wait|Refused: nothing changed.
wait|b) Back
send|n
wait|empty keeps it:
send|s
wait|Address/prefix
send|192.0.2.10/24
wait|Gateway
send|192.0.2.1
wait|DNS servers
send|192.0.2.53 198.51.100.53
wait|Saved: static 192.0.2.10/24.
wait|b) Back
send|n
wait|Now: mode static 192.0.2.10/24; address none; held by: nobody
send|
wait|b) Back
send|8
wait|returns to the menu
send|cat /cfg/ports.conf; echo PORTS-DONE; sed 's/^/MC /' /cfg/mgmt.conf; ip addr show mgmt 2>/dev/null | grep -c 'inet ' | sed 's/^/MI /'
wait|PORTS-DONE
send|exit
wait|b) Back
send|b
wait|1) Enter VM serial console
EOF
r2=$?
tr -d '\r' < "$E/a.log" | grep -a -E 'Refused|Saved|Wrong password|Admin password set|VM_|admin.pw' | grep -v printf | cut -c1-120
tr -d '\r' < "$E/b.log" | grep -a -E 'Guest now|ge-0/0/2 ' | cut -c1-120
grep -aq "$PW" "$E/a.log" && { echo "FAIL: password echoed on the console"; exit 1; }
[ $r1 = 0 ] && [ $r2 = 0 ] && grep -aq 'Refused: RAM must be' "$E/a.log" && grep -aq 'VM_MEM_MB=1024' "$E/a.log" && grep -aq 'VM_OPTICS_FEED=1' "$E/a.log" && ! grep -aq 'first-boot setup' "$E/b.log" \
  && grep -aq 'Guest now: 2 vCPUs (1 thread(s) per core), 1024 MB RAM' "$E/b.log" \
  && [ "$(tr -d '\r' < "$E/b.log" | grep -a -c '^ge-0/0/2 transparent$')" = 1 ] \
  && [ "$(tr -d '\r' < "$E/b.log" | sed -n '/cat \/cfg\/ports.conf/,/PORTS-DONE/p' | grep -a -c ' transparent$')" = 1 ] \
  && tr -d '\r' < "$E/b.log" | grep -aq '^MC MGMT_MODE=static' && tr -d '\r' < "$E/b.log" | grep -aq '^MC MGMT_ADDR=192.0.2.10/24' \
  && tr -d '\r' < "$E/b.log" | grep -aq '^MC MGMT_GW=192.0.2.1' && tr -d '\r' < "$E/b.log" | grep -aq '^MC MGMT_DNS=192.0.2.53 198.51.100.53' \
  && ! tr -d '\r' < "$E/b.log" | grep -aq '^MI [1-9]' && echo PASS || { echo FAIL; exit 1; }
