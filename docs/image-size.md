# Image size

The underlay must stay as light as possible (see `CLAUDE.md`): `BOOTX64.EFI` well under 512 MB, ideally under
100 MB. Today it is about 23 MB. Any task that changes the image size updates the tables below.

## Now

| Item | Size | Notes |
|---|---:|---|
| **`BOOTX64.EFI`** | **22.8 MB** release, 22.9 MB dev | kernel + CPU microcode + initramfs + command line, one file |
| root (xz squashfs, inside the initramfs) | ≈ 14 MB | unpacked only as far as files are read; RAM holds the compressed root |
| `bcm.user` (OpenBCM, Greyhound only, static musl) | 38.8 MB raw | the largest component |
| VMM (QEMU 10.2.0, KVM only, with its libraries and firmware) | 31.8 MB raw, 5.0 MB in the xz root | kept (T100) |
| `ip` + `tc`, flashrom, BusyBox, musl `libc.so` | ≈ 3.5 MB raw together | |

## Baseline (T05, the first build, before any trimming; dev variant)

`BOOTX64.EFI` = kernel + gzip initramfs + builtin command line.

| Component | Raw bytes | gzip -9 bytes | Share of initramfs | Notes |
|---|---:|---:|---:|---|
| `bcm.user` (OpenBCM shell, static, stripped) | 174 360 368 | 32 117 584 | 60 % | built with `BCM_53400_A0` but still carries most of the SDK |
| QEMU libs (`/opt/qemu/lib`, 40+ shared libs) | 28 870 576 | 11 436 094 | 21 % | stopgap package: glibc, gnutls, libcrypto, glib, p11-kit … |
| QEMU binaries (`qemu-system-x86_64`, `qemu-img`) | 33 882 440 | 6 782 507 | 13 % | full distro QEMU |
| busybox (static) | 2 190 672 | 1 137 331 | 2 % | |
| dropbear (dev builds only) | 1 740 608 | 795 815 | 1.5 % | not in release images |
| flashrom (static) | 2 054 368 | 733 201 | 1.4 % | only needed for the Secure Boot unlock |
| QEMU firmware (`/opt/qemu/share`) | 968 704 | 348 530 | 0.7 % | |
| BDE modules (2 × `.ko`) | 260 928 | 58 149 | 0.1 % | |
| scripts and config | 16 124 | — | — | |
| **initramfs (dev, gzip)** | | **53 408 955** | | |
| **kernel alone** (EFI minus initramfs) | ≈ 12 200 000 | | | defconfig base, gzip, many unused drivers |
| **`BOOTX64.EFI` (dev)** | 65 590 784 | | | release variant: 64 792 064 |

## Where the size went (from 65 MB to 23 MB)

| Item | How (task) |
|---|---|
| `bcm.user` | Greyhound-only build (174 → 39.9 MB raw, T08, T09), then musl (38.8 MB, T110). `--gc-sections` not tried yet. |
| VMM | Buildroot QEMU against musl, KVM only (62 → 31.8 MB raw, T10). A static cloud-hypervisor would save about 2 MB more but lacks what transparent ports need (T100). |
| kernel | unused drivers, filesystems and protocols off (T28, T61, T114) |
| root | read-only xz squashfs instead of a gzip cpio (T11) |
| userland | one musl for everything, trimmed BusyBox (T110, T116) |

## History

| Task | `BOOTX64.EFI` release | initramfs gzip | Change |
|---|---:|---:|---|
| T05 | 64 792 064 | ≈ 52 600 000 | baseline (full OpenBCM) |
| T09 | 42 743 296 | 30 159 866 | Greyhound-only `bcm.user` (174 → 39.9 MB raw) is the default |
| T11 | dev 40 764 928 (was 44 373 504) | 27 534 151 (squashfs xz 26 329 088 inside) | read-only squashfs root (xz) instead of a gzip cpio; RAM holds the compressed root only |
| T10 | dev 25 474 560 (was 36 681 216) | 16 718 632 (squashfs xz 15 970 304 inside) | Buildroot userland: QEMU 10.2.0 against musl, KVM only, 11 small libraries (32.5 MB raw, was 62 MB with 40+ glibc libraries), SeaBIOS and option ROMs from source, no iPXE ROM; busybox 1.15 MB (was 2.5 MB, glibc) |
| T38 | dev 26 187 264 (+712 704) | 17 368 322 (squashfs xz 16 617 472 inside) | static iproute2 `tc` (1.66 MB raw) for the transparent per-port path; kernel tc core with clsact, matchall, mirred and vlan actions only |
| T110 | dev 23 778 816 (−2 408 448) | 15 012 075 (squashfs xz 14 262 272 inside) | everything from Buildroot against one musl: `bcm.user` static musl 38.8 MB raw (was 39.9 MB glibc), `ip` + `tc` dynamic 1.09 MB (were static, `tc` alone 1.66 MB), flashrom 0.92 MB, shared `libc.so` 0.62 MB, `libpci` and `libz` the only other libraries in `/lib`. xz on the initramfs instead of gzip -1 would save 0.1 MB (the root inside is already xz), so it stays gzip |
| T114 | dev 23 225 344 (−553 472) | 15 012 461 | kernel 1360 → 1315 built-in options: no netconsole/netpoll, BPF syscall, HID, PS/2 keyboard, PIIX, CD-ROM, macvlan, EFI mixed mode |
| T113 | dev 23 229 440 (+4 096) | — | dropbear 2026.91 → 2026.95 (dev images only) |
| T116 | dev 22 909 952 (−319 488); release 22 778 880 (was 23 094 272) | dev —; release 14 565 021 | busybox 402 → 308 applets (1 152 840 → 898 888 bytes): no package managers, servers, unused network clients, runit, UBI/NAND, console font/keymap tools; QEMU's `libz` is a link to `/lib` |
| T66 | dev 22 914 048 (+4 096) | — | `fled.sh` (front SYS/ALM/MST LEDs, 31 lines of shell) and its calls |
| T115 | dev 22 942 720 (+28 672) | — | CPU microcode `intel-ucode/06-56-03` (28 672 bytes) built into the kernel |
| T118 | dev 22 946 816 (+4 096) | — | `pled.sh` (port LED views) and the LED program's views |

RAM use matters as much as the file: the whole initramfs is unpacked into RAM at boot.
