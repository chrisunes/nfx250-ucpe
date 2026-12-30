# Installing on the internal SSD, and going back

The underlay normally runs from a USB stick and never touches the internal SSD, which holds the vendor OS.
`/opt/install/install-disk.sh` (T70, T82) puts the underlay on the SSD instead, so the box boots without the stick.
**Installing erases the whole SSD, vendor OS included.** Read [Before you install](#before-you-install) first.

## What the installer writes

One GPT on the target disk, five partitions: the A/B layout of [ab-layout.md](ab-layout.md).

| # | Label | Size | Filesystem | Mounted at | Holds |
|---|---|---|---|---|---|
| 1 | `NFXESP` | 128 MiB | FAT32, EFI system partition | (not mounted) | `EFI/BOOT/BOOTX64.EFI`: a copy of the known-good slot, for firmware that boots the default path |
| 2 | `NFXA` | 128 MiB | FAT32, EFI system partition | (not mounted) | slot A: `EFI/nfx/nfx.efi` (the underlay: kernel + read-only root in one file), `version`, `sha256` |
| 3 | `NFXB` | 128 MiB | FAT32, EFI system partition | (not mounted) | slot B: the same; the installer puts the same image in both slots |
| 4 | `NFXCFG` | 64 MiB | ext2 | `/cfg` | settings (admin password hash, VM settings, port map, `slot.state`) |
| 5 | `NFXVM` | rest | ext2 | `/vm` | guest disks and ISOs (`/vm/vyos/…`) |

- The installer adds the UEFI boot entries "NFX A" and "NFX B" (`/opt/install/efiboot.sh`, T81) and puts them
  first in `BootOrder` (A, B, then the entries that were there). If the firmware loses its variables, it
  still boots `NFXESP`'s default path `EFI/BOOT/BOOTX64.EFI`.
- `install-disk.sh slots` lists both slots with version, image sha256 and state (running, good, trying, boots
  next); it mounts the slot partitions read-only for a moment and writes nothing.
- The GPT is written by the shell script itself (busybox `xxd` + `crc32`), so the image carries no
  partitioning program. Checked with `sgdisk -v` and `sfdisk -d` on an image file the size of the SSD.
- The underlay still runs from RAM with a read-only root (R23). Only `/cfg` and `/vm` are written.
- At boot `/init` uses an internal disk's `NFXCFG` / `NFXVM` only if the same disk has an `NFXESP`
  partition, that is, only once the installer has made the disk ours. A disk with other contents (the vendor
  OS) is never mounted.
- The USB stick keeps working as a recovery path: with the stick first in the boot order it boots as before,
  and it then uses the SSD's `/cfg` and `/vm`.

## Before you install

1. **Back up the SSD if you may want the vendor OS back.** The installer cannot undo the erase. From the
   underlay (booted from the stick), with a USB disk of at least the SSD's size plugged in and mounted at
   `/mnt/backup`:

   ```sh
   dd if=/dev/sda bs=1M | gzip -1 > /mnt/backup/ssd.img.gz
   ```

   Otherwise you need the vendor's own install media to get the vendor OS back.
2. Make sure the box boots the stick unattended and the guest works from it. The installer copies the
   stick's current image, its `nfx-config/` and its `vyos/` guest directory.
3. The firmware's boot order must reach the SSD once the stick is removed. On the lab unit the boot mode is
   set to plain "UEFI Boot Order" (T07); its vendor OS entry disappears with the old partitions and the
   firmware then falls through to the SSD's default path. If it does not, pick the SSD in the firmware's boot
   menu once.

## Installing

On the serial console, Admin → recovery root shell (until the Admin menu gets its install entry, T43):

```sh
/opt/install/install-disk.sh list            # disks; the boot stick is marked and refused
/opt/install/install-disk.sh plan sda        # what would be written; writes nothing
/opt/install/install-disk.sh install sda     # asks you to type "ERASE sda"
```

Options: `--image <file>` installs another image than the stick's, `--version <text>` names it in the slots
(default: the first 12 digits of its sha256), `--no-guest` skips copying the guest.
Then stop the guest (`/opt/vm/vm-down.sh`), remove the stick and reboot.

Tested in QEMU (`build/test/qemu-install-test.sh`): install to an 8 GiB SATA disk from a USB stick; then, with
the disk only, the box boots slot A through its UEFI entry, switches to slot B with `BootNext`, and keeps the
same config and guest storage; with fresh UEFI variables it boots `NFXESP`'s copy. On the real box only the
read-only `list` and `plan` modes have been run so far; the UEFI variable writes were tested there with
slots on the USB stick (T81).

## Updating an installed box

From the serial menu: **Admin -> u) Upgrade underlay** (asks for the URL or file, its sha256 and a version label, then "yes"); **Admin -> v)** shows the running slot, both slots' versions and the last trial result (T94). Underneath, `/opt/install/upgrade.sh <url|file> <sha256> [--version <text>] [--no-reboot]` (T91) writes the new image into
the slot that is **not** running, checks the copy and that the running slot did not change, and reboots into
the new slot once (`BootNext`). On that trial boot the health check (T92) confirms it (it then boots first)
or reboots back into the old slot; the menu shows the result, `install-disk.sh slots` the state. A URL is
fetched with a DHCP address on the mgmt port held only for the download. Until owner-signed images exist
(T90, T93) the sha256 is the only check.
## Going back (recovery, R31)

| Situation | What to do |
|---|---|
| A new underlay image does not boot | Reset the box: an image tried with `BootNext` is not booted again, the other slot is. If both slots are broken, boot the USB stick and write a good image into a slot. |
| You want a fresh underlay install | Boot the stick and run the installer again (it erases `/cfg` and `/vm` too; copy them off first). |
| You want the vendor OS back | Boot the stick, restore your backup: `gunzip -c /mnt/backup/ssd.img.gz | dd of=/dev/sda bs=1M; sync`. Without a backup, reinstall the vendor OS from its own install media. |
| You want Secure Boot back as shipped | Firmware setup → Administer Secure Boot → "Restore Secure Boot to Factory Settings" (see [secure-boot-unlock.md](secure-boot-unlock.md)). The vendor OS then boots again; the underlay no longer does. |
| The firmware itself is broken | Out of scope for the installer, which never writes the SPI flash. An external SPI programmer and a dump taken before any change are the only way back; see [secure-boot-unlock.md](secure-boot-unlock.md). |
