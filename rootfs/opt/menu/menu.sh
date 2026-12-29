#!/bin/sh
# menu.sh: the serial console menu and the login shell on ttyS0 (R15, R16, R21). Started by init from
# /etc/inittab and started again whenever it ends, so the console never falls through to a shell.
# Ctrl-C / Ctrl-\ / Ctrl-Z only redraw the menu. A root shell is reachable only through Admin.
# Admin (R18, R22, T43): gated by the admin password. There is no default: the first time Admin is opened the
# password is set. Stored as a sha512-crypt hash in /cfg/admin.pw (root only); 3 s delay after a wrong one.
trap ':' INT QUIT TSTP       # caught, not ignored: programs started from here get the default signals back
DEV=; [ -x /bin/dropbear ] && DEV=1
PW=/cfg/admin.pw

readpw() { stty -echo 2>/dev/null; printf '%s' "$1"; read -r p; stty echo 2>/dev/null; echo; }
hash() { printf '%s\n' "$1" | mkpasswd -m sha512 -P 0 ${2:+-S "$2"}; }

setpw() {
  grep -q ' /cfg ' /proc/mounts || { echo "No config area (/cfg): the password could not be kept. Admin stays closed."; return 1; }
  readpw "New admin password (at least 8 characters): "; a=$p
  [ ${#a} -ge 8 ] || { echo "Too short."; return 1; }
  readpw "Repeat it: "; [ "$p" = "$a" ] || { echo "They differ."; return 1; }
  h=$(hash "$a") && [ -n "$h" ] || { echo "Could not hash the password."; return 1; }
  umask 077; printf '%s\n' "$h" > $PW.new && mv $PW.new $PW && sync && echo "Admin password set."
}

auth() {
  [ -s $PW ] || { echo "No admin password yet: set one now."; setpw; return; }
  h=$(cat $PW); salt=$(echo "$h" | cut -d'$' -f3)
  readpw "Admin password: "
  [ "$(hash "$p" "$salt")" = "$h" ] && return 0
  sleep 3; echo "Wrong password."; return 1
}

vmhw() {
  . /opt/vm/vm-conf.sh
  echo "Guest now: $VM_CPUS vCPUs ($VM_THREADS thread(s) per core), $VM_MEM_MB MB RAM."
  echo "Host: $HOST_CPUS threads ($HOST_TPC per core), $HOST_MEM_MB MB; the guest may get up to $VM_MEM_MAX MB."
  printf 'vCPUs [%s]: ' $VM_CPUS; read -r c; c=${c:-$VM_CPUS}
  printf 'Threads per core, 1 or 2 [%s]: ' $VM_THREADS; read -r t; t=${t:-$VM_THREADS}
  printf 'RAM in MB [%s]: ' $VM_MEM_MB; read -r m; m=${m:-$VM_MEM_MB}
  printf 'Read-only port/optics feed to the guest, 0 = off, 1 = on [%s]: ' $VM_OPTICS_FEED; read -r o; o=${o:-$VM_OPTICS_FEED}
  why=$(vm_check "$c" "$t" "$m") || { echo "Refused: $why"; return; }
  [ "$o" = 0 ] || [ "$o" = 1 ] || { echo "Refused: the feed setting is 0 or 1"; return; }
  vm_save $c $t $m $o && echo "Saved. Used at the next VM start ((Re)start the VM below)."
}

admin_menu() {
  while :; do
    printf '\n  Admin\n\n  1) (Re)start the VM\n  2) Stop the VM\n  3) VM hardware (vCPUs, RAM, optics feed)\n  4) Install to on-board disk\n  5) Change admin password\n  6) Reboot the box\n  7) Power off the box\n  8) Recovery root shell\n  9) Port discovery (plug a cable into each port)\n  b) Back\n\n> '
    read -r c || return
    case $c in
      1) /opt/vm/vm-down.sh; /opt/vm/vm-up.sh ;;
      2) /opt/vm/vm-down.sh ;;
      3) vmhw ;;
      4) /opt/install/install-disk.sh list; printf 'Disk to install on (e.g. sda), empty cancels: '; read -r d
         [ -n "$d" ] && /opt/install/install-disk.sh install "$d" ;;
      5) setpw ;;
      6) printf 'Reboot now? Type "yes": '; read -r y; [ "$y" = yes ] && { /opt/vm/vm-down.sh; sync; reboot; } ;;
      7) printf 'Power off now? Type "yes": '; read -r y; [ "$y" = yes ] && { /opt/vm/vm-down.sh; sync; poweroff; } ;;
      9) /opt/menu/discover.sh ;;
      8) echo "Recovery root shell; 'exit' returns to the menu."; ( trap - INT QUIT TSTP; cd /root; exec /bin/sh -l ) ;;
      b|B|"") return ;;
      *) echo "unknown choice: $c" ;;
    esac
  done
}

lock() {
  clear; echo "nfx-ucpe: console locked. Press Enter."
  read -r _ || sleep 1
}

while :; do
  printf '\n  nfx-ucpe  %s\n\n  1) Enter VM serial console\n  2) Port status / optics\n  3) Admin\n  l) Underlay log\n  q) Lock\n' \
    "$(cut -d' ' -f1 /proc/uptime | cut -d. -f1 | awk '{printf "up %dd %02d:%02d", $1/86400, $1%86400/3600, $1%3600/60}')"
  [ -n "$DEV" ] && printf '  d) DEV BUILD: recovery root shell without password\n'
  printf '\n> '
  read -r c || { sleep 1; continue; }
  case $c in
    1) /opt/vm/console.sh ;;
    2) /opt/menu/ports.sh ;;
    3) auth && admin_menu ;;
    l|L) echo; tail -n 40 /run/nfx.log 2>/dev/null || echo "(no log yet)" ;;   # plain tail: no pager, no escape
    d) [ -n "$DEV" ] && { echo "DEV BUILD: recovery root shell, 'exit' returns to the menu."; ( trap - INT QUIT TSTP; cd /root; exec /bin/sh -l ); } ;;
    q|Q) lock ;;
    "") ;;
    *) echo "unknown choice: $c" ;;
  esac
done
