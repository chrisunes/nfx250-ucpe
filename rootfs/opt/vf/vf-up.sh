#!/bin/sh
# vf-up.sh: one X552 SR-IOV VF per front port (kernel option nfx.datapath=vf). Run by switch-up.sh once the
# switch is up. Each VF is meant to be passed whole to the guest (T32), like a PCIe NIC of its own:
#   - port VLAN = the front port's S-tag; the NIC recognises (TPID 0x9100), sorts and hides it on receive
#   - ixgbe.underlay_mac_vlan: the NIC never inserts it on transmit; the switch puts the VF's frames on the
#     S-VLAN by source MAC (vlan mac add, uplinks only), so guest C-tags (vif) go out untouched
#   - the host does not bind the VFs (sriov_drivers_autoprobe=0): it never sends or receives on them
# Writes /run/nfx-ports: <index> <front port> <S-tag> <PF netdev> <VF> <VF PCI address> <MAC>
# Everything lives in RAM; a reboot undoes it. See docs/hardware-notes.md, "X552 SR-IOV VFs".
IP=/opt/vf/ip; W=/run/bcm
log() { echo "nfx-vf: $*" | tee -a /run/nfx.log > /run/nfx-console; }   # T49: console only in dev builds
nic() { for n in /sys/class/net/*; do [ "$(basename "$(readlink -f $n/device 2>/dev/null)" 2>/dev/null)" = "$1" ] && basename $n; done; }
PA=0000:03:00.0; PB=0000:03:00.1; UA=$(nic $PA); UB=$(nic $PB)
[ -n "$UA" ] && [ -n "$UB" ] && [ -x $IP ] || { log "X552 ports or $IP missing"; exit 1; }
[ "$(cat /sys/bus/pci/devices/$PA/sriov_numvfs)" = 0 ] || { log "VFs exist already"; exit 1; }

# front port -> S-tag, PF, VF index (same map as rootfs/opt/bcm/vlans.soc)
MAP="ge-0/0/0 513 A 0
ge-0/0/1 512 B 0
ge-0/0/2 613 A 1
ge-0/0/3 612 B 1
ge-0/0/4 713 A 2
ge-0/0/5 712 B 2
ge-0/0/6 813 A 3
ge-0/0/7 812 B 3
ge-0/0/8 913 A 4
ge-0/0/9 912 B 4
ge-0/0/10 1013 A 5
ge-0/0/11 1012 B 5
xe-0/0/12 1113 A 6
xe-0/0/13 1112 B 6"

echo 1 > /sys/module/ixgbe/parameters/underlay_mac_vlan
for d in $PA $PB; do
  echo 0 > /sys/bus/pci/devices/$d/sriov_drivers_autoprobe
  echo 7 > /sys/bus/pci/devices/$d/sriov_numvfs || { log "creating VFs on $d failed"; exit 1; }
done
sleep 3   # the PF resets on sriov_numvfs; the KR uplinks come back within ~5 s
# guests may ask for VF promisc/allmulti (bridging, LLDP ...): ixgbe allows it only while the PF is promiscuous
for u in $UA $UB; do $IP link set $u promisc on; done

# Locally administered VF MACs, unique per unit: 02:4e:<3 bytes of a hash of the DMI UUID>:<index>
# (no NIC on this board carries a programmed MAC under Linux; the vendor stack keeps them elsewhere)
H=$(cat /sys/class/dmi/id/product_uuid /sys/class/dmi/id/product_serial 2>/dev/null | md5sum)
B=$(echo $H | cut -c1-2):$(echo $H | cut -c3-4):$(echo $H | cut -c5-6)
: > /run/nfx-ports; i=0
echo "$MAP" | while read name stag pf vf; do
  if [ $pf = A ]; then dev=$UA; pci=$PA; else dev=$UB; pci=$PB; fi
  mac=$(printf '02:4e:%s:%02x' "$B" $i)
  $IP link set $dev vf $vf mac $mac vlan $stag spoofchk off trust on || log "VF setup failed for $name"
  echo "vlan mac add MACaddress=$mac VLan=$stag Prio=0" >> $W/cmd.in
  echo "$i $name $stag $dev $vf $(basename "$(readlink /sys/bus/pci/devices/$pci/virtfn$vf)") $mac" >> /run/nfx-ports
  i=$((i+1))
done
log "14 VFs ready (one per front port, not bound on the host), map in /run/nfx-ports"
# last switch command done: the SDK hands the chip to the hardware and exits (T54)
/opt/bcm/sdk-detach.sh
# front-port link -> VF link (T50)
setsid /opt/vf/linkwatch.sh > /dev/null 2>&1 < /dev/null &
# guest (R19): start it if one is installed
/opt/vm/vm-up.sh auto > /dev/null 2>&1 < /dev/null
