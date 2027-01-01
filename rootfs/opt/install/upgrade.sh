#!/bin/sh
# upgrade.sh: put a new underlay image into the slot that is not running and try it once (R33, T91;
# docs/ab-layout.md). The running slot and NFXESP are never written; the trial boot confirms or rolls back
# by itself (slot.sh, T92).
#   upgrade.sh <url|file> <sha256> [--version <text>] [--no-reboot]
# A URL (http/https) is fetched over the mgmt port with an address held only for the download (mgmt.sh,
# as for guest images, T40). The image must match <sha256> (busybox checks no TLS certificates) and be an EFI
# executable. Signature check: T93 (owner-signed images, T90); until then the sha256 is the only check.
# Steps: verify -> write <inactive>/EFI/nfx/nfx.efi.new, sync, verify, rename; version + sha256 -> check that
# the running slot's image is unchanged -> slot.sh arm <inactive> -> reboot (unless --no-reboot).
EB=/opt/install/efiboot.sh; S=/opt/install/slot.sh
log() { echo "nfx-upgrade: $*" | tee -a /run/nfx.log > /run/nfx-console; echo "nfx-upgrade: $*"; }
die() { log "$*"; exit 1; }
SRC=${1:-}; SUM=$(echo "${2:-}" | tr A-F a-f); if [ $# -ge 2 ]; then shift 2; else shift $#; fi
VER=""; RB=1
while [ $# -gt 0 ]; do case $1 in --version) VER=${2:-}; shift;; --no-reboot) RB="";; *) die "unknown option $1";; esac; shift; done
[ -n "$SRC" ] || die "usage: upgrade.sh <url|file> <sha256> [--version <text>] [--no-reboot]"
[ ${#SUM} = 64 ] && case $SUM in *[!0-9a-f]*) false;; esac || die "the sha256 must be 64 hex digits"
[ -n "$VER" ] || VER=$(echo $SUM | cut -c1-12)
case $VER in *[!A-Za-z0-9._+-]*) die "--version: letters, digits and . _ + - only";; esac

C=$($S current); [ "$C" = A ] || [ "$C" = B ] || die "this underlay runs from the stick, not from a slot: install it first (install-disk.sh)"
[ "$C" = A ] && T=B || T=A
PT=$(findfs LABEL=NFX$T) || die "no partition NFX$T"; PC=$(findfs LABEL=NFX$C) || die "no partition NFX$C"
M=/run/upgrade; mkdir -p $M/t $M/c; I=$M/image.efi
trap 'rm -f $I; umount $M/t $M/c 2>/dev/null; /opt/vm/mgmt.sh down upgrade > /dev/null' EXIT

case $SRC in
  http://?*|https://?*)
    case $SRC in *[!A-Za-z0-9:/._~%?=\&+@-]*) die "the URL has characters this does not accept";; esac
    /opt/vm/mgmt.sh up upgrade || ip route | grep -q '^default' || die "no network on the mgmt port"
    log "downloading $SRC"; wget -T 30 -O $I "$SRC" 2>&1 | tr '\r' '\n' | tail -1; /opt/vm/mgmt.sh down upgrade > /dev/null;;
  *) [ -f "$SRC" ] || die "no file $SRC"; cp "$SRC" $I || die "cannot read $SRC";;
esac
[ -s $I ] || die "no image"
[ "$(sha256sum $I | cut -d' ' -f1)" = "$SUM" ] || die "sha256 does not match: nothing written"
[ "$(head -c 2 $I)" = MZ ] || die "not an EFI executable: nothing written"
# T93: the owner's signature over the image is checked here, before anything is written.
[ $(stat -c %s $I) -lt $(( 120 * 1024 * 1024 )) ] || die "image larger than a slot can hold"

mount -t vfat -o ro $PC $M/c || die "cannot read the running slot $C"
before=$(sha256sum < $M/c/EFI/nfx/nfx.efi | cut -d' ' -f1); umount $M/c
mount -t vfat $PT $M/t || die "cannot mount slot $T"
mkdir -p $M/t/EFI/nfx; rm -f $M/t/EFI/nfx/nfx.efi.new
log "writing version $VER to slot $T (running: slot $C)"
cp $I $M/t/EFI/nfx/nfx.efi.new && sync || die "write to slot $T failed"
[ "$(sha256sum < $M/t/EFI/nfx/nfx.efi.new | cut -d' ' -f1)" = "$SUM" ] || die "slot $T copy does not verify: slot $T left unbootable, slot $C untouched"
mv $M/t/EFI/nfx/nfx.efi.new $M/t/EFI/nfx/nfx.efi && echo "$VER" > $M/t/version && echo "$SUM" > $M/t/sha256 && sync || die "cannot finish slot $T"
umount $M/t
mount -t vfat -o ro $PC $M/c && after=$(sha256sum < $M/c/EFI/nfx/nfx.efi | cut -d' ' -f1); umount $M/c
[ "$before" = "$after" ] || die "the running slot $C changed during the upgrade ($before -> $after): not armed"
log "slot $T holds version $VER; running slot $C unchanged (sha256 ${before%${before#????????????????}}...)"
$S arm $T || die "cannot arm slot $T"
[ -n "$RB" ] || { log "reboot to try it (slot $T boots once; it confirms itself or the box comes back to slot $C)"; exit 0; }
log "rebooting into slot $T on trial"; /opt/vm/vm-down.sh 150 > /dev/null 2>&1; sync; reboot
