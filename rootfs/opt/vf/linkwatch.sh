#!/bin/sh
# linkwatch.sh: mirror each front port's link onto its VF (T50), so the guest NIC goes down when the cable
# is pulled, as a PCIe NIC would. Started by vf-up.sh. Reads the link bitmap that the switch's CMIC keeps
# current in hardware (CMIC_MIIM_LINK_STATUS_0, BAR2 + 0x11018, set up by sdk-detach.sh; no SDK needed, T54)
# once a second. ixgbe offers VF link state "disable" and "auto" (= follow the uplink, which is up).
# Each change resets the VF in the guest (ixgbevf re-inits, ~1 s), as a link flap does on real hardware.
IP=/opt/vf/ip
log() { echo "nfx-link: $*" | tee -a /run/nfx.log > /run/nfx-console; }   # T49: console only in dev builds
B=$(sed -n 3p /sys/bus/pci/devices/0000:01:00.0/resource | cut -d' ' -f1); R=$(printf 0x%x $((B + 0x11018)))
# bit in the link bitmap per front port: ge-0/0/N -> N+2; the SFP+ ports as the CMIC scan map has them
bit() { case $1 in ge-0/0/*) echo $(( ${1#ge-0/0/} + 2 ));; xe-0/0/12) echo 26;; xe-0/0/13) echo 28;; esac; }
PORTS=""; while read i name stag dev vf pci mac; do PORTS="$PORTS $name:$(bit $name):$dev:$vf"; done < /run/nfx-ports
mkdir -p /run/linkwatch
while :; do
  v=$(devmem $R 32)
  for p in $PORTS; do
    name=${p%%:*}; r=${p#*:}; b=${r%%:*}; r=${r#*:}; dev=${r%:*}; vf=${r#*:}
    s=down; [ $(( (v >> b) & 1 )) = 1 ] && s=up
    f=/run/linkwatch/vf-$dev-$vf; old=$(cat $f 2>/dev/null)
    [ "$s" = "$old" ] && continue
    if [ -z "$old" ] && [ $s = up ]; then echo up > $f; continue; fi   # VFs start in "auto"
    if [ $s = up ]; then $IP link set $dev vf $vf state auto; else $IP link set $dev vf $vf state disable; fi
    echo $s > $f; log "$name $s -> $dev vf $vf"
  done
  sleep 1
done
