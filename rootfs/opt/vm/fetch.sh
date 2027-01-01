#!/bin/sh
# fetch.sh: download a guest image by URL into the guest storage, checked by its sha256 (R12-R14, T40).
#   fetch.sh <url> <sha256> [--start]
# The kind comes from the content: an ISO (installer, attached while the guest disk is not installed yet) or a
# qcow2 disk image (becomes vyos.qcow2; refused while an installed guest disk is there). Guest OS: VyOS only.
# The underlay takes a mgmt address for the download (mgmt.sh, T125) and gives it back afterwards; with
# --start the guest is started and vm-up.sh drops it. TLS certificates are not checked (busybox wget), so the
# sha256 is what makes the image trustworthy, and it is required. URL, sha256 and kind are kept in
# /cfg/guest.conf. NFX_GUEST_DIR overrides the guest directory (tests).
log() { echo "nfx-vm: $*" | tee -a /run/nfx.log > /run/nfx-console; echo "nfx-vm: $*"; }
die() { log "fetch: $*"; exit 1; }
URL=${1:-}; SUM=$(echo "${2:-}" | tr A-F a-f); START=${3:-}
case $URL in http://?*|https://?*) ;; *) die "usage: fetch.sh <http(s) URL> <sha256> [--start]";; esac
case $URL in *[!A-Za-z0-9:/._~%?=\&+@-]*) die "the URL has characters this does not accept";; esac
[ ${#SUM} = 64 ] && case $SUM in *[!0-9a-f]*) false;; esac || die "the sha256 must be 64 hex digits"

if [ -n "${NFX_GUEST_DIR:-}" ]; then D=$NFX_GUEST_DIR
elif grep -q ' /vm ' /proc/mounts; then D=/vm/vyos
elif grep -q ' /mnt/usb ' /proc/mounts; then D=/mnt/usb/vyos
else die "no guest storage (neither /vm nor the boot stick)"; fi
mkdir -p $D || die "cannot write $D"
T=$D/download.part
trap 'rm -f $T; /opt/vm/mgmt.sh down download > /dev/null' EXIT

/opt/vm/mgmt.sh up download || ip route | grep -q '^default' || die "no network on the mgmt port"
log "downloading $URL to $D ($(df -m $D | awk 'NR==2 {print $4}') MB free)"
wget -T 30 -O $T "$URL" 2>&1 | tr '\r' '\n' | tail -1 || true
[ -s $T ] || die "download failed"
got=$(sha256sum $T | cut -d' ' -f1)
[ "$got" = "$SUM" ] || die "sha256 does not match (got $got): image not used"

if [ "$(head -c 4 $T | od -An -tx1 | tr -d ' ')" = 514649fb ]; then KIND=disk
elif [ "$(dd if=$T bs=1 skip=32769 count=5 2>/dev/null)" = CD001 ]; then KIND=iso
else die "neither an ISO nor a qcow2 disk image: not used"; fi

if [ $KIND = disk ]; then
  sz=$(ls -l $D/vyos.qcow2 2>/dev/null | awk '{print $5}')
  [ "${sz:-0}" -gt 67108864 ] && die "an installed guest disk is already in $D (vyos.qcow2): move it away first"
  F=$D/vyos.qcow2
else
  n=$(basename "${URL%%\?*}"); case $n in *.iso) ;; *) n=vyos-$(echo $SUM | cut -c1-12).iso;; esac
  case $n in *[!A-Za-z0-9._+-]*) n=vyos-$(echo $SUM | cut -c1-12).iso;; esac
  F=$D/$n
  for o in $D/*.iso; do [ -e "$o" ] && [ "$o" != "$F" ] && mv "$o" "$o.old" && log "older installer kept as $(basename $o).old"; done
fi
mv $T $F && sync || die "cannot store $F"
[ -d /cfg ] && printf 'GUEST_OS=vyos\nGUEST_KIND=%s\nGUEST_URL=%s\nGUEST_SHA256=%s\n' $KIND "$URL" $SUM > /cfg/guest.conf.new \
  && mv /cfg/guest.conf.new /cfg/guest.conf
log "guest image ready: $F ($KIND, sha256 verified)"
/opt/vm/mgmt.sh down download
[ "$START" = --start ] && exec /opt/vm/vm-up.sh
exit 0
