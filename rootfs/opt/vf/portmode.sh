# portmode.sh (sourced): per-port datapath (R40, T108), kept in /cfg/ports.conf, one line per port that is not
# the default: "<front port> transparent". Every other port is "vf". Read at boot by vf-up.sh; changed by the
# Admin menu (applies at the next boot).
#   vf           the port's own SR-IOV VF, passed whole to the guest (no host CPU per frame)
#   transparent  a virtio NIC whose frames the host moves with tc (T38): passes LACP, LLDP, STP, 802.1X from
#                an unmodified guest; costs host CPU per frame
PORTS_CONF=${PORTS_CONF:-/cfg/ports.conf}
port_mode() {
  m=""; [ -r "$PORTS_CONF" ] && m=$(awk -v l="$1" '$1 == l && ($2 == "vf" || $2 == "transparent") {m = $2} END {print m}' "$PORTS_CONF")
  echo ${m:-vf}
}
port_mode_set() {   # <front port> <vf|transparent>
  # the group's status is its last command's: an "if" ends with 0 when the port is set back to vf (a bare
  # "[ ... ] && echo" ended with 1 there, so setting vf was never saved, T122)
  { if [ -r "$PORTS_CONF" ]; then awk -v l="$1" '$1 != l' "$PORTS_CONF"; fi
    if [ "$2" = transparent ]; then echo "$1 transparent"; fi; } \
    > "$PORTS_CONF.new" && mv "$PORTS_CONF.new" "$PORTS_CONF" && sync
}
