# Third-party notices

This repository's own files (scripts, configuration, documentation) are licensed under
**GPL-2.0-only**, see [LICENSE](LICENSE). Files under `build/buildroot-ext/package/openbcm/` modify OpenBCM and are
additionally subject to the OpenBCM license below.

The repository contains no third-party source or binaries (only the public signing keys in `build/keys/`). The build scripts fetch the components below
from their upstream sites at build time; a built image contains them, each under its own license.

| Component | Version | Upstream | License | In the image as |
|---|---|---|---|---|
| Linux kernel | see `build/buildroot-ext/configs/nfx250_defconfig` | kernel.org | GPL-2.0 (with syscall note) | kernel |
| OpenBCM SDK | `sdk-6.5.27` @ `6d2330ce` | github.com/Broadcom-Network-Switching-Software/OpenBCM | Broadcom OpenBCM license, [LICENSES/OpenBCM-LICENSE.txt](LICENSES/OpenBCM-LICENSE.txt); the kernel BDE modules are GPL-2.0 per their source headers; bundled components, [LICENSES/OpenBCM-EXTLICENSE.txt](LICENSES/OpenBCM-EXTLICENSE.txt) | `bcm.user`, `linux-kernel-bde.ko`, `linux-user-bde.ko` |
| Buildroot (build system only) | see `build/versions.env` | buildroot.org | GPL-2.0 | — |
| musl libc | from the Buildroot release | musl.libc.org | MIT | `/lib/libc.so` |
| BusyBox | from the Buildroot release | busybox.net | GPL-2.0 | `/bin/busybox` |
| iproute2 (`ip`, `tc`) | from the Buildroot release | kernel.org | GPL-2.0 | `/opt/vf/ip`, `/opt/vf/tc` |
| QEMU and its libraries (glib, pixman, libffi, pcre2, zlib, libfdt, libseccomp) | from the Buildroot release, QEMU with our patch (`build/buildroot-ext/board/nfx250/patches/qemu`) | qemu.org and others | GPL-2.0 (some parts LGPL/BSD/MIT); libraries LGPL-2.1, MIT, BSD, zlib | `/opt/qemu` |
| SeaBIOS | see `build/buildroot-ext/package/seabios/seabios.mk` | seabios.org | LGPL-3.0 | `/opt/qemu/share` |
| flashrom | from the Buildroot release | flashrom.org | GPL-2.0 | `/sbin/flashrom` |
| pciutils (libpci, used by flashrom) | from the Buildroot release | kernel.org | GPL-2.0 | `/lib/libpci.so.3` |
| Intel CPU microcode (`06-56-03` only; binary, not built from source) | see `build/versions.env` | github.com/intel/Intel-Linux-Processor-Microcode-Data-Files | Intel's microcode license (redistribution allowed; `license` file in that repository) | built into the kernel (`intel-ucode/06-56-03`) |
| Dropbear (SSH, off unless turned on) | from the Buildroot release | matt.ucc.asn.au/dropbear | MIT-style | `/bin/dropbearmulti` |

Anyone distributing a built image must meet these licenses, including providing the corresponding source for the
GPL components (the pinned versions in `build/versions.env` and the upstream URLs above identify it).

The license texts in `LICENSES/` are copied verbatim: `GPL-2.0-only.txt` from the Linux kernel tree,
`OpenBCM-*.txt` from `Legal/` in the OpenBCM repository at the commit above.

Juniper, NFX, MX and Junos are trademarks of Juniper Networks; Broadcom is a trademark of Broadcom Inc.
Their use here only identifies the hardware. This project is not affiliated with or endorsed by them.
