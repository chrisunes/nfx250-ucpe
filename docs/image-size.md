# Image size

The underlay must stay as light as possible (see `CLAUDE.md`). This file is the baseline and the budget.
Any task that changes the image size updates the tables below.

## Baseline (T05, from the T03 build, dev variant)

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

## Budget

| Item | Now | Target | How (task) |
|---|---:|---:|---|
| `bcm.user` | 174 MB raw (51 MB with the Greyhound profile, T08, verified on the box) | < 40 MB raw | make T08 the default, then a phymod SerDes subset (T09) |
| VMM incl. libraries | 62 MB raw | < 6 MB | one static minimal VMM (T100), built by Buildroot (T10) |
| kernel | ≈ 12 MB | < 6 MB | drop unused drivers/filesystems/protocols (T61); IPv6 already gone (T28) |
| flashrom | 2 MB | 0 in release | dev/unlock image only |
| compression | gzip | xz or zstd | kernel + initramfs compression (T10) |
| **`BOOTX64.EFI` release** | **65 MB** | **< 20 MB** | all of the above |

RAM use matters as much as the file: the whole initramfs is unpacked into RAM at boot.
