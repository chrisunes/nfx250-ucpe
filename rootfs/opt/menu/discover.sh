#!/bin/sh
# discover.sh: guided port discovery (R4, T22). For each front-port label in turn, the user plugs a cable into
# that port (with a live partner, or a loop to another port); the port whose link comes up is recorded. The
# result keeps each label's S-tag, uplink and VF from the built-in map and takes the switch port and link bit
# from what was seen, then is shown next to the map in use; saving writes /cfg/ports.map (used from the next
# boot). Read-only on the hardware: it only polls the CMIC link bitmap.
#   DISCOVER_LINK=<cmd>   test hook: a command printing the link bitmap (default: devmem of the CMIC register)
#   DISCOVER_OUT=<file>   where to save (default /cfg/ports.map)
#   DISCOVER_TTY=<file>   test hook: where keys are read from (default /dev/tty); DISCOVER_YES=1 saves unasked
. "${DISCOVER_PORTMAP:-/opt/bcm/portmap.sh}"   # DISCOVER_PORTMAP, DISCOVER_MAP: test hooks
[ -n "${DISCOVER_MAP:-}" ] && PM_FILE=$DISCOVER_MAP
BUILTIN=${DISCOVER_MAP:-/opt/bcm/ports.map}; OUT=${DISCOVER_OUT:-/cfg/ports.map}; TTY=${DISCOVER_TTY:-/dev/tty}
if [ -z "${DISCOVER_LINK:-}" ]; then
  B=$(sed -n 3p /sys/bus/pci/devices/0000:01:00.0/resource 2>/dev/null | cut -d' ' -f1)
  [ -n "$B" ] || { echo "switch not found"; exit 1; }
  DISCOVER_LINK="devmem $(printf 0x%x $((B + 0x11018))) 32"
fi
link() { printf %d $($DISCOVER_LINK); }
rows() { grep -v -e '^#' -e '^ *$' "$BUILTIN"; }
# the switch ports the built-in map knows, by link bit: "bit sdk bcm"
KNOWN=$(rows | awk '{print $4, $2, $3}')
T=/run/discover.$$; : > $T; trap 'rm -f $T' EXIT

echo "Port discovery: for each port below, plug a cable into it (partner powered on) and wait."
echo "If a cable is in already, pull it and plug it in again. Enter s to skip a port (it keeps its built-in"
echo "entry), q to stop without saving."
rows | while read label sdk bcm bit stag up vf; do
  base=$(link); printf '  %-10s plug in now ... ' $label
  found=""; n=0
  while [ -z "$found" ]; do
    if read -r -t 1 k < $TTY 2>/dev/null; then
      case $k in s|S) found=skip;; q|Q) echo; echo "stopped, nothing saved"; echo QUIT >> $T; exit;; esac
    fi
    now=$(link); new=$(( now & ~base )); base=$(( base & now ))   # bits that came up since we started waiting
    [ $new = 0 ] && { [ "$TTY" = /dev/tty ] || sleep 0.2; continue; }
    b=0; while [ $(( (new >> b) & 1 )) = 0 ]; do b=$((b + 1)); done
    m=$(echo "$KNOWN" | awk -v b=$b '$1 == b')
    [ -n "$m" ] || { printf '(link bit %d is no front port) ' $b; continue; }
    grep -q " $b\$" $T 2>/dev/null && { printf '(%s was already used) ' "$(echo $m | cut -d' ' -f2)"; continue; }
    found="$m"
  done
  if [ "$found" = skip ]; then echo "skipped"; echo "$label $sdk $bcm $bit $stag $up $vf $bit" >> $T
  else set -- $found; echo "switch port $2 (link bit $1)"; echo "$label $2 $3 $1 $stag $up $vf $1" >> $T; fi
done
grep -q QUIT $T && exit 1
[ $(wc -l < $T) = 14 ] || { echo "incomplete, nothing saved"; exit 1; }

echo; echo "Discovered map (label, switch port, link bit) next to the map in use:"
cur=$(pm_lines)
awk '{print $1, $2, $4}' $T | while read l s b; do
  c=$(echo "$cur" | awk -v l=$l '$1 == l {print $2, $4}')
  [ "$s $b" = "$c" ] && d=same || d="was $c"; printf '  %-10s %-5s %3s   %s\n' $l $s $b "$d"; done
if [ -n "${DISCOVER_YES:-}" ]; then y=yes; else printf 'Save to %s (used from the next boot)? Type "yes": ' "$OUT"; read -r y < $TTY; fi
[ "$y" = yes ] || { echo "not saved"; exit 0; }
{ echo "# Written by discover.sh (T22) $(date -u +%Y-%m-%dT%H:%MZ). Columns as in /opt/bcm/ports.map."
  echo "# label     sdk   bcm linkbit stag uplink vf"
  awk '{printf "%-11s %-5s %3s %4s %7s   %s     %s\n", $1, $2, $3, $4, $5, $6, $7}' $T; } > "$OUT.new" && mv "$OUT.new" "$OUT" && sync
pm_ok "$OUT" && echo "saved: $OUT" || { echo "saved file does not check out; removed"; rm -f "$OUT"; exit 1; }
