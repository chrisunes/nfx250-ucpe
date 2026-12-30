#!/bin/bash
# Build the single-file UEFI image: kernel + embedded initramfs + builtin command line -> $NFX_BUILD/BOOTX64.EFI
# Copy it to a FAT32 (GPT) USB stick as EFI/BOOT/BOOTX64.EFI. The kernel tree is Buildroot's (build/buildroot.sh,
# T110); it is relinked here with the same make environment, so nothing but the image is rebuilt.
#   NFX_DEV_MGMT=<ip>/<len>  DEV BUILDS ONLY: put nfx.dev.mgmt=... on the builtin command line
#   NFX_DATAPATH=vf          boot into the VF datapath (nfx.datapath=vf); default: bridge
#   NFX_KERNEL_ARGS="..."    extra builtin kernel options for test images (e.g. nfx.sdk=keep)
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); . "$HERE/../versions.env"
PATH=$(echo "$PATH" | tr : "\n" | grep -v "[[:space:]]" | paste -sd:)
. "$NFX_BUILD/br/linux-make.env"      # LINUX_DIR, LINUX_MAKE_ENV, LINUX_MAKE_FLAGS (written by buildroot.sh)
kmake() { eval "$LINUX_MAKE_ENV make $LINUX_MAKE_FLAGS -C $LINUX_DIR" '"$@"'; }
cd "$LINUX_DIR"
# ixgbe.underlay_tpid must match "dtag tpid xe2,xe3" in the VLAN setup made by rootfs/opt/bcm/portmap.sh (T35)
CMD="console=ttyS0,9600n8 intel_iommu=on iommu=pt panic=10 ixgbe.underlay_tpid=0x9100"
[ -n "${NFX_DEV_MGMT:-}" ] && CMD="$CMD nfx.dev.mgmt=$NFX_DEV_MGMT"
# no kernel messages on the console above errors (R17a, T49), dev images too (they are on dmesg / over SSH);
# release images are also quiet during boot
CMD="$CMD loglevel=3"; [ -z "${NFX_DEV_SSH_PUBKEY:-}" ] && CMD="$CMD quiet"
# NFX_DATAPATH=vf: one SR-IOV VF per front port instead of host VLAN interfaces + bridges (T31)
[ "${NFX_DATAPATH:-bridge}" = vf ] && CMD="$CMD nfx.datapath=vf"
# NFX_KERNEL_ARGS: more options for a test image, e.g. "nfx.sdk=keep" or "nfx.vm=off" (see rootfs/init)
[ -n "${NFX_KERNEL_ARGS:-}" ] && CMD="$CMD $NFX_KERNEL_ARGS"
cp .config "$NFX_BUILD/linux.config.br"
scripts/config --set-str INITRAMFS_SOURCE "$NFX_BUILD/initramfs.cpio.gz" --set-str CMDLINE "$CMD"
kmake -s olddefconfig
kmake -j"$(nproc)" bzImage > "$NFX_BUILD/kernel-efi.log" 2>&1 || { tail -30 "$NFX_BUILD/kernel-efi.log"; exit 1; }
cp arch/x86/boot/bzImage "$NFX_BUILD/BOOTX64.EFI"
# leave the tree as Buildroot configured it (no initramfs, its command line), so its own rebuilds still work
cp "$NFX_BUILD/linux.config.br" .config; kmake -s olddefconfig
sha256sum "$NFX_BUILD/BOOTX64.EFI"; ls -l "$NFX_BUILD/BOOTX64.EFI"
