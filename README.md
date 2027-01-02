# nfx250-ucpe: an open uCPE underlay for the Juniper NFX250

This project turns a decommissioned **Juniper NFX250** into a vendor-neutral uCPE. The NFX250 is a box with an
Intel Pentium D1517 (Broadwell-DE, 4 cores / 8 threads) and 14 front ports behind a Broadcom switch; it was
developed on an NFX250-ATT-LS1. A small Linux underlay programs that switch so that **every front port
becomes its own NIC**. It then runs the router OS of your choice as a VM: VyOS, OPNsense and RouterOS CHR
have been tested.

Not affiliated with Juniper Networks or AT&T. No vendor firmware, code, keys or images are included or needed.

> **Written with an AI coding agent.** Most of the code, scripts and docs were written by Claude (Anthropic)
> through Claude Code, one task at a time under [CLAUDE.md](CLAUDE.md), and tested on one lab unit. A person
> decided what to build and did the steps that need hands or credentials. Agents can be wrong in ways that
> look right. Read a script before you run it on your box, above all anything that writes disks, firmware
> variables or flash. No warranty (see [LICENSE](LICENSE)).

## What you get

- **14 front ports as 14 guest NICs.** The guest sees them in front-panel order: `eth0`..`eth13` =
  `ge-0/0/0`..`xe-0/0/13`. `eth14` is the management port.
  - `ge-0/0/0`..`9` are copper. `ge-0/0/10`/`11` are 1G SFP.
  - `xe-0/0/12`/`13` are SFP+: 10G or 1G, following the module in the cage. A module swap takes effect within
    seconds, without a reboot.
  - All ports pass traffic at line rate, including jumbo frames (9000), VLANs and QinQ from the guest. The
    guest NIC goes down when the cable is pulled, as on a real NIC.
- **Two datapaths, chosen per port.**
  - **VF** (default): an SR-IOV virtual function of the on-board X552 NIC, passed to the guest. It costs no
    host CPU per frame.
  - **transparent**: a virtio NIC whose frames the host moves. It passes LACP, LLDP, STP and 802.1X from any
    guest, at the cost of host CPU (see [Known limitations](#known-limitations)).
- **A tiny, read-only underlay.** The whole underlay is a single file, `BOOTX64.EFI`, of about 23 MB. It runs
  from RAM, has no network address of its own in normal operation, and is reproducible: the same commit builds
  the same file, byte for byte.
- **A serial console menu.** It has a guided first-boot setup and a password-protected Admin menu. There is no
  default password.
- **Safe upgrades.** Two image slots (A/B) on the internal SSD, a one-shot trial boot, a health check, and
  rollback.
- **Front-panel LEDs that mean something.**
  - On copper ports the left LED shows speed: steady = 1000 Mb/s, blinking = 100 Mb/s, off = 10 Mb/s or no
    link. The right LED shows activity. On SFP and SFP+ ports, left = link and right = activity.
  - The SYS, ALM and MST lamps show the state of the underlay and of the guest.
    Guest stopped: ALM amber, MST off. Guest booting or rebooting: ALM amber, MST blinking. Guest up: MST green, ALM off.
    ALM red is a fault: switch, ports, or a guest that could not be started.
- **Optics data for the guest.** The menu shows SFP identity and live DOM (temperature, bias, Tx/Rx power). An
  optional read-only feed gives the same data to the guest (`guest/nfx-ports`).

## How it works

```
front ports (14) ──► BCM56063 switch ── one S-tag per port ──► 2× 10G-KR ──► X552 NICs (host)
                                                                    │
                        underlay: programs the switch, runs KVM ────┤ per port: one VF, or a transparent
                                                                    │ virtio NIC moved by the host
                                                                    ▼
                                  guest router OS: eth0..eth13 = front ports, eth14 = mgmt
```

**The switch.** At boot, OpenBCM programs the BCM56063 so that each front port gets its own outer VLAN tag
(S-tag) on the two internal 10G links to the X552. The chip is then left to the hardware. The SDK stays idle,
and is used again only to change an SFP+ port's speed, or to set the port LEDs. Each X552 VF matches one S-tag,
so each VF is one front port.

**One file is the whole underlay.** `BOOTX64.EFI` is an EFI executable that the firmware starts directly,
without a boot loader. It holds:

- the Linux kernel (6.12 LTS, with the CPU microcode built in);
- a read-only root filesystem built by Buildroot (musl, BusyBox), with QEMU/KVM, the OpenBCM switch program
  and the shell scripts in `rootfs/opt`;
- the kernel command line.

Nothing is loaded from disk after boot. Upgrading the underlay means replacing this file; going back means
booting the previous one.

**What lives outside the file** survives upgrades:

| Where | What |
|---|---|
| `/cfg` | settings: admin password hash, VM hardware, per-port datapath, selected guest and last guest image URL, A/B slot state |
| `/vm` | guest disks and ISOs, one directory per guest (`/vm/vyos/`, `/vm/chr/`, …); the disk is called `vyos.qcow2` in each |

On a USB stick these are directories on the stick. Once installed on the SSD, they are partitions of their own.

**Disk layout after installing on the SSD:**

| Partition | Size | Holds |
|---|---|---|
| `NFXESP` | 128 MiB | `EFI/BOOT/BOOTX64.EFI`: a copy of the known-good slot. This is what the firmware boots by default. |
| `NFXA` / `NFXB` | 128 MiB each | slot A and slot B: one underlay image each, with its version and sha256 |
| `NFXCFG` | 64 MiB | `/cfg` |
| `NFXVM` | the rest | `/vm` |

**Upgrades** (Admin → `u`). You give a URL or a file, plus its sha256. The underlay has no update server and
never looks for updates by itself.

1. The image is fetched and checked: the sha256 must match, and it must be an EFI file.
2. It is written to the slot that is *not* running. The running slot and `NFXESP` are not touched.
3. The box boots the new slot once, through UEFI `BootNext`.
4. Within 10 minutes the health check must see the switch, all VFs, and the guest's `login:` prompt.
   - If it passes, the new slot becomes the good one and is copied to `NFXESP`.
   - If it fails or the box hangs, the slot is marked failed and the box reboots into the old image.

See [docs/ab-layout.md](docs/ab-layout.md) and [docs/ssd-install.md](docs/ssd-install.md).

## Requirements

- A Juniper NFX250 with access to its firmware setup.
- A USB serial console cable (9600 8N1).
- A USB stick: FAT32, GPT. 4 GB is enough for the underlay and a VyOS guest.
- A Linux build host (Ubuntu; WSL works) with about 30 GB free (a clean build uses 22 GB).
- A router OS image for the guest, for example the VyOS rolling ISO.

## Getting started

1. **Let the box boot your own OS.** The firmware ships with Secure Boot set to vendor keys. The steps in
   [docs/secure-boot-unlock.md](docs/secure-boot-unlock.md) change that, and can be reversed.
2. **Build the image:**

   ```sh
   sudo apt install build-essential bc flex bison libelf-dev libssl-dev git wget cpio busybox-static \
     meson ninja-build pkg-config libnsl-dev qemu-system-x86 qemu-utils seabios ovmf minisign gpgv \
     rsync unzip file perl python3 squashfs-tools curl
   NFX_DATAPATH=vf build/build.sh      # -> ~/nfx-build/BOOTX64.EFI, then a QEMU boot test
   ```

   - All sources (and Intel's CPU microcode file) are fetched and checked against pinned checksums or
     signatures.
   - The first build takes a while. Later ones reuse its output.
   - `NFX_DATAPATH=vf` is the datapath the box is tested with.
3. **Write the stick.** Copy `BOOTX64.EFI` to the stick as `EFI/BOOT/BOOTX64.EFI`. You can also put the guest
   ISO in `vyos/` on the stick, or let the setup download it in step 4.
4. **First boot.** Boot from the stick and open the serial console. The first-boot setup walks you through:
   - the admin password;
   - the guest image, either found on the stick or fetched by URL with its sha256;
   - an optional port discovery (plug a cable into each port);
   - the VM hardware, and the switch and guest state;
   - an optional install to the internal SSD.

   You can put the setup off to the next boot, or run it again later from Admin.
5. **Install the guest OS.** The VM boots its installer ISO while its disk is empty. For VyOS:
   - Open the guest console (menu `1`; Ctrl-X returns).
   - Log in to the live system and run `install image`.
   - Choose **S** (serial) for the console and `/dev/vda` for the disk.
   - Run `poweroff`; the underlay starts the installed system from then on.

   The guest updates itself from inside (`add system image …`). The underlay is not involved.
6. **Optional: install on the internal SSD** (Admin → `4`, see [docs/ssd-install.md](docs/ssd-install.md)).
   This **erases the SSD and the vendor OS on it**, so back it up first. The stick stays usable as a recovery
   boot.

## The console menu

| Key | Main menu |
|---|---|
| `1` | guest serial console (Ctrl-X returns) |
| `2` | port status and optics: link, speed, SFP identity, DOM |
| `3` | Admin (asks for the password) |
| `4` | underlay log |
| `q` | lock |

| Key | Admin |
|---|---|
| `1` / `2` | start or restart / stop the VM |
| `3` | VM hardware: vCPUs, threads per core, RAM, optics feed |
| `4` | install to the on-board disk |
| `5` | change the admin password |
| `6` / `7` | reboot / power off the box |
| `8` | recovery root shell |
| `9` | port discovery |
| `g` | guest OS: choose which guest runs, or add one by URL (see below) |
| `n` | the underlay's mgmt address: DHCP (default) or static address, gateway and DNS |
| `h` | SSH to the underlay: on / off, keys by pasting or from a URL (see below) |
| `p` | port datapath: a screen to set each port, or all of them, to VF or transparent |
| `u` / `v` | upgrade the underlay / show both slots and their state (the upgrade needs an SSD install and refuses when booted from the stick) |
| `s` | first-boot setup again |

Changes to the port datapath take effect when the VM is restarted from this menu (`1`); the box stays up. A reboot
inside the guest is not enough: it keeps the same NICs. All ports are down while the guest restarts, and setting the
ports up again adds some seconds. MAC addresses and NIC numbers stay the same. (With `nfx.sdk=exit` the box must
be rebooted instead.)

**Several guests** (Admin → `g`). Each guest has its own name, directory and disk; one runs at a time, on the
same ports. Choosing another one stops the running guest (it asks first) and leaves its disk as it is, so
going back is the same step. Settings inside a guest are not carried over to the next. `a` adds a guest by URL
and sha256: an installer ISO, or a ready-made disk as qcow2, raw `.img` or a zip with one `.img`. An installed
disk is never overwritten. The menu shows the URL as it arrived and asks before it uses it.

For **MikroTik CHR**, add a guest named `chr` with the URL of the "Raw disk image" (`chr-<version>.img.zip`)
and its SHA256, then choose it. MikroTik publishes the sum at the same URL with `.sha256` added: open that in a
browser on your PC, or leave the sum empty in the menu, let it fetch the file and compare what it shows.

- CHR starts with the user `admin` and no password. Unplug the WAN cable before its first start, and set a
  password on the console.
- Without a licence each CHR interface sends at most 1 Mbit/s.
- An underlay from before this menu starts only the guest in `vyos/`, also after a rollback.

**The underlay has no IP address of its own** unless something needs one. A guest download or an underlay
upgrade by URL takes an address on the mgmt port for as long as it runs and gives it back; while nothing holds
it, the underlay sends nothing from that port. The address comes by DHCP (renewed while held, released
afterwards) or is a static one set under Admin → `n`.

**SSH to the underlay** (Admin → `h`) is off by default, as on an ESXi host. Turning it on asks whether it
stays on after a reboot (the default is until the next reboot) and after how many minutes it turns itself off
(0 = never). While it is on the underlay holds a mgmt address (above) and listens on port 22 there. It is
key-only: no passwords, no port or stream forwarding, and a login opens this same menu (`q` logs out), so the
root shell still needs the admin password. Keys live in `/cfg/ssh/authorized_keys`; add one by pasting it, or
from a URL such as `https://github.com/<user>.keys`. The download is not certificate-checked, so the menu shows
each key's SHA256 fingerprint (as `ssh-keygen -l` prints it) and stores only the ones you accept. Check it against `ssh-keygen -l -f <your key>.pub` also when you paste a key: a paste over
the serial console can lose characters. The host key
is made the first time SSH is turned on and kept in `/cfg/ssh`. Turning SSH off, or the timeout, ends the
sessions and gives the address back.

**Port datapath screen** (Admin → `p`):

| Key | Action |
|---|---|
| Up / Down (or `j` / `k`) | move |
| Space | switch the port under the cursor between VF and transparent |
| `t` / `v` | set every port to transparent / to VF |
| `s` | save |
| `q` or Esc | leave; asks first if there are unsaved changes |

**Port LED views.** Each press of the front mode button steps to the next view: speed (SPD), duplex (DX),
transparent port (EN), then back to normal, with the matching lamp lit. The LEDs go back to normal 60 s after
the last press. From a root shell, `/opt/bcm/pled.sh 1`, `2` or `3` picks a view directly.

**What the guest sees in DMI.** The guest's SMBIOS tables describe the box, not a generic QEMU PC: system,
board and chassis vendor and model from the host's DMI, the host CPU model, and OEM strings (type 11) with
the underlay version and slot, the host firmware, threads and RAM (`dmidecode -t 11` in the guest). Serial
numbers, UUID and asset tag are not passed on. The guest's BIOS entry (type 0) is SeaBIOS, which is what it runs.

**Port speed in the guest.** A transparent port shows the front port's real speed and duplex in the guest, and
follows it while the guest runs: plug in a 100 Mb/s device and the guest's link comes up at 100 Mb/s. No change
to the guest is needed. A VF port follows only the link: its speed is always that of the 10G uplink inside the box.
Guests with an older `ixgbevf` driver (RouterOS 7, for example) used to show link on VF ports without a cable too;
the underlay now tells them as well that the link is down (T141, not yet tried on the box). Main menu → `2` shows the real speed of
every port with link, whichever kind it is.

**Transparent ports: turn on offloads in the guest.** A transparent port is a virtio NIC whose frames the host
moves. Router OSes often ship with segmentation and receive offloads off; then every 1500-byte packet crosses
the host on its own. With them on, the guest hands the host up to 64 kB at a time. Measured at 1 Gbit/s on the
box: the host's datapath cost fell from 138 % to 113 % of one thread, and the guest's own CPU fell too. On VyOS:

```
set interfaces ethernet eth2 offload gro
set interfaces ethernet eth2 offload gso
set interfaces ethernet eth2 offload sg
set interfaces ethernet eth2 offload tso
```

When no port uses a VF, the underlay also lets the NIC write the port's tag in hardware, which saved about
another 10 % (110 % against 123 %). With a mix of VF and transparent ports it cannot (see Known limitations).

## Known limitations

- **Upgrading from before T131:** the guest's NICs and the underlay's mgmt port now use the unit's own MACs (the block that starts at the MAC on the chassis label; a per-unit locally administered MAC where the block cannot be read), so each takes a new DHCP lease once, the WAN ports included; if your guest config pins interfaces with `hw-id`, update it.
- **LACP, LLDP, STP and 802.1X from the guest need a transparent port.** On a VF port the guest can receive
  these frames (destination `01:80:c2:00:00:0x`) but cannot send them. The NIC and the switch pass them; the
  guest's `ixgbevf` driver drops them on purpose. Two ways around this:
  - Set the port to **transparent**. Every frame then passes from any guest: an LACP bond across two such ports
    negotiates, and LLDP sees its neighbours. The cost is host CPU: 1 Gbit/s through a loop of two such ports
    takes about 1.1 of the 8 host threads with the guest's offloads on (see above).
  - Or, if you choose to, run a guest kernel whose `ixgbevf` has the opt-in patch in this repository, with
    `ixgbevf.allow_link_local=1`. That means patching the router OS's kernel on every update; the project does
    not do it for you. See [docs/guest-link-local.md](docs/guest-link-local.md).
- **With a mix of VF and transparent ports, guest QinQ (an outer 0x88a8 tag) on the VF ports does not work.**
  The host then tags transparent ports' frames as 0x88a8 in software, so the uplinks also parse 0x88a8 and
  switch such a frame by that tag. QinQ works on transparent ports, and on VF ports while no port is
  transparent. When every port is transparent the NIC writes the tag itself and the uplinks stay as they are.
- **Keep the MAC address the underlay gives each VF.** The switch maps a VF's frames to its port by source MAC. Anything in the guest that sends with a MAC of its own needs a transparent port (Admin → `p`). Tested with a macvlan: no DHCP lease on a VF port, a lease once the port was transparent. VRRP virtual MACs and bridges in the guest fall under the same rule of the switch, but were not tested.
  A guest that changes the MAC loses that port.
- **Ethernet pause frames are never forwarded.** They end at the first MAC that sees them.
- **UEFI boot order on this firmware.** The firmware rebuilds its boot order and leaves out the "NFX A/B"
  entries, so an installed box boots the `NFXESP` copy of the good slot. That is fine: rollback lands there, and
  the one-shot trial boot through `BootNext` is honoured even for an entry outside the boot order. A complete
  upgrade A→B, health check and confirm included, has run on the box.
- **Images are checked by sha256 only.** Signed images (Secure Boot with your own keys) are designed but
  optional, and not built yet. BusyBox `wget` does not check TLS certificates, so the sha256 you enter is what
  you trust.

## Status

Developed and tested on one NFX250-ATT-LS1, booting from USB and from the internal SSD. Every step, with what
was run and what it showed, is recorded in [docs/TASKS.md](docs/TASKS.md). The security requirements and their
state are in [docs/hardening.md](docs/hardening.md).

Still open:

- 10G throughput measured with a traffic generator;
- optional: signed images and your own Secure Boot keys.

## Repository

| Path | What |
|---|---|
| `build/` | build scripts. All sources are fetched at build time and verified (`build/versions.env`). |
| `build/test/` | QEMU tests (boot, menu, guest fetch, UEFI variables, install, health check, upgrade) and build checks |
| `rootfs/` | the underlay's own files: init, switch setup (`opt/bcm`), VF datapath and link mirroring (`opt/vf`), VM (`opt/vm`), menu (`opt/menu`), installer and upgrades (`opt/install`) |
| `guest/nfx-ports` | guest helper: front-port link and SFP data from the optional read-only feed |
| `tools/` | Windows helpers for development: share the serial console between a person and an agent, capture it |
| `docs/` | see below |
| `CLAUDE.md` | rules for coding agents working on this repository |

| Document | What |
|---|---|
| [docs/secure-boot-unlock.md](docs/secure-boot-unlock.md) | make the box boot your own OS (reversible) |
| [docs/ssd-install.md](docs/ssd-install.md) | install on the internal SSD, upgrade, and go back |
| [docs/ab-layout.md](docs/ab-layout.md) | design of the A/B slots, trial boot and rollback |
| [docs/hardware-notes.md](docs/hardware-notes.md) | everything learned about the hardware: switch, NICs, PHYs, LEDs, FPGA, I2C |
| [docs/dev-workflow.md](docs/dev-workflow.md) | working on a real box: console bridge, dev images, safe actions |
| [docs/releases.md](docs/releases.md) | automatic release builds on Forgejo or GitHub |
| [docs/secure-boot-owner-keys.md](docs/secure-boot-owner-keys.md) | optional: your own Secure Boot keys |
| [docs/hardening.md](docs/hardening.md) | security checklist: each requirement, its state and evidence |
| [docs/guest-link-local.md](docs/guest-link-local.md) | optional: let a guest send LACP, LLDP and STP on VF ports (guest kernel patch, your choice) |
| [docs/image-size.md](docs/image-size.md) | image size budget and history |
| [docs/vmm-decision.md](docs/vmm-decision.md) | why QEMU and not cloud-hypervisor |
| [docs/buildroot-plan.md](docs/buildroot-plan.md) | how the root filesystem is built |
| [docs/SPEC.md](docs/SPEC.md), [docs/SPEC-ext-upgrade-and-vmm.md](docs/SPEC-ext-upgrade-and-vmm.md) | requirements (R1…R40) |
| [docs/TASKS.md](docs/TASKS.md) | backlog and evidence, one task at a time |

## Contributing

- Work happens one task at a time from [docs/TASKS.md](docs/TASKS.md). Each task records its evidence in its
  row; the rules are in [CLAUDE.md](CLAUDE.md), and apply to people as well as agents.
- Hard rules: the underlay stays as small as possible; no vendor material; no personal data; no committed
  third-party binaries. Everything in the repository is written in English.
- Hardware facts go into [docs/hardware-notes.md](docs/hardware-notes.md), so they are not found twice.

## License

GPL-2.0-only, see [LICENSE](LICENSE). The repository holds no third-party code. Components fetched at build
time keep their own licenses (Linux, OpenBCM, BusyBox, QEMU, …); see
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) and [LICENSES/](LICENSES/).
