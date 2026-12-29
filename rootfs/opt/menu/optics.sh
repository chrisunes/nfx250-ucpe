#!/bin/sh
# optics.sh: read-only SFP / SFP+ identity and DOM (SFF-8472) of the optical front ports (R10b, T51).
#   optics.sh            table: vendor, part number, serial, wavelength, temperature, Vcc, Tx bias, Tx/Rx power
#   optics.sh raw <port> hex dump of the module's A0h and A2h pages, e.g. optics.sh raw ge-0/0/10
#   optics.sh speed <port>  10G or 1G (1000BASE-X) or 1GT (1000BASE-T, SGMII) from the module, 10G if none (T105)
#   optics.sh feed       one line per page and module, "a0|a2 <port> <hex bytes>", for the guest feed (T53)
# The cages hang off the host SMBus (i2c-0) behind the mux at 0x70 (hardware-notes.md): channel 2 = ge-0/0/10,
# 3 = ge-0/0/11, 4 = xe-0/0/12, 5 = xe-0/0/13. The only write is the mux channel select, put back to 0x00
# after each module. Module EEPROMs are never written. Calibration: internal only (external-calibrated
# modules show raw values, marked "ext").
BUS=0; MUX=0x70
chan() { case $1 in ge-0/0/10) echo 0x04;; ge-0/0/11) echo 0x08;; xe-0/0/12) echo 0x10;; xe-0/0/13) echo 0x20;; esac; }
lock() { i=0; while ! mkdir /run/optics.lock 2>/dev/null; do i=$((i+1)); [ $i -gt 50 ] && return 1; sleep 0.1; done; }
unlock() { i2cset -y $BUS $MUX 0x00 2>/dev/null; rmdir /run/optics.lock 2>/dev/null; }
# read <addr> <count> -> bytes 0..count-1 as decimal, space separated. The i801 SMBus has no plain I2C
# transfers, so this uses SMBus byte reads (i2cdump b mode); nothing if the module does not answer.
rd() { i2cdump -y -r 0x00-$(printf 0x%02x $(($2 - 1))) $BUS $1 b 2>/dev/null \
  | awk 'NR > 1 { for (i = 2; i <= 17; i++) if ($i ~ /^[0-9a-f][0-9a-f]$/) printf "%d ", ("0x" $i) + 0; else if ($i == "XX") bad = 1 }
         END { if (bad) exit 1 }'; }
# read one module: sets A0 (128 bytes) and A2 (112 bytes, DOM)
module() { c=$(chan $1); [ -n "$c" ] || return 1; lock || return 1
  i2cset -y $BUS $MUX $c 2>/dev/null; A0=$(rd 0x50 128); A2=$(rd 0x51 112); unlock; [ -n "$A0" ]; }
b() { echo "$2" | awk -v n=$1 '{print $(n + 1)}'; }                 # byte n (0-based) of a list
str() { echo "$3" | awk -v s=$1 -v l=$2 '{o = ""; for (i = s + 1; i <= s + l; i++) o = o sprintf("%c", ($i < 32 || $i > 126) ? 32 : $i); sub(/ +$/, "", o); print o}'; }
u16() { echo $(( $(b $1 "$2") * 256 + $(b $(($1 + 1)) "$2") )); }

table() {
  printf '  %-10s %-16s %-16s %-16s %5s %6s %5s %6s %7s %7s\n' Port Vendor "Part number" Serial nm "Temp C" "Vcc V" "Bias mA" "Tx dBm" "Rx dBm"
  for p in ge-0/0/10 ge-0/0/11 xe-0/0/12 xe-0/0/13; do
    if ! module $p; then printf '  %-10s %s\n' $p "no module"; continue; fi
    v=$(str 20 16 "$A0"); pn=$(str 40 16 "$A0"); sn=$(str 68 16 "$A0"); nm=$(u16 60 "$A0"); dm=$(b 92 "$A0")
    [ $(b 0 "$A0") = 3 ] || nm=-
    # copper / DAC modules (SFF-8472 byte 8 bit 2/3) carry no wavelength
    [ $(( $(b 8 "$A0") & 12 )) != 0 ] && nm=DAC
    # DOM: A2h answers. Byte 92 bit 6 should say so, but some modules (seen: a vendor-coded 850 nm SFP) leave
    # it clear and still have live A2h values; DACs have no A2h.
    if [ -z "$A2" ] || [ "$nm" = DAC ]; then
      printf '  %-10s %-16s %-16s %-16s %5s %s\n' $p "$v" "$pn" "$sn" $nm "no DOM"; continue; fi
    t=$(u16 96 "$A2"); [ $t -ge 32768 ] && t=$((t - 65536)); vc=$(u16 98 "$A2"); bi=$(u16 100 "$A2"); tx=$(u16 102 "$A2"); rx=$(u16 104 "$A2")
    ext=""; [ $(( dm & 16 )) != 0 ] && ext=" ext"
    awk -v p=$p -v v="$v" -v pn="$pn" -v sn="$sn" -v nm=$nm -v t=$t -v vc=$vc -v bi=$bi -v tx=$tx -v rx=$rx -v e="$ext" 'function lg(m,  d, z, s, t, k) { d = 0; while (m >= 10) { m /= 10; d++ } while (m < 1) { m *= 10; d-- }
        z = (m - 1) / (m + 1); s = 0; t = z; for (k = 1; k < 40; k += 2) { s += t / k; t *= z * z }
        return d + 2 * s / 2.302585093 }   # log10 without awk math support (busybox)
      function dbm(x) { return x > 0 ? sprintf("%7.2f", 10 * lg(x / 10000)) : "   -inf" }
      BEGIN { printf "  %-10s %-16s %-16s %-16s %5s %6.1f %5.2f %6.2f %s %s%s\n", p, v, pn, sn, nm, t / 256, vc / 10000, bi / 500, dbm(tx), dbm(rx), e }'
  done
}

# SFF-8472 A0h: byte 3 high nibble = 10G Ethernet codes, byte 6 = 1G codes (bit 3 1000BASE-T, bits 0-2 SX/LX/CX),
# byte 8 bits 2/3 = passive/active copper (DAC, 10G), byte 12 = nominal rate in 100 Mb/s
speed() { module "$1" || { echo 10G; return; }
  e10=$(( $(b 3 "$A0") & 0xf0 )); e1=$(b 6 "$A0"); cu=$(( $(b 8 "$A0") & 12 )); br=$(b 12 "$A0")
  if [ $e10 != 0 ] || [ $cu != 0 ]; then echo 10G
  elif [ $(( e1 & 8 )) != 0 ]; then echo 1GT
  elif [ $(( e1 & 7 )) != 0 ] || { [ $br -ge 10 ] && [ $br -le 30 ]; }; then echo 1G
  else echo 10G; fi; }

case ${1:-} in
  speed) speed "${2:-}";;
  raw) module "${2:-}" || { echo "optics: no module or unknown port: ${2:-} (ge-0/0/10, ge-0/0/11, xe-0/0/12, xe-0/0/13)"; exit 1; }
       echo "A0h:"; echo $A0 | awk '{for (i = 1; i <= NF; i++) printf "%02x%s", $i, (i % 16) ? " " : "\n"}'
       echo "A2h:"; echo $A2 | awk '{for (i = 1; i <= NF; i++) printf "%02x%s", $i, (i % 16) ? " " : "\n"}'; echo;;
  feed) for p in ge-0/0/10 ge-0/0/11 xe-0/0/12 xe-0/0/13; do module $p || continue
          echo "a0 $p $(echo $A0 | awk '{for (i = 1; i <= NF; i++) printf "%02x", $i}')"
          [ -n "$A2" ] && echo "a2 $p $(echo $A2 | awk '{for (i = 1; i <= NF; i++) printf "%02x", $i}')"; done;;
  *) table;;
esac
