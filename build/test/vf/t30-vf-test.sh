#!/bin/sh
# T30 / SPEC R9: does an X552 VF with an assigned VLAN (= the front port's S-tag) carry customer frames
# through untouched? Runs on the underlay. Needs /opt/test/ip (static iproute2) and /opt/test/ethraw.
#
# Topology: a patch cable between ge-0/0/2 and ge-0/0/3 (nothing else is involved, no traffic leaves the box):
#   VF A on eth1 (03:00.0), vlan 613 -> switch xe2 -> ge-0/0/2 -> cable -> ge-0/0/3 -> xe3 (S-tag 612)
#   -> eth2 (03:00.1) -> VF B, vlan 612
# Every test frame sent on VF A must arrive byte-identical on VF B.
#
#   t30-vf-test.sh check      read only: SR-IOV capability, drivers, IOMMU groups, link of ge-0/0/2/3
#   t30-vf-test.sh setup      create 1 VF per X552 port, set vlan/trust/spoofchk/MTU, bring the VFs up
#   t30-vf-test.sh run        send the frame set A->B, compare, print PASS/FAIL per frame type
#   t30-vf-test.sh teardown   remove the VFs again (sriov_numvfs=0)
# Everything lives in RAM; a reboot also undoes setup.
set -u
IP=${IP:-/opt/test/ip}; RAW=${RAW:-/opt/test/ethraw}; W=/run/t30
PF_A=0000:03:00.0; PF_B=0000:03:00.1; VLAN_A=613; VLAN_B=612; MTU=9600
MAC_A=02:4e:46:00:aa:01; MAC_B=02:4e:46:00:bb:01
nic() { for n in /sys/class/net/*; do [ "$(basename "$(readlink -f $n/device 2>/dev/null)" 2>/dev/null)" = "$1" ] && basename $n; done; }
vfnic() { basename "$(ls -d /sys/bus/pci/devices/$1/virtfn0/net/* 2>/dev/null | head -1)" 2>/dev/null; }
die() { echo "t30: $*"; exit 1; }
PA=$(nic $PF_A); PB=$(nic $PF_B); [ -n "$PA" ] && [ -n "$PB" ] || die "X552 ports not found"

case "${1:-}" in
check)
  for p in $PF_A $PF_B; do
    d=/sys/bus/pci/devices/$p
    echo "$p $(nic $p): sriov_totalvfs=$(cat $d/sriov_totalvfs) sriov_numvfs=$(cat $d/sriov_numvfs) iommu_group=$(basename "$(readlink $d/iommu_group)")"
  done
  echo "ixgbevf: $( [ -d /sys/bus/pci/drivers/ixgbevf ] && echo loaded || (grep -q ixgbevf /lib/modules/*/modules.builtin 2>/dev/null && echo builtin) || echo missing)"
  echo "vfio-pci: $( [ -d /sys/bus/pci/drivers/vfio-pci ] && echo present || echo missing)"
  echo "iommu groups: $(ls /sys/kernel/iommu_groups | wc -l)"
  [ -x $IP ] && echo "ip: $($IP -V)" || echo "ip: missing ($IP)"
  [ -x $RAW ] && echo "ethraw: present" || echo "ethraw: missing ($RAW)"
  if [ -p /run/bcm/cmd.in ] || [ -f /run/bcm/cmd.in ]; then
    n=$(wc -l < /run/bcm/live.log); echo "ps ge2,ge3" >> /run/bcm/cmd.in; sleep 2
    tail -n +$((n+1)) /run/bcm/live.log | grep -E '^ +ge[23]\(' | awk '{print "switch", $1, $2, $3}'
  fi ;;
setup)
  [ -x $IP ] || die "need $IP"
  for p in $PF_A $PF_B; do [ "$(cat /sys/bus/pci/devices/$p/sriov_numvfs)" = 0 ] || die "$p already has VFs"; done
  echo 1 > /sys/bus/pci/devices/$PF_A/sriov_numvfs; echo 1 > /sys/bus/pci/devices/$PF_B/sriov_numvfs
  sleep 3
  $IP link set $PA vf 0 mac $MAC_A vlan $VLAN_A spoofchk off trust on
  $IP link set $PB vf 0 mac $MAC_B vlan $VLAN_B spoofchk off trust on
  # ixgbe grants VF promisc (needed for multicast to reach VF B) only while the PF is promiscuous
  $IP link set $PB promisc on
  sleep 2
  VA=$(vfnic $PF_A); VB=$(vfnic $PF_B); [ -n "$VA" ] && [ -n "$VB" ] || die "VF netdevs not found (ixgbevf?)"
  # up first: ixgbevf negotiates its mailbox API with the PF (and takes the admin MAC) on open;
  # before that it rejects any MTU above 1500
  for v in $VA $VB; do $IP link set $v up; done
  sleep 3
  for v in $VA $VB; do $IP link set $v mtu $MTU || die "MTU $MTU on $v rejected"; done
  sleep 3
  $IP link show $VA | head -2; $IP link show $VB | head -2
  $IP -d link show $PA | grep -E "vf 0"; $IP -d link show $PB | grep -E "vf 0"
  echo "VF A=$VA VF B=$VB" ;;
run)
  VA=$(vfnic $PF_A); VB=$(vfnic $PF_B); [ -n "$VA" ] && [ -n "$VB" ] || die "run setup first"
  mkdir -p $W; cd $W
  hx() { echo "$1" | tr -d ':'; }
  pay() { i=0; while [ $i -lt $1 ]; do printf '%02x' $((i % 256)); i=$((i+1)); done; }
  DA=$(hx $MAC_B); SA=$(hx $MAC_A)
  echo "${DA}${SA}88b5$(pay 1500)"                                  > u1500.hex
  echo "${DA}${SA}88b5$(pay 9000)"                                  > u9000.hex
  echo "${DA}${SA}81000064""88b5$(pay 1000)"                        > ctag100.hex
  echo "${DA}${SA}88a800c8""81000064""88b5$(pay 500)"               > qinq.hex
  echo "${DA}${SA}81000064""884700001140""4500$(pay 400)"           > ctag-mpls.hex
  echo "ffffffffffff${SA}88b5$(pay 100)"                            > bcast.hex
  echo "0180c200000e${SA}88cc$(pay 100)"                            > lldp.hex
  echo "0180c2000000${SA}0026424203$(pay 35)"                       > stp.hex
  echo "0180c2000002${SA}88090101$(pay 106)"                        > lacp.hex
  echo "0180c2000003${SA}888e$(pay 60)"                             > eapol.hex
  echo "01000c cccccc${SA}0020aaaa0300000c2000$(pay 60)" | tr -d ' ' > cdp.hex
  $RAW recv $VB 25 rx.txt & RP=$!
  sleep 2
  for f in *.hex; do $RAW send $VA $f >/dev/null; sleep 1; done
  wait $RP
  pass=0; fail=0
  for f in *.hex; do
    want=$(cat $f)
    if grep -q "^$want" rx.txt; then echo "PASS ${f%.hex}"; pass=$((pass+1)); else echo "FAIL ${f%.hex}"; fail=$((fail+1)); fi
  done
  echo "t30: $pass pass, $fail fail (frames received on VF B: $(wc -l < rx.txt))" ;;
teardown)
  echo 0 > /sys/bus/pci/devices/$PF_A/sriov_numvfs; echo 0 > /sys/bus/pci/devices/$PF_B/sriov_numvfs
  [ -x $IP ] && $IP link set $PB promisc off
  echo "VFs removed (the PFs reset; KR uplinks are back within ~5 s)" ;;
*) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
