# Third-party notices

This repository's own files (scripts, configuration, documentation) are licensed under
**GPL-2.0-only**, see [LICENSE](LICENSE). Files under `build/openbcm/patches/` modify OpenBCM and are
additionally subject to the OpenBCM license below.

The repository contains no third-party source or binaries. The build scripts fetch the components below
from their upstream sites at build time; a built image contains them, each under its own license.

| Component | Version | Upstream | License | In the image as |
|---|---|---|---|---|
| Linux kernel | see `build/versions.env` | kernel.org | GPL-2.0 (with syscall note) | kernel |
| OpenBCM SDK | `sdk-6.5.27` @ `6d2330ce` | github.com/Broadcom-Network-Switching-Software/OpenBCM | Broadcom OpenBCM license, [LICENSES/OpenBCM-LICENSE.txt](LICENSES/OpenBCM-LICENSE.txt); the kernel BDE modules are GPL-2.0 per their source headers; bundled components, [LICENSES/OpenBCM-EXTLICENSE.txt](LICENSES/OpenBCM-EXTLICENSE.txt) | `bcm.user`, `linux-kernel-bde.ko`, `linux-user-bde.ko` |
| BusyBox | build host's `busybox-static` | busybox.net | GPL-2.0 | `/bin/busybox` |
| QEMU | build host's `qemu-system-x86` | qemu.org | GPL-2.0 (some parts LGPL/BSD/MIT) | `/opt/qemu` |
| SeaBIOS | build host's `seabios` | seabios.org | LGPL-3.0 | `/opt/qemu/share` |
| glibc and other shared libraries packaged with QEMU | build host | various | LGPL-2.1 and others | `/opt/qemu/lib` |
| flashrom | see `build/versions.env` | flashrom.org | GPL-2.0 | `/sbin/flashrom` |
| pciutils (libpci, linked into flashrom) | see `build/versions.env` | kernel.org | GPL-2.0 | — |
| Dropbear (dev builds only) | see `build/versions.env` | matt.ucc.asn.au/dropbear | MIT-style | `/bin/dropbearmulti` |

Anyone distributing a built image must meet these licenses, including providing the corresponding source for the
GPL components (the pinned versions in `build/versions.env` and the upstream URLs above identify it).

The license texts in `LICENSES/` are copied verbatim: `GPL-2.0-only.txt` from the Linux kernel tree,
`OpenBCM-*.txt` from `Legal/` in the OpenBCM repository at the commit above.

Juniper, NFX, MX and Junos are trademarks of Juniper Networks; Broadcom is a trademark of Broadcom Inc.
Their use here only identifies the hardware. This project is not affiliated with or endorsed by them.
