#!/bin/sh
# linkwatch.sh: mirror each front port's link onto its VF (T50), so the guest NIC goes down when the cable
# is pulled, as a PCIe NIC would. Started by vf-up.sh. Polls the switch once a second (bcm.user prints no
# link events); ixgbe offers VF link state "disable" and "auto" (= follow the uplink, which is up).
# Each change resets the VF in the guest (ixgbevf re-inits, ~1 s), as a link flap does on real hardware.
# Also keeps the bcm.user channel small: cmd.in is rotated (switch-up.sh follows it with tail -F) and
# live.log is truncated (opened O_APPEND) whenever it passes 512 kB.
IP=/opt/vf/ip; W=/run/bcm; N=0
log() { echo "nfx-link: $*" > /dev/console; }
# BCM port name per front port: ge-0/0/N -> geN, xe-0/0/12 -> xe0, xe-0/0/13 -> xe1
bcmname() { case $1 in ge-0/0/*) echo ge${1#ge-0/0/};; xe-0/0/12) echo xe0;; xe-0/0/13) echo xe1;; esac; }
PORTS=""; while read i name stag dev vf pci mac; do PORTS="$PORTS $(bcmname $name):$dev:$vf"; done < /run/nfx-ports
LIST=$(for p in $PORTS; do printf '%s,' ${p%%:*}; done); LIST=${LIST%,}
mkdir -p /run/linkwatch
while :; do
  N=$((N+1)); m="LW_$N"; start=$(wc -l < $W/live.log)
  printf 'ps %s\necho %s\n' "$LIST" "$m" >> $W/cmd.in
  t=0; while ! tail -n +$((start+1)) $W/live.log | grep -q "^$m\$\|[^_]$m\$"; do
    t=$((t+1)); [ $t -gt 30 ] && break; sleep 0.1; done
  tail -n +$((start+1)) $W/live.log | awk '$1 ~ /^(ge|xe)[0-9]+\(/ { sub(/\(.*/, "", $1); print $1, $3 }' > /run/linkwatch/now
  for p in $PORTS; do
    b=${p%%:*}; r=${p#*:}; dev=${r%:*}; vf=${r#*:}
    # first answer only: another user of the channel (the console menu's port status) may add a second one
    s=$(awk -v b=$b '$1==b {print ($2=="up") ? "up" : "down"; exit}' /run/linkwatch/now)
    [ -n "$s" ] || continue
    old=$(cat /run/linkwatch/$b 2>/dev/null)
    [ "$s" = "$old" ] && continue
    if [ -z "$old" ] && [ $s = up ]; then echo up > /run/linkwatch/$b; continue; fi   # VFs start in "auto"
    if [ $s = up ]; then $IP link set $dev vf $vf state auto; else $IP link set $dev vf $vf state disable; fi
    echo $s > /run/linkwatch/$b; log "$b $s -> $dev vf $vf"
  done
  if [ $(wc -c < $W/live.log) -gt ${LW_MAX:-524288} ]; then
    mv $W/cmd.in $W/cmd.old; : > $W/cmd.in; : > $W/live.log; sleep 2; rm -f $W/cmd.old   # tail -F picks up the new file
  fi
  sleep 1
done
