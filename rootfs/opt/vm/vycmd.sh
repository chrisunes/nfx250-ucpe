#!/bin/sh
# vycmd.sh <seconds> <file>: send the lines of <file> (each + CR) to the VyOS console, print what comes back
( sleep 1; printf '\r'; sleep 1; while IFS= read -r l; do printf '%s\r' "$l"; sleep 1; done < "$2"; sleep $1 ) \
 | timeout $(( $1 + 30 )) nc 127.0.0.1 5555 2>/dev/null | tr -d '\377\373\375\001\003\033' | sed 's/\[[0-9;?]*[A-Za-z]//g' > /tmp/vycon.out
tail -c 6000 /tmp/vycon.out
