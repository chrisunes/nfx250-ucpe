#!/bin/sh
# xe-speed.sh all: check both SFP+ ports, one after the other (what linkwatch.sh runs on a cage change).
# xe-speed.sh <xe-0/0/12|xe-0/0/13> [10G|1G|1GT]: set an SFP+ port to the speed of the module in it (or the
# one given) through the idle bcm.user (T106). 10G = SFI, 1G = 1000BASE-X, 1GT = SGMII (1000BASE-T module),
# both 1G modes with CL37 autoneg (partners expect it). Only that port changes; the others keep forwarding.
# The front ports are out of the SDK's link scan (sdk-detach.sh), so the SDK takes them all as down: its port
# change rewrites EPC_LINK_BMAP to CPU + uplinks (every front port stops forwarding) and leaves the MAC in
# soft reset. Both are put back in the same SDK call, so the other ports pause only for that moment. The CMIC
# link scanner words saved by sdk-detach.sh are restored too (linkwatch.sh reads the link bitmap).
# Called by linkwatch.sh when a module is plugged in.
. /opt/bcm/sdk.sh
[ "$1" = all ] && { "$0" xe-0/0/12; "$0" xe-0/0/13; exit 0; }
case $1 in xe-0/0/12) p=xe0;; xe-0/0/13) p=xe1;; *) echo "usage: $0 xe-0/0/12|xe-0/0/13 [10G|1G|1GT]"; exit 1;; esac
s=${2:-$(/opt/menu/optics.sh speed $1)}
case $s in
  10G) c="port $p if=sfi speed=10000 an=off";;
  1G)  c="port $p if=gmii speed=1000 an=on";;
  1GT) c="port $p if=sgmii speed=1000 an=on";;
  *) echo "usage: $0 xe-0/0/12|xe-0/0/13 [10G|1G|1GT]"; exit 1;;
esac
old=$(awk -v l=$1 '$1 == l {print $2}' /run/xe-speed 2>/dev/null)
[ "$s" = "$old" ] && exit 0
pidof bcm.user > /dev/null || { log "$1: $s module, SDK not running (nfx.sdk=exit): reboot to change the speed"; exit 1; }
[ -f $W/scan.regs ] && . $W/scan.regs
sdk "$c
setreg EPC_LINK_BMAP 0x3c003ffd
setreg XLMAC_CTRL.$p 0x5003" || exit 1
[ -n "$SCAN" ] && { mm 0x03c $SCAN; mm 0x00c $EN; mm 0x008 $CTRL; }
if grep -q "^$1 " /run/xe-speed 2>/dev/null; then sed -i "s|^$1 .*|$1 $s|" /run/xe-speed; else echo "$1 $s" >> /run/xe-speed; fi
log "$1: $s module, port set to $s"
