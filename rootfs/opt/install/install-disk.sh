#!/bin/sh
# install-disk.sh: install the underlay on an internal disk so the box boots without the USB stick (R30, T70, T82).
#
#   install-disk.sh list                        disks that could be a target (read-only)
#   install-disk.sh slots                       underlay slots A/B on the installed disk: version, state (read-only)
#   install-disk.sh plan <disk>                 show what an install would do to <disk> (read-only)
#   install-disk.sh install <disk> [options]    ERASE <disk> and install; asks to type "ERASE <disk>"
#     --confirm "ERASE <disk>"   answer the question in advance (scripted tests)
#     --image <file>             underlay image to install (default: the boot stick's EFI/BOOT/BOOTX64.EFI)
#     --version <text>           version recorded in both slots (default: the image's sha256, first 12 digits)
#     --no-guest                 do not copy the guests' disks/ISOs (boot stick) to the new VM partition
#
# Layout (GPT, A/B; see docs/ab-layout.md and docs/ssd-install.md):
#   1  NFXESP  EFI system, FAT32, 128 MiB: EFI/BOOT/BOOTX64.EFI, a copy of the known-good slot for firmware
#              that boots the removable path (fresh or reset UEFI variables)
#   2  NFXA    EFI system, FAT32, 128 MiB: slot A, EFI/nfx/nfx.efi + version + sha256
#   3  NFXB    EFI system, FAT32, 128 MiB: slot B, the same (both slots get the image at install)
#   4  NFXCFG  config area /cfg, ext2, 64 MiB (slot.state: good=A)
#   5  NFXVM   guest storage /vm, ext2, rest of the disk
# UEFI entries "NFX A" and "NFX B" are added (efiboot.sh) and put first in BootOrder: A, B, then the old order.
# The running slot is never mounted read-write; `slots` mounts the slot partitions read-only for a moment.
# The GPT is written here in shell (busybox xxd + crc32), so the image carries no partitioning program.
# Nothing is written before the typed confirmation. The boot stick is never a target.
set -u
PATH=/bin:/sbin:/usr/bin:/usr/sbin
die() { echo "install-disk: $*" >&2; exit 1; }
say() { echo "install-disk: $*"; }

SLOT_MIB=128; CFG_MIB=64; MIN_VM_MIB=4096; EFIBOOT=/opt/install/efiboot.sh
TYPE_ESP=C12A7328-F81F-11D2-BA4B-00A0C93EC93B
TYPE_LINUX=0FC63DAF-8483-4772-8E79-3D69D8477DE4

# ---- disk facts (read-only) ---------------------------------------------------------------------------
sz()    { cat /sys/block/$1/size; }                      # in 512-byte units
model() { cat /sys/block/$1/device/model 2>/dev/null | sed 's/ *$//'; }
gib()   { echo $(( $(sz $1) / 2097152 )); }
part()  { case $1 in *[0-9]) echo /dev/${1}p$2;; *) echo /dev/$1$2;; esac; }
# the disk that holds a mounted path, e.g. the boot stick
disk_of_mount() { d=$(awk -v m="$1" '$2==m {print $1}' /proc/mounts | head -1); d=${d#/dev/}
  [ -n "$d" ] && { [ -e /sys/class/block/$d/partition ] && basename "$(readlink -f /sys/class/block/$d/..)" || echo $d; }; }

list() {
  stick=$(disk_of_mount /mnt/usb)
  for b in /sys/block/sd* /sys/block/nvme* /sys/block/vd*; do [ -e $b ] || continue; d=${b##*/}
    note=""; [ "$(cat $b/removable)" = 1 ] && note="removable"; [ "$d" = "$stick" ] && note="boot stick, never a target"
    printf '  %-8s %5s GiB  %-24s %d partitions  %s\n' $d $(gib $d) "$(model $d)" $(ls -d $b/${d}*[0-9] 2>/dev/null | wc -l) "$note"
  done
}

check_target() {
  d=${1#/dev/}; [ -n "$d" ] && [ -e /sys/block/$d ] || die "$1: not a whole disk (see: install-disk.sh list)"
  [ "$d" = "$(disk_of_mount /mnt/usb)" ] && die "$d is the boot stick"
  [ "$(cat /sys/block/$d/removable)" = 1 ] && die "$d is a removable disk; install targets the internal disk"
  [ "$(cat /sys/block/$d/queue/logical_block_size)" = 512 ] || die "$d: only 512-byte sectors are supported"
  grep -q "^/dev/$d" /proc/mounts && die "$d has mounted partitions"
  N=$(sz $d); VM_S=$(( (3 * SLOT_MIB + CFG_MIB + 1) * 2048 ))
  [ $(( (N - VM_S) / 2048 )) -ge $MIN_VM_MIB ] || die "$d is too small"
  D=$d
}

plan() {
  check_target "$1"
  ESP_S=2048; ESP_E=$(( ESP_S + SLOT_MIB * 2048 - 1 ))
  A_S=$(( ESP_E + 1 )); A_E=$(( A_S + SLOT_MIB * 2048 - 1 ))
  B_S=$(( A_E + 1 )); B_E=$(( B_S + SLOT_MIB * 2048 - 1 ))
  CFG_S=$(( B_E + 1 )); CFG_E=$(( CFG_S + CFG_MIB * 2048 - 1 ))
  VM_S=$(( CFG_E + 1 )); VM_E=$(( (N - 33) / 2048 * 2048 - 1 ))
  echo "Target: /dev/$D  $(model $D)  $(gib $D) GiB ($N sectors)"
  echo "Now on it: $(ls -d /sys/block/$D/${D}*[0-9] 2>/dev/null | wc -l) partitions. ALL OF IT WILL BE ERASED."
  echo "New GPT:"
  printf '  1 NFXESP  sectors %10d-%10d  %6d MiB  FAT32  EFI/BOOT/BOOTX64.EFI (fallback copy)\n' $ESP_S $ESP_E $SLOT_MIB
  printf '  2 NFXA    sectors %10d-%10d  %6d MiB  FAT32  slot A\n' $A_S $A_E $SLOT_MIB
  printf '  3 NFXB    sectors %10d-%10d  %6d MiB  FAT32  slot B\n' $B_S $B_E $SLOT_MIB
  printf '  4 NFXCFG  sectors %10d-%10d  %6d MiB  ext2   /cfg\n' $CFG_S $CFG_E $CFG_MIB
  printf '  5 NFXVM   sectors %10d-%10d  %6d MiB  ext2   /vm\n' $VM_S $VM_E $(( (VM_E - VM_S + 1) / 2048 ))
  echo "UEFI: adds boot entries \"NFX A\" and \"NFX B\", BootOrder A, B, then the current order"
}

# ---- GPT writer --------------------------------------------------------------------------------------
le()   { v=$1; i=0; while [ $i -lt $2 ]; do printf %02x $(( (v >> (8 * i)) & 255 )); i=$((i + 1)); done; }
sw()   { echo $1 | sed 's/\(..\)/\1 /g' | awk '{for (i = NF; i > 0; i--) printf "%s", $i}'; }
guid() { g=$(echo $1 | tr -d - | tr A-F a-f)
         echo "$(sw $(echo $g | cut -c1-8))$(sw $(echo $g | cut -c9-12))$(sw $(echo $g | cut -c13-16))$(echo $g | cut -c17-32)"; }
uuid() { cat /proc/sys/kernel/random/uuid; }
name16() { n=$(echo -n "$1" | xxd -p | sed 's/\(..\)/\100/g'); printf '%s' $n; i=${#n}; while [ $i -lt 144 ]; do printf 0; i=$((i + 1)); done; }
entry() { echo "$(guid $1)$(guid $(uuid))$(le $2 8)$(le $3 8)$(le 0 8)$(name16 $4)"; }
crc()  { printf %d 0x$(crc32 < "$1"); }
header() { # my_lba alt_lba entries_lba crc_of_header -> 92 bytes as hex
  echo "4546492050415254""00000100""5c000000""$(le $4 4)""00000000""$(le $1 8)$(le $2 8)$(le 34 8)$(le $((N - 34)) 8)$DGUID$(le $3 8)""80000000""80000000""$(le $ECRC 4)"; }

write_gpt() {
  T=/run/install-gpt; rm -rf $T; mkdir -p $T
  { entry $TYPE_ESP $ESP_S $ESP_E NFXESP; entry $TYPE_ESP $A_S $A_E NFXA; entry $TYPE_ESP $B_S $B_E NFXB
    entry $TYPE_LINUX $CFG_S $CFG_E NFXCFG; entry $TYPE_LINUX $VM_S $VM_E NFXVM; } \
    | tr -d '\n' | xxd -r -p > $T/entries; truncate -s 16384 $T/entries
  ECRC=$(crc $T/entries); DGUID=$(guid $(uuid))
  for w in primary backup; do
    if [ $w = primary ]; then my=1; alt=$((N - 1)); el=2; else my=$((N - 1)); alt=1; el=$((N - 33)); fi
    header $my $alt $el 0 | xxd -r -p > $T/h; c=$(crc $T/h)
    header $my $alt $el $c | xxd -r -p > $T/$w; truncate -s 512 $T/$w
  done
  # protective MBR: one 0xEE partition over the disk
  big=$((N - 1)); [ $big -gt 4294967295 ] && big=4294967295
  { head -c 446 /dev/zero; echo "00000200eeffffff01000000$(le $big 4)" | xxd -r -p; head -c 48 /dev/zero; printf '\125\252'; } > $T/mbr
  # wipe the old tables at both ends, then write ours
  dd if=/dev/zero of=/dev/$D bs=512 count=2048 2>/dev/null || return 1
  dd if=/dev/zero of=/dev/$D bs=512 seek=$((N - 2048)) count=2048 2>/dev/null || return 1
  dd if=$T/mbr of=/dev/$D bs=512 seek=0 2>/dev/null && dd if=$T/primary of=/dev/$D bs=512 seek=1 2>/dev/null \
    && dd if=$T/entries of=/dev/$D bs=512 seek=2 2>/dev/null \
    && dd if=$T/entries of=/dev/$D bs=512 seek=$((N - 33)) 2>/dev/null \
    && dd if=$T/backup of=/dev/$D bs=512 seek=$((N - 1)) 2>/dev/null && sync
}

# sum <file>: sha256 digits only
sum() { sha256sum < "$1" | cut -d' ' -f1; }

install() {
  plan "$1" || exit 1
  IMG=""; CONF=""; GUEST=1; VER=""; shift
  while [ $# -gt 0 ]; do case $1 in
    --confirm) CONF=$2; shift;; --image) IMG=$2; shift;; --version) VER=$2; shift;; --no-guest) GUEST=;;
    *) die "unknown option $1";; esac; shift; done
  [ -n "$IMG" ] || IMG=/mnt/usb/EFI/BOOT/BOOTX64.EFI
  [ -s "$IMG" ] || die "no underlay image at $IMG"
  SUM=$(sum "$IMG"); [ -n "$VER" ] || VER=$(echo $SUM | cut -c1-12)
  case $VER in *[!A-Za-z0-9._+-]*) die "--version: letters, digits and . _ + - only";; esac
  echo "Image: $IMG (version $VER, sha256 $(echo $SUM | cut -c1-16)...) into slots A and B"
  # every guest on the stick (guest.sh), and vyos/ whatever it holds
  [ -n "$GUEST" ] && . /opt/vm/guest.sh && GUEST=$({ [ -d /mnt/usb/vyos ] && echo vyos; guest_list /mnt/usb; } | sort -u)
  for g in $GUEST; do echo "Guest: copies /mnt/usb/$g ($(du -sm /mnt/usb/$g | cut -f1) MiB) to /vm/$g"; done
  [ -d /cfg ] && echo "Config: copies /cfg ($(ls /cfg | wc -l) entries) to the new config area"
  if [ -z "$CONF" ]; then printf '\nType "ERASE %s" to erase it and install, anything else cancels: ' $D; read -r CONF; fi
  [ "$CONF" = "ERASE $D" ] || die "not confirmed, nothing written"

  say "writing GPT to /dev/$D"; write_gpt || die "GPT write failed"
  blockdev --rereadpt /dev/$D 2>/dev/null || partprobe /dev/$D
  i=0; while [ ! -b $(part $D 5) ] && [ $i -lt 20 ]; do sleep 0.5; i=$((i + 1)); done
  [ -b $(part $D 5) ] || die "kernel does not see the new partitions"
  mkdosfs -n NFXESP $(part $D 1) >/dev/null || die "mkdosfs NFXESP failed"
  mkdosfs -n NFXA $(part $D 2) >/dev/null || die "mkdosfs NFXA failed"
  mkdosfs -n NFXB $(part $D 3) >/dev/null || die "mkdosfs NFXB failed"
  mke2fs -q -L NFXCFG $(part $D 4) >/dev/null 2>&1 || mke2fs -L NFXCFG $(part $D 4) >/dev/null || die "mke2fs NFXCFG failed"
  mke2fs -q -L NFXVM $(part $D 5) >/dev/null 2>&1 || mke2fs -L NFXVM $(part $D 5) >/dev/null || die "mke2fs NFXVM failed"

  M=/run/install-mnt; mkdir -p $M/esp $M/cfg $M/vm
  mount -t vfat $(part $D 1) $M/esp || die "cannot mount the new ESP"
  mkdir -p $M/esp/EFI/BOOT; cp "$IMG" $M/esp/EFI/BOOT/BOOTX64.EFI; sync
  [ "$(sum $M/esp/EFI/BOOT/BOOTX64.EFI)" = "$SUM" ] || die "image copy does not verify"
  umount $M/esp
  for s in 2 3; do
    mount -t vfat $(part $D $s) $M/esp || die "cannot mount slot partition $s"
    mkdir -p $M/esp/EFI/nfx; cp "$IMG" $M/esp/EFI/nfx/nfx.efi; echo "$VER" > $M/esp/version; echo "$SUM" > $M/esp/sha256; sync
    [ "$(sum $M/esp/EFI/nfx/nfx.efi)" = "$SUM" ] || die "slot copy does not verify"
    umount $M/esp
  done
  mount -t ext4 $(part $D 4) $M/cfg || die "cannot mount the new config area"
  [ -d /cfg ] && cp -a /cfg/. $M/cfg/ 2>/dev/null
  /opt/install/cfgmodes.sh $M/cfg > /dev/null   # the stick's vfat gives every file 0755 (T129)
  echo "good=A since=$(date +%s)" > $M/cfg/slot.state; sync; umount $M/cfg
  if [ -n "$GUEST" ]; then
    mount -t ext4 $(part $D 5) $M/vm || die "cannot mount the new VM area"
    for g in $GUEST; do say "copying the guest $g (this takes a while)"; cp -a /mnt/usb/$g $M/vm/ || die "guest copy failed"; done; sync; umount $M/vm
  fi
  sync
  boot_entries || say "UEFI boot entries not written: the firmware boots NFXESP's EFI/BOOT/BOOTX64.EFI instead"
  say "done. /dev/$D boots slot A (UEFI entry \"NFX A\"). Remove the stick and reboot; if the box does not boot"
  say "from the disk, pick it in the firmware boot menu (see docs/ssd-install.md)."
}

# replace old "NFX A"/"NFX B" entries, add new ones for this disk, BootOrder = A, B, then the rest
boot_entries() {
  [ -x $EFIBOOT ] && [ -d /sys/firmware/efi ] || return 1
  for l in "NFX A" "NFX B"; do while n=$($EFIBOOT find "$l"); do $EFIBOOT del $n || return 1; done; done
  a=$($EFIBOOT add "NFX A" $(part $D 2) '\EFI\nfx\nfx.efi') || return 1
  b=$($EFIBOOT add "NFX B" $(part $D 3) '\EFI\nfx\nfx.efi') || return 1
  o="$a,$b"; for x in $($EFIBOOT list | sed -n 's/^BootOrder: *//p'); do [ $x = $a ] || [ $x = $b ] || o="$o,$x"; done
  $EFIBOOT order $o && say "UEFI: NFX A = Boot$a, NFX B = Boot$b, BootOrder $(echo $o | tr , ' ')"
}

# read-only status of the installed slots (P7)
slots() {
  l=$($EFIBOOT list 2>/dev/null); cur=$(echo "$l" | sed -n 's/^BootCurrent: *//p'); nxt=$(echo "$l" | sed -n 's/^BootNext: *//p')
  st=" $(cat /cfg/slot.state 2>/dev/null) "; M=/run/slot-ro; mkdir -p $M; found=""
  for s in A B; do p=$(findfs LABEL=NFX$s 2>/dev/null) || continue; found=1
    n=$($EFIBOOT find "NFX $s" 2>/dev/null); state=""
    [ -n "$n" ] && [ "$n" = "$cur" ] && state="running"
    case $st in *" good=$s "*) state="${state:+$state, }good";; esac
    case $st in *" trying=$s "*) state="${state:+$state, }trying";; esac
    case $st in *" failed=$s "*) state="${state:+$state, }failed";; esac
    [ -n "$n" ] && [ "$n" = "$nxt" ] && state="${state:+$state, }boots next"
    v=""; h=""; if mount -t vfat -o ro $p $M 2>/dev/null; then v=$(cat $M/version 2>/dev/null); h=$(cut -c1-16 $M/sha256 2>/dev/null); umount $M; fi
    printf '  slot %s  %-10s version %-14s sha256 %s...  %s\n' $s $p "${v:--}" "${h:--}" "$state"
  done
  [ -n "$found" ] || echo "  no installed slots (the underlay runs from the boot stick)"
}

case ${1:-} in
  list) list;;
  slots) slots;;
  plan) [ -n "${2:-}" ] || die "usage: install-disk.sh plan <disk>"; plan "$2";;
  install) [ -n "${2:-}" ] || die "usage: install-disk.sh install <disk> [--confirm \"ERASE <disk>\"]"; shift; install "$@";;
  *) sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 1;;
esac
