#!/bin/sh
# mgmt.sh: the underlay's own address on the mgmt port, only while something needs it (R20, T40, T125).
# While nothing holds it the underlay has no address there: no ARP, no DHCP, nothing sent from the port.
#   mgmt.sh up <who>       take the address for <who> (download, upgrade, ssh); the first holder brings it up
#   mgmt.sh down <who>     give it back; the last one out removes the address, its default route and DNS servers
#   mgmt.sh status         mode, address and holders, one line
#   mgmt.sh set dhcp       \  store the mode in /cfg/mgmt.conf (Admin -> n); used the next time the address
#   mgmt.sh set static <a.b.c.d/len> [<gateway>|-] [<dns> ...]  /  is taken. Refuses bad values (exit 1).
# DHCP (the default) runs busybox udhcpc only while the address is held: it renews the lease and releases it
# when the address is given back. A dev build's fixed address (nfx.dev.mgmt) is not touched.
# udhcpc calls this script with bound/renew/deconfig/leasefail/nak and $interface $ip $mask $router $dns set.
CONF=/cfg/mgmt.conf; S=/run/mgmt-addr; H=/run/mgmt.holders; P=/run/udhcpc.pid; L=/run/mgmt.lock
log() { echo "nfx-mgmt: $*" | tee -a /run/nfx.log > /run/nfx-console; echo "nfx-mgmt: $*"; }
ipok() { echo "$1" | awk -F. 'NF != 4 {exit 1} {for (i = 1; i <= 4; i++) if ($i !~ /^[0-9]+$/ || $i > 255) exit 1}'; }
cidrok() { ipok "${1%/*}" && case ${1#*/} in "$1"|""|*[!0-9]*) false;; *) [ ${1#*/} -ge 1 ] && [ ${1#*/} -le 32 ];; esac; }
cf() { sed -n "s/^$1=\([0-9./ a-z]*\)$/\1/p" $CONF 2>/dev/null | tail -1; }   # read, never sourced
lock() { i=0; until mkdir $L 2>/dev/null; do i=$((i+1)); [ $i -gt 100 ] && rm -rf $L; sleep 0.1; done; }
unlock() { rmdir $L 2>/dev/null; }
dns() { : > /run/resolv.conf; for d in "$@"; do echo "nameserver $d" >> /run/resolv.conf; done; }
drop() {   # remove the address in $S, its default route and the DNS servers
  [ -s $S ] || return 0; read a r < $S
  [ -n "$r" ] && ip route del default via $r dev mgmt 2>/dev/null
  ip addr del $a dev mgmt 2>/dev/null; rm -f $S /run/resolv.conf; }

case $1 in
  up)
    who=${2:-download}; lock
    grep -qx "$who" $H 2>/dev/null || echo "$who" >> $H
    [ -s $S ] && { unlock; exit 0; }
    if [ ! -e /sys/class/net/mgmt ]; then log "no mgmt port"; sed -i "/^$who\$/d" $H; unlock; exit 1; fi
    if [ "$(cf MGMT_MODE)" = static ]; then
      a=$(cf MGMT_ADDR); g=$(cf MGMT_GW); d=$(cf MGMT_DNS)
      if cidrok "$a" && ip addr add $a dev mgmt; then
        [ -n "$g" ] && ip route replace default via $g dev mgmt; dns $d; echo "$a $g" > $S
        log "mgmt address $a (static) for $who"
      fi
    else
      udhcpc -i mgmt -n -R -p $P -t 4 -T 3 -s /opt/vm/mgmt.sh > /run/udhcpc.log 2>&1
      [ -s $S ] && log "mgmt address $(cut -d' ' -f1 $S) (DHCP) for $who"
    fi
    if [ -s $S ]; then unlock; exit 0; fi
    log "no mgmt address (mode $(cf MGMT_MODE | grep . || echo dhcp)): $who has no network"
    sed -i "/^$who\$/d" $H; unlock; exit 1;;
  down)
    who=${2:-download}; lock
    [ -e $H ] && sed -i "/^$who\$/d" $H
    if [ -s $H ]; then unlock; exit 0; fi
    rm -f $H; a=""; [ -s $S ] && a=$(cut -d' ' -f1 $S)   # udhcpc's deconfig may drop it first
    [ -s $P ] && kill $(cat $P) 2>/dev/null && { i=0; while [ -e /proc/$(cat $P 2>/dev/null) ] && [ $i -lt 30 ]; do sleep 0.1; i=$((i+1)); done; }
    rm -f $P
    drop; [ -n "$a" ] && log "mgmt address $a removed: the underlay is off the mgmt LAN again"
    unlock;;
  status)
    m=$(cf MGMT_MODE); m=${m:-dhcp}; [ $m = static ] && m="static $(cf MGMT_ADDR)"
    echo "mode $m; address $( [ -s $S ] && cut -d' ' -f1 $S || echo none); held by: $( [ -s $H ] && tr '\n' ' ' < $H || echo nobody)";;
  set)
    [ -d /cfg ] || { echo "no /cfg: cannot store the setting"; exit 1; }
    case $2 in
      dhcp) printf 'MGMT_MODE=dhcp\n' > $CONF.new;;
      static)
        a=${3:-}; cidrok "$a" || { echo "address: a.b.c.d/len, e.g. 192.0.2.10/24"; exit 1; }
        g=${4:-}; [ "$g" = - ] && g=""; [ -z "$g" ] || ipok "$g" || { echo "gateway: a.b.c.d or empty"; exit 1; }
        if [ $# -ge 4 ]; then shift 4; else shift $#; fi
        [ $# -le 3 ] || { echo "at most 3 DNS servers"; exit 1; }
        for d in "$@"; do ipok "$d" || { echo "DNS server: a.b.c.d"; exit 1; }; done
        printf 'MGMT_MODE=static\nMGMT_ADDR=%s\nMGMT_GW=%s\nMGMT_DNS=%s\n' "$a" "$g" "$*" > $CONF.new;;
      *) echo "usage: mgmt.sh set dhcp | set static <a.b.c.d/len> [<gateway>|-] [<dns> ...]"; exit 1;;
    esac
    mv $CONF.new $CONF && sync;;
  bound|renew)
    [ -s $S ] && [ "$(cut -d' ' -f1 $S)" != "$ip/${mask:-24}" ] && drop
    [ -s $S ] || ip addr add $ip/${mask:-24} dev $interface || exit 1
    r=""; [ -n "${router:-}" ] && r=${router%% *} && ip route replace default via $r dev $interface
    dns ${dns:-}; echo "$ip/${mask:-24} $r" > $S;;
  deconfig|leasefail|nak) [ "$1" = deconfig ] && drop; :;;
  *) echo "usage: mgmt.sh up|down <who> | status | set ..."; exit 1;;
esac
