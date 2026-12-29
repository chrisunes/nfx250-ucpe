#!/bin/bash
# STOPGAP (until Buildroot, docs/TASKS.md T10): package the build host's qemu-system-x86_64 and qemu-img
# with their shared libraries and BIOS files, run on the underlay through the bundled ld.so:
#   /opt/qemu/lib/ld-linux-x86-64.so.2 --library-path /opt/qemu/lib /opt/qemu/bin/qemu-system-x86_64 ...
# Tested with Ubuntu's qemu-system-x86 10.2.1. Needs: apt install qemu-system-x86 qemu-utils seabios
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); . "$HERE/../versions.env"
R=$NFX_BUILD/qemu-pkg; rm -rf "$R"; mkdir -p "$R/bin" "$R/lib" "$R/share"
for b in /usr/bin/qemu-system-x86_64 /usr/bin/qemu-img; do
  cp "$b" "$R/bin/"
  ldd "$b" | awk '/=> \//{print $3}' | while read -r l; do [ -e "$R/lib/$(basename "$l")" ] || cp -L "$l" "$R/lib/"; done
done
cp -L /lib64/ld-linux-x86-64.so.2 "$R/lib/"
for f in bios-256k.bin bios.bin vgabios-stdvga.bin; do cp -L /usr/share/seabios/$f "$R/share/"; done
for f in kvmvapic.bin linuxboot_dma.bin multiboot_dma.bin efi-virtio.rom; do cp -L /usr/share/qemu/$f "$R/share/"; done
"$R/lib/ld-linux-x86-64.so.2" --library-path "$R/lib" "$R/bin/qemu-system-x86_64" --version | head -1
du -sh "$R"
