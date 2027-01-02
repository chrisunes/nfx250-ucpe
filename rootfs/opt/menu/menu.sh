#!/bin/sh
# menu.sh: the serial console menu and the login shell on ttyS0 (R15, R16, R21). Started by init from
# /etc/inittab and started again whenever it ends, so the console never falls through to a shell.
# Ctrl-C / Ctrl-\ / Ctrl-Z only redraw the menu. A root shell is reachable only through Admin.
# Admin (R18, R22, T43): gated by the admin password. There is no default: the first time Admin is opened the
# password is set. Stored as a sha512-crypt hash in /cfg/admin.pw (mode 0600, T129); 3 s delay after a wrong one.
# First-boot setup (R19, T44): with no admin password yet the menu starts with a guided setup (password, guest
# OS, port map, VM hardware, switch and guest, optional install to disk). It can be put off to the next boot
# and run again from Admin.
trap ':' INT QUIT TSTP       # caught, not ignored: programs started from here get the default signals back
DEV=; [ -e /etc/nfx-dev ] && DEV=1
# an SSH login (T126, ssh.sh runs this menu as a forced command): q logs out and the end of input ends it
SSH=; [ -n "${SSH_CONNECTION:-}" ] && SSH=1
PW=/cfg/admin.pw
. /opt/vm/guest.sh

readpw() { stty -echo 2>/dev/null; printf '%s' "$1"; read -r p; stty echo 2>/dev/null; echo; }
hash() { printf '%s\n' "$1" | mkpasswd -m sha512 -P 0 ${2:+-S "$2"}; }

setpw() {
  grep -q ' /cfg ' /proc/mounts || { echo "No config area (/cfg): the password could not be kept. Admin stays closed."; return 1; }
  readpw "New admin password (at least 8 characters): "; a=$p
  [ ${#a} -ge 8 ] || { echo "Too short."; return 1; }
  readpw "Repeat it: "; [ "$p" = "$a" ] || { echo "They differ."; return 1; }
  h=$(hash "$a") && [ -n "$h" ] || { echo "Could not hash the password."; return 1; }
  umask 077; printf '%s\n' "$h" > $PW.new && chmod 600 $PW.new && mv $PW.new $PW && sync && echo "Admin password set."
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

# What arrives over the serial line may miss characters (T135): show a URL back before it is used, and count the
# digits of a sha256, so that only the line that went wrong is typed again.
ask_url() {   # sets u
  while :; do
    printf '  Image URL (http:// or https://), empty cancels: '; read -r u; [ -n "$u" ] || return 1
    case $u in *[!A-Za-z0-9:/._~%?=\&+@-]*) echo "  The URL has characters this does not accept."; continue;;
      http://?*|https://?*) ;; *) echo "  Not an http:// or https:// URL: $u"; continue;; esac
    h=${u#*://}; printf '  Arrived as (%d characters):\n    host  %s\n    URL   %s\n' ${#u} "${h%%/*}" "$u"
    yes_no "  Is every character right? n: type it again" n && return 0
  done; }
ask_sum() {   # <url>: sets h
  while :; do
    printf '  Its sha256 (64 hex digits); empty: look for one next to the image; c: cancel: '; read -r h || return 1
    case $h in c|C) return 1;;
      "") echo "  Fetching $1.sha256"; /opt/vm/mgmt.sh up sum > /dev/null
          h=$(wget -q -T 20 -O - "$1.sha256" | head -c 4096 | tr -d '\r' | awk -v n="${1##*/}" \
            'length($1) == 64 && $1 !~ /[^0-9a-fA-F]/ && ($2 == "" || $2 == n || $2 == "*" n) {print $1; exit}')
          /opt/vm/mgmt.sh down sum > /dev/null
          [ -n "$h" ] || { echo "  No sha256 for this image there."; continue; }
          printf '  Found: %s\n  Certificates are not checked here, so this alone only shows that the download is undamaged.\n' "$h"
          echo "  Open the same address in a browser on your PC, or the vendor's page, and compare."
          yes_no "  Is it the same there?" n && return 0; continue;;
      *[!0-9a-fA-F]*) echo "  ${#h} characters arrived, not all of them hex digits: type the sum again.";;
      *) [ ${#h} = 64 ] && return 0; echo "  ${#h} digits arrived, 64 are needed: type the sum again.";;
    esac
  done; }

# guest image by URL (T40): fetch.sh takes a mgmt address by DHCP for the download only
fetch_ui() {
  echo "  Guest image by URL, checked by its sha256: an installer ISO (VyOS), or a ready-made disk as qcow2, raw"
  echo "  .img or .img.zip (MikroTik CHR). Each guest has its own name and disk; an installed one is not overwritten."
  printf '  Name for this guest (e.g. vyos, chr) [%s]: ' "$(guest_name)"; read -r g; g=${g:-$(guest_name)}
  guest_ok "$g" || { echo "  Refused: small letters, digits and -, at most 24."; return 1; }
  ask_url && ask_sum "$u" || return 1
  /opt/vm/fetch.sh "$u" "$h" --guest "$g" || return 1
  r=$(guest_root) && [ "$(guest_state $r/$(guest_name))" = none ] && guest_select "$g"   # nothing to run so far
  echo "  A ready-made disk may start with no password set (RouterOS: user admin). Unplug the WAN cable before its"
  echo "  first start and set a password on its console (menu 1)."; }

# the guests in the storage: choose the one to run, or add one (T134)
guests_ui() {
  R=$(guest_root) || { echo "  No guest storage (neither /vm nor the boot stick)."; return; }
  while :; do
    echo; i=0; L=$(guest_list $R); run=$(guest_running); sel=$(guest_name)
    for g in $L; do i=$((i + 1)); s=installed; [ $(guest_state $R/$g) = iso ] && s="installer only"
      [ "$run" = $R/$g ] && s="$s, running"; [ $g = $sel ] && s="$s, selected"
      printf '  %d) %-24s %s\n' $i $g "$s"; done
    [ -n "$L" ] || echo "  No guest in $R yet."
    printf '  a) Add a guest by image URL\n  Number = run that guest, empty = back: '; read -r c || return
    case $c in "") return;; a|A) fetch_ui; continue;; *[!0-9]*) echo "  unknown choice: $c"; continue;; esac
    g=$(echo "$L" | sed -n "${c}p" 2>/dev/null); [ -n "$g" ] || { echo "  unknown choice: $c"; continue; }
    guest_select $g || { echo "  Cannot store the choice in /cfg."; continue; }
    echo "  Selected: $g. It starts at the next VM start or boot and gets the same ports, WAN included. Other guests' disks stay as they are."
    [ "$run" = $R/$g ] && continue
    yes_no "  $( [ -n "$run" ] && echo "Stop ${run##*/} and start" || echo Start) $g now?" n && { /opt/vm/vm-down.sh; /opt/vm/vm-up.sh; }
  done
}

# the underlay's own mgmt address (T125): only while a download, an upgrade or SSH holds it; DHCP or static
net_ui() {
  echo "  The underlay has an address on the mgmt port only while a download, an upgrade or SSH needs it."
  echo "  Now: $(/opt/vm/mgmt.sh status)"
  printf '  d) DHCP  s) static  empty keeps it: '; read -r m
  case $m in
    d|D) /opt/vm/mgmt.sh set dhcp && echo "  Saved: DHCP.";;
    s|S) printf '  Address/prefix (e.g. 192.0.2.10/24): '; read -r a
         printf '  Gateway (empty: none): '; read -r g
         printf '  DNS servers, up to 3, space separated (empty: none): '; read -r d
         # shellcheck disable=SC2086
         /opt/vm/mgmt.sh set static "$a" "${g:--}" $d && echo "  Saved: static $a." || echo "  Refused: nothing changed.";;
    *) return;;
  esac
  echo "  Used the next time the address is taken."; }

# SSH to the underlay (T126): off unless turned on here; key-only, a login runs this menu
ssh_ui() {
  S=/opt/vm/ssh.sh
  while :; do
    printf '\n  %s\n  Mgmt address: %s\n' "$($S status)" "$(/opt/vm/mgmt.sh status)"
    printf '  1) Turn on  2) Turn off  3) Add a key (paste)  4) Add keys from a URL  5) List keys  6) Remove a key\n  empty: back > '
    read -r c || return
    case $c in
      1) printf '  Keep SSH on after a reboot? y/N: '; read -r a; case $a in y|Y) a=1;; *) a=0;; esac
         printf '  Turn it off after how many minutes? 0 = never [0]: '; read -r t
         $S on $a "${t:-0}" ;;
      2) [ -n "${SSH_CONNECTION:-}" ] && echo "  This ends your own SSH session too."
         printf '  Turn SSH off? y/N: '; read -r a; case $a in y|Y) $S off "turned off in the menu";; esac ;;
      3) echo "  Paste one public key line (ssh-ed25519 AAAA... comment):"; read -r k
         [ -n "$k" ] || continue
         f=$($S key fp "$k") || { echo "  Refused: $f"; continue; }
         printf '  %s\n  Add this key? y/N: ' "$f"; read -r a; case $a in y|Y) $S key add "$k";; esac ;;
      4) printf '  URL (e.g. https://github.com/<user>.keys), empty cancels: '; read -r u; [ -n "$u" ] || continue
         echo "  The download is not certificate-checked: compare each fingerprint with the one you expect."
         $S key fetch "$u" || continue
         while read -r k <&3; do
           printf '  %s %s\n  Add this key? y/N: ' "${k%% *}" "$($S key fp "$k")"; read -r a
           case $a in y|Y) $S key add "$k";; esac
         done 3< /run/ssh-fetched; rm -f /run/ssh-fetched ;;
      5) $S key list | sed 's/^/  /' ;;
      6) $S key list | sed 's/^/  /'; printf '  Remove which number? empty: none: '; read -r n
         [ -n "$n" ] && $S key del "$n" ;;
      "") return ;;
      *) echo "  unknown choice: $c" ;;
    esac
  done; }

# underlay A/B slots (T94, R36): what runs, what each slot holds, the last trial result
slots_ui() {
  c=$(/opt/install/slot.sh current)
  case $c in A|B) echo "  Running: slot $c (on-board disk).";; *) echo "  Running from the boot stick (no slots: install to the on-board disk first, Admin -> 4)."; return 1;; esac
  /opt/install/install-disk.sh slots | sed 's/^/  /'
  s=$(/opt/install/slot.sh status); [ -n "$s" ] && echo "  ! $s"; return 0; }

# Upgrade underlay (T94, R33, R36): upgrade.sh writes the slot that is not running and boots it once; the health
# check (T92) then confirms it or the box comes back to the running slot by itself
upgrade_ui() {
  slots_ui || return
  [ "$c" = A ] && t=B || t=A
  echo "  The new image goes into slot $t; slot $c (running) is not touched. Until owner-signed images exist (T93),"
  echo "  its sha256 is the only check."
  printf '  Image: URL (http:// or https://) or a file (e.g. /mnt/usb/nfx-new.efi), empty cancels: '; read -r u; [ -n "$u" ] || return
  printf '  Its sha256 (64 hex digits): '; read -r h
  printf '  Version label (letters, digits, . _ + -; empty: from the sha256): '; read -r v
  printf '  Write slot %s and reboot into it once? Type "yes": ' $t; read -r y; [ "$y" = yes ] || { echo "  Cancelled."; return; }
  /opt/install/upgrade.sh "$u" "$h" ${v:+--version "$v"}; }

# Port datapath (R40, T108): per front port its own VF or transparent (virtio NIC through the host, passes
# LACP/LLDP/STP from any guest). Kept in /cfg/ports.conf (portmode.sh), used from the next guest start (T139).
# A firmware-setup style screen (T122): arrow keys (or j/k) move, Space switches the port under the cursor (not
# Enter: a serial terminal may send CR LF, which would switch twice),
# t / v set every port to transparent / vf, s saves, q or Esc leaves (asks if there are unsaved changes).
# At 9600 baud a full screen takes a second, so a key rewrites only the rows it changes (T144); Ctrl-L draws it all.
# The rows are addressed by number: everything must fit in 24 x 80 (build/test/ports-ui-test.py checks it).
ports_ui() {
  grep -q ' /cfg ' /proc/mounts || { echo "  No config area (/cfg): the setting could not be kept."; return; }
  . /opt/vf/portmode.sh; M=/run/ports.map; [ -s $M ] || M=/opt/bcm/ports.map
  P=$(grep -v '^#' $M | awk 'NF {printf "%s ", $1}'); N=$(echo $P | wc -w); E=$(printf '\033'); FF=$(printf '\014')
  OK="  Saved. Restart the VM to use it (Admin -> 1); a guest reboot is not enough."
  # working copy: one word per port, in port order; S = what is saved now; W0, S0, c0 = what the screen shows
  S=""; for l in $P; do S="$S $(port_mode $l)"; done; W=$S; c=1; MS=""
  nth() { echo $2 | cut -d' ' -f$1; }
  at() { printf '%s[%d;1H' "$E" $1; }   # cursor to the start of a row: 1-2 title, 3.. ports, then rule, 4 x help, message, prompt
  rows() {   # the port rows that differ from what the screen shows (all when W0 is empty)
    awk -v P="$P" -v W="$W" -v S="$S" -v c=$c -v W0="$W0" -v S0="$S0" -v c0=$c0 '
      function row(i, m, o, cur) { return sprintf(i == cur ? "  \033[7m> %-10s %-12s\033[0m %s" : "    %-10s %-12s %s", p[i], m, m == o ? " " : "*") }
      BEGIN { n = split(P, p, " "); split(W, w, " "); split(S, s, " "); all = !split(W0, w0, " "); split(S0, s0, " ")
        for (i = 1; i <= n; i++) { r = row(i, w[i], s[i], c); if (all || r != row(i, w0[i], s0[i], c0)) printf "\033[%d;1H%s", i + 2, r } }'
    W0=$W; S0=$S; c0=$c; }
  msg() { [ "$1" = "$MS" ] || { at $((N+8)); printf '%s%s[K' "$1" "$E"; }; MS=$1; }
  draw() {
    printf '%s[H%s[2J' "$E" "$E"
    echo "  Port datapath                                     applies at the next VM start"
    echo "  ----------------------------------------------------------------------------"
    W0=""; rows; at $((N+3))
    echo "  ----------------------------------------------------------------------------"
    echo "  Up/Down move   Space switch this port   t all transparent   v all vf"
    echo "  s save   q back   Ctrl-L redraw              * = changed, not saved yet"
    echo "  vf: a NIC of the port's own (SR-IOV VF), no host CPU per frame"
    echo "  transparent: virtio NIC, passes LACP/LLDP/STP from any guest, costs host CPU"
    m=$MS; MS=""; msg "$m"; }
  save() { i=1; for l in $P; do port_mode_set $l $(nth $i "$W") || return 1; i=$((i+1)); done; S=$W; }
  leave() { at $((N+9)); printf '%s[K' "$E"; }   # below everything: the Admin menu goes on from there
  draw
  while :; do
    IFS= read -rsn1 k || { leave; return; }
    # Esc alone = q; Esc [ A / Esc O A = up, ...B = down. One byte per read: busybox "read -n2 -t 1" waits
    # for both bytes and never times out on a lone Esc.
    if [ "$k" = "$E" ]; then k2=""; k3=""; IFS= read -rsn1 -t 1 k2
      case $k2 in "["|O) IFS= read -rsn1 -t 1 k3;; esac
      case $k2$k3 in "[A"|OA) k=up;; "[B"|OB) k=down;; "") k=q;; *) k="";; esac; fi
    case $k in
      up|k) [ $c -gt 1 ] && c=$((c-1));;
      down|j) [ $c -lt $N ] && c=$((c+1));;
      " ") m=$(nth $c "$W"); [ $m = vf ] && m=transparent || m=vf
         W=$(i=1; for w in $W; do [ $i = $c ] && printf ' %s' $m || printf ' %s' $w; i=$((i+1)); done);;
      t|T) W=$(for l in $P; do printf ' transparent'; done);;
      v|V) W=$(for l in $P; do printf ' vf'; done);;
      s|S) if save; then rows; msg "$OK"; else msg "  Could not save to /cfg."; fi;;
      q|Q) [ "$W" = "$S" ] && { leave; return; }
         at $((N+9)); printf '  Unsaved changes: s) save and leave, d) discard, other key stays: '; IFS= read -rsn1 a
         case $a in s|S) save && { rows; msg "$OK"; }; leave; return;; d|D) leave; return;; esac; leave;;
      "$FF") draw;;
    esac
    [ "$W" = "$W0" ] || msg ""   # "Saved" holds until something is changed again
    [ "$W$S$c" = "$W0$S0$c0" ] || rows
  done; }

yes_no() { printf '%s [%s] ' "$1" "$2"; read -r a; a=${a:-$2}; case $a in y|Y|yes) return 0;; *) return 1;; esac; }

# the selected guest (sets G, V, ISO), and its state: running, installed, iso or none
guest_where() { G=$(guest_name); V=$(guest_root || echo /mnt/usb)/$G; ISO=$(guest_iso $V); }
guest_now() { guest_where; if [ -n "$(guest_running)" ]; then echo running; else guest_state $V; fi; }

setup() {
  printf '\n  nfx-ucpe first-boot setup\n\n  No admin password is set yet. These steps set the box up; every step but the first can be skipped.\n'
  yes_no "  Start the setup now? (n: the menu now, the setup again at the next boot)" y || return 1
  echo; echo "  1/6 Admin password (needed for Admin)"
  if [ -s $PW ]; then echo "  already set."
  else n=0; until setpw; do n=$((n + 1)); [ $n -ge 3 ] && { echo "  No password set: setup stopped, it comes back at the next boot."; return 1; }; done; fi
  echo; echo "  2/6 Guest OS"
  guest_where
  case $(guest_now) in
    running)   echo "  A guest is running ($(basename "$(guest_running)")).";;
    installed) echo "  $G is installed on its disk.";;
    iso)       echo "  $G installer found: $(basename $ISO) (not installed yet).";;
    none)      echo "  No guest found."
               if yes_no "  Download a guest image by URL now?" y; then fetch_ui; guest_where
               else echo "  Put an installer ISO in $V/ or use Admin -> g later."; fi;;
  esac
  echo "  (Admin -> g adds more guests and chooses which one runs.)"
  echo; echo "  3/6 Port map"
  if [ -s /cfg/ports.map ]; then echo "  Using the port map saved in /cfg/ports.map."; else echo "  Using the built-in port map (ge-0/0/0 .. xe-0/0/13 as labelled on the box)."; fi
  yes_no "  Run port discovery now (plug a cable into each port in turn)?" n && /opt/menu/discover.sh
  echo; echo "  4/6 VM hardware"
  . /opt/vm/vm-conf.sh; echo "  Guest: $VM_CPUS vCPUs, $VM_MEM_MB MB RAM (host defaults unless changed)."
  yes_no "  Change the VM hardware now?" n && vmhw
  echo; echo "  5/6 Switch and guest"
  if [ -s /run/ports.map ]; then echo "  The switch was programmed at boot:"; /opt/menu/ports.sh | sed -n '1,18p'
  else echo "  The switch is not up (see the underlay log, menu 4)."; fi
  case $(guest_now) in
    running)   echo "  The guest is running: menu 1 opens its console.";;
    installed) yes_no "  Start the guest now?" y && /opt/vm/vm-up.sh;;
    iso)       yes_no "  Start the $G installer now? (then menu 1; VyOS: log in, run 'install image')" n && /opt/vm/vm-up.sh;;
    none)      echo "  No guest to start.";;
  esac
  echo; echo "  6/6 Install to the on-board disk (optional; erases that disk: take a backup first, see the project docs, ssd-install.md)"
  if yes_no "  Install now?" n; then /opt/install/install-disk.sh list; printf '  Disk to install on (e.g. sda), empty cancels: '; read -r d
    [ -n "$d" ] && /opt/install/install-disk.sh install "$d"; fi
  echo; echo "  Setup done. Admin -> s runs it again."
}
admin_menu() {
  while :; do
    printf '\n  Admin\n\n  1) (Re)start the VM\n  2) Stop the VM\n  3) VM hardware (vCPUs, RAM, optics feed)\n  4) Install to on-board disk\n  5) Change admin password\n  6) Reboot the box\n  7) Power off the box\n  8) Recovery root shell\n  9) Port discovery (plug a cable into each port)\n  g) Guest OS (choose, or add by URL)\n  n) Underlay mgmt address (DHCP or static)\n  h) SSH to the underlay (off by default)\n  p) Port datapath (VF or transparent)\n  u) Upgrade underlay\n  v) Underlay slots and version\n  s) First-boot setup again\n  b) Back\n\n> '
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
      g|G) guests_ui ;;
      n|N) net_ui ;;
      h|H) ssh_ui ;;
      p|P) ports_ui ;;
      u|U) upgrade_ui ;;
      v|V) slots_ui ;;
      s|S) setup ;;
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

# from here on underlay messages go only to /run/nfx.log (menu 4), never over the menu, dev builds too
[ -L /run/nfx-console ] && ln -sf /dev/null /run/nfx-console
# once per boot (the menu is restarted by init): put off until the next boot when declined
[ -n "$SSH" ] || [ -s $PW ] || [ -e /run/setup-shown ] || { : > /run/setup-shown; setup; }

while :; do
  s=$(/opt/install/slot.sh status 2>/dev/null); [ -n "$s" ] && printf '\n  ! %s\n' "$s"   # A/B upgrade result (T92)
  printf '\n  nfx-ucpe  %s\n\n  1) Enter VM serial console\n  2) Port status / optics\n  3) Admin\n  4) Underlay log\n  q) %s\n' \
    "$(cut -d' ' -f1 /proc/uptime | cut -d. -f1 | awk '{printf "up %dd %02d:%02d", $1/86400, $1%86400/3600, $1%3600/60}')" "$( [ -n "$SSH" ] && echo 'Log out' || echo Lock)"
  [ -n "$DEV" ] && printf '  d) DEV BUILD: recovery root shell without password\n'
  printf '\n> '
  read -r c || { [ -n "$SSH" ] && exit 0; sleep 1; continue; }
  case $c in
    1) /opt/vm/console.sh ;;
    2) /opt/menu/ports.sh ;;
    3) auth && admin_menu ;;
    4|l|L) echo; tail -n 40 /run/nfx.log 2>/dev/null || echo "(no log yet)" ;;   # plain tail: no pager, no escape
    d) [ -n "$DEV" ] && { echo "DEV BUILD: recovery root shell, 'exit' returns to the menu."; ( trap - INT QUIT TSTP; cd /root; exec /bin/sh -l ); } ;;
    q|Q) [ -n "$SSH" ] && exit 0; lock ;;
    "") ;;
    *) echo "unknown choice: $c" ;;
  esac
done
