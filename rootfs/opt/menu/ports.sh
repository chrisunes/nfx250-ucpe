#!/bin/sh
# ports.sh: read-only port status for the console menu (R16 item 2): the NICs the underlay needs, then link
# and speed of every front port from the switch, with the guest NIC that carries it. Optics/DOM: later task.
W=/run/bcm
pci() { for d in /sys/bus/pci/devices/*; do [ "$(cat $d/vendor) $(cat $d/device)" = "$1" ] && echo ${d##*/}; done; }
SW=$(pci "0x14e4 0xb063" | head -1); NIC=$(pci "0x8086 0x15ab")
echo "Switch BCM56063: ${SW:-not found}    10G NICs X552: $(echo $NIC | wc -w) ($(echo $NIC))"
echo "Datapath: $(grep -q nfx.datapath=vf /proc/cmdline && echo 'SR-IOV VF per port' || echo 'bridge per port')"
[ -e $W/cmd.in ] || { echo "switch not running: no port status"; exit 0; }

m="MENU_$$_$(cut -d' ' -f1 /proc/uptime)"; start=$(wc -l < $W/live.log)
printf 'ps\necho %s\n' "$m" >> $W/cmd.in
t=0; while ! tail -n +$((start+1)) $W/live.log | grep -q "$m\$"; do
  t=$((t+1)); [ $t -gt 50 ] && { echo "switch did not answer, try again"; exit 0; }; sleep 0.1; done
echo
printf '  %-10s %-5s %-6s %s\n' Port Link Speed "Guest NIC"
tail -n +$((start+1)) $W/live.log | awk '
  $1 ~ /^(ge|xe)[0-9]+\(/ { n=$1; sub(/\(.*/, "", n)
    if (n ~ /^ge/) { i=substr(n,3)+0; p="ge-0/0/" i; g=i+1 }
    else if (n=="xe0") { p="xe-0/0/12"; g=13 } else if (n=="xe1") { p="xe-0/0/13"; g=14 } else next
    if (seen[p]++) next        # linkwatch.sh polls the same channel: its answer may land in our window
    printf "  %-10s %-5s %-6s eth%d\n", p, ($3=="up" ? "up" : "down"), ($3=="up" ? $4 : "-"), g }' \
  | sort -t/ -k3 -n
echo; echo "Optics (SFP/DOM): not read yet (optics agent, later task)."
