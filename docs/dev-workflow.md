# Development workflow

How a person and a coding agent work on a real NFX250 together, and which actions are safe. The rules for
agents are in [CLAUDE.md](../CLAUDE.md); this page explains the setup behind them.

## Lab layout

```
build host (Linux / WSL) ──── builds BOOTX64.EFI
   │
workstation ── USB serial ── NFX250 console (9600 8N1)
   │
test LAN ───────────────── NFX250 mgmt port (dev images: key-only SSH at boot)
```

- **Front ports**: only test traffic. If a front port carries a real line (an ISP uplink, a production LAN),
  write that down and never send test traffic or change its settings without the owner's OK.
- A **loop cable** between two front ports of different uplinks (for example ge-0/0/2 ↔ ge-0/0/3) lets you
  test the whole datapath without other equipment: traffic leaves one guest NIC, crosses the switch twice
  and comes back on another.
- Until you install on it, the **internal SSD holds the vendor OS** and is never written: the underlay runs
  from RAM and boots from a USB stick, and removing the stick restores the box. After an install
  ([ssd-install.md](ssd-install.md)) the SSD holds the underlay's slots, `/cfg` and `/vm`.

## Serial console bridge

Only one program can own a COM port. [tools/com-bridge.ps1](../tools/com-bridge.ps1) owns it and shares it:

| Port | Who | Access |
|---|---|---|
| `127.0.0.1:3333` | the person, in PuTTY (Raw) | read-only; may type while `tools/allow-user-write.flag` exists |
| `127.0.0.1:3334` | the agent | read and write |

```powershell
powershell -ExecutionPolicy Bypass -File tools\com-bridge.ps1 -Port COM3 -Baud 9600
```

The agent creates the flag file when the person has to type (a password, a BIOS menu) and removes it after;
the viewer sees `YOU MAY TYPE NOW` / `read-only again`. Agents never open the COM port directly.

## Shell access to the underlay (dev images)

A dev image (`NFX_DEV_SSH_PUBKEY`, `NFX_DEV_MGMT`, see the README) starts dropbear with one public key on the
mgmt port. Release images start SSH only when it is turned on at the console (Admin → `h`, SPEC R20, T126).

```powershell
ssh -i <private key> -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL root@<mgmt address>
```

The host key changes on every boot (the underlay keeps no state), hence the two `-o` options. Useful patterns:

- Run a local script on the box: `ssh … sh -s < script.sh` (write it with LF line endings).
- Copy a file to RAM: `ssh … "cat > /run/file" < file`. `/run` and `/opt` are RAM; a reboot drops them.
- Try a changed underlay script before building: copy it over the one in `/opt/…` and rerun it. Rebuild the
  image to keep it.

## The switch shell

Once the switch is programmed, `sdk-detach.sh` hands the chip to the hardware and the OpenBCM shell
(`bcm.user`) stays running but idle. It reads commands from `/run/bcm/cmd.in` and writes to
`/run/bcm/live.log`; `/opt/bcm/sdk.sh` has a locked helper for it:

```sh
. /opt/bcm/sdk.sh
sdk "ps"                 # port status; the output is at the end of $W/live.log
sdk "show c xe2"         # counters of one uplink
```

The underlay itself uses it only for SFP+ speed changes and the port LEDs. Boot options: `nfx.sdk=exit` ends
the SDK after programming (frees ~32 MB; an SFP+ module swap then needs a reboot), `nfx.sdk=keep` leaves the
SDK's own link scan in charge (debugging).

With the SDK ended, registers and tables can still be read without resetting the chip: run `bcm.user` in a
directory that holds only `config.bcm` (no `rc.soc`; the "ERROR loading rc script" line is harmless):

```sh
mkdir -p /run/bcm2; cp /opt/bcm/config.bcm /run/bcm2/; cd /run/bcm2
printf 'getreg MMUPORTENABLE\nexit\n' | timeout 60 /opt/bcm/bcm.user
```

Front-port link without any SDK: `devmem <BAR2 of 01:00.0 + 0x11018> 32` (bit N+2 = ge-0/0/N).

## The guest

`/opt/vm/vm-up.sh` (also run at boot when a guest is installed), `/opt/vm/console.sh` (Ctrl-X detaches),
`/opt/vm/vm-down.sh` (clean ACPI shutdown). `/opt/vm/vycmd.sh <secs> <file>` types the lines of a file into
the guest console and prints what came back, for scripted checks. Passwords are typed by the person.

## Updating the image

1. Build on the build host (`build/build.sh`, with the dev variables for a dev image); the QEMU smoke test
   must pass.
2. Copy `BOOTX64.EFI` to the box (`/run/BOOTX64.new`), mount the stick (`/dev/sdX1`, vfat), keep the running
   image as `EFI/BOOT/BOOTX64.PREV`, write the new one, `sync`, check both with `sha256sum`.
3. Stop the guest with `vm-down.sh`, unmount the stick, reboot.

If a new image does not come up, take the stick to another machine and copy `BOOTX64.PREV` back over
`BOOTX64.EFI`. Keep one image known to boot (for example `BOOTX64.OLD`) that is never overwritten.

On a box installed on the SSD, use the upgrader instead (Admin → `u`, [ssd-install.md](ssd-install.md)): it
writes the inactive slot and rolls back by itself.

## Safe and unsafe actions

Free to do (lab box, RAM-only underlay):

- anything in RAM on the underlay: scripts, sysfs, `ip`, switch commands on test ports, start/stop the guest;
- read-only access to firmware state: `efivarfs` mounted read-only, `flashrom -r`, `dmidecode`;
- traffic between test ports (the loop cable).

Ask the owner first:

- reboot, power-cycle, kexec;
- write the stick's boot image;
- write the SPI flash or any UEFI variable (see [secure-boot-unlock.md](secure-boot-unlock.md));
- anything on the internal SSD: the install, and writes to its slots, `/cfg` or `/vm`;
- traffic onto, or settings of, a port that carries a real line;
- anything that needs a password: the person types it on the console.

Never:

- `echo 1 > /sys/bus/pci/devices/<X552>/reset`: it clears TX enable and the VLAN filter on both ports
  (details in [hardware-notes.md](hardware-notes.md));
- commit vendor material, signing keys, or data of a specific unit (addresses, MACs, serials, host keys).

Before each commit, search the tree for your own addresses, user and host names and unit MACs, for example
`grep -rIn -E '<your subnet>|<your user>|<unit MAC prefix>' --exclude-dir=.git .`
