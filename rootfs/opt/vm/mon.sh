#!/bin/sh
# mon.sh <command>: send one command to the guest's QEMU monitor (the FIFOs made by vm-up.sh) and print the
# reply. Fails at once when no guest runs. Used for the link of transparent ports (T108: set_link pN on|off).
[ -p /run/vyos-mon.in ] && [ -s /run/vyos.pid ] && kill -0 $(cat /run/vyos.pid) 2>/dev/null || exit 1
exec 7> /run/vyos-mon.lock; flock 7   # one caller at a time: replies must not get mixed up (T145). Not for the
# commands below: busybox timeout leaves a helper behind for up to a second, which would keep the lock
timeout 1 cat /run/vyos-mon.out > /dev/null 2>&1 7>&-   # drop anything left over
timeout 2 sh -c 'printf "%s\n" "$1" > /run/vyos-mon.in' sh "$1" 7>&- || exit 1
timeout 1 cat /run/vyos-mon.out 2>/dev/null 7>&-
exit 0
