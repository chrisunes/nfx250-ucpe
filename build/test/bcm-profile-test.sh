#!/bin/sh
# Re-run the switch bring-up with another bcm.user (e.g. the Greyhound-only profile) and compare with the
# running one. Interrupts forwarding on all front ports for a few seconds. RAM only; a reboot restores the
# image's own bcm.user.
#   bcm-profile-test.sh /opt/test/bcm.user.greyhound
set -u
NEW=${1:?usage: bcm-profile-test.sh <bcm.user>}
W=/run/bcm
snap() { # $1 = label: port status, VLANs, L2 cache and uplink carrier
  n=$(wc -l < $W/live.log)
  printf 'ps\nvlan show\nl2 cache show\necho SNAP_END\n' >> $W/cmd.in; sleep 4
  tail -n +$((n+1)) $W/live.log | sed '/SNAP_END/q' | grep -v -E 'SNAP_END|^BCM.0>' > /run/bcm-$1.txt
  echo "$1: $(grep -c -E '^ +(ge|xe)[0-9]+\(' /run/bcm-$1.txt) ports, $(grep -c '^vlan ' /run/bcm-$1.txt) vlans, uplinks $(cat /sys/class/net/eth1/carrier)$(cat /sys/class/net/eth2/carrier)"
}
snap before
# stop the running SDK (only the bcm.user started by switch-up.sh)
# (match whole command lines: this script's own argument also contains "bcm.user")
for p in $(ps -o pid,args | awk '$2 ~ /^\/(opt|run)\/bcm\/bcm\.user/ || ($2 == "tail" && $4 == "/run/bcm/cmd.in") {print $1}'); do
  kill $p; done; sleep 2
cp "$NEW" $W/bcm.user.test; chmod 755 $W/bcm.user.test; : > $W/cmd.in; : > $W/live.log
( cd $W && setsid sh -c 'tail -f /run/bcm/cmd.in | /run/bcm/bcm.user.test' > $W/live.log 2>&1 & )
i=0; while ! grep -q NFX_SWITCH_READY $W/live.log && [ $i -lt 120 ]; do sleep 1; i=$((i+1)); done
grep -q NFX_SWITCH_READY $W/live.log || { echo "FAIL: rc.soc did not finish with $NEW"; tail -20 $W/live.log; exit 1; }
grep -i -E 'error|fail|unknown command' $W/live.log | head -10
sleep 8
snap after
# frame max, VLAN membership and L2 cache must match; link state may differ while links come up
diff /run/bcm-before.txt /run/bcm-after.txt > /run/bcm-diff.txt && echo "PASS: identical switch state" \
  || { echo "differences:"; head -30 /run/bcm-diff.txt; }
