#!/bin/sh
# linkwatch.sh: mirror each front port's link onto its VF (T50), so the guest NIC goes down when the cable
# is pulled, as a PCIe NIC would. Started by vf-up.sh. Reads the link bitmap that the switch's CMIC keeps
# current in hardware (CMIC_MIIM_LINK_STATUS_0, BAR2 + 0x11018, set up by sdk-detach.sh; no SDK needed, T54)
# once a second. ixgbe offers VF link state "disable" and "auto" (= follow the uplink, which is up).
# Each change resets the VF in the guest (ixgbevf re-inits, ~1 s), as a link flap does on real hardware.
# An SFP+ port running 1G (T67): the CMIC scanner reads a single 0 now and then while the link is up (the SDK
# own software link scan sees it steady), so such a port counts as down only after 3 down reads in a row.
# Transparent ports (T108) have no VF in the guest: their virtio NIC's link is set through the QEMU monitor
# (set_link pN on|off, mon.sh); vm-up.sh applies the state recorded here when the guest starts.
# Their speed and duplex follow the port too (T136). The guest reads them only when its link comes up, so they
# are set while it is down; a port whose speed changed without a link change seen here gets its link taken down
# for a moment. /run/linkwatch/spd-<index> = what the guest's NIC has now.
IP=/opt/vf/ip
log() { echo "nfx-link: $*" | tee -a /run/nfx.log > /run/nfx-console; }   # T49: console only in dev builds
B=$(sed -n 3p /sys/bus/pci/devices/0000:01:00.0/resource | cut -d' ' -f1); R=$(printf 0x%x $((B + 0x11018)))
# bit in the link bitmap per front port: the port map's linkbit column (T21)
bit() { awk -v l=$1 '$1 == l {print $4}' /run/ports.map; }
# reads needed to call a port down: 3 for an SFP+ port running 1G now (/run/xe-speed), else 1
need() { case $1 in xe-*) awk -v l=$1 '$1 == l && $2 != "10G" {print 3; f = 1} END {if (!f) print 1}' /run/xe-speed 2>/dev/null || echo 1;; *) echo 1;; esac; }
# the ports, and again when vf-up.sh has set them up anew (T139): every link state is then applied afresh
gen() { stat -c '%i %Y' /run/nfx-ports 2>/dev/null; }
ports() { NG=$(gen); PORTS=""; while read i name stag dev vf pci mac mode; do PORTS="$PORTS $name:$(bit $name):$dev:$vf:$i:$mode"; done < /run/nfx-ports; }
ports; mkdir -p /run/linkwatch; . /opt/vf/portspeed.sh
# copper link bits; co prints the copper ports that the CMIC calls up but whose speed is not known
CM=0; for p in $PORTS; do case $p in ge-0/0/[0-9]:*) b=${p#*:}; CM=$((CM | 1 << ${b%%:*}));; esac; done; CU=""
co() { for p in $PORTS; do case $p in ge-0/0/[0-9]:*) b=${p#*:}; [ $(( (v >> ${b%%:*}) & 1 )) = 1 ] \
  && ! grep -q "^${p%%:*} " /run/port-speed && echo ${p%%:*};; esac; done 2>/dev/null; }
# vlink <index> <speed> <duplex>: give the guest's NIC its speed, then link. Its link must have been down long
# enough for the guest to notice (mon.sh takes a second or more per call).
vlink() {
  o=$(/opt/vm/mon.sh "qom-set /machine/peripheral/n$1 speed $2
qom-set /machine/peripheral/n$1 duplex $3
set_link p$1 on") || return 1
  echo "$2 $3" > /run/linkwatch/spd-$1
  case $o in *Error*) log "guest NIC p$1: speed $2 $3 not taken by QEMU";; esac; return 0
}
# SFP+ module changes (T106): the board FPGA register 0x88 holds the cage status, bits 0-2 = xe-0/0/12,
# bits 4-6 = xe-0/0/13. When they change and then hold for 2 s, xe-speed.sh checks both ports, in this loop
# (no two runs at once), and sets each to the speed of the module now in it (nothing if already right).
cage() { c=$(devmem 0xfc800088 32 2>/dev/null); [ "$c" = 0xFFFFFFFF ] && c=0; echo $(( c & 0x77 )); }
C=$(cage); CN=$C; CT=0
# T47/T68: log the whole link bitmap and FPGA 0x84 / 0x88 (optics control and status, ALM LED) when one of them
# changes and the new value holds for two reads (so the single 0 reads of a 1G SFP+ port are not logged)
# (0x84 without bit 29, which pulses low for ~10 ms every couple of seconds while ge-0/0/11 holds a module; 0x88 without the lamps fled.sh sets: SPD/DX/EN 8-10, SYS/ALM/MST 16-21)
brd() { echo "$v $(printf 0x%08X $(( $(devmem 0xfc800084 32 2>/dev/null) & ~0x20000000 ))) $(printf 0x%08X $(( $(devmem 0xfc800088 32 2>/dev/null) & ~0x3f0700 )))"; }
# T66: MST / ALM amber follow the guest; fled.sh runs only when the QEMU process appears, changes or goes away
gup() { [ -s /run/vyos.pid ] && kill -0 $(cat /run/vyos.pid) 2>/dev/null && cat /run/vyos.pid || echo 0; }
# T145: is the guest up? Its mgmt NIC (always virtio) has DRIVER_OK from when the guest's driver has loaded until the guest
# resets, so a reboot from inside shows too. Nothing in the guest is needed and its console is left alone. Asked every
# 3rd round while it boots, else every 10th; in the background, because the monitor takes 2 s, one question at a time.
gpoll() {
  ( flock -n 6 || exit 0; b=$(cat /run/fled.boot 2>/dev/null)
    if [ "$G" = 0 ]; then [ -n "$b" ] && /opt/bcm/fled.sh guest; exit 0; fi   # left over from a start that was killed
    o=$(/opt/vm/mon.sh "info virtio-status /machine/peripheral/nm/virtio-backend"); [ "$(gup)" = $G ] || exit 0
    u=$(cut -d. -f1 /proc/uptime)
    case $o in
      *_S_DRIVER_OK*) [ -z "$b" ] || { /opt/bcm/fled.sh guest up; log "guest is up"; };;
      *status:*) if [ -z "$b" ]; then /opt/bcm/fled.sh guest boot; log "guest restarts"
        elif [ $((u - b)) -ge 600 ]; then echo 99999999 > /run/fled.boot; log "guest is not up after 10 minutes (no driver on its mgmt NIC): ALM stays amber"; fi;;
    esac ) 6> /run/gpoll.lock & }
Q=0; G=""; X=""; SC=""   # SC: compare the speeds of the transparent ports that are up
# T120: the front mode button is a latch, FPGA byte 0x93 bit 0: a press sets it and it stays set until
# software writes the bit to 0. btn clears it and succeeds if it was set; 0xFF = no FPGA there (QEMU).
btn() { b=$(devmem 0xfc800093 8 2>/dev/null) || return 1; [ "$b" = 0xFF ] && return 1
  [ $(( b & 1 )) = 1 ] || return 1; devmem 0xfc800093 8 $(( b & 0xFE )); }
btn   # a press from before this boot does not count
v=$(devmem $R 32); BL=$(brd); BP=$BL; log "board: link bitmap, FPGA 0x84, 0x88 = $BL"
while :; do
  [ "$(gen)" = "$NG" ] || { ports; rm -f /run/linkwatch/vf-*; SC=1; }
  k=$(cage)
  if [ $k != $CN ]; then CN=$k; CT=0
  elif [ $k != $C ]; then CT=$((CT+1))
    if [ $CT -ge 2 ]; then
      /opt/bcm/xe-speed.sh all; C=$k; CT=0
    fi
  fi
  v=$(devmem $R 32)
  g=$(gup); [ "$g" != "$G" ] && { G=$g; SC=1; /opt/bcm/fled.sh guest; }
  Q=$((Q+1)); { [ $Q -ge 10 ] || { [ $Q -ge 3 ] && [ -e /run/fled.boot ]; }; } && { Q=0; gpoll; }
  BN=$(brd); [ "$BN" != "$BL" ] && [ "$BN" = "$BP" ] && { log "board: $BL -> $BN (up $(cut -d' ' -f1 /proc/uptime) s)"; BL=$BN; }; BP=$BN
  # a copper link changed: read the speeds (and set the left LEDs, T111) before the guest hears of it. A PHY that
  # has not settled yet is read again, twice at most.
  if [ "$((v & CM))" != "$CU" ]; then CU=$((v & CM)); SC=1; n=0
    while /opt/bcm/pled.sh link; [ -e /run/port-speed ] && [ -n "$(co)" ] && [ $n -lt 2 ]; do n=$((n+1)); sleep 1; done
  fi
  x=$(cat /run/xe-speed 2>/dev/null); [ "$x" != "$X" ] && { X=$x; SC=1; }
  for p in $PORTS; do
    name=${p%%:*}; r=${p#*:}; b=${r%%:*}; r=${r#*:}; dev=${r%%:*}; r=${r#*:}; vf=${r%%:*}; r=${r#*:}; i=${r%%:*}; mode=${r#*:}
    s=down; [ $(( (v >> b) & 1 )) = 1 ] && s=up; n=1; [ $s = down ] && n=$(need $name)
    f=/run/linkwatch/vf-$dev-$vf; old=$(cat $f 2>/dev/null)
    if [ $s = down ] && [ $n -gt 1 ] && [ "$old" = up ]; then
      d=$(( $(cat $f.d 2>/dev/null || echo 0) + 1 )); echo $d > $f.d; [ $d -lt $n ] && continue
    fi
    rm -f $f.d
    [ "$s" = "$old" ] && continue
    if [ -z "$old" ] && [ $s = up ]; then echo up > $f; continue; fi   # VFs and virtio NICs start up
    if [ "$mode" = transparent ]; then
      echo $s > $f; sp=$(port_speed $name); sp=${sp:-1000 full}
      if [ $s = up ]; then vlink $i $sp; else /opt/vm/mon.sh "set_link p$i off" > /dev/null; fi \
        && log "$name $s -> guest NIC p$i link $s$([ $s = up ] && echo ", $sp")" || log "$name $s (no guest running)"
      continue
    fi
    if [ $s = up ]; then $IP link set $dev vf $vf state auto; else $IP link set $dev vf $vf state disable; fi
    echo $s > $f; log "$name $s -> $dev vf $vf"
  done
  # T136: a transparent port that stayed up at another speed than its guest NIC shows
  if [ -n "$SC" ]; then SC=""; [ "$G" = 0 ] || for p in $PORTS; do
    case $p in *:transparent) ;; *) continue;; esac
    name=${p%%:*}; r=${p#*:}; r=${r#*:}; dev=${r%%:*}; r=${r#*:}; vf=${r%%:*}; r=${r#*:}; i=${r%%:*}
    sp=$(port_speed $name); [ -n "$sp" ] && [ "$(cat /run/linkwatch/vf-$dev-$vf 2>/dev/null)" = up ] || continue
    [ "$sp" = "$(cat /run/linkwatch/spd-$i 2>/dev/null)" ] && continue
    /opt/vm/mon.sh "set_link p$i off" > /dev/null && vlink $i $sp && log "$name speed -> guest NIC p$i $sp"
  done; fi
  # T118, T120: a press of the front mode button steps to the next port LED view; a view goes back to default
  # 60 s after the last press.
  btn && /opt/bcm/pled.sh next
  [ -e /run/pled.view ] && /opt/bcm/pled.sh tick
  sleep 1
done
