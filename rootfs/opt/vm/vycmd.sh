#!/bin/sh
# vycmd.sh <seconds> <file>: send the lines of <file> (each + CR) to the guest console, wait <seconds>,
# print what came back (also kept in /tmp/vycon.out). Do not use while console.sh is attached.
D=/run/vyos-console
[ -e $D ] || { echo "no guest console ($D)"; exit 1; }
cat $D > /tmp/vycon.raw & C=$!
sleep 1; printf '\r' > $D; sleep 1
while IFS= read -r l; do printf '%s\r' "$l" > $D; sleep 1; done < "$2"
sleep $1; kill $C 2>/dev/null
tr -d '\001\003\033\000' < /tmp/vycon.raw | sed 's/\[[0-9;?]*[A-Za-z]//g' > /tmp/vycon.out
tail -c 6000 /tmp/vycon.out
