# Buildroot plan (T10)

**Status (2026-12-30, T10 done):** `build/buildroot.sh` builds Buildroot 2026.02.3 (LTS, signature-checked) with the external tree in `build/buildroot-ext/`: musl toolchain, static BusyBox (our config), QEMU 10.2.0 (KVM only, seccomp) and SeaBIOS from source. `build/qemu/package-qemu.sh` takes QEMU from it and assembles QEMU's option ROMs from source; there is no iPXE ROM. The host-busybox and packaged-QEMU stopgaps are gone. **T110 (2026-12-30):** the kernel (`board/nfx250/linux.config` + `patches/linux/`, hash-checked 6.12.123), OpenBCM (`package/openbcm`, local site from the pinned sparse checkout, patches applied by a post-rsync hook, built with the musl toolchain), iproute2 `ip`/`tc`, flashrom (internal programmer only) and dev-only dropbear are Buildroot packages too (dropbear built from a newer signed upstream release through `DROPBEAR_OVERRIDE_SRCDIR`, T113); `build/kernel`, `build/openbcm` and `build/userland` are gone and `build/image/` only assembles the image from `br/target`. The VMM is still QEMU (T100). Clean build on 16 cores: 11.5 min (5.4 min with a warm ccache).

Goal: replace the host-tool stopgaps (Ubuntu's busybox, packaged distro QEMU with 40+ shared libraries) with
one reproducible Buildroot build that produces `BOOTX64.EFI` within the size budget in `docs/image-size.md`.

## Layout

```
buildroot/                         BR2_EXTERNAL tree (in this repo)
  external.desc, external.mk, Config.in
  configs/nfx250_defconfig         the one supported configuration
  board/nfx250/
    linux.config                   = build/kernel/nfx-6.12.config (single source, symlink or copy at build)
    rootfs-overlay/                = rootfs/ (init, inittab, opt/bcm/*.soc|sh, opt/vm)
    post-image.sh                  embed initramfs + builtin cmdline -> BOOTX64.EFI, run the QEMU smoke test
  package/
    openbcm/                       OpenBCM at the pinned commit + patches/ + Make.local (Greyhound only)
    cloud-hypervisor/              per T100 (check first whether upstream Buildroot already has a package)
build/buildroot.sh                 fetch pinned Buildroot release, make nfx250_defconfig, make
```

## Configuration choices

| Area | Choice | Why |
|---|---|---|
| C library | musl | small static binaries |
| init / shell | BusyBox, static, our `inittab` | as today, nothing else |
| kernel | our `nfx-6.12.config`, built by Buildroot | one kernel config for both paths |
| rootfs | cpio, **xz** (or zstd) compressed, embedded in the kernel | smaller than gzip; RAM-only root |
| VMM | cloud-hypervisor (T100), no QEMU | size budget, R37 |
| VF setup | minimal `ip` from iproute2 (only `ip link set … vf …` is missing from BusyBox) | needed for T31 |
| OpenBCM | Greyhound-only `bcm.user` + BDE modules | largest component today |
| dev extras | dropbear, flashrom only with `NFX_DEV=1` | not in release (R20) |
| removed | IPv6 (T28), unused drivers/filesystems (T61) | lightness, no traffic on customer ports |

## Order of work

1. T100 decides the VMM (needs a Rust toolchain on the build host).
2. External tree with BusyBox + kernel + overlay only; QEMU smoke test passes (`nfx-ucpe: READY`).
3. Add the OpenBCM package; switch comes up on the box.
4. Add the VMM; the guest boots on the box.
5. Remove `build/qemu/package-qemu.sh` and the host-busybox path from `build/image/build-initramfs.sh`.
6. Record sizes in `docs/image-size.md`.
