#!/bin/sh
# vf-up.sh: one X552 SR-IOV VF per front port (kernel option nfx.datapath=vf). Run by switch-up.sh once the
# switch is up. Each VF is meant to be passed whole to the guest (T32), like a PCIe NIC of its own:
#   - port VLAN = the front port's S-tag; the NIC recognises (TPID 0x9100), sorts and hides it on receive
#   - ixgbe.underlay_mac_vlan: the NIC never inserts it on transmit; the switch puts the VF's frames on the
#     S-VLAN by source MAC (vlan mac add, uplinks only), so guest C-tags (vif) go out untouched
#   - the host does not bind the VFs (sriov_drivers_autoprobe=0): it never sends or receives on them
# A port set "transparent" in /cfg/ports.conf (R40, T38; portmode.sh) gets no VF: its frames go through the
# host instead, between <PF>.<S-tag> and a tap for a guest virtio NIC, moved by tc (tp_up below).
# Writes /run/nfx-ports: <index> <front port> <S-tag> <PF netdev> <VF> <VF PCI address> <MAC> <vf|transparent>
# Everything lives in RAM; a reboot undoes it. See docs/hardware-notes.md, "X552 SR-IOV VFs".
# vf-up.sh redo (T139): the same again after a change of ports.conf, run by vm-up.sh (under its lock) while no guest runs. Exit 2 =
# nothing touched, the old setup still stands; 1 = failed half way (/run/vf.redo stays, the next guest start retries).
IP=/opt/vf/ip; TC=/opt/vf/tc; W=/run/bcm; UMTU=${UMTU:-9600}
. /opt/vf/portmode.sh; . /opt/bcm/sdk.sh; REDO=""; [ "$1" = redo ] && REDO=1
log() { echo "nfx-vf: $*" | tee -a /run/nfx.log > /run/nfx-console; }   # T49: console only in dev builds
nic() { for n in /sys/class/net/*; do [ "$(basename "$(readlink -f $n/device 2>/dev/null)" 2>/dev/null)" = "$1" ] && basename $n; done; }
PA=0000:03:00.0; PB=0000:03:00.1; UA=$(nic $PA); UB=$(nic $PB)
[ -n "$UA" ] && [ -n "$UB" ] && [ -x $IP ] || { log "X552 ports or $IP missing"; exit 1; }
if [ -n "$REDO" ]; then
  [ -s /run/vyos.pid ] && kill -0 $(cat /run/vyos.pid) 2>/dev/null && { log "a guest runs: ports left as they are"; exit 2; }
  pidof bcm.user > /dev/null || { log "SDK not running (nfx.sdk=exit): reboot to change the port datapath"; exit 2; }
else [ "$(cat /sys/bus/pci/devices/$PA/sriov_numvfs)" = 0 ] || { log "VFs exist already"; exit 1; }; fi

# front port -> S-tag, PF, VF index: from the port map (T21, /run/ports.map written by switch-up.sh)
MAP=$(awk '{print $1, $5, $6, $7}' /run/ports.map)
[ $(echo "$MAP" | wc -l) = 14 ] || { log "no port map in /run/ports.map"; exit 1; }
if [ -n "$REDO" ]; then   # back to a NIC without VFs, VLAN devices and taps (their tc rules go with them)
  : > /run/vf.redo; /opt/bcm/fled.sh alm ok ports   # a failure below raises it again
  while read i name stag dev vf pci mac m; do
    [ -e /sys/class/net/$dev.$stag ] && $IP link del $dev.$stag
    [ -e /sys/class/net/vp$i ] && tunctl -d vp$i > /dev/null
  done < /run/nfx-ports
  for d in $PA $PB; do echo 0 > /sys/bus/pci/devices/$d/sriov_numvfs || { log "removing VFs on $d failed"; /opt/bcm/fled.sh alm major ports; exit 1; }; done
fi

# T128: with no port on a VF the NIC can write the S-tag itself. underlay_mac_vlan=0 leaves DMATXCTL.VT at the
# underlay TPID (0x9100), so a tc 802.1Q push becomes a hardware tag: the NIC inserts it as 0x9100 and keeps TSO
# (measured: about 10 % less host CPU at 1 Gbit/s, and the uplinks need not parse 0x88a8). VF ports need
# DMATXCTL.VT = 0x8100 for the guest's own C-tags, and the register is per PF, so any VF port keeps the
# software 802.1ad tag for all transparent ports. Applied by the PF reset that sriov_numvfs below triggers.
NVF=$(echo "$MAP" | while read name stag pf vf; do port_mode $name; done | grep -c '^vf$')
if [ "$NVF" = 0 ]; then HWTAG=1; TAGP=802.1Q; echo 0 > /sys/module/ixgbe/parameters/underlay_mac_vlan
else HWTAG=0; TAGP=802.1ad; echo 1 > /sys/module/ixgbe/parameters/underlay_mac_vlan; fi
for d in $PA $PB; do
  echo 0 > /sys/bus/pci/devices/$d/sriov_drivers_autoprobe
  echo 7 > /sys/bus/pci/devices/$d/sriov_numvfs || { log "creating VFs on $d failed"; /opt/bcm/fled.sh alm major ports; exit 1; }
done
sleep 3   # the PF resets on sriov_numvfs; the KR uplinks come back within ~5 s
# guests may ask for VF promisc/allmulti (bridging, LLDP ...): ixgbe allows it only while the PF is promiscuous
for u in $UA $UB; do $IP link set $u promisc on; done

# Transparent port (T38): no bridge (a Linux bridge never forwards LACP or pause, T26), only tc:
#   wire -> guest: the NIC strips the 0x9100 S-tag and hands it over as VLAN <S-tag>, so <PF>.<S-tag> receives
#                  the port's frames; its ingress redirects every frame, untouched, to the tap
#   guest -> wire: the tap's ingress pushes the S-tag and redirects to the PF. With no VF port ($HWTAG=1) as
#                  802.1Q, which the NIC inserts as 0x9100; else as 802.1ad (0x88a8; tc cannot write 0x9100, and
#                  the uplinks accept 0x88a8 as an outer tag while a port is transparent, see below)
# Neither interface carries an address or ARP/IPv6; the host stack never sees these frames.
tp_up() {   # <index> <PF netdev> <S-tag>
  v=$2.$3; t=vp$1
  [ -e /sys/class/net/$v ] || $IP link add link $2 name $v type vlan id $3 || return 1
  [ -e /sys/class/net/$t ] || tunctl -t $t > /dev/null || return 1
  for d in $v $t; do echo 1 > /proc/sys/net/ipv6/conf/$d/disable_ipv6 2>/dev/null
    $IP link set $d mtu $UMTU arp off up && $TC qdisc replace dev $d clsact || return 1; done
  $TC filter replace dev $v ingress pref 1 matchall action mirred egress redirect dev $t &&
  $TC filter replace dev $t ingress pref 1 matchall action vlan push protocol $TAGP id $3 pipe \
    action mirred egress redirect dev $2
}

# VF MACs: the unit's own MAC block, base + index, or a per-unit hash where there is none (unitmac.sh, T131)
# nfx-ports appears complete or not at all: linkwatch.sh takes a new one over while it runs
: > /run/nfx-ports.new; : > $W/vf.cmd; i=0
[ -n "$REDO" ] && echo "vlan mac clear" > $W/vf.cmd
echo "$MAP" | while read name stag pf vf; do
  if [ $pf = A ]; then dev=$UA; pci=$PA; else dev=$UB; pci=$PB; fi
  mac=$(/opt/vf/unitmac.sh $i); m=$(port_mode $name)
  if [ $m = transparent ]; then
    # the VF stays unused, its link off; the guest NIC gets the same MAC as the VF would have had
    $IP link set $dev vf $vf state disable; tp_up $i $dev $stag || { log "transparent setup failed for $name"; /opt/bcm/fled.sh alm major ports; }
  else
    $IP link set $dev vf $vf mac $mac vlan $stag spoofchk off trust on || { log "VF setup failed for $name"; /opt/bcm/fled.sh alm major ports; }
    echo "vlan mac add MACaddress=$mac VLan=$stag Prio=0" >> $W/vf.cmd
  fi
  echo "$i $name $stag $dev $vf $(basename "$(readlink /sys/bus/pci/devices/$pci/virtfn$vf)") $mac $m" >> /run/nfx-ports.new
  i=$((i+1))
done
mv /run/nfx-ports.new /run/nfx-ports
# Uplinks xe2/xe3 (PORT table entries 28/29) take outer TPID 0x9100 only (OUTER_TPID_ENABLE bit 1; bit 0 =
# 0x8100, bit 2 = 0x88a8). With a transparent port they also take 0x88a8, so its frames from the host land on
# their S-VLAN. Cost: on VF ports a guest frame that starts with a 0x88a8 tag (guest QinQ) is then switched by
# that tag instead of the VF's MAC (hardware-notes.md, "Transparent ports").
n=$(grep -c " transparent$" /run/nfx-ports); TP=2; [ $n -gt 0 ] && [ $HWTAG = 0 ] && TP=6
for p in 28 29; do echo "modify PORT $p 1 OUTER_TPID_ENABLE=$TP" >> $W/vf.cmd; done
sdk "$(cat $W/vf.cmd)" || { log "switch not set up for the ports"; /opt/bcm/fled.sh alm major ports; [ -n "$REDO" ] && exit 1; }
if [ $n -gt 0 ] && [ $HWTAG = 1 ]; then
  log "$n ports transparent, S-tag written by the NIC (0x9100, T128); map in /run/nfx-ports"
elif [ $n -gt 0 ]; then
  log "$n port(s) transparent (virtio NIC through the host), $((14 - n)) VF(s); map in /run/nfx-ports"
else log "14 VFs ready (one per front port, not bound on the host), map in /run/nfx-ports"; fi
if [ -n "$REDO" ]; then
  # the PF resets took the uplinks down. The SDK scans only their link (sdk-detach.sh); on that change it writes
  # EPC_LINK_BMAP with only the front ports that have link then (seen: 0x30002c05), so a cable plugged in later would
  # get nothing: put it back once the uplinks are up again, with the CMIC link scanner words, as xe-speed.sh does.
  t=0; while [ "$(cat /sys/class/net/$UA/carrier /sys/class/net/$UB/carrier 2>/dev/null | tr -d '\n')" != 11 ]; do
    t=$((t+1)); [ $t -gt 30 ] && { log "uplinks did not come back"; /opt/bcm/fled.sh alm major ports; exit 1; }; sleep 1; done
  sleep 2   # the SDK sees the link within its 250 ms scan
  if [ -f $W/scan.regs ]; then . $W/scan.regs
    sdk "setreg EPC_LINK_BMAP 0x3c003ffd" || { /opt/bcm/fled.sh alm major ports; exit 1; }
    mm 0x03c $SCAN; mm 0x00c $EN; mm 0x008 $CTRL
  fi
  rm -f /run/vf.redo; log "ports set up again, both uplinks up"; exit 0
fi
# last switch command done: the SDK hands the chip to the hardware and exits (T54)
if /opt/bcm/sdk-detach.sh; then /opt/bcm/fled.sh sys ok; else /opt/bcm/fled.sh alm major; fi
# front-port link -> VF link (T50); it also keeps MST / ALM amber in step with the guest (T66)
setsid /opt/vf/linkwatch.sh > /dev/null 2>&1 < /dev/null &
# guest (R19): start it if one is installed
/opt/vm/vm-up.sh auto > /dev/null 2>&1 < /dev/null
exit 0   # a guest that did not start lights ALM itself: not a fault of the switch (T140)
