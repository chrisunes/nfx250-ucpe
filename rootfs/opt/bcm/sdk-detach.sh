#!/bin/sh
# sdk-detach.sh: hand the switch to the hardware (SPEC R3, T20/T54). Run once, after the last boot-time switch
# command (by vf-up.sh or switch-up.sh). The chip then forwards and scans links on its own; bcm.user stays
# idle (about 32 MB) only so that an SFP+ port can change speed when a module of the other class is plugged in
# (xe-speed.sh, T106). With nobody reacting to link changes, the ports must be left ready for any link state:
#  1. hardware linkscan for the front ports, so the SDK sets up the CMIC MIIM scanner (PHY address maps); the
#     CMIC then keeps the link bitmap CMIC_MIIM_LINK_STATUS_0 (BAR2 + 0x11018) current by itself.
#     Then the SFP+ LED program, the 1G SFP ports locked in fiber mode, and their SFP transmitters enabled.
#  2. the front ports taken out of linkscan: the SDK then treats them as link-forced and enables MAC, MMU
#     port and FIFOs. (Its link-down handling disables all of those, so a port that is down when the SDK
#     exits would otherwise stay disabled.)
#  2b. the copper MACs follow the SerDes speed (10/100/1000) in hardware.
#  3. the three scanner words that step 2 cleared are written back, every port goes into EPC_LINK_BMAP.
#  4. the scanner words are kept in /run/bcm/scan.regs (xe-speed.sh puts them back after a port change).
#     bcm.user stays; with nfx.sdk=exit it exits as before T106 (no hot-swap speed change then).
# Boot with nfx.sdk=keep to stop after step 1 (SDK link scan stays in charge, for debugging).
. /opt/bcm/sdk.sh

sdk "linkscan SwPortBitMap=xe2,xe3 HwPortBitMap=ge,xe0,xe1" || exit 1
# SFP+ port LEDs: our LED program reads link/activity from the chip's own LED scan, so it keeps running
# after bcm.user exits (T59; source in build/buildroot-ext/package/openbcm/nfx-led.asm)
[ -f /opt/bcm/nfx-led.hex ] && { sdk "led 0 load /opt/bcm/nfx-led.hex
led 0 start" || log "LED program not loaded"; /opt/bcm/pled.sh init; }   # its view bytes: default (T118)
# 1G SFP ports ge-0/0/10/11 (T64): optical only, so their BCM54296 lanes (MDIO 0x2b/0x2c) are locked in
# fiber mode: RDB 0x021 = mode 01 (fiber to SGMII) with the MII registers mapped to the 1000BASE-X side, so
# the CMIC link scan sees the fiber link; then the fiber side is powered up with autoneg restarted.
# Front LEDs of these two ports are the PHY's LED1 (left) and LED2 (right) (T109; LED3 is wired to the
# module's RX_LOS line): LED1 keeps link/speed, LED2 is set to activity (RDB 0x01d = 0x3430: LED2 = 0x3), like
# the right LED on the copper ports.
for a in 0x2b 0x2c; do
  sdk "phy raw $a 0x1e 0x021
phy raw $a 0x1f 0x7e0b
phy raw $a 0x0 0x1340
phy raw $a 0x1e 0x01d
phy raw $a 0x1f 0x3430" || log "fiber mode not set on PHY $a"
done
# ge-0/0/8/9 (copper lanes of the same BCM54296, MDIO 0x29/0x2a) are wired the other way round: LED2 = left,
# LED1 = right (T65). Left = link/speed (LED2 = LINKSPD[1]), right = activity (LED1 = 0x3), as on ge-0/0/0..7.
for a in 0x29 0x2a; do
  sdk "phy raw $a 0x1e 0x01d
phy raw $a 0x1f 0x3403" || log "LED selectors not set on PHY $a"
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
echo "CTRL=$CTRL EN=$EN SCAN=$SCAN" > $W/scan.regs
RSS=$(awk '/VmRSS/ {print $2}' /proc/$(pidof bcm.user)/status 2>/dev/null)
if ! grep -q nfx.sdk=exit /proc/cmdline; then
  : > $W/live.log
  log "switch handed to the hardware; SDK idle (${RSS:-?} kB) for SFP+ speed changes; link from CMIC $(mm 0x018)"
  exit 0
fi
echo exit >> $W/cmd.in
i=0; while pidof bcm.user > /dev/null; do i=$((i+1)); [ $i -gt 100 ] && { log "bcm.user did not exit"; exit 1; }; sleep 0.1; done
echo >> $W/cmd.in          # the feeding tail -F ends on its next write
log "SDK exited (freed ${RSS:-?} kB), the chip forwards on its own; link from CMIC $(mm 0x018)"
