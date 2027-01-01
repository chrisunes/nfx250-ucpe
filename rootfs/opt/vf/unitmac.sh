#!/bin/sh
# unitmac.sh <index>: a MAC of this unit for <index> (T130, T131).
# The unit's own MAC block: the board ID EEPROM holds a base MAC (the one on the chassis label) at byte 56 and,
# in bytes 54-55, a count (hardware-notes.md, "Unit MAC block"). It is read twice, from the LPC FPGA's copy of
# the EEPROM (memory 0xfc800100 + byte) and from the EEPROM itself (I2C bus 0, 0x59, SMBus byte reads), and used
# only when both agree, the MAC is unicast and <index> is inside the block: then the MAC is base + <index>.
# Otherwise (another board, QEMU) it is locally administered, unique per unit from DMI as before T131:
#   02:4e:<3 bytes of md5(DMI UUID and serial)>:<index>
# Indexes in use:  0x00..0x0d front ports in guest order (a port's VF, or its virtio NIC when transparent or
#                  bridged) | 0x20 the guest's mgmt NIC (eth14) | 0x30 the underlay's own mgmt port (I210)
# unitmac.sh source   prints "block <count>" or "hash": which of the two is in use. The result is cached in /run.
C=/run/unitmac.base
probe() {
  f=""; e=""; i=54
  while [ $i -lt 62 ]; do
    f=$f$(printf %02x $(devmem $((0xfc800100 + i)) 8 2>/dev/null || echo 0))
    e=$e$(i2cget -y 0 0x59 $(printf 0x%02x $i) b 2>/dev/null | sed 's/^0x//')   # busybox i2cget: numbers are hex
    i=$((i+1)); done
  cnt=$((0x${f%????????????})); mac=${f#????}
  H=$(cat /sys/class/dmi/id/product_uuid /sys/class/dmi/id/product_serial 2>/dev/null | md5sum); h=024e$(echo $H | cut -c1-6)
  if [ "$f" = "$e" ] && [ ${#f} = 16 ] && [ $cnt -gt 0 ] && [ $cnt -le 4096 ] && [ $(( 0x${mac%??????????} & 1 )) = 0 ] \
     && [ "$mac" != 000000000000 ] && [ "$mac" != ffffffffffff ]; then echo "block $cnt $mac $h"
  else echo "hash 0 - $h"; fi; }
if [ ! -s $C ]; then probe > $C.new && mv $C.new $C; fi
read kind cnt base hp < $C
case ${1:-} in
  source) [ $kind = block ] && echo "block $cnt" || echo hash; exit 0;;
  "") echo "usage: unitmac.sh <index> | source"; exit 1;;
esac
n=$(( $1 )); [ $n -ge 0 ] && [ $n -le 255 ] || { echo "index 0..255"; exit 1; }
if [ $kind = block ] && [ $n -lt $cnt ]; then v=$(printf %012x $(( 0x$base + n )))
else v=${hp}$(printf %02x $n); fi
echo $v | sed 's/\(..\)\(..\)\(..\)\(..\)\(..\)\(..\)/\1:\2:\3:\4:\5:\6/'
