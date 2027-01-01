#!/bin/sh
# console.sh: attach to the guest's serial console. Detach with Ctrl-X (typeable on every keyboard layout,
# unlike telnet's Ctrl-]). The guest keeps running and stays logged in. One user at a time: while attached,
# vycmd.sh output is split between the two.
[ -e /run/vyos.pid ] && kill -0 $(cat /run/vyos.pid) 2>/dev/null && [ -e /run/vyos-console ] \
  || { echo "VM not running (start it with /opt/vm/vm-up.sh)"; exit 1; }
. /opt/vm/guest.sh; d=$(guest_running)
echo "Guest console (${d##*/}). Detach: Ctrl-X. Press Enter for a prompt."
microcom -s 115200 /run/vyos-console
stty sane 2>/dev/null
echo; echo "detached (the VM keeps running)"
