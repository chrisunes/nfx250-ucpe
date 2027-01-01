#!/bin/sh
# unitmac.sh [<index>]: the guest's locally administered MACs, unique per unit (T130).
#   02:4e:<3 bytes of a hash of the DMI UUID and serial>:<index>
# No NIC on this board carries a programmed MAC under Linux (the vendor stack keeps them elsewhere), so the
# unit's identity comes from DMI; the hash keeps the serial itself out of every frame. Indexes in use:
#   0x00..0x0d  front ports in guest order (a port's VF, or its virtio NIC when transparent or bridged)
#   0x20        the guest's mgmt NIC (eth14)
# With no index: the 5-byte prefix. Same value at every boot; the same on every unit only when DMI is empty.
H=$(cat /sys/class/dmi/id/product_uuid /sys/class/dmi/id/product_serial 2>/dev/null | md5sum)
P=02:4e:$(echo $H | cut -c1-2):$(echo $H | cut -c3-4):$(echo $H | cut -c5-6)
if [ -n "${1:-}" ]; then printf '%s:%02x\n' $P $(( $1 )); else echo $P; fi
