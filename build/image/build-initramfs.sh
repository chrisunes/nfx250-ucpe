#!/bin/bash
# Assemble the underlay initramfs from rootfs/ plus the built components.
#   NFX_DEV_SSH_PUBKEY=<file>  DEV BUILDS ONLY: add static dropbear and this public key (key-only root SSH)
# busybox: static, from the Buildroot build (build/buildroot.sh, T10; config build/buildroot-ext/board/nfx250/busybox.config).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); . "$HERE/../versions.env"; REPO=$(cd "$HERE/../.." && pwd)
R=$NFX_BUILD/rootfs; O=$NFX_BUILD/OpenBCM/$OPENBCM_SDK/build/linux/user/x86-smp_generic_64-2_6
rm -rf "$R"; mkdir -p "$R"/{bin,sbin,usr/bin,usr/sbin,etc,proc,sys,dev,run,tmp,root,mnt/usb,opt,cfg,vm}
cp "$NFX_BUILD/br/target/bin/busybox" "$R/bin/busybox"; file "$R/bin/busybox" | grep -q static || { echo "busybox must be static"; exit 1; }
# the root is read-only (R23): make the applet links now, not at boot
for a in $("$R/bin/busybox" --list-full); do [ -e "$R/$a" ] || ln -s /bin/busybox "$R/$a"; done
cp "$REPO/rootfs/init" "$R/init"; chmod 755 "$R/init"
cp "$REPO/rootfs/inittab" "$R/etc/inittab"
printf 'root:x:0:0:root:/root:/bin/sh\n' > "$R/etc/passwd"; printf 'root:*:0:\n' > "$R/etc/group"; printf '/bin/sh\n' > "$R/etc/shells"
ln -s /run/resolv.conf "$R/etc/resolv.conf"   # DNS only while a guest image is downloaded (dhcp.sh, T40)

# switch: OpenBCM user space + BDE modules + our config
cp -r "$REPO/rootfs/opt/bcm" "$R/opt/"
cp "$O/linux-kernel-bde.ko" "$O/linux-user-bde.ko" "$O/bcm.user" "$R/opt/bcm/"
strip "$R/opt/bcm/bcm.user"; strip --strip-debug "$R"/opt/bcm/*.ko
# front-panel LED program (T59), assembled with OpenBCM's LED assembler
L=$NFX_BUILD/OpenBCM/$OPENBCM_SDK/tools/led/tools; make -s -C "$L" ledasm >/dev/null 2>&1
rm -rf "$NFX_BUILD/led"; mkdir -p "$NFX_BUILD/led"; cp "$REPO/build/openbcm/led/nfx-led.asm" "$NFX_BUILD/led/"
(cd "$NFX_BUILD/led"; "$L/ledasm" nfx-led | grep -q ' 0 errors') || { echo "nfx-led.asm does not assemble"; exit 1; }
cp "$NFX_BUILD/led/nfx-led.hex" "$R/opt/bcm/"
# VM: QEMU from the Buildroot build (build/qemu/package-qemu.sh) + vm scripts
if [ -d "$NFX_BUILD/qemu-pkg" ]; then cp -r "$NFX_BUILD/qemu-pkg" "$R/opt/qemu"; fi
cp -r "$REPO/rootfs/opt/vm" "$R/opt/"
# VF datapath (T31): vf-up.sh + static iproute2 `ip` (busybox ip cannot set VF MAC/VLAN/trust)
cp -r "$REPO/rootfs/opt/vf" "$R/opt/"
"$HERE/../userland/build-iproute2.sh" >/dev/null
cp "$NFX_BUILD/iproute2-$IPROUTE2_VERSION/ip/ip" "$NFX_BUILD/iproute2-$IPROUTE2_VERSION/tc/tc" "$R/opt/vf/"
strip "$R/opt/vf/ip" "$R/opt/vf/tc"; chmod 755 "$R"/opt/vf/*
# flashrom for the documented Secure Boot unlock (read-only by default)
[ -x "$NFX_BUILD/flashrom-v$FLASHROM_VERSION/build/flashrom" ] && cp "$NFX_BUILD/flashrom-v$FLASHROM_VERSION/build/flashrom" "$R/sbin/"
# serial console menu, the login shell on ttyS0 (T12)
cp -r "$REPO/rootfs/opt/menu" "$R/opt/"
# installer for the internal disk (T70): shell only
cp -r "$REPO/rootfs/opt/install" "$R/opt/"
chmod 755 "$R"/opt/bcm/*.sh "$R"/opt/vm/*.sh "$R"/opt/menu/*.sh "$R"/opt/install/*.sh

if [ -n "${NFX_DEV_SSH_PUBKEY:-}" ]; then
  echo "DEV BUILD: adding dropbear + $(cut -d' ' -f1,3 "$NFX_DEV_SSH_PUBKEY")"
  cp "$NFX_BUILD/dropbear-$DROPBEAR_VERSION/dropbearmulti" "$R/bin/"
  for p in dropbear dropbearkey scp; do ln -s dropbearmulti "$R/bin/$p"; done
  # host keys are made at each boot (dropbear -R) in RAM
  ln -s /run/dropbear "$R/etc/dropbear"; mkdir -p "$R/root/.ssh"; cp "$NFX_DEV_SSH_PUBKEY" "$R/root/.ssh/authorized_keys"
  chmod 700 "$R/root" "$R/root/.ssh"; chmod 600 "$R/root/.ssh/authorized_keys"
fi
# R23: the root above becomes a read-only squashfs; the initramfs holds only it, busybox and stage1-init
mksquashfs "$R" "$NFX_BUILD/root.sqfs" -comp xz -all-root -noappend -no-xattrs -mkfs-time 0 -all-time 0 -quiet -no-progress
I=$NFX_BUILD/initramfs; rm -rf "$I"; mkdir -p "$I"/{bin,proc,dev,newroot}
cp "$R/bin/busybox" "$I/bin/"; cp "$REPO/rootfs/stage1-init" "$I/init"; chmod 755 "$I/init"; cp "$NFX_BUILD/root.sqfs" "$I/"
# root.sqfs is xz already: no second compression
cd "$I"; find . | cpio -o -H newc --owner=0:0 2>/dev/null | gzip -1 > "$NFX_BUILD/initramfs.cpio.gz"
ls -l "$NFX_BUILD/root.sqfs" "$NFX_BUILD/initramfs.cpio.gz"
