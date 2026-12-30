#!/bin/bash
# Buildroot userland (T10, docs/buildroot-plan.md): fetch the pinned Buildroot LTS release, check its signed
# checksum, build build/buildroot-ext/configs/nfx250_defconfig out of tree in $NFX_BUILD/br. Buildroot checks
# every package source against the hash files of the (signed) release; our own packages carry their hashes.
#   build/buildroot.sh [make target ...]       (default: the whole build; e.g. menuconfig, busybox-rebuild)
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); . "$HERE/versions.env"; . "$HERE/verify.sh"
mkdir -p "$NFX_BUILD"; cd "$NFX_BUILD"
V=$BUILDROOT_VERSION; T=buildroot-$V.tar.xz; U=https://buildroot.org/downloads/$T
[ -f $T ] || wget -q $U
# the .sign file is a clearsigned message holding the tarball's SHA256: check the signature, then the hash
wget -q -O $T.sign $U.sign; kr=$(_nfx_keyring buildroot); gpgv --keyring "$kr" --output $T.signed $T.sign 2>/dev/null || { rm -f "$kr"; echo "verify: BAD signature on $T.sign"; exit 1; }; rm -f "$kr"
grep "^SHA256: [0-9a-f]\{64\}  $T\$" $T.signed | awk '{print $2"  "$3}' | sha256sum -c --quiet - && echo "verify: $T matches signed checksum (buildroot)" || { echo "verify: $T does not match"; exit 1; }
[ -d buildroot-$V ] || tar xJf $T
# Buildroot does not accept paths with spaces: build from a copy of the external tree in the work area
X=$NFX_BUILD/br-ext; rm -rf $X; cp -r "$HERE/buildroot-ext" $X
# nor a PATH with spaces (WSL appends the Windows PATH): keep only the entries without
PATH=$(echo "$PATH" | tr : "\n" | grep -v "[[:space:]]" | paste -sd:)
O=$NFX_BUILD/br; mkdir -p $O $NFX_BUILD/dl
M="make -C $NFX_BUILD/buildroot-$V O=$O BR2_EXTERNAL=$X BR2_DL_DIR=$NFX_BUILD/dl"
[ -f $O/.config ] && [ $O/.config -nt "$HERE/buildroot-ext/configs/nfx250_defconfig" ] || $M nfx250_defconfig > /dev/null
if [ $# -gt 0 ]; then $M "$@"; else $M -j"$(nproc)" > $O/build.log 2>&1 || { tail -30 $O/build.log; exit 1; }; fi
echo "buildroot: target tree in $O/target"