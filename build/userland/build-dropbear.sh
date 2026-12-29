#!/bin/bash
# DEV BUILDS ONLY. Static dropbear for key-only SSH while developing the underlay.
# The release underlay has no remote services (SPEC R20); see docs/TASKS.md T60.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); . "$HERE/../versions.env"; . "$HERE/../verify.sh"
D=$DROPBEAR_VERSION; mkdir -p "$NFX_BUILD"; cd "$NFX_BUILD"
DU=https://matt.ucc.asn.au/dropbear/releases/dropbear-$D.tar.bz2
[ -f dropbear-$D.tar.bz2 ] || wget -q $DU
verify_detached dropbear-$D.tar.bz2 $DU.asc dropbear
rm -rf dropbear-$D; tar xjf dropbear-$D.tar.bz2; cd dropbear-$D
./configure --enable-static --disable-zlib --disable-lastlog --disable-utmp --disable-utmpx --disable-wtmp \
  --disable-wtmpx --disable-pam --disable-syslog > "$NFX_BUILD/dropbear-conf.log" 2>&1
make -j"$(nproc)" PROGRAMS="dropbear dropbearkey scp" MULTI=1 STATIC=1 > "$NFX_BUILD/dropbear-build.log" 2>&1 \
  || { tail -30 "$NFX_BUILD/dropbear-build.log"; exit 1; }
strip dropbearmulti; ls -l dropbearmulti
