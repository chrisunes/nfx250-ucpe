#!/bin/sh
# switch-up.sh: bring up the NFX250 BCM56063 switch with OpenBCM and the per-port VLAN interfaces.
# Started in the background by /init. Everything lives in RAM; a reboot undoes it.
log() { echo "nfx-switch: $*" | tee -a /run/nfx.log > /run/nfx-console; }   # T49: console only in dev builds
D=/sys/bus/pci/devices/0000:01:00.0
[ "$(cat $D/device 2>/dev/null)" = "0xb063" ] || { log "no BCM56063 at 01:00.0, skipped"; exit 0; }

insmod /opt/bcm/linux-kernel-bde.ko dmasize=16M maxpayload=128 || { log "linux-kernel-bde failed"; exit 1; }
insmod /opt/bcm/linux-user-bde.ko || { log "linux-user-bde failed"; exit 1; }
maj() { awk -v n=$1 '$2==n {print $1}' /proc/devices; }
[ -c /dev/linux-kernel-bde ] || mknod /dev/linux-kernel-bde c $(maj linux-kernel-bde) 0
[ -c /dev/linux-user-bde ] || mknod /dev/linux-user-bde c $(maj linux-user-bde) 0
chmod 600 /dev/linux-kernel-bde /dev/linux-user-bde   # root only (R25)

# bcm.user reads config.bcm and rc.soc from its working dir; further commands go into cmd.in, output into
# live.log. Once the switch is programmed sdk-detach.sh hands the chip to the hardware and leaves the SDK idle,
# for SFP+ speed changes on a module swap (T54, T106; nfx.sdk=exit ends it, nfx.sdk=keep keeps its link scan).
W=/run/bcm; mkdir -p $W; cp /opt/bcm/config.bcm /opt/bcm/*.soc $W/; : > $W/cmd.in; : > $W/live.log; cd $W
# the per-port VLAN setup comes from the port map (T21); a copy of the map in use stays in /run/ports.map
. /opt/bcm/portmap.sh; pm_vlans_soc > $W/vlans.soc; pm_lines > /run/ports.map; log "port map: $PM_FILE"
# SFP+ cages (T105): the TSC SerDes runs 10G SFI by default; a 1G module in a cage at boot gets 1000BASE-X
# (or SGMII for a 1000BASE-T module) instead. Set here for the modules present at boot; a later swap is
# handled by linkwatch.sh + xe-speed.sh (T106).
# the SDK refuses an empty script ("empty script", rc.soc stops): start with a no-op echo
echo "echo nfx: SFP+ cage speed from the module EEPROM" > $W/xespeed.soc; : > /run/xe-speed
for x in "xe-0/0/12 xe0" "xe-0/0/13 xe1"; do set -- $x; s=$(/opt/menu/optics.sh speed $1)
  case $s in 1G) echo "port $2 if=gmii speed=1000 an=on" >> $W/xespeed.soc;;
             1GT) echo "port $2 if=sgmii speed=1000 an=on" >> $W/xespeed.soc;; esac
  echo "$1 $s" >> /run/xe-speed; [ $s = 10G ] || log "$1: 1G module, port set to 1000 Mb/s"
done
setsid sh -c 'tail -F /run/bcm/cmd.in | /opt/bcm/bcm.user' >> $W/live.log 2>&1 &
i=0; while ! grep -q NFX_SWITCH_READY $W/live.log 2>/dev/null; do
  i=$((i+1)); [ $i -gt 120 ] && { log "rc.soc did not finish in 120 s, see $W/live.log"; exit 1; }; sleep 1; done
grep -i -E "error|fail" $W/live.log | head -5 | tee -a /run/nfx.log > /run/nfx-console
log "switch up after ${i}s"

# Host side: X552 ports by PCI address, one VLAN interface per front port
nic() { for n in /sys/class/net/*; do [ "$(basename $(readlink -f $n/device 2>/dev/null) 2>/dev/null)" = "$1" ] && basename $n; done; }
U1=$(nic 0000:03:00.0); U2=$(nic 0000:03:00.1)
[ -n "$U1" ] && [ -n "$U2" ] || { log "X552 ports not found"; exit 1; }
# Underlay MTU: guests may use up to UMTU (9600) on every port, e.g. for MPLS or extra VLAN tags.
# The X552 parents get their maximum (9710) so the S-tag and customer C-tags fit on top.
UMTU=${UMTU:-9600}
for u in $U1 $U2; do ip link set $u mtu 9710 2>/dev/null || ip link set $u mtu $UMTU; ip link set $u up; done
# nfx.datapath=vf: one SR-IOV VF per front port for the guest, no VLAN interfaces on the host (T31)
if grep -q nfx.datapath=vf /proc/cmdline; then exec /opt/vf/vf-up.sh; fi
while read label sdk bcm bit stag up vf; do
  if [ $up = A ]; then u=$U1; else u=$U2; fi
  vconfig add $u $stag >/dev/null && ip link set $u.$stag mtu $UMTU up
done < /run/ports.map
sleep 5
log "uplinks $U1=$(cat /sys/class/net/$U1/carrier) $U2=$(cat /sys/class/net/$U2/carrier) (1 = 10G link up); 14 VLAN interfaces made"
# the SDK hands the chip to the hardware and exits (T54)
if /opt/bcm/sdk-detach.sh; then /opt/bcm/fled.sh sys ok; else /opt/bcm/fled.sh alm major; fi
# guest (R19): start it if one is installed
/opt/vm/vm-up.sh auto > /dev/null 2>&1 < /dev/null; /opt/bcm/fled.sh guest
exit 0   # a guest that did not start lights ALM itself: not a fault of the switch (T140)
