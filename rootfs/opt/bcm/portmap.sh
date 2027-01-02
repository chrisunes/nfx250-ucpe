#!/bin/sh
# portmap.sh: read the front-port map (ports.map, T21). Source it, then:
#   pm_lines             the map without comments: label sdk bcm linkbit stag uplink vf, one port per line
#   pm_get <label> <col> one column of one port (col: sdk bcm linkbit stag uplink vf)
#   pm_vlans_soc         the switch VLAN setup for bcm.user (written to /run/bcm/vlans.soc by switch-up.sh)
# /cfg/ports.map wins if it has 14 well-formed lines; otherwise the built-in /opt/bcm/ports.map is used.
PM_FILE=/opt/bcm/ports.map
pm_ok() { [ "$(grep -v -e '^#' -e '^ *$' "$1" 2>/dev/null | awk 'NF == 7 && $3 ~ /^[0-9]+$/ && $4 ~ /^[0-9]+$/ && $5 ~ /^[0-9]+$/ && $6 ~ /^[AB]$/ && $7 ~ /^[0-9]+$/' | wc -l)" = 14 ]; }
pm_ok /cfg/ports.map && PM_FILE=/cfg/ports.map
pm_lines() { grep -v -e '^#' -e '^ *$' "$PM_FILE" | awk '{print $1, $2, $3, $4, $5, $6, $7}'; }
pm_get() { pm_lines | awk -v l="$1" -v c="$2" 'BEGIN { split("label sdk bcm linkbit stag uplink vf", n, " "); for (i in n) k[n[i]] = i } $1 == l { print $(k[c]) }'; }

pm_vlans_soc() {
  pm_lines | awk '
    { up = ($6 == "A") ? "xe2" : "xe3"; sdk[NR] = $2; bcm[NR] = $3; all = all (NR > 1 ? "," : "") $2
      body = body sprintf("vlan create %s PortBitMap=%s,%s UntagBitMap=%s\npvlan set %s %s\n", $5, $2, up, $2, $2, $5) }
    END {
      print "# Generated from ports.map by portmap.sh (T21): one VLAN per front port, untagged on the port, tagged on its uplink"
      print "# VLAN 1 keeps no port, nor the CPU: frames without an S-VLAN end there and would wait for the CPU for ever (T142)"
      print "vlan remove 1 PortBitMap=cpu0," all ",xe2,xe3"
      printf "%s", body
      print "stg stp 1 " all ",xe2,xe3 forward"
      print "# QinQ: front ports are customer ports (every frame gets the port VLAN as outer tag), uplinks are provider ports"
      print "dtag mode " all " external"
      print "dtag mode xe2,xe3 internal"
      print "# The outer tag exists only on the uplinks to the X552 and uses a private TPID, so customer 0x8100/0x88a8"
      print "# tags are payload to the NIC (VFs with a port VLAN pass them). Must match ixgbe.underlay_tpid (kernel cmdline)."
      print "dtag tpid xe2,xe3 0x9100"
      print "# MAC-based VLAN entries (vlan mac add, T36) are global: allow them only on the uplinks. On a front port a"
      print "# frame carrying a VF source MAC (a loop, a copy) would be put on that VF S-VLAN and could loop forever."
      for (i = 1; i <= NR; i++) print "modify PORT " bcm[i] " 1 MAC_BASED_VID_ENABLE=0"
    }'
}
