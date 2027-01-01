#!/bin/bash
# Smoke test: boot $NFX_BUILD/BOOTX64.EFI under OVMF in QEMU/KVM and wait for the console menu (after READY).
# Needs: apt install qemu-system-x86 ovmf. The switch script must report "no BCM56063 ... skipped".
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); . "$HERE/../versions.env"
E=$NFX_BUILD/efi-test; rm -rf "$E"; mkdir -p "$E/esp/EFI/BOOT"
cp "$NFX_BUILD/BOOTX64.EFI" "$E/esp/EFI/BOOT/"; cp /usr/share/OVMF/OVMF_VARS_4M.fd "$E/vars.fd"
# a removable USB disk labelled NFXCFG: the underlay must find it as its config area (T11)
# with an admin password already in it, so the menu (not the first-boot setup, T44) comes up
mkdir -p "$E/cfgseed"; echo '$6$test$not-a-real-hash' > "$E/cfgseed/admin.pw"
truncate -s 8M "$E/cfg.img"; mkfs.ext4 -q -F -L NFXCFG -d "$E/cfgseed" "$E/cfg.img"
# KVM when the user may open /dev/kvm, else plain emulation (slower, e.g. WSL users outside the kvm group)
# Emulation gets one CPU: with two, 1 boot in 24 died in an int3 Oops (an emulated CPU running kernel code that the
# other one was patching), with one CPU 0 in 24 (T132)
if [ -w /dev/kvm ]; then ACC="-accel kvm -cpu host,+x2apic -smp 2"; T=120; else ACC="-accel tcg -cpu max -smp 1"; T=300; echo "no /dev/kvm access: using TCG"; fi
timeout $T qemu-system-x86_64 -name nfx-efi-test $ACC -machine q35 -m 2048 \
  -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd -drive if=pflash,format=raw,file="$E/vars.fd" \
  -drive file=fat:rw:"$E/esp",format=raw,if=virtio \
  -device qemu-xhci -drive id=cfg,file="$E/cfg.img",format=raw,if=none -device usb-storage,drive=cfg,removable=on -nic none -display none -serial file:"$E/serial.log" -monitor none \
  > "$E/qemu.out" 2>&1 &
QP=$!
for i in $(seq 1 $((T-10))); do grep -aq "Enter VM serial console" "$E/serial.log" 2>/dev/null && break; sleep 1; done
sleep 3; kill $QP 2>/dev/null
grep -a -E "nfx-ucpe|nfx-switch|Kernel command line|Kernel panic|Oops|BUG" "$E/serial.log" | cut -c1-150
# NFX_TEST_RELEASE=1: a release image (T49/T60) must show the menu and nothing from the underlay on the console
if [ -n "${NFX_TEST_RELEASE:-}" ]; then
  echo "console lines before the menu: $(sed -n '/Enter VM serial console/q;p' "$E/serial.log" | grep -ac .)"
  grep -aq "1) Enter VM serial console" "$E/serial.log" && ! grep -aq -E "nfx-(ucpe|switch|vf|vm|link):|Kernel panic|Oops" "$E/serial.log" \
    && echo "PASS (release) after ${i}s" || { echo FAIL; exit 1; }
  exit 0
fi
grep -aq "nfx-ucpe: READY" "$E/serial.log" && ! grep -aq -E "Kernel panic|Oops" "$E/serial.log" \
  && grep -aq "root read-only" "$E/serial.log" && grep -aq "1) Enter VM serial console" "$E/serial.log" && grep -aq -E "config: /dev/sd[a-z]+ \(NFXCFG\)" "$E/serial.log" \
  && echo "PASS after ${i}s" || { echo FAIL; exit 1; }
