#!/bin/sh
# menu.sh: the serial console menu and the login shell on ttyS0 (R15, R16, R21). Started by init from
# /etc/inittab and started again whenever it ends, so the console never falls through to a shell.
# Ctrl-C / Ctrl-\ / Ctrl-Z only redraw the menu. A root shell is reachable only through Admin.
# Admin password and the admin menu (R18, R22) are T43; until then Admin opens the recovery shell on dev
# builds only, and Lock only clears the screen.
trap ':' INT QUIT TSTP       # caught, not ignored: programs started from here get the default signals back
DEV=; [ -x /bin/dropbear ] && DEV=1

admin() {
  if [ -n "$DEV" ]; then
    echo "Admin: no password yet (T43). DEV BUILD: recovery root shell, 'exit' returns to the menu."
    ( trap - INT QUIT TSTP; cd /root; exec /bin/sh -l )
  else
    echo "Admin needs the admin password (T43), which this build does not have yet."
  fi
}
lock() {
  clear; echo "nfx-ucpe: console locked. Press Enter."
  read -r _ || sleep 1
}

while :; do
  printf '\n  nfx-ucpe  %s\n\n  1) Enter VM serial console\n  2) Port status / optics\n  3) Admin\n  q) Lock\n\n> ' \
    "$(cut -d' ' -f1 /proc/uptime | cut -d. -f1 | awk '{printf "up %dd %02d:%02d", $1/86400, $1%86400/3600, $1%3600/60}')"
  read -r c || { sleep 1; continue; }
  case $c in
    1) /opt/vm/console.sh ;;
    2) /opt/menu/ports.sh ;;
    3) admin ;;
    q|Q) lock ;;
    "") ;;
    *) echo "unknown choice: $c" ;;
  esac
done
