# nfx250-ucpe — an open uCPE underlay for the Juniper NFX250

Turn a decommissioned **Juniper NFX250** (also sold as the MX150 / ex-AT&T FlexWare box) into a vendor-neutral
uCPE: a small Linux underlay programs the on-board Broadcom switch so that **every front port becomes its own
NIC**, and runs the router OS of your choice (VyOS, OPNsense, pfSense, RouterOS, …) as a VM.

Not affiliated with Juniper Networks or AT&T. No vendor firmware, code, keys or images are included or needed.

> **Written with an AI coding agent.** Most of the code, scripts and docs here were written by Claude
> (Anthropic) via Claude Code, working task by task under [CLAUDE.md](CLAUDE.md) and tested on one lab unit.
> A person decided what to build and did the steps that need hands or credentials. Agents can be wrong in
> ways that look right: read a script before you run it on your box, above all anything that writes flash,
> firmware variables or disks. No warranty (see [LICENSE](LICENSE)).

## Status

Working on one lab unit today (USB stick boot; details and evidence in [docs/TASKS.md](docs/TASKS.md)):

- **Boot.** Native UEFI boot of our own image from USB, after the reversible Secure Boot unlock in
  [docs/secure-boot-unlock.md](docs/secure-boot-unlock.md). The image is one file, `BOOTX64.EFI`:
  - kernel 6.12 with the CPU microcode built in;
  - a read-only xz root;
  - everything built by Buildroot (LTS, musl) from verified sources, reproducibly: the same commit gives
    the same `BOOTX64.EFI`, byte for byte (T117).

  It is about 23 MB, dev and release builds alike (T10 took it from 36.7 to 25.5 MB, later tasks trimmed
  it further, see [docs/image-size.md](docs/image-size.md)).
- **Switch.** OpenBCM programs the BCM56063 at boot, hands the chip to the hardware and then stays idle; it
  is used again only to change an SFP+ port's speed (`nfx.sdk=exit` ends it instead).
  Each front port has its own S-tag on the two 10G-KR uplinks to the X552 NICs.
- **14 front ports**:
  - `ge-0/0/0`..`9`: copper;
  - `ge-0/0/10`/`11`: 1G SFP;
  - `xe-0/0/12`/`13`: SFP+, 10G or 1G by the module in the cage. Swapping in a module of the other kind
    switches the port within a few seconds, with no reboot (T106).

  All of them link and pass traffic. The menu's port view shows link and speed, plus the SFP identity and
  live DOM (temperature, bias, Tx/Rx power).
- **Guest NICs.** A VyOS guest under KVM gets 15 NICs, in this order: `eth0`..`eth13` are the front ports
  `ge-0/0/0`..`xe-0/0/13`, and `eth14` is mgmt (virtio, bridged with the box's mgmt port). The guest is
  managed over the mgmt LAN with an address of its own.
- **Per-port datapath** (R40, Admin → `p`, from the next boot). Each port is one of two kinds:
  - **VF** (the default): an X552 SR-IOV VF passed whole to the guest. Line rate, no host CPU, and the
    host keeps no interface for the port.
  - **transparent**: a virtio NIC whose frames the host moves with `tc`, so LACP, LLDP and STP pass (see
    below).

  On both kinds the guest NIC follows the cable, and jumbo 9000, C-tags, guest VLAN sub-interfaces and guest
  QinQ pass. Guest QinQ means two tags from the guest, three in the switch. On transparent ports `ethtool`
  in the guest shows the port's speed and duplex. An optional read-only feed gives the guest the SFP data
  (`guest/nfx-ports`, `ethtool -m` style).
- **How the underlay uses mgmt.** The underlay itself has no address on mgmt in normal operation. Fetching a
  guest image by URL (or an underlay upgrade) takes a DHCP address for that download only. The address is
  dropped right after the download and again once the guest is up, so mgmt belongs to the guest. Dev images
  may add a fixed address for key-only SSH.
- **Console.** Serial console menu with a guided first-boot setup and a password-gated Admin menu (no default
  password). Release images keep the console quiet and listen on no network port.
- **Front LEDs.**
  - Port LEDs show link and activity on copper, SFP and SFP+ ports, with no SDK running. `pled.sh 1-3` switches
    them to a speed (SPD), duplex (DX) or transparent-port (EN) view, the lamp saying which; they go back
    to link/activity after 60 s. The front mode button does nothing yet (T120, optional).
  - SYS blinks while booting and goes steady once the switch and ports are up.
  - ALM is red on a failed switch, port or VM start, and amber while no guest runs.
  - MST is green while the guest runs, and blinks while its installer is attached.
- **A/B underlay updates**, tested in QEMU and on the box's firmware variables:
  - two read-only image slots on the internal disk, with config and VM storage (T80, T82);
  - one-shot trial boots through UEFI `BootNext` (T81);
  - an upgrader that writes only the inactive slot (T91);
  - a health check that confirms the new slot or rolls back (T92);
  - Admin `u`/`v` (T94).

  Images are checked by sha256 only so far.
- **SSD install.** Installing to the internal SSD ([docs/ssd-install.md](docs/ssd-install.md)) runs on the box
  (T74): it boots from the SSD alone, and the USB stick still boots as recovery from the firmware boot menu. The
  firmware drops the A/B boot entries from its boot order, so the SSD boots its fallback copy for now (T121).
- **Other guests.** OPNsense and RouterOS CHR also boot with all 14 VFs (T45).

Open (see [docs/TASKS.md](docs/TASKS.md)):
- optional, not needed for a lab box: signed images, i.e. Secure Boot signing and refusing unsigned upgrades
  (T90, T93); until then upgrades are checked by sha256;
- owner Secure Boot keys on the unit (T95, done by the owner);
- hardening status: [docs/hardening.md](docs/hardening.md).

## Known limitations

- **LACP, LLDP, STP and 802.1X from the guest need a "transparent" port.** On a VF port the guest cannot
  *send* any frame to `01:80:c2:00:00:0x` (receiving works): the NIC and the switch pass them (tested), but
  the guest's own `ixgbevf` driver drops them on purpose. Two ways out:
  - set the port **transparent** (Admin -> p, from the next boot; SPEC R40). The guest then gets a virtio NIC
    for that port, at the same place in the NIC order, whose frames the host moves with `tc` (no Linux bridge).
    Every frame passes, from any guest: an LACP bond across two such ports negotiates, LLDP sees its
    neighbours, C-tags, QinQ and jumbo frames pass (T38). `ethtool` in the guest shows the port's speed and
    its link follows the cable. The cost is host CPU: at 1 Gbit/s through the host in both directions, about
    two thirds of one of the 8 host threads. **While any port is transparent, guest QinQ (an outer 0x88a8
    tag) on the VF ports does not work**: the uplinks then also parse 0x88a8 and switch the frame by that tag.
    Guest QinQ on the transparent ports themselves, and on VF ports while no port is transparent, works;
  - or run a guest kernel whose `ixgbevf` carries
    [build/buildroot-ext/board/nfx250/patches/linux/0003-ixgbevf-allow-link-local.patch](build/buildroot-ext/board/nfx250/patches/linux/0003-ixgbevf-allow-link-local.patch)
    and boot it with `ixgbevf.allow_link_local=1`. This means patching the router OS's kernel, on every
    update, unless the change is accepted upstream.

  The bridge datapath (no VFs) passes STP, LLDP and 802.1X but never LACP (a Linux bridge cannot forward it).
- **VF datapath: keep the MAC the underlay assigned.** The switch puts a VF's frames on the port's S-VLAN by
  source MAC; a guest that changes the NIC's MAC loses that port.
- Ethernet pause frames are never forwarded (they end in the first MAC that sees them).

```
front ports (14) ──► BCM56063 ── S-tag per port ──► 2× 10G-KR ──► X552 (host)
                                                        │
                       underlay: OpenBCM + KVM ─────────┤ one VF (or transparent virtio) per port
                                                        ▼
                     guest router OS: eth0..eth13 = front ports, eth14 = mgmt
```

## Build

On Ubuntu (WSL works):

```sh
sudo apt install build-essential bc flex bison libelf-dev libssl-dev git wget cpio busybox-static \
  meson ninja-build pkg-config libnsl-dev qemu-system-x86 qemu-utils seabios ovmf minisign gpgv
build/build.sh                      # Buildroot builds everything -> ~/nfx-build/BOOTX64.EFI, then a QEMU boot test
NFX_DATAPATH=vf build/build.sh      # boot into the per-port VF datapath (the mode the box is tested with)
```

Buildroot also needs its own host tools (`rsync`, `unzip`, `file`, `perl`, `python3`, …; see the Buildroot
manual). The first build takes a while; later ones reuse its output (ccache).

Dev image with key-only SSH on the mgmt port (never for production):

```sh
NFX_DEV_SSH_PUBKEY=~/.ssh/id_ed25519.pub NFX_DEV_MGMT=192.0.2.10/24 build/build.sh
```

Copy `BOOTX64.EFI` to a FAT32 (GPT) USB stick as `EFI/BOOT/BOOTX64.EFI` and boot it. Serial console 9600 8N1.

## Running a guest (current dev flow)

On the first boot (no admin password yet) the console starts a guided setup: admin password, guest OS found,
port map (with optional port discovery), VM hardware, switch and guest state, optional install to the on-board
disk. It can be put off to the next boot and run again from Admin. After that the serial console opens a menu:
`1` guest console (Ctrl-X returns), `2` port status and optics, `3` Admin, `4` underlay log, `q` lock. Admin
asks for the password and offers (re)start/stop of the VM, VM hardware (vCPUs, threads per core, RAM, optics
feed; kept in `/cfg`), install to the on-board disk, password change, reboot/power off, a recovery root shell,
port discovery, a guest image by URL (`g`), the per-port datapath (`p`: VF or transparent), underlay upgrade
and slot view (`u`, `v`; only when installed on the disk) and the setup again. Dev builds
also show `d`, a root shell without password. The underlay starts an installed guest at boot by itself.

Get the guest image one of two ways:

- **By URL** (first-boot setup, or Admin → `g`): give the image URL (http or https) and its sha256 from the
  download page. The underlay takes an address on the mgmt port by DHCP for the download only, checks the
  sha256 (busybox does not check TLS certificates, so the sha256 is what you trust), stores the image in the
  guest directory and drops the address again; in normal operation it has none there. An ISO becomes the
  installer; a qcow2 disk image becomes `vyos.qcow2`. The URL and sha256 are kept in `/cfg/guest.conf`.
  Same from a shell: `/opt/vm/fetch.sh <url> <sha256> [--start]`.
- **By hand**: put a router-OS ISO you downloaded and verified yourself into `vyos/` on the boot stick.

Then on the underlay
(Admin → recovery root shell, menu `d` on a dev build, or SSH on a dev build):

```sh
/opt/vm/vm-up.sh            # VyOS VM: eth0..eth13 = front ports (VF or transparent virtio), eth14 = mgmt
/opt/vm/console.sh          # guest serial console; Ctrl-X detaches, the VM keeps running
/opt/vm/vm-down.sh          # clean shutdown (ACPI power button), kills QEMU only after a timeout
```

The VM boots its disk (`vyos/vyos.qcow2` on the stick, or in `/vm` once installed on the SSD); the ISO is attached only while the disk is empty (`NFX_VM_CD=1 /opt/vm/vm-up.sh` attaches it anyway).
To install VyOS onto the disk: start the VM, log in to the live system, run `install image`, answer
**S** (serial) for the console and `/dev/vda` for the disk, then `poweroff` and run `vm-up.sh` again. The
installed system keeps its configuration (`commit`, `save`) across VM and underlay restarts, and updates
itself from inside the guest (`add system image …`); the underlay is not involved.

The guest console is a pty (`/run/vyos-console`) driven by busybox `microcom`: Enter is a plain CR (a
telnet client sends CR NUL, which VyOS prompts such as `install image` read as an extra empty answer), and
Ctrl-X detaches on any keyboard layout (telnet's Ctrl-] cannot be typed on Nordic layouts).

## Repository

| Path | What |
|---|---|
| `docs/SPEC.md` | requirements spec |
| `docs/SPEC-ext-upgrade-and-vmm.md` | extension: signed A/B upgrades with rollback, minimal confined VMM |
| `docs/TASKS.md` | backlog, one task at a time |
| `docs/hardware-notes.md` | everything learned about the hardware |
| `docs/secure-boot-unlock.md` | how to make the box boot your own OS (reversible) |
| `docs/secure-boot-owner-keys.md` | optional: your own Secure Boot keys, so only images you signed boot |
| `docs/dev-workflow.md` | working on a real box: console bridge, access, image updates, safe actions |
| `docs/ssd-install.md` | installing on the internal SSD, updating it, and going back |
| `docs/hardening.md` | security checklist: each requirement, its state and evidence |
| `docs/ab-layout.md` | design: A/B underlay slots on the SSD with rollback (for review) |
| `guest/nfx-ports` | guest helper: front-port link and SFP data (`ethtool -m` style) from the optional read-only feed (Admin → VM hardware) |
| `build/` | build scripts; fetch and verify all sources |
| `rootfs/` | underlay init, switch config (`opt/bcm`), VF datapath (`opt/vf`), VM scripts (`opt/vm`), menu (`opt/menu`), installer (`opt/install`) |
| `tools/com-bridge.ps1` | Windows helper that shares the serial console between a person and an agent |
| `tools/serial-capture.ps1` | long-running, timestamped capture of the console from the bridge's read-only port (for unattended faults) |
| `CLAUDE.md` | rules for coding agents working on this repo |

## License

GPL-2.0-only, see [LICENSE](LICENSE). The repository holds no third-party code; components fetched at build
time keep their own licenses (Linux, OpenBCM, BusyBox, QEMU, flashrom, …), see
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) and [LICENSES/](LICENSES/).
