#!/bin/bash
# Static busybox from the signed upstream release (T107). Replaces the build host's busybox-static package,
# whose built-in TLS fails against current HTTPS servers ("bad MAC"), which the guest image download (T40)
# needs. Configuration: upstream defconfig, static; without tc (does not build against current kernel
# headers, not used) and without wget's openssl helper (the underlay has no openssl: always the built-in TLS).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); . "$HERE/../versions.env"; . "$HERE/../verify.sh"
mkdir -p "$NFX_BUILD"; cd "$NFX_BUILD"
V=$BUSYBOX_VERSION; U=https://busybox.net/downloads/busybox-$V.tar.bz2
[ -f busybox-$V.tar.bz2 ] || wget -q $U
verify_detached busybox-$V.tar.bz2 $U.sig busybox
rm -rf busybox-$V; tar xjf busybox-$V.tar.bz2; cd busybox-$V
# no build time or time zone in the banner (reproducible, no host details): fixed epoch, UTC
export SOURCE_DATE_EPOCH=0 TZ=UTC
make -s defconfig > /dev/null 2>&1
sed -i -e 's/^# CONFIG_STATIC is not set/CONFIG_STATIC=y/' -e 's/^CONFIG_TC=y/# CONFIG_TC is not set/' \
  -e 's/^CONFIG_FEATURE_WGET_OPENSSL=y/# CONFIG_FEATURE_WGET_OPENSSL is not set/' .config
make -s oldconfig < /dev/null > /dev/null 2>&1
grep -q '^CONFIG_STATIC=y' .config && grep -q '^CONFIG_FEATURE_WGET_HTTPS=y' .config || { echo "busybox: unexpected config"; exit 1; }
make -s -j"$(nproc)" busybox > "$NFX_BUILD/busybox-build.log" 2>&1 || { tail -20 "$NFX_BUILD/busybox-build.log"; exit 1; }
strip busybox; file busybox | grep -q 'statically linked' || { echo "busybox: not static"; exit 1; }
ls -l busybox
