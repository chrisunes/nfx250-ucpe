#!/bin/sh
# cfgmodes.sh [<dir>]: file modes in a config area (default /cfg) on a filesystem that keeps them (ext4), T129.
# The admin password hash (R22) and everything under ssh/ (keys, host key, T126) are root-only: files 0600,
# ssh/ 0700; other top-level files lose any execute bit (0644 stays). Files copied from the boot stick (vfat,
# every file 0755) keep that mode through cp -a, so install-disk.sh runs this on the new area and /init at each
# boot. Prints the paths it changed; on vfat chmod changes nothing (the mount's masks decide there).
D=${1:-/cfg}; [ -d "$D" ] || exit 0
fix() { [ -e "$2" ] || return 0; [ "$(stat -c %a "$2")" = "$1" ] && return 0; chmod "$1" "$2" 2>/dev/null && echo "$2 -> $1"; }
for f in "$D"/*; do [ -f "$f" ] && [ ! -L "$f" ] || continue
  m=$(stat -c %a "$f"); n=$(printf '%o' $(( 0$m & ~0111 ))); [ "$m" = "$n" ] || fix $n "$f"; done
fix 600 "$D/admin.pw"
if [ -d "$D/ssh" ]; then fix 700 "$D/ssh"; for f in "$D"/ssh/*; do [ -f "$f" ] && fix 600 "$f"; done; fi
exit 0
