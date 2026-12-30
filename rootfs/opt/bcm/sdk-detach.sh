#!/bin/sh
# sdk-detach.sh: hand the switch to the hardware and end bcm.user (SPEC R3, T20/T54). Run once, after the last
# switch command (by vf-up.sh or switch-up.sh). Only the BDE modules stay; the chip forwards on its own.
# With nobody reacting to link changes afterwards, the ports must be left ready for any link state:
#  1. hardware linkscan for the front ports, so the SDK sets up the CMIC MIIM scanner (PHY address maps); the
#     CMIC then keeps the link bitmap CMIC_MIIM_LINK_STATUS_0 (BAR2 + 0x11018) current by itself.
#     Then the SFP+ LED program, the 1G SFP ports locked in fiber mode, and their SFP transmitters enabled.
#  2. the front ports taken out of linkscan: the SDK then treats them as link-forced and enables MAC, MMU
#     port and FIFOs. (Its link-down handling disables all of those, so a port that is down when the SDK
#     exits would otherwise stay disabled.)
#  2b. the copper MACs follow the SerDes speed (10/100/1000) in hardware.
#  3. the three scanner words that step 2 cleared are written back, every port goes into EPC_LINK_BMAP.
#  4. bcm.user exits.
# Boot with nfx.sdk=keep to keep the SDK shell (cmd.in / live.log) for debugging; step 1 still runs.
W=/run/bcm
log() { echo "nfx-switch: $*" | tee -a /run/nfx.log > /run/nfx-console; }   # T49: console only in dev builds
n=0
sdk() {   # one SDK command, wait until it is done
  n=$((n+1)); m="NFX_DETACH_$n"; start=$(wc -l < $W/live.log)
  printf '%s\necho %s\n' "$1" "$m" >> $W/cmd.in
  i=0; while ! tail -n +$((start+1)) $W/live.log | grep -q "^$m\$"; do
    i=$((i+1)); [ $i -gt 300 ] && { log "SDK did not answer: $1"; return 1; }; sleep 0.1; done
}
B=$(sed -n 3p /sys/bus/pci/devices/0000:01:00.0/resource | cut -d' ' -f1)
mm() { a=$(printf 0x%x $((B + 0x11000 + $1))); if [ -n "$2" ]; then devmem $a 32 $2; else devmem $a 32; fi; }

sdk "linkscan SwPortBitMap=xe2,xe3 HwPortBitMap=ge,xe0,xe1" || exit 1
# SFP+ port LEDs: our LED program reads link/activity from the chip's own LED scan, so it keeps running
# after bcm.user exits (T59; source in build/openbcm/led/nfx-led.asm)
[ -f /opt/bcm/nfx-led.hex ] && { sdk "led 0 load /opt/bcm/nfx-led.hex
led 0 start" || log "LED program not loaded"; }
# 1G SFP ports ge-0/0/10/11 (T64): optical only, so their BCM54296 lanes (MDIO 0x2b/0x2c) are locked in
# fiber mode: RDB 0x021 = mode 01 (fiber to SGMII) with the MII registers mapped to the 1000BASE-X side, so
# the CMIC link scan sees the fiber link; then the fiber side is powered up with autoneg restarted.
for a in 0x2b 0x2c; do
  sdk "phy raw $a 0x1e 0x021
phy raw $a 0x1f 0x7e0b
phy raw $a 0x0 0x1340" || log "fiber mode not set on PHY $a"
done
# The board FPGA on LPC (0xfc800000) holds TX_DISABLE of all four optical cages after power-on: register 0x84
# bit 27 = ge-0/0/10, bit 31 = ge-0/0/11; register 0x88 bit 3 = xe-0/0/12, bit 7 = xe-0/0/13 (T67; 0x88 also
# drives the front LEDs, only these two bits are touched). Release all once; the FPGA keeps them released
# across hot-plug. (DACs ignore TX_DISABLE, which is why the SFP+ ports linked with a DAC before.)
F=0xfc800084
if [ "$(devmem 0xfc800000 32)" != "0xFFFFFFFF" ]; then
  devmem $F 32 $(( $(devmem $F 32) & ~0x88000000 ))
  devmem 0xfc800088 32 $(( $(devmem 0xfc800088 32) & ~0x88 ))
else
  log "board FPGA not found, SFP TX_DISABLE left as is"
fi
sleep 1
CTRL=$(mm 0x008); EN=$(mm 0x00c); SCAN=$(mm 0x03c)
if grep -q nfx.sdk=keep /proc/cmdline; then log "SDK kept (nfx.sdk=keep), hardware linkscan on"; exit 0; fi

sdk "linkscan SwPortBitMap=xe2,xe3 HwPortBitMap=none" || exit 1
# Copper ports: the MAC takes speed and duplex from the QSGMII SerDes (ENA_EXT_CONFIG), which follows the
# PHY's in-band status, so a 10/100 M link works with no SDK to reprogram the MAC (T57).
for p in 0 1 2 3 4 5 6 7 8 9 10 11; do
  sdk "modreg COMMAND_CONFIG.ge$p SW_RESET=1
modreg COMMAND_CONFIG.ge$p ENA_EXT_CONFIG=1
modreg COMMAND_CONFIG.ge$p SW_RESET=0" || exit 1
done
# CPU, ge0-ge11 (2-13), xe0/xe1 (26/27), uplinks xe2/xe3 (28/29); a down port just drops what it is sent
sdk "setreg EPC_LINK_BMAP 0x3c003ffd" || exit 1
mm 0x03c $SCAN; mm 0x00c $EN; mm 0x008 $CTRL
RSS=$(awk '/VmRSS/ {print $2}' /proc/$(pidof bcm.user)/status 2>/dev/null)
echo exit >> $W/cmd.in
i=0; while pidof bcm.user > /dev/null; do i=$((i+1)); [ $i -gt 100 ] && { log "bcm.user did not exit"; exit 1; }; sleep 0.1; done
echo >> $W/cmd.in          # the feeding tail -F ends on its next write
log "SDK exited (freed ${RSS:-?} kB), the chip forwards on its own; link from CMIC $(mm 0x018)"
