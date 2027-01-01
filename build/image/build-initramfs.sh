#!/bin/bash
# Assemble the underlay initramfs from rootfs/ plus the components Buildroot built (build/buildroot.sh, T10, T110)
# in $NFX_BUILD/br/target: busybox (static), bcm.user + BDE modules + LED program, ip/tc, flashrom, QEMU,
# dropbear (off unless turned on at the console, T126). Programs other than busybox are linked against musl: their libraries go into /lib.
#   NFX_DEV_SSH_PUBKEY=<file>  DEV BUILDS ONLY: mark the image as dev (/etc/nfx-dev) and add this public key
#                              (key-only root SSH at boot on nfx.dev.mgmt, and the passwordless menu shell)
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); . "$HERE/../versions.env"; REPO=$(cd "$HERE/../.." && pwd)
R=$NFX_BUILD/rootfs; T=$NFX_BUILD/br/target
rm -rf "$R"; mkdir -p "$R"/{bin,sbin,lib,usr/bin,usr/sbin,etc,proc,sys,dev,run,tmp,root,mnt/usb,opt,cfg,vm}
cp "$T/bin/busybox" "$R/bin/busybox"; file "$R/bin/busybox" | grep -q static || { echo "busybox must be static"; exit 1; }
# the root is read-only (R23): make the applet links now, not at boot
for a in $("$R/bin/busybox" --list-full); do [ -e "$R/$a" ] || ln -s /bin/busybox "$R/$a"; done
cp "$REPO/rootfs/init" "$R/init"; chmod 755 "$R/init"
cp "$REPO/rootfs/inittab" "$R/etc/inittab"
printf 'root:x:0:0:root:/root:/bin/sh\n' > "$R/etc/passwd"; printf 'root:*:0:\n' > "$R/etc/group"; printf '/bin/sh\n' > "$R/etc/shells"
ln -s /run/resolv.conf "$R/etc/resolv.conf"   # DNS only while a guest image is downloaded (mgmt.sh, T40, T125)

# musl: one libc for every dynamic program (also QEMU's, below); the loader is libc itself
cp -L "$T/lib/libc.so" "$R/lib/libc.so"; ln -s libc.so "$R/lib/ld-musl-x86_64.so.1"
# libs <file>...: copy the shared libraries these need (transitively) from the target tree into /lib
needed() { for f in "$@"; do readelf -d "$f" | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p'; done | sort -u; }
libs() { local l n d s todo="$*"
  while [ -n "$todo" ]; do n=""
    for l in $(needed $todo); do [ -e "$R/lib/$l" ] && continue; s=""
      for d in "$T/usr/lib" "$T/lib"; do [ -e "$d/$l" ] && { s=$d/$l; break; }; done
      [ -n "$s" ] || { echo "library $l not in the target tree"; exit 1; }
      cp -L "$s" "$R/lib/$l"; n="$n $R/lib/$l"; done
    todo=$n; done; }

# switch: OpenBCM user space + BDE modules + front-panel LED program (T59) + our scripts
cp -r "$REPO/rootfs/opt/bcm" "$R/opt/"
cp "$T"/opt/bcm/{bcm.user,linux-kernel-bde.ko,linux-user-bde.ko,nfx-led.hex} "$R/opt/bcm/"
strip --strip-debug "$R"/opt/bcm/*.ko
# VM: QEMU from the Buildroot build (build/qemu/package-qemu.sh) + vm scripts; its libc is the one in /lib
if [ -d "$NFX_BUILD/qemu-pkg" ]; then cp -r "$NFX_BUILD/qemu-pkg" "$R/opt/qemu"
  ln -sf /lib/libc.so "$R/opt/qemu/lib/libc.so"; ln -sf /lib/libc.so "$R/opt/qemu/lib/ld-musl-x86_64.so.1"; fi
cp -r "$REPO/rootfs/opt/vm" "$R/opt/"
# VF datapath (T31) and transparent ports (T38): iproute2 ip (busybox ip cannot set VF MAC/VLAN/trust) and tc
cp -r "$REPO/rootfs/opt/vf" "$R/opt/"
cp "$T/sbin/ip" "$T/sbin/tc" "$R/opt/vf/"; chmod 755 "$R"/opt/vf/*
# flashrom for the documented Secure Boot unlock (read-only by default)
cp "$T/usr/sbin/flashrom" "$R/sbin/"
# serial console menu, the login shell on ttyS0 (T12)
cp -r "$REPO/rootfs/opt/menu" "$R/opt/"
# installer for the internal disk (T70): shell only
cp -r "$REPO/rootfs/opt/install" "$R/opt/"
chmod 755 "$R"/opt/bcm/*.sh "$R"/opt/vm/*.sh "$R"/opt/menu/*.sh "$R"/opt/install/*.sh

# SSH server (T126): key-only dropbear, started only by /opt/vm/ssh.sh (Admin -> h); no scp, no client
cp "$T/usr/sbin/dropbear" "$R/bin/dropbearmulti"   # Buildroot installs the multi-binary as dropbear
for p in dropbear dropbearkey; do ln -s dropbearmulti "$R/bin/$p"; done
if [ -n "${NFX_DEV_SSH_PUBKEY:-}" ]; then
  echo "DEV BUILD: dev marker + $(cut -d' ' -f1,3 "$NFX_DEV_SSH_PUBKEY")"
  : > "$R/etc/nfx-dev"; ln -s dropbearmulti "$R/bin/scp"
  # host keys are made at each boot (dropbear -R) in RAM
  ln -s /run/dropbear "$R/etc/dropbear"; mkdir -p "$R/root/.ssh"; cp "$NFX_DEV_SSH_PUBKEY" "$R/root/.ssh/authorized_keys"
  chmod 700 "$R/root" "$R/root/.ssh"; chmod 600 "$R/root/.ssh/authorized_keys"
fi
libs "$R/opt/bcm/bcm.user" "$R/opt/vf/ip" "$R/opt/vf/tc" "$R/sbin/flashrom" "$R/bin/dropbearmulti"
# QEMU's libraries that /lib already holds (same bytes) become links to them: one copy of each
for l in "$R"/opt/qemu/lib/*; do [ -L "$l" ] && continue; b=/lib/$(basename "$l")
  if cmp -s "$l" "$R$b"; then ln -sf "$b" "$l"; echo "opt/qemu/lib/$(basename "$l") -> $b"; fi; done
echo "libraries in /lib: $(ls "$R/lib" | tr '\n' ' ')"
# R23: the root above becomes a read-only squashfs; the initramfs holds only it, busybox and stage1-init
mksquashfs "$R" "$NFX_BUILD/root.sqfs" -comp xz -all-root -noappend -no-xattrs -mkfs-time 0 -all-time 0 -quiet -no-progress
I=$NFX_BUILD/initramfs; rm -rf "$I"; mkdir -p "$I"/{bin,proc,dev,newroot}
cp "$R/bin/busybox" "$I/bin/"; cp "$REPO/rootfs/stage1-init" "$I/init"; chmod 755 "$I/init"; cp "$NFX_BUILD/root.sqfs" "$I/"
# root.sqfs is xz already: no second compression. Reproducible (T117): fixed mtimes, sorted names, no inode
# numbers from the build host (cpio --reproducible), gzip -n (no name or time in its header)
cd "$I"; find . -exec touch -h -d @0 {} +
find . | LC_ALL=C sort | cpio -o -H newc --owner=0:0 --reproducible 2>/dev/null | gzip -1 -n > "$NFX_BUILD/initramfs.cpio.gz"
ls -l "$NFX_BUILD/root.sqfs" "$NFX_BUILD/initramfs.cpio.gz"
