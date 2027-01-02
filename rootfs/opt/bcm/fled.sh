#!/bin/sh
# fled.sh: front-panel SYS / ALM / MST LEDs (T66) and the SPD / DX / EN lamps, bits of the board FPGA register
# 0x88 (hardware-notes.md):
#   SYS bit 16 green, 17 green blinking; ALM 18 red, 19 amber; MST 20 green, 21 green blinking.
#   Bits 0-7 (SFP+ cage status, TX_DISABLE) are left as they are.
#   fled.sh lamp 0-3         SPD / DX / EN lamp (bits 8 / 9 / 10) for the port LED view of pled.sh (T118)
#   fled.sh sys boot|ok      blinking while the underlay boots, steady once the switch and the ports are up
#   fled.sh alm major [<what>]   red: <what> failed: switch (the default), ports (their setup) or guest (its start)
#   fled.sh alm ok <what>        that fault is gone. A running guest takes back "guest" only (T140); a switch or
#                            port fault stays red until whoever set it up again says ok, or a reboot
#   fled.sh guest [boot|up|none]   MST and ALM amber from the guest (T145): no guest = MST off, ALM amber; it boots
#                            (from the start of vm-up.sh until its driver is up, linkwatch.sh) = MST blinking, ALM
#                            amber; up = MST green, ALM off (MST blinks on while the installer ISO is attached).
#                            Without a word: set the lamps again for what is known
# No board FPGA (no BCM56063 at 01:00.0, e.g. QEMU): does nothing.
[ "$(cat /sys/bus/pci/devices/0000:01:00.0/device 2>/dev/null)" = 0xb063 ] || exit 0
F=0xfc800088
set88() {   # <bits to clear> <bits to set>, under a lock (several scripts may call at once)
  ( flock -x 9; o=$(devmem $F 32); devmem $F 32 $(( (o & ~$1) | $2 )) ) 9> /run/fled.lock
}
alm() {   # red if a major fault was seen, else amber if no guest runs or it boots, else off
  if ls /run/fled.major.* > /dev/null 2>&1; then set88 0xc0000 0x40000
  elif [ -e /run/fled.noguest ] || [ -e /run/fled.boot ]; then set88 0xc0000 0x80000
  else set88 0xc0000 0; fi
}
case "$1 $2" in
  "sys boot") set88 0x30000 0x20000;;
  "sys ok")   set88 0x30000 0x10000;;
  "alm major") : > /run/fled.major.${3:-switch}; alm;;
  "alm ok") rm -f /run/fled.major.$3; alm;;
  "guest "|"guest boot"|"guest up"|"guest none")
    case $2 in boot) [ -s /run/fled.boot ] || cut -d. -f1 /proc/uptime > /run/fled.boot;; up|none) rm -f /run/fled.boot;; esac
    p=$(cat /run/vyos.pid 2>/dev/null)
    if [ -n "$p" ] && kill -0 $p 2>/dev/null; then rm -f /run/fled.noguest /run/fled.major.guest
      if [ -e /run/fled.boot ] || tr '\0' ' ' < /proc/$p/cmdline | grep -q media=cdrom; then set88 0x300000 0x200000; else set88 0x300000 0x100000; fi
    elif [ -e /run/fled.boot ] && kill -0 $(cat /run/vm-up.pid 2>/dev/null) 2>/dev/null; then set88 0x300000 0x200000   # vm-up.sh is at it
    else rm -f /run/fled.boot; : > /run/fled.noguest; set88 0x300000 0; fi
    alm;;
  "lamp 0") set88 0x700 0;;
  "lamp 1"|"lamp 2"|"lamp 3") set88 0x700 $(( 0x80 << $2 ));;   # SPD / DX / EN = bit 8 / 9 / 10 (T118)
  *) echo "usage: fled.sh sys boot|ok | alm major|ok [switch|ports|guest] | guest [boot|up|none] | lamp 0-3"; exit 1;;
esac
