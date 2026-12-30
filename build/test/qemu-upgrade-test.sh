#!/bin/bash
# Upgrade test (T91, T94: driven through Admin -> u / v of the serial menu): install the A/B layout in QEMU (version v1), then with the disk only and QEMU user networking
# as the mgmt LAN (the build host, 10.0.2.2, serves a "v2" image over HTTP: the same EFI binary with 4 KiB of
# zeros appended, so its sha256 differs and it still boots):
#   0. Admin -> v shows "Running: slot A" and both slots
#   1. Admin -> u with a wrong sha256 is refused and slot B is left as it was
#   2. Admin -> u with the right sha256 and version v2 from slot A: writes slot B, A's image unchanged, reboots into B on
#      trial, B confirms itself (T92): "slot B ... version v2 ... running, good", slot A still v1
# Needs: qemu-system-x86 ovmf python3.
set -uo pipefail
E=$NFX_BUILD/upgrade-test; rm -rf "$E"; mkdir -p "$E/stick/EFI/BOOT" "$E/stick/nfx-config" "$E/www"
cp "$NFX_BUILD/BOOTX64.EFI" "$E/stick/EFI/BOOT/"
echo '$6$test$not-a-real-hash' > "$E/stick/nfx-config/admin.pw"      # skip the first-boot setup (T44)
{ cat "$NFX_BUILD/BOOTX64.EFI"; head -c 4096 /dev/zero; } > "$E/www/v2.efi"
SUM=$(sha256sum "$E/www/v2.efi" | cut -d' ' -f1); BAD=$(echo $SUM | tr 0-9a-f 1-9a-f0)
PW="t$(head -c 9 /dev/urandom | base64 | tr -dc 'A-Za-z0-9')"   # admin password, throwaway, this test only
PWH=$(openssl passwd -6 "$PW")                                 # its hash goes to /cfg/admin.pw; the password itself never on the console
PORT=$(( 20000 + RANDOM % 20000 ))
python3 -m http.server $PORT --bind 127.0.0.1 --directory "$E/www" > "$E/http.log" 2>&1 & HP=$!
truncate -s 8G "$E/disk.img"; cp /usr/share/OVMF/OVMF_VARS_4M.fd "$E/vars.fd"
if [ -w /dev/kvm ]; then ACC="-accel kvm -cpu host,+x2apic"; T=900; else ACC="-accel tcg -cpu max"; T=3000; fi
# the console driver of qemu-health-test.sh
sed -n "/^cat > \"\$E\/drive.py\" <<'PY'/,/^PY/p" "$(dirname "$0")/qemu-health-test.sh" | sed '1d;$d' > "$E/drive.py"
run() { n=$1; shift
  qemu-system-x86_64 -name nfx-$n $ACC -machine q35 -smp 2 -m 2048 \
    -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd -drive if=pflash,format=raw,file="$E/vars.fd" \
    -drive id=d,file="$E/disk.img",format=raw,if=none -device ide-hd,drive=d,bus=ide.0 "$@" \
    -display none -monitor none -chardev socket,id=s,path="$E/$n.sock",server=on,wait=on -serial chardev:s > "$E/qemu-$n.out" 2>&1 &
  QP=$!; python3 "$E/drive.py" "$E/$n.sock" "$E/$n.log" $T; rc=$?; sleep 2; kill $QP 2>/dev/null; wait $QP 2>/dev/null; return $rc; }

I=/opt/install/install-disk.sh; S=/opt/install/slot.sh; UP=/opt/install/upgrade.sh; U=http://10.0.2.2:$PORT/v2.efi
SA='mkdir -p /run/sa; mount -o ro $(findfs LABEL=NFXA) /run/sa; sha256sum < /run/sa/EFI/nfx/nfx.efi | cut -c1-16; umount /run/sa'
run install -nic none -drive id=u,file=fat:rw:"$E/stick",format=raw,if=none -device qemu-xhci -device usb-storage,drive=u,removable=on <<EOF
wait|d) DEV BUILD
send|d
wait|'exit' returns to the menu
send|$I install sda --confirm "ERASE sda" --version v1 --no-guest; echo IR-\$((1+1))
wait|IR-2
send|poweroff -f
EOF
r1=$?
run up -nic user,model=e1000e <<EOF
wait|d) DEV BUILD
send|d
wait|'exit' returns to the menu
send|brctl addbr mgmt; brctl addif mgmt eth0; ip link set eth0 up; ip link set mgmt up; sleep 2; echo "U1 cur=\$($S current) A=\$($SA)"; echo '$PWH' > /cfg/admin.pw; exit
wait|1) Enter VM serial console
send|3
wait|Admin password:
send|$PW
wait|u) Upgrade underlay
send|v
wait|Running: slot A
wait|b) Back
send|u
wait|empty cancels:
send|$U
wait|64 hex digits
send|$BAD
wait|Version label
send|v2
wait|Type "yes"
send|yes
wait|nothing written
wait|b) Back
send|8
wait|returns to the menu
send|echo "U2 rc=0 \$($I slots | grep 'slot B')"; exit
wait|u) Upgrade underlay
send|u
wait|empty cancels:
send|$U
wait|64 hex digits
send|$SUM
wait|Version label
send|v2
wait|Type "yes"
send|yes
wait|d) DEV BUILD
send|d
wait|'exit' returns to the menu
send|until grep -q -E 'confirmed|failed' /run/nfx.log; do sleep 2; done; echo "U3 cur=\$($S current) \$(cat /cfg/slot.state) A=\$($SA)"; $I slots | sed 's/^/U4 /'; echo E\$((4+5))E
wait|E9E
send|poweroff -f
EOF
r2=$?; kill $HP 2>/dev/null; wait $HP 2>/dev/null
L=$(tr -d '\r' < "$E/up.log")
echo "$L" | grep -a -E '^U[1-4] |nfx-upgrade: |nfx-slot: ' | grep -v -E 'echo|until' | cut -c1-170
a1=$(echo "$L" | grep -a -o '^U1 cur=A A=[0-9a-f]*' | sed 's/.*A=//'); a3=$(echo "$L" | grep -a -o '^U3 .* A=[0-9a-f]*' | sed 's/.*A=//')
[ $r1 = 0 ] && [ $r2 = 0 ] && [ -n "$a1" ] && [ "$a1" = "$a3" ] \
  && echo "$L" | grep -aq 'sha256 does not match: nothing written' && echo "$L" | grep -aq '^U2 rc=0 .*slot B .*version v1 ' && echo "$L" | grep -aq 'Running: slot A' && ! grep -aq "$PW" "$E/up.log" \
  && echo "$L" | grep -aq 'running slot A unchanged' && echo "$L" | grep -aq '^U3 cur=B good=B' \
  && echo "$L" | grep -aq "^U4   slot B .*version v2 .*sha256 $(echo $SUM | cut -c1-16)\.\.\. *running, good" \
  && echo "$L" | grep -aq '^U4   slot A .*version v1 ' \
  && echo "PASS (slot A image $a1... unchanged)" || { echo FAIL; exit 1; }
