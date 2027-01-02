# portspeed.sh: a front port's speed now (T136), sourced by linkwatch.sh, vm-up.sh, feed.sh and ports.sh.
# Copper (ge-0/0/0..9): /run/port-speed, "<port> <Mb/s> <full|half>" per port with link, read from the PHYs by
# pled.sh when a copper link changes. SFP+: /run/xe-speed (10G | 1G | 1GT, xe-speed.sh). SFP: always 1G fiber.
# port_speed <port>: "<Mb/s> <full|half>", or nothing for a copper port whose speed is not known
port_speed() {
  case $1 in
    xe-*) case $(awk -v p=$1 '$1 == p {print $2}' /run/xe-speed 2>/dev/null) in 1G*) echo "1000 full";; *) echo "10000 full";; esac;;
    ge-0/0/1[01]) echo "1000 full";;
    *) awk -v p=$1 '$1 == p {print $2, $3}' /run/port-speed 2>/dev/null;;
  esac
}
# port_rate <port>: the same for people: 10G, 1G, 100M, 10M, with /half when it is; auto = not known
port_rate() {
  set -- $(port_speed $1)
  case $1 in 10000) r=10G;; 1000) r=1G;; 100|10) r=$1M;; *) r=auto;; esac
  [ "$2" = half ] && r=$r/half; echo $r
}
