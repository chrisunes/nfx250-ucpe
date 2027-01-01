#!/bin/sh
# fetch.sh: download a guest image by URL into the guest storage, checked by its sha256 (R12-R14, T40).
#   fetch.sh <url> <sha256> [--guest <name>] [--start]
# The kind comes from the content: an ISO (installer, attached while the guest disk is not installed yet) or a
# ready-made disk: qcow2, raw, or a zip holding one raw *.img (MikroTik CHR), made into the guest's vyos.qcow2;
# refused while an installed guest disk is there. --guest: the guest's directory (guest.sh; default: the one
# selected). The sha256 is that of the file downloaded, so of the zip itself.
# The underlay takes a mgmt address for the download (mgmt.sh, T125) and gives it back afterwards; with
# --start the guest is started and vm-up.sh drops it. TLS certificates are not checked (busybox wget), so the
# sha256 is what makes the image trustworthy, and it is required. URL, sha256 and kind are kept in
# /cfg/guest.conf. NFX_GUEST_DIR overrides the guest directory (tests).
log() { echo "nfx-vm: $*" | tee -a /run/nfx.log > /run/nfx-console; echo "nfx-vm: $*"; }
die() { log "fetch: $*"; exit 1; }
. /opt/vm/guest.sh
URL=${1:-}; SUM=$(echo "${2:-}" | tr A-F a-f); START=""; NAME=$(guest_name); [ $# -ge 2 ] && shift 2 || shift $#
while [ $# -gt 0 ]; do case $1 in --start) START=1;; --guest) NAME=${2:-}; [ $# -gt 1 ] && shift;; *) die "unknown option $1";; esac; shift; done
guest_ok "$NAME" || die "guest name: small letters, digits and -, at most 24"
case $URL in http://?*|https://?*) ;; *) die "usage: fetch.sh <http(s) URL> <sha256> [--guest <name>] [--start]";; esac
case $URL in *[!A-Za-z0-9:/._~%?=\&+@-]*) die "the URL has characters this does not accept";; esac
[ ${#SUM} = 64 ] && case $SUM in *[!0-9a-f]*) false;; esac || die "the sha256 must be 64 hex digits"

if [ -n "${NFX_GUEST_DIR:-}" ]; then D=$NFX_GUEST_DIR
else D=$(guest_root) || die "no guest storage (neither /vm nor the boot stick)"; D=$D/$NAME; fi
mkdir -p $D || die "cannot write $D"
T=$D/download.part
trap 'rm -f $T $T.img $T.qcow2; /opt/vm/mgmt.sh down download > /dev/null' EXIT

/opt/vm/mgmt.sh up download || ip route | grep -q '^default' || die "no network on the mgmt port"
log "downloading $URL to $D ($(df -m $D | awk 'NR==2 {print $4}') MB free)"
wget -T 30 -O $T "$URL" 2>&1 | tr '\r' '\n' | tail -1 || true
[ -s $T ] || die "download failed"
got=$(sha256sum $T | cut -d' ' -f1)
[ "$got" = "$SUM" ] || die "sha256 does not match (got $got): image not used"

hex() { dd if=$1 bs=1 skip=$2 count=$3 2>/dev/null | od -An -tx1 | tr -d ' \n'; }
if [ "$(hex $T 0 4)" = 504b0304 ]; then
  [ "$(unzip -l $T 2>/dev/null | grep -c '\.img$')" = 1 ] || die "the zip does not hold exactly one .img file: not used"
  log "unpacking the disk image"; unzip -p $T '*.img' > $T.img && mv $T.img $T || die "cannot unpack the zip (storage full?)"
fi
if [ "$(hex $T 0 4)" = 514649fb ]; then KIND=disk
elif [ "$(hex $T 32769 5)" = 4344303031 ]; then KIND=iso   # "CD001"; before raw: a hybrid ISO has a boot sector too
elif [ "$(hex $T 510 2)" = 55aa ]; then KIND=raw
else die "not an ISO, a qcow2 or raw disk image, or a zip with one: not used"; fi

if [ $KIND != iso ]; then
  guest_installed $D && die "an installed guest disk is already in $D (vyos.qcow2): use another guest name"
  [ "$(guest_running)" = $D ] && die "the guest in $D is running: stop it first"
  F=$D/vyos.qcow2
  if [ $KIND = raw ]; then   # to qcow2, and at least as large as the disk vm-up.sh makes
    Q=${Q:-/opt/qemu}; qi() { $Q/lib/ld-musl-x86_64.so.1 --library-path $Q/lib $Q/bin/qemu-img "$@"; }
    qi convert -f raw -O qcow2 $T $T.qcow2 || die "cannot convert the disk image (storage full?)"
    [ "$(ls -l $T | awk '{print $5}')" -ge 3670016000 ] || qi resize -q $T.qcow2 3500M || die "cannot enlarge the disk image"
    mv $T.qcow2 $T; KIND=disk
  fi
else
  n=$(basename "${URL%%\?*}"); case $n in *.iso) ;; *) n=$NAME-$(echo $SUM | cut -c1-12).iso;; esac
  case $n in *[!A-Za-z0-9._+-]*) n=$NAME-$(echo $SUM | cut -c1-12).iso;; esac
  F=$D/$n
  for o in $D/*.iso; do [ -e "$o" ] && [ "$o" != "$F" ] && mv "$o" "$o.old" && log "older installer kept as $(basename $o).old"; done
fi
mv $T $F && sync || die "cannot store $F"
[ $KIND = iso ] || : > $D/disk-image   # counts as installed whatever its size (CHR is under 64 MB)
[ -d /cfg ] && printf 'GUEST_OS=%s\nGUEST_KIND=%s\nGUEST_URL=%s\nGUEST_SHA256=%s\n' $NAME $KIND "$URL" $SUM > /cfg/guest.conf.new \
  && mv /cfg/guest.conf.new /cfg/guest.conf
log "guest image ready: $F ($KIND, sha256 verified)"
/opt/vm/mgmt.sh down download
[ -n "$START" ] && NFX_VM_DIR=$NAME exec /opt/vm/vm-up.sh
exit 0
