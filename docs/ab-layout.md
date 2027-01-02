# A/B disk layout, upgrades and rollback

Status: **implemented.** The installer writes this layout (`install-disk.sh`), the upgrader writes the inactive
slot (`upgrade.sh`), and the health check confirms or rolls back (`slot.sh`). All of it passes in QEMU
(`build/test/qemu-{efiboot,install,health,upgrade}-test.sh`). On the NFX250 the layout is installed on the SSD and
boots (T74); the boot variable sequence passed on its firmware with the slots on a USB stick (T81). With the
slots on the SSD the firmware drops the slot entries from `BootOrder` (see
[Boot selection](#boot-selection-without-an-extra-bootloader)); `BootNext` still starts a slot there, and a complete
upgrade A→B with health check and confirm has run on the box (T121). Requirements: R32 (layout), R33 (upgrade to the inactive slot), R34 (health check and rollback), R35
(signed images, optional), R23 (read-only running root).

## What a slot is

The underlay is one EFI binary: kernel, initramfs and command line in one file (`BOOTX64.EFI`, about 23 MB). A
slot therefore needs no root filesystem of its own: it is **a small FAT32 partition that the firmware boots
directly**, holding that one file and its metadata. The running system lives in RAM (a read-only root from
the initramfs), so a slot is only read while the firmware loads it. "The running slot is
read-only" (R32) is therefore enforced by never mounting it: the underlay mounts only the *inactive* slot, and
only while an upgrade writes it.

## Partitions (internal SSD, GPT, 512-byte sectors)

| # | Label | Type | Size | Holds | Written by |
|---|---|---|---|---|---|
| 1 | `NFXESP` | EFI system, FAT32 | 128 MiB | `EFI/BOOT/BOOTX64.EFI`: a copy of the last known-good image, for firmware that falls back to the removable path | installer; confirm step after an upgrade |
| 2 | `NFXA` | EFI system, FAT32 | 128 MiB | slot A: `EFI/nfx/nfx.efi`, `version`, `sha256` | installer; upgrader when A is inactive |
| 3 | `NFXB` | EFI system, FAT32 | 128 MiB | slot B: same files | installer; upgrader when B is inactive |
| 4 | `NFXCFG` | Linux, ext2 | 64 MiB | `/cfg`: admin password hash, `vm.conf`, `ports.map`, `slot.state`, guest choice/URL | underlay at run time |
| 5 | `NFXVM` | Linux, ext2 | rest (≈ 93 GiB on a 100 GB SSD) | `/vm`: guest disks and installer ISOs | underlay at run time |

128 MiB per slot is more than 5 × today's image, room enough for growth (the upgrader refuses images over
120 MiB). Total fixed part: ≈ 450 MiB. Config and VM storage are never touched by a slot switch (R32).

`init` uses an internal `NFXCFG`/`NFXVM` only when an NFX partition of ours (`NFXESP`, `NFXA` or `NFXB`) is on
the same disk, so a disk with other contents is never mounted. (An earlier single-slot layout with a 1 GiB
`NFXESP` was never installed on a box; this layout replaced it.)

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

Checked on the NFX250's Insyde firmware with the slots on a USB stick (T81): `BootNext` is honoured for one
boot and deleted; `BootOrder` written from Linux is kept; entries added from Linux survive the firmware's own
boot-device enumeration; a TCO watchdog reset during the trial boot (feeder killed, reset about 60 s later)
lands in the `BootOrder` slot.

**With the slots on the internal SSD (T74)** the entries survive, but once the set of boot devices changed
(the stick removed) the firmware rebuilt `BootOrder` from its own entries (the SSD's default path, PXE, and
the stick while it is plugged in) and left "NFX A/B" out. The box then boots `NFXESP`'s copy, which is the
known-good image, so normal boots and rollback still land on the good slot. `BootNext` still starts a slot
whose entry is not in `BootOrder` (T121: from the stick, `BootNext` = "NFX A" booted slot A once, then the
firmware deleted `BootNext` and left `BootOrder` as it was), so the trial boot works as designed.

**Which slot is running** (`slot.sh current`) is read from the partition the firmware loaded the image from:
the GPT partition GUID in the hard-drive node of the `BootCurrent` entry's device path. `NFXA`/`NFXB` mean
that slot; `NFXESP` means its copy of the known-good slot (`good=` in `slot.state`); anything else (the
stick, PXE) means no slot, and the upgrader refuses. Matching the entry number alone is not enough: a normal
boot from the SSD comes through the firmware's own entry for the disk, not through "NFX A/B".

UEFI variables are written by one small script (`efiboot.sh`), limited to `BootOrder`, `BootNext` and the
project's own `Boot####` entries, and only by the installer and the upgrade and confirm steps.

## Upgrade, health check, rollback (R33, R34)

1. **Stage** (Admin → `u`, R36): fetch or read the image; check its sha256 (and, if signed images are
   added, the signature, R35, T90/T93) *before* anything is written; mount the inactive slot; write `nfx.efi.new`, `fsync`, rename to
   `nfx.efi`; write `version` and `sha256`; unmount. The running slot and `NFXESP` are not touched.
2. **Arm**: `slot.state` in `/cfg` records `good=A trying=B since=<time>`; set `BootNext` = slot B; reboot.
3. **Health check** in the new slot (`rootfs/opt/install/slot.sh boot`, started by `init`; T92): switch up, 14 VFs ready,
   guest serial shows its login prompt (`login:` in any case; RouterOS writes `CHR Login:`, and only once: when the console stays
   completely silent for 20 s the check sends an Enter, never after any output or while someone is attached, T138), all within 10 minutes (the box needs about 3 today: ~70 s to the underlay, ~110 s for the guest). The iTCO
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

Admin → `v` (and `install-disk.sh slots`) shows both slots with version, image sha256 and state (`running`,
`good`, `trying`, `failed`) and the slot that boots next; the main menu shows the last upgrade's result.

## Not covered here

Signing and verification (optional, T90/T93) and the guest's own upgrades (the guest OS does those itself).
An image given as a URL is fetched over the mgmt port with a DHCP address held only for the download, as for
guest images (T40). There is no update server: the person upgrading supplies the image and its sha256.
