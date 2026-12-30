#!/bin/sh
# efiboot.sh: the only writer of UEFI boot variables in this project (T81, docs/ab-layout.md). It touches
# BootNext, BootOrder and Boot#### entries it is told to, nothing else; efivarfs is remounted read-write only
# for the write and read-only again after it.
#   efiboot.sh list                          BootCurrent, BootNext, BootOrder and every Boot#### entry
#   efiboot.sh add <label> <partition> <path>  new entry, e.g. add "NFX A" /dev/sda2 '\EFI\nfx\nfx.efi';
#                                            prints its number (hex, 4 digits). GPT or MBR disks.
#   efiboot.sh find <label>                  number of the first entry with that label
#   efiboot.sh next <num>                    boot <num> once, on the next boot only
#   efiboot.sh order <num>[,<num>...]        set BootOrder
#   efiboot.sh del <num>                     delete Boot<num> (and drop it from BootOrder)
# Numbers are hex as in the variable names (0001, 000A). A variable is 4 attribute bytes + data.
G=8be4df61-93ca-11d2-aa0d-00e098032b8c; E=/sys/firmware/efi/efivars
grep -q " $E " /proc/mounts || mount -t efivarfs -o ro none $E 2>/dev/null
[ -d $E ] || { echo "efiboot: no EFI variables (not booted by UEFI?)"; exit 1; }

b() { printf "\\$(printf %03o $(( $1 & 255 )))"; }
u16() { b $1; b $(($1 >> 8)); }
u32() { u16 $(($1 & 65535)); u16 $((($1 >> 16) & 65535)); }
u64() { u32 $(($1 & 0xffffffff)); u32 $((($1 >> 32) & 0xffffffff)); }
str16() { s=$1; while [ -n "$s" ]; do c=${s%"${s#?}"}; s=${s#?}; u16 $(printf %d "'$c"); done; u16 0; }
bytes() { for x in $*; do b $x; done; }
# rd <file> <offset> <count>: decimal bytes
rd() { dd if=$1 bs=1 skip=$2 count=$3 2>/dev/null | od -An -tu1 -v; }
le() { v=0; m=1; for x in $*; do v=$((v + x * m)); m=$((m * 256)); done; echo $v; }
var() { echo $E/$1-$G; }
data() { [ -f $(var $1) ] && rd $(var $1) 4 65536; }          # variable data without the attributes
hex4() { printf %04X $((0x$1)); }

wr() {  # wr <name>: write stdin as the variable's data (attributes NV+BS+RT), atomically
  t=/run/efiboot.$$; { u32 7; cat; } > $t
  mount -o remount,rw $E || { rm -f $t; return 1; }
  [ -f $(var $1) ] && chattr -i $(var $1) 2>/dev/null
  cat $t > $(var $1); r=$?; rm -f $t
  mount -o remount,ro $E; return $r; }
rm_var() { mount -o remount,rw $E || return 1; chattr -i $(var $1) 2>/dev/null; rm -f $(var $1); r=$?; mount -o remount,ro $E; return $r; }

label() {  # description of Boot<num>: UTF-16 after attributes(4) + FilePathListLength(2)
  data Boot$1 | awk '{for (i = 1; i <= NF; i++) a[n++] = $i} END {for (i = 6; i + 1 < n; i += 2) {c = a[i] + 256 * a[i+1]; if (c == 0) break; printf "%c", (c < 128 ? c : 63)}}'; }
order() { data BootOrder | awk '{for (i = 1; i + 1 <= NF; i += 2) printf "%04X ", $i + 256 * $(i+1)}'; }

case ${1:-list} in
  list)
    echo "BootCurrent: $(data BootCurrent | awk '{printf "%04X", $1 + 256 * $2}')"
    echo "BootNext:    $(data BootNext | awk '{printf "%04X", $1 + 256 * $2}')"
    echo "BootOrder:   $(order)"
    for f in $E/Boot[0-9A-F][0-9A-F][0-9A-F][0-9A-F]-$G; do [ -f $f ] || continue
      n=${f#$E/Boot}; n=${n%%-*}; echo "Boot$n  $(label $n)"; done;;
  find)
    for f in $E/Boot[0-9A-F][0-9A-F][0-9A-F][0-9A-F]-$G; do [ -f $f ] || continue
      n=${f#$E/Boot}; n=${n%%-*}; [ "$(label $n)" = "$2" ] && { echo $n; exit 0; }; done; exit 1;;
  add)
    [ $# -eq 4 ] || { echo "usage: efiboot.sh add <label> <partition> <path>"; exit 1; }
    p=${3#/dev/}; s=/sys/class/block/$p; [ -f $s/partition ] || { echo "efiboot: $3 is not a partition"; exit 1; }
    d=/dev/$(basename $(readlink -f $s/..)); pn=$(cat $s/partition); st=$(cat $s/start); sz=$(cat $s/size)
    if [ "$(rd $d 450 1 | tr -d ' ')" = 238 ]; then          # protective MBR type 0xEE: GPT
      ent=$(le $(rd $d $((512 + 72)) 8)); esz=$(le $(rd $d $((512 + 84)) 4))
      sig=$(rd $d $((ent * 512 + (pn - 1) * esz + 16)) 16); mt=2; stp=2
    else
      sig="$(rd $d 440 4) 0 0 0 0 0 0 0 0 0 0 0 0"; mt=1; stp=1
    fi
    n=0; while [ -f $(var Boot$(printf %04X $n)) ]; do n=$((n + 1)); done; id=$(printf %04X $n)
    fl=$((42 + 4 + 2 * (${#4} + 1) + 4))
    { u32 1; u16 $fl; str16 "$2"
      b 4; b 1; u16 42; u32 $pn; u64 $st; u64 $sz; bytes $sig; b $mt; b $stp          # HD media path
      b 4; b 4; u16 $((4 + 2 * (${#4} + 1))); str16 "$4"                              # file path
      b 0x7f; b 0xff; u16 4; } | wr Boot$id || { echo "efiboot: write failed"; exit 1; }
    echo $id;;
  next)  u16 $((0x$2)) | wr BootNext;;
  order) o=$(echo $2 | tr ',' ' '); for x in $o; do u16 $((0x$x)); done | wr BootOrder;;
  del)
    id=$(hex4 $2); rest=""; for x in $(order); do [ $x = $id ] || rest="$rest $x"; done
    for x in $rest; do u16 $((0x$x)); done | wr BootOrder; rm_var Boot$id;;
  *) sed -n '2,12p' $0; exit 1;;
esac
