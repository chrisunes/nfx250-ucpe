#!/bin/sh
# feed.sh <qemu pid>: the read-only port/optics feed to the guest (R11b, R11c, T53), started by vm-up.sh only
# when VM_OPTICS_FEED=1 in /cfg/vm.conf. Every 10 s one frame goes to the guest's virtio-serial port
# org.nfx.ports (FIFO /run/vyos-feed.in); anything the guest writes back (/run/vyos-feed.out) is dropped.
# Frame (text, one record per line; the guest helper guest/nfx-ports reads it):
#   NFX-PORTS 1 <host unix time>
#   port <guest NIC index> <label> <up|down> <speed>      14 lines, guest NIC order (/run/ports.map)
#   a0 <label> <hex>   a2 <label> <hex>                  SFF-8472 pages of the modules present (optics.sh feed)
#   END
# A frame is built in RAM first and handed over with a timeout, so a guest that does not read never blocks
# the optics lock; a guest that starts reading late gets the frames queued in the FIFO and keeps the last.
F=/run/vyos-feed; Q=$1
log() { echo "nfx-vm: $*" | tee -a /run/nfx.log > /run/nfx-console; }
B=$(sed -n 3p /sys/bus/pci/devices/0000:01:00.0/resource | cut -d' ' -f1); REG=$(printf 0x%x $((B + 0x11018)))
( exec cat $F.out > /dev/null ) & D=$!
echo $$ > $F.pid; trap 'kill $D 2>/dev/null; rm -f /run/feed.frame $F.pid' EXIT; trap exit TERM INT
log "port/optics feed to the guest on (org.nfx.ports)"
while kill -0 $Q 2>/dev/null; do
  V=$(printf %d $(devmem $REG 32))
  { echo "NFX-PORTS 1 $(date +%s)"
    i=0; while read p sdk bcm bit stag up vf; do
      l=down; sp=-; [ $(( (V >> bit) & 1 )) = 1 ] && { l=up; case $p in xe-*) sp=$(awk -v p=$p '$1 == p {sub(/T$/, "", $2); print $2}' /run/xe-speed 2>/dev/null); sp=${sp:-10G};; ge-0/0/1[01]) sp=1G;; *) sp=auto;; esac; }
      echo "port $i $p $l $sp"; i=$((i + 1)); done < /run/ports.map
    /opt/menu/optics.sh feed
    echo END; } > /run/feed.frame
  [ -p $F.in ] || break   # the FIFO is gone: the guest was stopped or restarted
  timeout 5 sh -c "cat /run/feed.frame > $F.in" 2>/dev/null
  sleep 10
done
