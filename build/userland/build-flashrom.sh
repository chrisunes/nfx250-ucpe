#!/bin/bash
# Static flashrom (internal programmer only) for the Secure Boot unlock in docs/secure-boot-unlock.md.
# Read-only use is the default; writing the flash is a manual, documented step.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); . "$HERE/../versions.env"; . "$HERE/../verify.sh"
mkdir -p "$NFX_BUILD"; cd "$NFX_BUILD"
PV=$PCIUTILS_VERSION; FV=$FLASHROM_VERSION; PU=https://mirrors.edge.kernel.org/pub/software/utils/pciutils
[ -f pciutils-$PV.tar.xz ] || wget -q $PU/pciutils-$PV.tar.xz
verify_sha256_signed pciutils-$PV.tar.xz $PU/sha256sums.asc kernelorg-autosigner
FU=https://download.flashrom.org/releases/flashrom-v$FV.tar.xz
[ -f flashrom-v$FV.tar.xz ] || wget -q $FU
verify_detached flashrom-v$FV.tar.xz $FU.asc flashrom
rm -rf pciutils-$PV flashrom-v$FV; tar xf pciutils-$PV.tar.xz; tar xf flashrom-v$FV.tar.xz
# IDSDIR: the path compiled into libpci must be a target path, not the build host's
make -C pciutils-$PV -s ZLIB=no DNS=no LIBKMOD=no HWDB=no SHARED=no PREFIX="$NFX_BUILD/pci-static" IDSDIR=/usr/share/hwdata lib/libpci.a install-lib >/dev/null
cd flashrom-v$FV
export PKG_CONFIG_PATH=$(dirname "$(ls "$NFX_BUILD"/pci-static/lib*/pkgconfig/libpci.pc)")
meson setup build -Dprogrammer=internal -Ddefault_library=static -Dtests=disabled -Dman-pages=disabled \
  -Ddocumentation=disabled -Dc_link_args=-static -Dprefer_static=true > "$NFX_BUILD/flashrom-meson.log" 2>&1
ninja -C build flashrom > "$NFX_BUILD/flashrom-build.log" 2>&1
ls -l build/flashrom
