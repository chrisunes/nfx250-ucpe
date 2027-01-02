# How the image is built

`build/build.sh` produces `BOOTX64.EFI` in one reproducible Buildroot build. Everything in the image is built
from source fetched at build time and checked against pinned checksums or signatures (`build/versions.env`,
`build/keys/`). The one exception is the CPU microcode: Intel's redistributable binary for the NFX250's CPU
only, fetched and checked by sha256. No host binaries end up in the image.

## Steps

1. `build/buildroot.sh` fetches Buildroot (2026.02.x LTS, signature-checked) and builds the
   `nfx250_defconfig` configuration with the external tree in `build/buildroot-ext/`.
2. Buildroot builds the musl toolchain, the kernel, BusyBox, QEMU, SeaBIOS, OpenBCM, iproute2, flashrom and
   (dev images only) dropbear, and installs them with `rootfs/` as the overlay into `br/target`.
3. `build/image/build-initramfs.sh` makes the read-only root (xz squashfs) and the initramfs from `br/target`.
   `build/qemu/package-qemu.sh` adds QEMU's option ROMs, built from source.
4. `build/image/build-efi.sh` embeds the initramfs and the kernel command line in the kernel: the result is the
   single EFI executable `BOOTX64.EFI`.
5. `build/test/check-no-identity.sh` checks that no host user, host name or path leaked into the image, and
   `build/test/qemu-efi-test.sh` boots it under QEMU/OVMF until `nfx-ucpe: READY`.

The same commit gives the same `BOOTX64.EFI`, byte for byte (fixed timestamps through `SOURCE_DATE_EPOCH`, no
build paths, a neutral build identity, a sorted cpio). A clean build takes about 12 minutes on 16 cores, and about 5 with a warm ccache.

## Layout

```
build/
  build.sh                          entry point; dev options as environment variables (see README)
  buildroot.sh                      fetch and verify Buildroot, run it with the external tree
  versions.env                      pinned versions and checksums of every source
  keys/                             public keys used to check upstream signatures
  buildroot-ext/                    BR2_EXTERNAL tree
    configs/nfx250_defconfig        the one supported configuration
    board/nfx250/linux.config       kernel configuration
    board/nfx250/busybox.config     BusyBox configuration
    board/nfx250/patches/           kernel patches (ixgbe S-tag uplinks, ixgbevf link-local option, …)
    board/nfx250/patches/qemu/      QEMU patch: virtio-net speed/duplex can change while the guest runs (T136)
    package/openbcm/                OpenBCM at a pinned commit, Greyhound only, with its patches and LED program
    package/seabios/                SeaBIOS for BIOS-booting guests
  image/                            assemble the root, the initramfs and BOOTX64.EFI
  qemu/                             QEMU option ROMs
  test/                             build checks and QEMU tests
  vmm/                              cloud-hypervisor build, kept outside the image (see vmm-decision.md)
rootfs/                             the underlay's own files (overlay)
```

## Configuration choices

| Area | Choice | Why |
|---|---|---|
| C library | musl | small binaries |
| init / shell | BusyBox, static, own `inittab` | nothing else needed |
| kernel | 6.12 LTS, own config, CPU microcode built in | only the drivers the box needs ([hardening.md](hardening.md) R25) |
| root | xz squashfs inside a small initramfs, embedded in the kernel | smallest; read-only root in RAM (R23) |
| VMM | QEMU, KVM only, seccomp | guest `ethtool` speed and link state on transparent ports ([vmm-decision.md](vmm-decision.md)) |
| VF setup | `ip` and `tc` from iproute2 | BusyBox `ip` cannot set VF options |
| switch | OpenBCM `bcm.user` for the BCM56063 (Greyhound) only, plus its BDE modules | the largest component; trimmed to one chip family |
| SSH | dropbear in every image; release images start it only when turned on in Admin (T126), dev images (`NFX_DEV_SSH_PUBKEY`) at boot on a fixed address | R20 |
| left out | IPv6, unused drivers and filesystems, package manager, interpreters | size and attack surface |

Sizes and their history: [image-size.md](image-size.md).
