#!/bin/bash
# The underlay build (T10, T110, docs/buildroot-plan.md): fetch the pinned Buildroot LTS release, check its
# signed checksum, build build/buildroot-ext/configs/nfx250_defconfig out of tree in $NFX_BUILD/br: toolchain,
# kernel, OpenBCM, BusyBox, ip/tc, flashrom, dropbear, QEMU, SeaBIOS. Buildroot checks every package source
# against the hash files of the (signed) release; our own packages and the kernel carry their hashes.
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
# OpenBCM source for package/openbcm: the pinned commit, only its SDK tree (the repository holds many SDK
# releases), clean (Buildroot copies the directory as it is)
if [ ! -d OpenBCM ]; then
  git clone -q --filter=blob:none --sparse "$OPENBCM_REPO" OpenBCM
  git -C OpenBCM sparse-checkout set "$OPENBCM_SDK"
fi
git -C OpenBCM checkout -q "$OPENBCM_COMMIT"; git -C OpenBCM checkout -q -- "$OPENBCM_SDK"; git -C OpenBCM clean -q -fdx -- "$OPENBCM_SDK"
# dropbear newer than the release's (T113): the signed upstream tarball, unpacked, used by Buildroot's own
# dropbear package as its source tree (OVERRIDE_SRCDIR in $O/local.mk, below). An override skips the extract
# step, so the package's post-extract hooks (its localoptions.h lines) run after the copy instead.
D=dropbear-$DROPBEAR_VERSION
[ -f $D.tar.bz2 ] || wget -q https://matt.ucc.asn.au/dropbear/releases/$D.tar.bz2
verify_detached $D.tar.bz2 https://matt.ucc.asn.au/dropbear/releases/$D.tar.bz2.asc dropbear
[ -f $D/.nfx-unpacked ] || { rm -rf $D; tar xjf $D.tar.bz2 && touch $D/.nfx-unpacked; }
# Buildroot does not accept paths with spaces: build from a copy of the external tree in the work area
X=$NFX_BUILD/br-ext; rm -rf $X; cp -r "$HERE/buildroot-ext" $X
# nor a PATH with spaces (WSL appends the Windows PATH): keep only the entries without
PATH=$(echo "$PATH" | tr : "\n" | grep -v "[[:space:]]" | paste -sd:)
O=$NFX_BUILD/br; mkdir -p $O $NFX_BUILD/dl
M="make -C $NFX_BUILD/buildroot-$V O=$O BR2_EXTERNAL=$X BR2_DL_DIR=$NFX_BUILD/dl"
[ -f $O/.config ] && [ $O/.config -nt "$HERE/buildroot-ext/configs/nfx250_defconfig" ] || $M nfx250_defconfig > /dev/null
printf '%s\n' "DROPBEAR_OVERRIDE_SRCDIR = $NFX_BUILD/$D" 'DROPBEAR_POST_RSYNC_HOOKS += $(DROPBEAR_POST_EXTRACT_HOOKS)' > $O/local.mk
# Buildroot does not notice when our inputs of a package change: rebuild a package from scratch when they did
# (OpenBCM's kernel modules also when the kernel's inputs change)
B=$X     # the copy: no spaces in its path
K="$B/board/nfx250/linux.config $B/board/nfx250/patches/linux"
for p in "linux:$K" "openbcm:$B/package/openbcm $K" \
         "busybox:$B/board/nfx250/busybox.config" "seabios:$B/package/seabios" "dropbear:$O/local.mk" \
         "qemu:$B/board/nfx250/patches/qemu"; do
  n=${p%%:*}; s=$( (echo "$OPENBCM_COMMIT"; find ${p#*:} -type f | sort | xargs cat) | sha256sum | cut -c1-16)
  [ "$(cat $O/.nfx-$n 2>/dev/null)" = "$s" ] && continue
  # no stamp but a build directory: built before this package had inputs of ours
  { [ -e $O/.nfx-$n ] || ls -d $O/build/$n-[0-9]* > /dev/null 2>&1; } && { echo "buildroot: $n inputs changed, rebuilding it"; $M $n-dirclean > /dev/null; }
  echo $s > $O/.nfx-$n
done
if [ $# -gt 0 ]; then $M "$@"; exit; fi
$M -j"$(nproc)" > $O/build.log 2>&1 || { tail -30 $O/build.log; exit 1; }
# for build/image/build-efi.sh: the kernel tree and the exact make environment Buildroot built it with (same
# compiler path, so embedding the initramfs relinks the kernel and rebuilds nothing else)
$M -s printvars VARS="LINUX_DIR LINUX_MAKE_ENV LINUX_MAKE_FLAGS" QUOTED_VARS=YES > $O/linux-make.env
echo "buildroot: target tree in $O/target"