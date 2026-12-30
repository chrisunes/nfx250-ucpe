#!/bin/bash
# Static `ip` and `tc` from iproute2: BusyBox ip cannot configure SR-IOV VFs (`ip link set <pf> vf N vlan/trust/spoofchk`)
# (T30, T31); `tc` sets up the transparent per-port path (T38: clsact + matchall + vlan/mirred actions).
# Only these two binaries go into the image.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); . "$HERE/../versions.env"; . "$HERE/../verify.sh"
V=$IPROUTE2_VERSION; mkdir -p "$NFX_BUILD"; cd "$NFX_BUILD"
U=https://mirrors.edge.kernel.org/pub/linux/utils/net/iproute2
[ -f iproute2-$V.tar.xz ] || wget -q $U/iproute2-$V.tar.xz
verify_sha256_signed iproute2-$V.tar.xz $U/sha256sums.asc kernelorg-autosigner
rm -rf iproute2-$V; tar xf iproute2-$V.tar.xz; cd iproute2-$V
# no libmnl/libelf/selinux/libcap/libbpf: plain netlink only
# (configure finds optional libraries through pkg-config: hide it so none of them is linked)
PKG_CONFIG=false ./configure --libbpf_force off > "$NFX_BUILD/iproute2-conf.log" 2>&1
grep -q -E '^LDLIBS.*-l(elf|mnl|cap|selinux|bpf)' config.mk && { echo "optional libs still enabled"; exit 1; }
# top-level make sets the include paths; build only lib, ip and tc. SHARED_LIBS=n: link types, qdiscs, filters
# and actions are found through a built-in symbol table (static-syms) instead of dlopen/dlsym, which a static
# binary cannot use (without it a static `ip link add ... type vlan` fails with "Garbage instead of arguments")
make -j"$(nproc)" SUBDIRS="lib ip tc" SHARED_LIBS=n LDFLAGS=-static > "$NFX_BUILD/iproute2-build.log" 2>&1 \
  || { tail -30 "$NFX_BUILD/iproute2-build.log"; exit 1; }
for b in ip/ip tc/tc; do strip $b; file $b | grep -q 'statically linked' || { echo "$b is not static"; exit 1; }; done
ls -l ip/ip tc/tc; ip/ip -V
