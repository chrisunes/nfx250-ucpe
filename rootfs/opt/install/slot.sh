#!/bin/sh
# slot.sh: A/B slot state, the trial boot's health check, confirm and rollback (R34, T92; docs/ab-layout.md).
#   slot.sh current        A or B (the slot this underlay was booted from), or "stick"
#   slot.sh arm <A|B>      boot <A|B> once, on trial, at the next boot (UEFI BootNext); writes trying=<A|B>
#   slot.sh boot           run by /init: on a trial boot run the health check, then confirm or roll back;
#                          after a trial that never got that far (hang, watchdog reset), record it as failed
#   slot.sh status         one line about the slots, for the menu (nothing if there is nothing to say)
# /cfg/slot.state, one line: good=<A|B> [trying=<A|B> since=<epoch>] [failed=<A|B> reason=<text to the end>]
# Health check, trial boots only, everything within HEALTH_TIMEOUT seconds (/cfg/health.conf, default 600):
#   switch: if the BCM56063 is there (PCI 0000:01:00.0, vendor 14e4): /run/ports.map, and with nfx.datapath=vf
#           all 14 VFs in /run/nfx-ports
#   guest:  if a guest is installed on its disk (and not nfx.vm=off): its serial console shows "login:"
#           in any case (RouterOS: "CHR Login:"). RouterOS prints it once: if nothing at all came in 20 s since the
#           check began to read, the prompt may be older than that, so it sends one Enter, and again every 20 s.
#           Never after any output (a boot menu, a question) or while console.sh is attached (T138)
# Confirm: BootOrder = this slot, the other slot, then the rest; NFXESP's EFI/BOOT/BOOTX64.EFI = this slot's
# image (checked against the slot's sha256); good=<this>. Failure: failed=<this> reason=..., then reboot: the
# firmware boots BootOrder's first entry, the known-good slot. A slot booted from BootOrder (not on trial)
# runs no check, so a slow guest never causes a switch.
F=/cfg/slot.state; EB=/opt/install/efiboot.sh
log() { echo "nfx-slot: $*" | tee -a /run/nfx.log > /run/nfx-console; echo "nfx-slot: $*"; }
st() { echo " $(head -1 $F 2>/dev/null) "; }
val() { st | sed -n "s/.* $1=\([^ ]*\) .*/\1/p"; }
reason() { st | sed -n 's/.* reason=\(.*\) $/\1/p'; }
other() { [ "$1" = A ] && echo B || echo A; }
put() { [ -d /cfg ] || return 1; echo "$*" > $F.new && mv $F.new $F && sync; }

# The slot this boot came from, by the partition the firmware loaded it from (T121): the GPT partition GUID in
# the hard-drive node of the BootCurrent entry's device path. NFXA/NFXB: that slot. NFXESP: its copy of the
# known-good slot (the NFX250's firmware drops "NFX A/B" from BootOrder and boots the SSD's default path, so
# a normal boot from the SSD lands here). Anything else (the stick, PXE): "stick".
hexb() { od -An -tx1 -v | tr -d ' \n'; }
entry_guid() {  # entry_guid <XXXX>: partition GUID of Boot<XXXX>'s first hard-drive node (type 4, subtype 1)
  f=/sys/firmware/efi/efivars/Boot$1-8be4df61-93ca-11d2-aa0d-00e098032b8c; [ -r $f ] || return 1
  h=$(hexb < $f); h=${h#*04012a00}; [ ${#h} -ge 72 ] || return 1; echo $h | cut -c41-72; }
part_guid() {   # part_guid <LABEL>: the GPT unique partition GUID of the partition with that file system label
  p=$(findfs LABEL=$1 2>/dev/null) || return 1; p=${p#/dev/}; n=$(cat /sys/class/block/$p/partition) || return 1
  d=$(basename "$(readlink -f /sys/class/block/$p/..)")
  l=$(dd if=/dev/$d bs=8 skip=73 count=1 2>/dev/null | od -An -tu1 -v); s=0; m=1   # header at 512, entries LBA at +72
  for x in $l; do s=$((s + x * m)); m=$((m * 256)); done; [ $s -gt 0 ] || return 1
  dd if=/dev/$d bs=16 skip=$(( (s * 512 + (n - 1) * 128 + 16) / 16 )) count=1 2>/dev/null | hexb; }
current() {
  c=$($EB list 2>/dev/null | sed -n 's/^BootCurrent: *//p'); g=$(entry_guid "$c") || { echo stick; return; }
  for s in A B; do [ "$g" = "$(part_guid NFX$s)" ] && { echo $s; return; }; done
  if [ "$g" = "$(part_guid NFXESP)" ]; then s=$(val good); echo ${s:-A}; return; fi
  echo stick; }

confirm() {  # confirm <slot>
  s=$1; o=$(other $s); a=$($EB find "NFX $s") || return 1; b=$($EB find "NFX $o")
  ord="$a${b:+,$b}"; for x in $($EB list | sed -n 's/^BootOrder: *//p'); do [ $x = $a ] || [ "$x" = "$b" ] || ord="$ord,$x"; done
  $EB order $ord || return 1
  M=/run/slot-mnt; mkdir -p $M/s $M/e; p=$(findfs LABEL=NFX$s); e=$(findfs LABEL=NFXESP)
  if mount -t vfat -o ro $p $M/s && mount -t vfat $e $M/e; then
    mkdir -p $M/e/EFI/BOOT; cp $M/s/EFI/nfx/nfx.efi $M/e/EFI/BOOT/BOOTX64.EFI.new && sync
    if [ "$(sha256sum < $M/e/EFI/BOOT/BOOTX64.EFI.new | cut -d' ' -f1)" = "$(cat $M/s/sha256)" ]; then
      mv $M/e/EFI/BOOT/BOOTX64.EFI.new $M/e/EFI/BOOT/BOOTX64.EFI; sync
    else rm -f $M/e/EFI/BOOT/BOOTX64.EFI.new; log "NFXESP copy does not verify: fallback copy left as it was"; fi
  else log "cannot mount slot $s or NFXESP: fallback copy left as it was"; fi
  umount $M/s $M/e 2>/dev/null
  put "good=$s"; log "slot $s confirmed: boots first from now on (BootOrder $(echo $ord | tr , ' '))"; }

switch_ok() {
  [ "$(cat /sys/bus/pci/devices/0000:01:00.0/vendor 2>/dev/null)" = 0x14e4 ] || return 0
  [ -s /run/ports.map ] || { why="switch not programmed"; return 1; }
  grep -q nfx.datapath=vf /proc/cmdline || return 0
  [ "$(grep -c . /run/nfx-ports 2>/dev/null)" = 14 ] || { why="the 14 port VFs are not ready"; return 1; }; }
guest_wanted() {
  grep -q nfx.vm=off /proc/cmdline && return 1
  . /opt/vm/guest.sh; V=$(guest_root) && guest_installed $V/$(guest_name); }

check() {  # check <slot>: runs in the background on a trial boot
  s=$1; T=$(sed -n 's/^HEALTH_TIMEOUT=\([0-9][0-9]*\)$/\1/p' /cfg/health.conf 2>/dev/null | tail -1); T=${T:-600}
  log "trial boot of slot $s: health check, up to $T s"
  end=$(( $(cut -d. -f1 /proc/uptime) + T )); G=""; guest_wanted && G=1; R=""; why="timeout"
  while [ $(cut -d. -f1 /proc/uptime) -lt $end ]; do
    if switch_ok; then
      [ -z "$G" ] && { confirm $s; return; }
      why="guest login prompt not seen"
      if [ -z "$R" ] && [ -e /run/vyos-console ]; then cat /run/vyos-console > /run/slot-guest.log 2>/dev/null & R=$!; q=$(cut -d. -f1 /proc/uptime); fi
      grep -aqi 'login:' /run/slot-guest.log 2>/dev/null && { kill $R 2>/dev/null; confirm $s; return; }
      u=$(cut -d. -f1 /proc/uptime)
      if [ -n "$R" ] && [ ! -s /run/slot-guest.log ] && [ $((u - q)) -ge 20 ] && ! pidof microcom > /dev/null; then
        q=$u; log "guest console silent: sending Enter"; printf '\r' > /run/vyos-console; fi
    fi
    [ -n "$G" ] && [ -z "$R" ] && sleep 1 || sleep 5
  done
  [ -n "$R" ] && kill $R 2>/dev/null
  g=$(val good); put "good=${g:-$(other $s)} failed=$s reason=health check: $why after $T s"
  log "slot $s failed its health check ($why after $T s): rebooting into slot ${g:-$(other $s)}"
  /opt/vm/vm-down.sh 120 > /dev/null 2>&1; sync; reboot
}

case ${1:-} in
  current) current;;
  arm)
    case ${2:-} in A|B) ;; *) echo "usage: slot.sh arm <A|B>"; exit 1;; esac
    findfs LABEL=NFX$2 > /dev/null 2>&1 || { echo "slot.sh: no slot $2 on this box"; exit 1; }
    n=$($EB find "NFX $2") || { echo "slot.sh: no UEFI entry \"NFX $2\""; exit 1; }
    c=$(current); g=$(val good); [ -n "$g" ] || { [ "$c" != stick ] && g=$c || g=$(other $2); }
    [ "$2" = "$g" ] && { echo "slot.sh: slot $2 is the known-good slot already"; exit 1; }
    put "good=$g trying=$2 since=$(date +%s)" && $EB next $n && log "slot $2 armed: the next boot tries it once (good: $g)";;
  boot)
    c=$(current); t=$(val trying); g=$(val good)
    [ -n "$t" ] || exit 0
    if [ "$t" = "$c" ]; then check $c
    else put "good=$g failed=$t reason=the trial boot of slot $t never reached its health check (did not boot, hung or was reset)"
      log "slot $t did not come up on trial: running slot $c, still good=$g"; fi;;
  status)
    t=$(val failed); [ -n "$t" ] && echo "underlay upgrade to slot $t failed: $(reason); running slot $(current)"
    t=$(val trying); [ -n "$t" ] && [ "$t" = "$(current)" ] && echo "slot $t on trial since $(date -d @$(val since) 2>/dev/null || val since)"; true;;
  *) sed -n '2,7p' $0 | sed 's/^# \{0,1\}//'; exit 1;;
esac
