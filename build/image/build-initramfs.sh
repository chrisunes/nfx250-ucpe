#!/bin/bash
# Assemble the underlay initramfs from rootfs/ plus the built components.
#   NFX_DEV_SSH_PUBKEY=<file>  DEV BUILDS ONLY: add static dropbear and this public key (key-only root SSH)
# Uses the build host's static busybox (Ubuntu: apt install busybox-static) until Buildroot (T10).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); . "$HERE/../versions.env"; REPO=$(cd "$HERE/../.." && pwd)
R=$NFX_BUILD/rootfs; O=$NFX_BUILD/OpenBCM/$OPENBCM_SDK/build/linux/user/x86-smp_generic_64-2_6
rm -rf "$R"; mkdir -p "$R"/{bin,sbin,etc,proc,sys,dev,run,tmp,root,mnt,opt}
cp "$(command -v busybox)" "$R/bin/busybox"; file "$R/bin/busybox" | grep -q static || { echo "busybox must be static"; exit 1; }
ln -s /bin/busybox "$R/sbin/init"
cp "$REPO/rootfs/init" "$R/init"; chmod 755 "$R/init"
cp "$REPO/rootfs/inittab" "$R/etc/inittab"
printf 'root:x:0:0:root:/root:/bin/sh\n' > "$R/etc/passwd"; printf 'root:*:0:\n' > "$R/etc/group"; printf '/bin/sh\n' > "$R/etc/shells"

# switch: OpenBCM user space + BDE modules + our config
cp -r "$REPO/rootfs/opt/bcm" "$R/opt/"
cp "$O/linux-kernel-bde.ko" "$O/linux-user-bde.ko" "$O/bcm.user" "$R/opt/bcm/"
strip "$R/opt/bcm/bcm.user"; strip --strip-debug "$R"/opt/bcm/*.ko
# VM: QEMU (stopgap package) + vm scripts
if [ -d "$NFX_BUILD/qemu-pkg" ]; then cp -r "$NFX_BUILD/qemu-pkg" "$R/opt/qemu"; fi
cp -r "$REPO/rootfs/opt/vm" "$R/opt/"
# VF datapath (T31): vf-up.sh + static iproute2 `ip` (busybox ip cannot set VF MAC/VLAN/trust)
cp -r "$REPO/rootfs/opt/vf" "$R/opt/"
"$HERE/../userland/build-iproute2.sh" >/dev/null
cp "$NFX_BUILD/iproute2-$IPROUTE2_VERSION/ip/ip" "$R/opt/vf/ip"; strip "$R/opt/vf/ip"; chmod 755 "$R"/opt/vf/*
# flashrom for the documented Secure Boot unlock (read-only by default)
[ -x "$NFX_BUILD/flashrom-v$FLASHROM_VERSION/build/flashrom" ] && cp "$NFX_BUILD/flashrom-v$FLASHROM_VERSION/build/flashrom" "$R/sbin/"
chmod 755 "$R"/opt/bcm/*.sh "$R"/opt/vm/*.sh

if [ -n "${NFX_DEV_SSH_PUBKEY:-}" ]; then
  echo "DEV BUILD: adding dropbear + $(cut -d' ' -f1,3 "$NFX_DEV_SSH_PUBKEY")"
  cp "$NFX_BUILD/dropbear-$DROPBEAR_VERSION/dropbearmulti" "$R/bin/"
  for p in dropbear dropbearkey scp; do ln -s dropbearmulti "$R/bin/$p"; done
  mkdir -p "$R/etc/dropbear" "$R/root/.ssh"; cp "$NFX_DEV_SSH_PUBKEY" "$R/root/.ssh/authorized_keys"
  chmod 700 "$R/root" "$R/root/.ssh"; chmod 600 "$R/root/.ssh/authorized_keys"
fi
cd "$R"; find . | cpio -o -H newc --owner=0:0 2>/dev/null | gzip -9 > "$NFX_BUILD/initramfs.cpio.gz"
ls -l "$NFX_BUILD/initramfs.cpio.gz"
