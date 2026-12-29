#!/bin/sh
# ports.sh: read-only port status for the console menu (R16 item 2): the NICs the underlay needs, then the
# link of every front port and the guest NIC that carries it. Link comes from the bitmap the switch's CMIC
# keeps in hardware (BAR2 + 0x11018, set up by sdk-detach.sh, T54); copper ports follow the PHY's speed in hardware
# (10/100/1000, T57; not readable without the SDK, shown as auto), the 1G SFP ports at 1G (fiber, T64), xe ports
# at 10G, or 1G when a 1G module was in at boot (T105). Then the optical modules (optics.sh, T51).
pci() { for d in /sys/bus/pci/devices/*; do [ "$(cat $d/vendor) $(cat $d/device)" = "$1" ] && echo ${d##*/}; done; }
SW=$(pci "0x14e4 0xb063" | head -1); NIC=$(pci "0x8086 0x15ab")
echo "Switch BCM56063: ${SW:-not found}    10G NICs X552: $(echo $NIC | wc -w) ($(echo $NIC))"
echo "Datapath: $(grep -q nfx.datapath=vf /proc/cmdline && echo 'SR-IOV VF per port' || echo 'bridge per port')"
[ -n "$SW" ] || exit 0
B=$(sed -n 3p /sys/bus/pci/devices/$SW/resource | cut -d' ' -f1)
SCAN=$(devmem $(printf 0x%x $((B + 0x1103c))) 32); V=$(devmem $(printf 0x%x $((B + 0x11018))) 32)
[ $(( SCAN & 0x3ffc )) = $((0x3ffc)) ] || { echo "switch link scan not running: no port status"; exit 0; }
echo
printf '  %-10s %-5s %-6s %s\n' Port Link Speed "Guest NIC"
[ -s /run/ports.map ] || { echo "no port map yet (switch not up)"; exit 0; }
i=0; while read p sdk bcm b stag up vf; do   # the port map (T21), in guest NIC order
  case $p in xe-*) sp=$(awk -v p=$p '$1 == p {sub(/T$/, "", $2); print $2}' /run/xe-speed 2>/dev/null); sp=${sp:-10G};; ge-0/0/1[01]) sp=1G;; *) sp=auto;; esac
  if [ $(( (V >> b) & 1 )) = 1 ]; then l=up; else l=down; sp=-; fi
  printf '  %-10s %-5s %-6s eth%d\n' $p $l $sp $i; i=$((i+1))
done < /run/ports.map
echo; echo "Optics (SFF-8472, read-only):"; /opt/menu/optics.sh
