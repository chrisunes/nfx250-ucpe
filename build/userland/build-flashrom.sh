#!/bin/bash
# Static flashrom (internal programmer only) for the Secure Boot unlock in docs/secure-boot-unlock.md.
# Read-only use is the default; writing the flash is a manual, documented step.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); . "$HERE/../versions.env"
mkdir -p "$NFX_BUILD"; cd "$NFX_BUILD"
PV=$PCIUTILS_VERSION; FV=$FLASHROM_VERSION
[ -f pciutils-$PV.tar.xz ] || wget -q https://mirrors.edge.kernel.org/pub/software/utils/pciutils/pciutils-$PV.tar.xz
wget -q -O pci-sha256sums.asc https://mirrors.edge.kernel.org/pub/software/utils/pciutils/sha256sums.asc
grep " pciutils-$PV.tar.xz" pci-sha256sums.asc | sha256sum -c -
[ -f flashrom-v$FV.tar.xz ] || wget -q https://download.flashrom.org/releases/flashrom-v$FV.tar.xz
sha256sum flashrom-v$FV.tar.xz     # TODO(T03): verify against the release signature
rm -rf pciutils-$PV flashrom-v$FV; tar xf pciutils-$PV.tar.xz; tar xf flashrom-v$FV.tar.xz
# IDSDIR: the path compiled into libpci must be a target path, not the build host's
make -C pciutils-$PV -s ZLIB=no DNS=no LIBKMOD=no HWDB=no SHARED=no PREFIX="$NFX_BUILD/pci-static" IDSDIR=/usr/share/hwdata lib/libpci.a install-lib >/dev/null
cd flashrom-v$FV
export PKG_CONFIG_PATH=$(dirname "$(ls "$NFX_BUILD"/pci-static/lib*/pkgconfig/libpci.pc)")
meson setup build -Dprogrammer=internal -Ddefault_library=static -Dtests=disabled -Dman-pages=disabled \
  -Ddocumentation=disabled -Dc_link_args=-static -Dprefer_static=true > "$NFX_BUILD/flashrom-meson.log" 2>&1
ninja -C build flashrom > "$NFX_BUILD/flashrom-build.log" 2>&1
ls -l build/flashrom
