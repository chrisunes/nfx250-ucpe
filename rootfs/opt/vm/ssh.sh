#!/bin/sh
# ssh.sh: SSH to the underlay, off unless the owner turns it on at the console (R20, R21, T126).
# Key-only dropbear on the mgmt address (held through mgmt.sh as "ssh"): no passwords, no port or stream
# forwarding, and every login runs the console menu (a forced command), so a root shell still needs the
# admin password. Turning it off, or the timeout, stops dropbear and its sessions and gives the address back.
#   ssh.sh on <always 0|1> <timeout minutes, 0 = none>   start now; always=1 also starts it at every boot
#   ssh.sh off [why]          stop now and forget "always"          ssh.sh boot   start at boot if "always"
#   ssh.sh status             one line
#   ssh.sh key list           "<n> <type> SHA256:<fingerprint> <comment>" per key
#   ssh.sh key fp <line>      fingerprint of one public key line (refuses anything else)
#   ssh.sh key add <line>     store one public key line       ssh.sh key del <n>   remove key n
#   ssh.sh key fetch <url>    download a key list into /run/ssh-fetched (the menu shows each fingerprint and
#                             stores only the keys accepted at the console; wget does not check certificates)
# Keys: /cfg/ssh/authorized_keys. Host key: /cfg/ssh/host_ed25519, made the first time SSH is turned on.
D=/cfg/ssh; K=$D/authorized_keys; HK=$D/host_ed25519; C=/cfg/ssh.conf; P=/run/ssh.pid; TP=/run/ssh-timer.pid
TICK=${NFX_SSH_TICK:-60}   # seconds per timeout minute (tests shorten it)
log() { echo "nfx-ssh: $*" | tee -a /run/nfx.log > /run/nfx-console; echo "nfx-ssh: $*"; }
# one public key line: <type> <base64> [comment]; the comment keeps only plain characters
keyok() { echo "$1" | grep -qE '^(ssh-ed25519|ecdsa-sha2-nistp(256|384|521)|ssh-rsa|sk-ssh-ed25519@openssh.com|sk-ecdsa-sha2-nistp256@openssh.com) [A-Za-z0-9+/]+={0,2}( [A-Za-z0-9@._:+ -]{0,80})?$'; }
fp() { echo "$1" | cut -d' ' -f2 | base64 -d 2>/dev/null | sha256sum | cut -d' ' -f1 | xxd -r -p | base64 | tr -d '=\n'; }
running() { [ -s $P ] && [ -e /proc/$(cat $P) ]; }
stop() {   # dropbear, its sessions (children of the listener) and the timer
  if running; then m=$(cat $P); for s in /proc/[0-9]*/stat; do set -- $(cat $s 2>/dev/null)
      [ "${4:-}" = "$m" ] && kill $1 2>/dev/null; done; kill $m 2>/dev/null; fi
  [ -s $TP ] && kill $(cat $TP) 2>/dev/null; rm -f $P $TP /run/ssh.state; }
start() {   # $1 = timeout minutes
  [ -s $K ] || { echo "no SSH key yet: add one first"; return 1; }
  running && stop
  mkdir -p $D && chmod 700 $D
  [ -s $HK ] || { dropbearkey -t ed25519 -f $HK > /dev/null 2>&1 && sync && log "host key made: $(dropbearkey -y -f $HK | sed -n 's/^Fingerprint: //p')"; } \
    || { echo "could not make the host key"; return 1; }
  /opt/vm/mgmt.sh up ssh > /dev/null || { echo "no mgmt address: SSH not started"; return 1; }
  a=$(cut -d' ' -f1 /run/mgmt-addr); a=${a%/*}
  dropbear -r $HK -D $D -P $P -p $a:22 -s -j -k -T 3 -E -c /opt/menu/menu.sh 2>> /run/dropbear.log \
    || { /opt/vm/mgmt.sh down ssh > /dev/null; echo "dropbear did not start"; return 1; }
  t=""; if [ "${1:-0}" -gt 0 ]; then
    setsid sh -c "echo \$\$ > $TP; sleep $(( $1 * TICK )); rm -f $TP; exec /opt/vm/ssh.sh stop-timeout" > /dev/null 2>&1 < /dev/null &
    t=" for $1 min"; fi
  echo "$a${t}" > /run/ssh.state; log "SSH on at $a:22${t} (key-only, login runs the menu)"; }

case $1 in
  on)
    al=${2:-0}; tm=${3:-0}
    case $al$tm in *[!0-9]*) echo "usage: ssh.sh on <0|1> <minutes>"; exit 1;; esac
    [ $tm -le 10080 ] || { echo "timeout: at most 10080 minutes (7 days)"; exit 1; }
    start $tm || exit 1
    if [ $al = 1 ]; then printf 'SSH_BOOT=1\nSSH_TIMEOUT=%s\n' $tm > $C.new && mv $C.new $C && sync; else rm -f $C; fi;;
  off) rm -f $C; sync; running || [ -s $TP ] || exit 0; stop; /opt/vm/mgmt.sh down ssh > /dev/null; log "SSH off${2:+ ($2)}";;
  stop-timeout) rm -f $TP; stop; /opt/vm/mgmt.sh down ssh > /dev/null; log "SSH off (timeout): the address is given back";;
  boot)
    [ "$(sed -n 's/^SSH_BOOT=\([01]\)$/\1/p' $C 2>/dev/null)" = 1 ] || exit 0
    tm=$(sed -n 's/^SSH_TIMEOUT=\([0-9]*\)$/\1/p' $C); start ${tm:-0} || log "SSH (always on) did not start";;
  status)
    if running; then s="on at $(cat /run/ssh.state)"; [ -e $C ] && s="$s, also after reboot" || s="$s, until reboot"
    else s=off; fi
    echo "SSH $s; $( [ -s $K ] && grep -c . $K || echo 0) key(s)";;
  key)
    case $2 in
      list) n=0; [ -s $K ] && while read -r l; do n=$((n+1)); set -- $l
              echo "$n $1 SHA256:$(fp "$l") $(echo "$l" | cut -d' ' -f3-)"; done < $K;;
      fp) keyok "$3" || { echo "not a public key line"; exit 1; }; echo "SHA256:$(fp "$3")";;
      add) keyok "$3" || { echo "not a public key line"; exit 1; }
           [ -n "$(fp "$3")" ] || { echo "the key does not decode"; exit 1; }
           mkdir -p $D && chmod 700 $D
           k=$(echo "$3" | cut -d' ' -f1,2); grep -qF "$k" $K 2>/dev/null && { echo "already there"; exit 0; }
           echo "$3" >> $K && chmod 600 $K && sync && log "SSH key added: SHA256:$(fp "$3")";;
      del) case ${3:-x} in *[!0-9]*|0) echo "which key number?"; exit 1;; esac
           [ -s $K ] && [ $3 -le $(grep -c . $K) ] || { echo "no key $3"; exit 1; }
           l=$(sed -n "${3}p" $K); sed -i "${3}d" $K && sync && log "SSH key removed: SHA256:$(fp "$l")";;
      fetch) case $3 in http://*|https://*) ;; *) echo "URL: http:// or https://"; exit 1;; esac
           rm -f /run/ssh-fetched
           /opt/vm/mgmt.sh up keyfetch > /dev/null || { echo "no mgmt address"; exit 1; }
           wget -q -T 20 -O /run/ssh-fetched.raw "$3"; r=$?; /opt/vm/mgmt.sh down keyfetch > /dev/null
           [ $r = 0 ] || { rm -f /run/ssh-fetched.raw; echo "download failed"; exit 1; }
           head -c 65536 /run/ssh-fetched.raw | tr -d '\r' | while read -r l; do keyok "$l" && echo "$l"; done | head -20 > /run/ssh-fetched
           rm -f /run/ssh-fetched.raw; echo "$(grep -c . /run/ssh-fetched) key(s) downloaded";;
      *) echo "usage: ssh.sh key list|fp|add|del|fetch ..."; exit 1;;
    esac;;
  *) echo "usage: ssh.sh on|off|boot|status|key ..."; exit 1;;
esac
