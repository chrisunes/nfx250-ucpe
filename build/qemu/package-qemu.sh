#!/bin/bash
# Package the guest VMM for /opt/qemu from the Buildroot build (T10; build/buildroot.sh runs first):
# qemu-system-x86_64 (KVM only, no TCG) and qemu-img linked against musl, the shared libraries they need,
# and the firmware the q35 guest loads, all built from source:
#   share/bios-256k.bin                SeaBIOS (build/buildroot-ext/package/seabios)
#   share/{kvmvapic,linuxboot_dma,multiboot_dma}.bin   QEMU's option ROMs, assembled here from QEMU's source
# No iPXE ROM: vm-up.sh gives every virtio NIC romfile="" (the guest never boots from the network).
# Run on the underlay through the bundled musl loader:
#   /opt/qemu/lib/ld-musl-x86_64.so.1 --library-path /opt/qemu/lib /opt/qemu/bin/qemu-system-x86_64 ...
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); . "$HERE/../versions.env"
T=$NFX_BUILD/br/target; QS=$(ls -d "$NFX_BUILD"/br/build/qemu-[0-9]* | tail -1)
[ -x "$T/usr/bin/qemu-system-x86_64" ] || { echo "package-qemu: run build/buildroot.sh first"; exit 1; }
R=$NFX_BUILD/qemu-pkg; rm -rf "$R"; mkdir -p "$R/bin" "$R/lib" "$R/share"
cp "$T/usr/bin/qemu-system-x86_64" "$T/usr/bin/qemu-img" "$R/bin/"
# shared libraries, followed transitively through DT_NEEDED
need() { readelf -d "$1" | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p'; }
todo="$R/bin/qemu-system-x86_64 $R/bin/qemu-img"
while [ -n "$todo" ]; do
  next=""
  for f in $todo; do for l in $(need "$f"); do
    [ "$l" = libc.so ] && continue; [ -e "$R/lib/$l" ] && continue
    s=""; for d in "$T/usr/lib" "$T/lib"; do [ -e "$d/$l" ] && { s=$d/$l; break; }; done; [ -n "$s" ] || { echo "package-qemu: $l not found"; exit 1; }
    cp -L "$s" "$R/lib/$l"; next="$next $R/lib/$l"
  done; done
  todo=$next
done
cp -L "$T/lib/libc.so" "$R/lib/libc.so"; ln -s libc.so "$R/lib/ld-musl-x86_64.so.1"
cp "$T/usr/share/qemu/bios-256k.bin" "$R/share/"
# option ROMs from source (host gcc emits the 16-bit code; freestanding, no libraries)
O=$NFX_BUILD/qemu-optionrom; rm -rf "$O"; mkdir -p "$O"
printf 'TOPSRC_DIR=%s\nCC=gcc\nOBJCOPY=objcopy\nPYTHON=python3\n' "$QS" > "$O/config.mak"
make -s -C "$O" -f "$QS/pc-bios/optionrom/Makefile" kvmvapic.bin linuxboot_dma.bin multiboot_dma.bin > "$O/build.log" 2>&1 \
  || { tail -20 "$O/build.log"; exit 1; }
cp "$O/kvmvapic.bin" "$O/linuxboot_dma.bin" "$O/multiboot_dma.bin" "$R/share/"
strip "$R/bin/"* "$R/lib/"*.so* 2>/dev/null || true
"$R/lib/ld-musl-x86_64.so.1" --library-path "$R/lib" "$R/bin/qemu-system-x86_64" --version | head -1
ls "$R/lib" | tr '\n' ' '; echo; du -sh "$R"
