#!/bin/bash
# Fetch OpenBCM, patch it for Linux 6.12 / gcc 15, and build for the BCM56063 (Greyhound, BCM53400_A0 driver):
#   linux-kernel-bde.ko, linux-user-bde.ko, bcm.user (static)
# Needs: build/kernel/build-kernel.sh run first (kernel tree with Module.symvers).
# KNET (bcm-knet.ko) is not built: it does not compile against 6.12 and is not needed yet.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); . "$HERE/../versions.env"
K=$NFX_BUILD/linux-$LINUX_VERSION
[ -f "$K/Module.symvers" ] || { echo "run build/kernel/build-kernel.sh first"; exit 1; }
cd "$NFX_BUILD"
if [ ! -d OpenBCM ]; then
  git clone -q --filter=blob:none --sparse "$OPENBCM_REPO" OpenBCM
  git -C OpenBCM sparse-checkout set "$OPENBCM_SDK"
fi
git -C OpenBCM checkout -q "$OPENBCM_COMMIT"
git -C OpenBCM checkout -q -- "$OPENBCM_SDK"          # drop earlier patches before re-applying
S=$NFX_BUILD/OpenBCM/$OPENBCM_SDK
for p in "$HERE"/patches/*.patch; do git -C OpenBCM apply "$p"; done

# Kernel module flags: the SDK's own guesses do not work on 6.12, so use the flags our kernel was built with.
"$HERE/make-kflags.sh" "$K" > "$NFX_BUILD/kflags.txt"
grep -q NFX_KFLAGS "$S/make/Makefile.linux-x86-smp_generic_64-2_6" || cat >> "$S/make/Makefile.linux-x86-smp_generic_64-2_6" <<'EOF'

# nfx250-ucpe: use the exact flags of the target kernel build (written by make-kflags.sh)
ifdef NFX_KFLAGS
KFLAGS := $(shell cat $(NFX_KFLAGS))
endif
EOF
cp "$HERE/Make.local" "$S/make/Make.local"
# NFX_OPENBCM_PROFILE: greyhound (default, small Greyhound-only build, Make.local.greyhound)
# or full (every chip and feature the SDK has; for comparison/debugging only)
case "${NFX_OPENBCM_PROFILE:-greyhound}" in
  full) ;;
  greyhound) cat "$HERE/Make.local.greyhound" >> "$S/make/Make.local" ;;
  *) echo "unknown NFX_OPENBCM_PROFILE"; exit 1 ;;
esac
# no build paths in __FILE__ strings of the published binary
echo "BCM_CFLAGS += -ffile-prefix-map=$NFX_BUILD/=" >> "$S/make/Make.local"

export SDK=$S KERNDIR=$K LINUX_UAPI_SPLIT=1 NFX_KFLAGS=$NFX_BUILD/kflags.txt
# neutral identity in the bcm.user banner (patch 0002)
export NFX_BUILD_USER=nfx250-ucpe NFX_BUILD_HOST=build NFX_BUILD_TREE=$OPENBCM_SDK
unset BUILD_KNET
rm -rf "$S/build"          # make does not notice changed KFLAGS/CFLAGS: always build clean
cd "$S/systems/linux/user/x86-smp_generic_64-2_6"
make -j"$(nproc)" > "$NFX_BUILD/openbcm-build.log" 2>&1 || { grep -E "error:|\*\*\*" "$NFX_BUILD/openbcm-build.log" | tail -20; exit 1; }
O=$S/build/linux/user/x86-smp_generic_64-2_6
ls -l "$O/bcm.user" "$O/linux-kernel-bde.ko" "$O/linux-user-bde.ko"
