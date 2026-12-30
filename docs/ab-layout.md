# A/B disk layout (design, T80)

Status: **design accepted by the owner (T80).** The boot selection is proven (T81): `rootfs/opt/install/efiboot.sh`
writes the variables, `build/test/qemu-efiboot-test.sh` checks it under OVMF, and the same sequence passed on the
lab unit's Insyde firmware. T82 changes the installer. Requirements: R32 (layout), R33 (upgrade to the inactive slot), R34 (health check and
rollback), R35 (owner-signed images), R23 (read-only running root).

## What a slot is

The underlay is one EFI binary: kernel, initramfs and command line in one file (`BOOTX64.EFI`, 36 MB today,
"tens of MB" after T10). A slot therefore needs no root filesystem of its own: it is **a small FAT32 partition
that the firmware boots directly**, holding that one file and its metadata. The running system lives in RAM
(squashfs from the initramfs), so a slot is only read while the firmware loads it. "The running slot is
read-only" (R32) is therefore enforced by never mounting it: the underlay mounts only the *inactive* slot, and
only while an upgrade writes it.

## Partitions (internal SSD, GPT, 512-byte sectors)

| # | Label | Type | Size | Holds | Written by |
|---|---|---|---|---|---|
| 1 | `NFXESP` | EFI system, FAT32 | 128 MiB | `EFI/BOOT/BOOTX64.EFI`: a copy of the last known-good image, for firmware that falls back to the removable path | installer; confirm step after an upgrade |
| 2 | `NFXA` | EFI system, FAT32 | 128 MiB | slot A: `EFI/nfx/nfx.efi`, `version`, `sha256` | installer; upgrader when A is inactive |
| 3 | `NFXB` | EFI system, FAT32 | 128 MiB | slot B: same files | installer; upgrader when B is inactive |
| 4 | `NFXCFG` | Linux, ext2 | 64 MiB | `/cfg`: admin password hash, `vm.conf`, `ports.map`, `slot.state`, guest choice/URL | underlay at run time |
| 5 | `NFXVM` | Linux, ext2 | rest (≈ 92 GiB on the lab unit) | `/vm`: guest disks and installer ISOs | underlay at run time |

128 MiB per slot is 3.5 × today's image and leaves room for T10's image and a second kernel if ever needed.
Total fixed part: ≈ 450 MiB of a 93 GiB disk. Config and VM storage are never touched by a slot switch (R32).

### Relation to T70

T70's layout (`NFXESP` 1 GiB, `NFXCFG`, `NFXVM`) has no room for slots. Nothing has been installed with it
yet (T74 is still open), so **T82 replaces the T70 layout instead of migrating it**: the owner should run T74
only after T82, or accept reinstalling then. `init`'s rule stays as it is: an internal `NFXCFG`/`NFXVM` is used
only when an NFX partition of ours (now `NFXESP`, `NFXA` or `NFXB`) is on the same disk.

## Boot selection without an extra bootloader

The firmware already has everything needed:

- One UEFI boot entry per slot (`Boot####` = "NFX A" → `NFXA:\EFI\nfx\nfx.efi`, "NFX B" → `NFXB:…`), and one
  for `NFXESP`'s fallback path. `BootOrder` = known-good slot first, the other slot second, then the
  removable stick (recovery).
- **Trying a new slot uses `BootNext`**, which the firmware honours for exactly one boot and then deletes. If
  that boot does not confirm, the next reset — a reboot by the health check, or the iTCO hardware watchdog if
  the new underlay hangs — boots `BootOrder`'s first entry again: the known-good slot. **No counter has to be
  kept across resets**, so a failed upgrade cannot leave the box without a bootable slot (R34).
- **Confirming** rewrites `BootOrder` with the new slot first and copies its image to `NFXESP`.

Proven on the Insyde firmware (T81): `BootNext` is honoured for one boot and deleted; `BootOrder` written from Linux
is kept; entries added from Linux survive the firmware's own boot-device enumeration; a TCO watchdog reset during
the trial boot (feeder killed, reset about 60 s later) lands in the `BootOrder` slot. Still open: Secure Boot
acceptance of owner-signed slot images (T72, T90–T92). The fallback (systemd-boot with boot-counting file names)
is not needed.

Writing UEFI variables is new for this project (today efivarfs is only read). It is limited to `BootOrder`,
`BootNext` and the project's own `Boot####` entries, done by one small script, and only in the upgrade and
confirm steps.

## Upgrade, health check, rollback (R33, R34)

1. **Stage** (Admin → Upgrade underlay, R36): fetch or read the image; verify the owner's signature (R35;
   T90–T92) *before* anything is written; mount the inactive slot; write `nfx.efi.new`, `fsync`, rename to
   `nfx.efi`; write `version` and `sha256`; unmount. The running slot and `NFXESP` are not touched.
2. **Arm**: `slot.state` in `/cfg` records `good=A trying=B since=<time>`; set `BootNext` = slot B; reboot.
3. **Health check** in the new slot (`rootfs/opt/install/slot.sh boot`, started by `init`; T92): switch up, 14 VFs ready,
   guest serial shows its login prompt, all within 10 minutes (the box needs about 3 today: ~70 s to the underlay, ~110 s for the guest). The iTCO
   watchdog stays armed by `watchdogd` throughout, so a hang resets the box. The time limit is
   `HEALTH_TIMEOUT` in `/cfg/health.conf` (seconds, default 600). Without the switch chip (QEMU) the switch
   and VF checks are skipped; without an installed guest (or with `nfx.vm=off`) the guest check is skipped.
4. **Confirm** on success: `BootOrder` = B first, A second; copy B's image to `NFXESP`;
   `slot.state` = `good=B`. **On failure or timeout**: log the reason in `/cfg/slot.state`, reboot → the
   firmware boots A, which sees `trying=B` without `good=B` and shows "upgrade to <version> failed: <reason>"
   in the menu.

A slot booted from `BootOrder` (not on trial) does not run the health-check timer: a box that is just slow to
bring up a guest is never rebooted into the other slot.

## Status view (R36, P7)

`Admin → Upgrade underlay` shows both slots with version, image sha256 and state (`running`, `good`,
`trying`, `failed`), the slot that boots next, and the last upgrade's result.

## Not covered here

Signing and verification (T90–T92), fetching images over the network (needs a decision on how a release
image reaches the network at all, like T40), and the guest's own upgrades (the guest OS does those itself).
