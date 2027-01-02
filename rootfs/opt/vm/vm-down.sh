#!/bin/sh
# vm-down.sh [seconds]: shut the guest down cleanly (ACPI power button through the QEMU monitor), wait for
# QEMU to exit, and kill it only if the guest has not powered off after <seconds> (default 120).
log() { echo "nfx-vm: $*" | tee -a /run/nfx.log > /run/nfx-console; echo "nfx-vm: $*"; }
[ -e /run/vyos.pid ] && kill -0 $(cat /run/vyos.pid) 2>/dev/null || { log "VM not running"; exit 0; }
P=$(cat /run/vyos.pid); T=${1:-120}
pb() { /opt/vm/mon.sh system_powerdown > /dev/null; }
# a guest that is still booting misses the button: press it again every 15 s
pb; i=0; while kill -0 $P 2>/dev/null; do
  i=$((i+1)); [ $i -ge $T ] && { kill $P; sleep 2; log "guest did not power off in ${T}s, QEMU killed"; /opt/bcm/fled.sh guest; exit 1; }
  [ $((i % 15)) = 0 ] && pb; sleep 1; done
log "VM powered off after ${i}s"
/opt/bcm/fled.sh guest   # MST off, ALM amber (T66)
