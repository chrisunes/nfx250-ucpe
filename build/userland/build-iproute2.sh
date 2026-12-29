#!/bin/bash
# Static `ip` from iproute2: BusyBox ip cannot configure SR-IOV VFs (`ip link set <pf> vf N vlan/trust/spoofchk`).
# Needed for T30 (VF test) and T31 (VF setup). Only the `ip` binary goes into the image.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); . "$HERE/../versions.env"
V=$IPROUTE2_VERSION; mkdir -p "$NFX_BUILD"; cd "$NFX_BUILD"
U=https://mirrors.edge.kernel.org/pub/linux/utils/net/iproute2
[ -f iproute2-$V.tar.xz ] || wget -q $U/iproute2-$V.tar.xz
wget -q -O iproute2-sha256sums.asc $U/sha256sums.asc
grep " iproute2-$V.tar.xz\$" iproute2-sha256sums.asc | sha256sum -c -
rm -rf iproute2-$V; tar xf iproute2-$V.tar.xz; cd iproute2-$V
# no libmnl/libelf/selinux/libcap/libbpf: plain netlink only
# (configure finds optional libraries through pkg-config: hide it so none of them is linked)
PKG_CONFIG=false ./configure --libbpf_force off > "$NFX_BUILD/iproute2-conf.log" 2>&1
grep -q -E '^LDLIBS.*-l(elf|mnl|cap|selinux|bpf)' config.mk && { echo "optional libs still enabled"; exit 1; }
# top-level make sets the include paths; build only lib + ip
make -j"$(nproc)" SUBDIRS="lib ip" LDFLAGS=-static > "$NFX_BUILD/iproute2-build.log" 2>&1 \
  || { tail -30 "$NFX_BUILD/iproute2-build.log"; exit 1; }
strip ip/ip; file ip/ip | grep -q 'statically linked' || { echo "ip is not static"; exit 1; }
ls -l ip/ip; ip/ip -V
