#!/bin/sh
# dhcp.sh: the underlay's temporary address on the mgmt port, only for downloading a guest image (T40).
# In normal operation the underlay has no address there (R20); this gives it one for the download and takes
# it away again.
#   dhcp.sh on    one DHCP request on the mgmt bridge (busybox udhcpc, no daemon, no lease renewal)
#   dhcp.sh off   remove that address, its default route and its DNS servers; vm-up.sh also runs this once
#                 the guest is up. A dev build's fixed address (nfx.dev.mgmt) is left alone.
# udhcpc calls this script with bound/renew/deconfig/leasefail/nak and $interface $ip $mask $router $dns set.
S=/run/mgmt-dhcp
log() { echo "nfx-vm: $*" | tee -a /run/nfx.log > /run/nfx-console; echo "nfx-vm: $*"; }
case $1 in
  on)
    [ -e /sys/class/net/mgmt ] || { log "no mgmt port: cannot download"; exit 1; }
    [ -s $S ] && exit 0
    udhcpc -i mgmt -f -n -q -t 4 -T 3 -s /opt/vm/dhcp.sh > /run/udhcpc.log 2>&1
    [ -s $S ] && log "mgmt address for the download: $(cut -d' ' -f1 $S) (DHCP)" || { log "no DHCP answer on the mgmt port"; exit 1; };;
  off)
    [ -s $S ] || exit 0
    read a r < $S
    [ -n "$r" ] && ip route del default via $r dev mgmt 2>/dev/null
    ip addr del $a dev mgmt 2>/dev/null; rm -f $S /run/resolv.conf
    log "mgmt address $a removed: the underlay is not on the mgmt LAN again";;
  bound|renew)
    ip addr add $ip/${mask:-24} dev $interface || exit 1
    r=""; [ -n "${router:-}" ] && r=${router%% *} && ip route replace default via $r dev $interface
    : > /run/resolv.conf; for d in ${dns:-}; do echo "nameserver $d" >> /run/resolv.conf; done
    echo "$ip/${mask:-24} $r" > $S;;
  *) :;;
esac
