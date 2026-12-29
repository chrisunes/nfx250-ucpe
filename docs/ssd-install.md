# Installing on the internal SSD, and going back

The underlay normally runs from a USB stick and never touches the internal SSD, which holds the vendor OS.
`/opt/install/install-disk.sh` (T70) puts the underlay on the SSD instead, so the box boots without the stick.
**Installing erases the whole SSD, vendor OS included.** Read [Before you install](#before-you-install) first.

## What the installer writes

One GPT on the target disk, three partitions:

| # | Label | Size | Filesystem | Mounted at | Holds |
|---|---|---|---|---|---|
| 1 | `NFXESP` | 1 GiB | FAT32, EFI system partition | (not mounted) | `EFI/BOOT/BOOTX64.EFI`, the underlay (kernel + read-only root in one file); `EFI/BOOT/BOOTX64.PREV`, the image before the last update |
| 2 | `NFXCFG` | 64 MiB | ext2 | `/cfg` | settings (admin password hash, VM settings, port map) |
| 3 | `NFXVM` | rest | ext2 | `/vm` | guest disks and ISOs (`/vm/vyos/…`) |

- The firmware finds the image on its own at the default path `EFI/BOOT/BOOTX64.EFI`, so the installer writes
  **no UEFI variable** and needs no `efibootmgr`.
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

Options: `--image <file>` installs another image than the stick's, `--no-guest` skips copying the guest.
Then stop the guest (`/opt/vm/vm-down.sh`), remove the stick and reboot.

Tested in QEMU (`build/test/qemu-install-test.sh`): install to an 8 GiB SATA disk from a USB stick, then boot
with the disk only and fresh UEFI variables; config and guest come from the disk. On the real box only the
read-only `list` and `plan` modes have been run so far.

## Updating an installed box

Same as on the stick (see [dev-workflow.md](dev-workflow.md)), on the SSD's ESP: mount `NFXESP`
(`mount -t vfat $(findfs LABEL=NFXESP) /mnt/usb`), copy `BOOTX64.EFI` to `BOOTX64.PREV`, write the new image,
`sync`, check with `sha256sum`. If the new image does not boot, boot the stick and copy `BOOTX64.PREV` back.
Automatic A/B slots with rollback are T80–T94.

## Going back (recovery, R31)

| Situation | What to do |
|---|---|
| A new underlay image does not boot | Boot the USB stick (pick it in the firmware boot menu), mount `NFXESP`, copy `BOOTX64.PREV` over `BOOTX64.EFI`. |
| You want a fresh underlay install | Boot the stick and run the installer again (it erases `/cfg` and `/vm` too; copy them off first). |
| You want the vendor OS back | Boot the stick, restore your backup: `gunzip -c /mnt/backup/ssd.img.gz | dd of=/dev/sda bs=1M; sync`. Without a backup, reinstall the vendor OS from its own install media. |
| You want Secure Boot back as shipped | Firmware setup → Administer Secure Boot → "Restore Secure Boot to Factory Settings" (see [secure-boot-unlock.md](secure-boot-unlock.md)). The vendor OS then boots again; the underlay no longer does. |
| The firmware itself is broken | Out of scope for the installer, which never writes the SPI flash. An external SPI programmer and a dump taken before any change are the only way back; see [secure-boot-unlock.md](secure-boot-unlock.md). |
