# sdk.sh: shell helpers for talking to the running bcm.user (sourced by sdk-detach.sh and xe-speed.sh).
# bcm.user reads commands from /run/bcm/cmd.in (fed by tail -F) and writes to /run/bcm/live.log.
W=/run/bcm
# EPC_LINK_BMAP, the ports that frames may be sent to: ge0-ge11 (2-13), xe0/xe1 (26/27), uplinks xe2/xe3 (28/29), down
# ports too. Not the CPU port (0): nothing collects frames there, and 12 of them stop a whole uplink (T142)
EPC=0x3c003ffc
log() { echo "nfx-switch: $*" | tee -a /run/nfx.log > /run/nfx-console; }   # T49: console only in dev builds
# sdk "<commands>": run one or more SDK commands and wait until they are done (one caller at a time)
sdk() {
  i=0; while ! mkdir $W/sdk.lock 2>/dev/null; do i=$((i+1)); [ $i -gt 300 ] && { log "SDK busy: $1"; return 1; }; sleep 0.1; done
  m="NFX_SDK_$$_$(date +%s)_$i"; start=$(wc -l < $W/live.log)
  printf '%s\necho %s\n' "$1" "$m" >> $W/cmd.in
  i=0; while ! tail -n +$((start+1)) $W/live.log | grep -q "^$m\$"; do
    i=$((i+1)); [ $i -gt 300 ] && { rmdir $W/sdk.lock; log "SDK did not answer: $1"; return 1; }; sleep 0.1; done
  rmdir $W/sdk.lock
}
B=$(sed -n 3p /sys/bus/pci/devices/0000:01:00.0/resource | cut -d' ' -f1)
mm() { a=$(printf 0x%x $((B + 0x11000 + $1))); if [ -n "$2" ]; then devmem $a 32 $2; else devmem $a 32; fi; }
