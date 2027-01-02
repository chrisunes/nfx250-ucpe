#!/bin/sh
# pled.sh: what the front port LEDs show (T118), stepped by the front mode button (linkwatch.sh runs `next`
# on a press, T120) or chosen by hand (`pled.sh 1-3`). linkwatch.sh runs `tick` once a second.
# The SPD / DX / EN lamp (FPGA 0x88 bits 8/9/10) shows the view; no lamp = default.
#   0 default  left = link speed on copper ports ge-0/0/0..9 (steady = 1000, blinking = 100, off = 10 or no
#              link; T111), link on the 1G SFP ports; right = activity
#   1 SPD      copper: both on = 1000, left only = 100, right only = 10 (PHY LINKSPD[2] left, LINKSPD[1]
#              right; the PHY signals are low = on: 00 = 1000, 01 = 100, 10 = 10); SFP/SFP+: both on = 1G / 10G,
#              left only = 1G on an SFP+ port
#   2 DX       left = full duplex, right off
#   3 EN       left = port is transparent (R40), right off (VF port: dark)
#   pled.sh next | <0-3> | tick | link | init
#     next view / set one / back to 0 when the last change is 60 s old / re-read the copper ports' speed (run
#     by linkwatch.sh when one of them goes up or down) / view 0 written in full (at boot, once the LED
#     program is loaded: its data RAM bytes start undefined)
# T111: a PHY LED selector code encodes speed, not link (LINKSPD[1] is dark at 100 Mb/s), so the copper left
# LED of view 0 is set per port from the PHY aux status summary (RDB 0x009: bit 2 link, bits 8-10 speed):
# F (on) at 1000, A (multicolor 1, set to "alternate" = blinking through RDB 0x034 at init) at 100, E (off).
# Copper and 1G SFP LEDs are PHY LED selectors (RDB 0x01d = 0x34 LED2 LED1, 0x01e = 0x38 LED4 LED3; codes
# 0 LINKSPD[1], 1 LINKSPD[2], 3 activity, 4 full duplex, E off, F on), set through the idle SDK (T106); SFP+
# LEDs are the LED program's view byte (nfx-led.asm). Never touch 0x01e of MDIO 0x2b/0x2c: LED3 there is the
# module's RX_LOS line (T64). Without the SDK (nfx.sdk=exit) only the SFP+ LEDs and the lamp change.
V=/run/pled.view; SP=/run/pled.spd
. /opt/bcm/sdk.sh
# MDIO address of ge-0/0/N: BCM54282 0x00-0x07, BCM54296 lanes 0x29-0x2c
addr() { if [ $1 -lt 8 ]; then printf 0x%02x $1; else printf 0x%02x $((0x29 + $1 - 8)); fi; }
# spd: one left-LED code per copper port 0..9 into $SP (kept as it was if the SDK gives no full answer), and the
# speed and duplex of those with link into /run/port-speed for the guest and the menu (T136, portspeed.sh)
spd() {
  rm -f /run/port-speed
  c=""; for N in 0 1 2 3 4 5 6 7 8 9; do c="$c
phy raw $(addr $N) 0x1e 0x009
phy raw $(addr $N) 0x1f"; done
  s=$(wc -l < $W/live.log); sdk "${c#?}" || return 0
  r=$(tail -n +$((s + 1)) $W/live.log | grep -a -o '0x1f: 0x[0-9a-f]*' | cut -d' ' -f2)
  [ $(echo "$r" | wc -w) = 10 ] || return 0
  for v in $r; do if [ $(( (v >> 2) & 1 )) = 0 ]; then echo E; else case $(( (v >> 8) & 7 )) in 6|7) echo F;; 3|4|5) echo A;; *) echo E;; esac; fi; done > $SP
  N=0; for v in $r; do [ $(( (v >> 2) & 1 )) = 1 ] && case $(( (v >> 8) & 7 )) in
      7) echo "ge-0/0/$N 1000 full";; 6) echo "ge-0/0/$N 1000 half";; 5) echo "ge-0/0/$N 100 full";;
      3|4) echo "ge-0/0/$N 100 half";; 2) echo "ge-0/0/$N 10 full";; 1) echo "ge-0/0/$N 10 half";; esac
    N=$((N + 1)); done > /run/port-speed.new; mv /run/port-speed.new /run/port-speed
}
A=$1; cur=$(cat $V 2>/dev/null); cur=${cur:-0}
case $A in
  next) n=$(( (cur + 1) % 4 ));;
  tick) [ $cur = 0 ] && exit 0; [ $(( $(date +%s) - $(stat -c %Y $V) )) -lt 60 ] && exit 0; n=0;;
  link) pidof bcm.user > /dev/null || exit 0; spd; [ $cur = 0 ] || exit 0; n=0; cur=-1;;
  init) n=0; cur=-1
    if pidof bcm.user > /dev/null; then c=""; for N in 0 1 2 3 4 5 6 7 8 9; do c="$c
phy raw $(addr $N) 0x1e 0x034
phy raw $(addr $N) 0x1f 0x0006"; done; sdk "${c#?}"; spd; fi;;
  [0-3]) n=$A;;
  *) echo "usage: pled.sh next | 0-3 | tick | link | init"; exit 1;;
esac
[ $n = $cur ] && exit 0
tp() { awk -v p=$1 '$2 == p && $8 == "transparent" {f = 1} END {exit !f}' /run/nfx-ports 2>/dev/null; }
# view 0 left code of ge-0/0/N: by speed on copper (T111), LINKSPD[1] (= link at 1G) on the SFP lanes
lc() { if [ $1 -lt 10 ]; then x=$(sed -n "$(($1 + 1))p" $SP 2>/dev/null); echo ${x:-0}; else echo 0; fi; }
# selectors per view: <left code> <right code>; EN lights the left LED only on a transparent port
sel() { case $n in 0) echo "$(lc $2) 3";; 1) echo "1 0";; 2) echo "4 E";; 3) if tp $1; then echo "F E"; else echo "E E"; fi;; esac; }
cmds=""
for N in 0 1 2 3 4 5 6 7 8 9 10 11; do
  set -- $(sel ge-0/0/$N $N); L=$1; R=$2
  if [ $N -lt 8 ]; then   # BCM54282: left = LED1, right = LED3 (LED2 = LINKSPD[2], LED4 = interrupt as the SDK left them)
    a=$(printf 0x%02x $N); cmds="$cmds
phy raw $a 0x1e 0x01d
phy raw $a 0x1f 0x341$L
phy raw $a 0x1e 0x01e
phy raw $a 0x1f 0x386$R"
  elif [ $N -lt 10 ]; then   # BCM54296 copper lanes: left = LED2, right = LED1
    a=$(printf 0x%02x $((0x29 + N - 8))); cmds="$cmds
phy raw $a 0x1e 0x01d
phy raw $a 0x1f 0x34$L$R"
  else                       # BCM54296 fiber lanes: left = LED1, right = LED2
    a=$(printf 0x%02x $((0x29 + N - 8))); cmds="$cmds
phy raw $a 0x1e 0x01d
phy raw $a 0x1f 0x34$R$L"
  fi
done
pidof bcm.user > /dev/null && { sdk "${cmds#?}" || log "port LED view $n: PHY selectors not set"; }
# SFP+: flags (bit 0 = 10G now, bit 1 = transparent) and the view, in the LED program's data RAM
ram() { devmem $(printf 0x%x $((B + 0x20400 + 4 * $1))) 32 $2; }
for x in "xe-0/0/12 0xF1" "xe-0/0/13 0xF2"; do set -- $x
  f=0; grep -q "^$1 10G" /run/xe-speed 2>/dev/null && f=1; tp $1 && f=$((f | 2)); ram $2 $f; done
ram 0xF0 $n
/opt/bcm/fled.sh lamp $n
# the view file's time is the last change: tick goes back to 0 sixty seconds later
if [ $n = 0 ]; then rm -f $V; else echo $n > $V; fi
[ $A = init ] || [ $A = link ] || log "port LED view $n ($(echo default SPD DX EN | cut -d' ' -f$((n + 1))))"
