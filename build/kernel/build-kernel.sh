#!/bin/bash
# Fetch, verify and configure the underlay kernel from kernel.org.
#   build-kernel.sh            -> prepares $NFX_BUILD/linux-$LINUX_VERSION with nfx-6.12.config and builds modules
#                                 (Module.symvers is needed by the OpenBCM BDE modules)
# The final bzImage (with embedded initramfs) is built by build/image/build-efi.sh.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); . "$HERE/../versions.env"
V=$LINUX_VERSION; mkdir -p "$NFX_BUILD"; cd "$NFX_BUILD"
if [ ! -f linux-$V.tar.xz ]; then
  wget -q https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-$V.tar.xz
fi
wget -q -O sha256sums.asc https://cdn.kernel.org/pub/linux/kernel/v6.x/sha256sums.asc
grep " linux-$V.tar.xz\$" sha256sums.asc | sha256sum -c -
[ -d linux-$V ] || tar xf linux-$V.tar.xz
cd linux-$V
# our kernel patches (idempotent: skipped when already applied)
for p in "$HERE"/patches/*.patch; do
  if patch -p1 -N --dry-run -s < "$p" >/dev/null 2>&1; then patch -p1 -N -s < "$p"
  else patch -p1 -R --dry-run -s < "$p" >/dev/null 2>&1 || { echo "patch does not apply: $p"; exit 1; }; fi
done
cp "$HERE/nfx-6.12.config" .config
# The initramfs is embedded later by build-efi.sh; start without one.
scripts/config --set-str INITRAMFS_SOURCE ""
make -s olddefconfig
# Notable choices in nfx-6.12.config (see docs/hardware-notes.md):
#   X86_X2APIC=y        Junos leaves the CPU in x2APIC mode (needed for kexec from Junos)
#   SERIAL_8250_PNP off  the BIOS ACPI _DSD gives COM1 a wrong clock (2457600) -> garbage at 9600
#   CMDLINE builtin      console=ttyS0,9600n8 intel_iommu=on iommu=pt panic=10 (no memmap=: crashes with the EFI stub)
#                        ixgbe.underlay_tpid=0x9100 (patches/0001; must match "dtag tpid" in rootfs/opt/bcm/vlans.soc)
# vmlinux first: modpost needs it to resolve symbols in a fresh tree
make -j"$(nproc)" vmlinux modules >"$NFX_BUILD/kernel-modules.log" 2>&1 || { tail -30 "$NFX_BUILD/kernel-modules.log"; exit 1; }
ls -l Module.symvers
