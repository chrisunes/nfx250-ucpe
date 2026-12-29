# nfx250-ucpe — an open uCPE underlay for the Juniper NFX250

Turn a decommissioned **Juniper NFX250** (also sold as the MX150 / ex-AT&T FlexWare box) into a vendor-neutral
uCPE: a small Linux underlay programs the on-board Broadcom switch so that **every front port becomes its own
NIC**, and runs the router OS of your choice (VyOS, OPNsense, pfSense, RouterOS, …) as a VM.

Not affiliated with Juniper Networks or AT&T. No vendor firmware, code, keys or images are included or needed.

## Status

Working on real hardware today (development images):

- Native UEFI boot of our own kernel from USB, after the reversible Secure Boot unlock in
  [docs/secure-boot-unlock.md](docs/secure-boot-unlock.md).
- OpenBCM programs the BCM56063: all 12 copper ports, 2 SFP+ ports, both 10G-KR uplinks to the X552 NICs,
  one QinQ S-tag per front port.
- A VyOS guest under KVM sees **15 NICs: mgmt + one per front port**, and front-port traffic reaches it.

Planned (see [docs/TASKS.md](docs/TASKS.md)): Buildroot image, serial CLI menu, SR-IOV VF passthrough,
link/optics agent, hardening, install to the internal SSD.

```
front ports (14) ──► BCM56063 ── S-tag per port ──► 2× 10G-KR ──► X552 (host)
                                                        │
                       underlay: OpenBCM + KVM ─────────┤ one bridge/VF per port
                                                        ▼
                                     guest router OS: one NIC per front port
```

## Build

On Ubuntu (WSL works):

```sh
sudo apt install build-essential bc flex bison libelf-dev libssl-dev git wget cpio busybox-static \
  meson ninja-build pkg-config libnsl-dev qemu-system-x86 qemu-utils seabios ovmf minisign
build/build.sh                      # -> ~/nfx-build/BOOTX64.EFI, then a QEMU boot test
```

Dev image with key-only SSH on the mgmt port (never for production):

```sh
NFX_DEV_SSH_PUBKEY=~/.ssh/id_ed25519.pub NFX_DEV_MGMT=192.0.2.10/24 build/build.sh
```

Copy `BOOTX64.EFI` to a FAT32 (GPT) USB stick as `EFI/BOOT/BOOTX64.EFI` and boot it. Serial console 9600 8N1.

## Running a guest (current dev flow)

Put a router-OS ISO you downloaded and verified yourself into `vyos/` on the boot stick, then on the underlay:

```sh
/opt/vm/vm-up.sh            # one bridge per front port, VyOS VM with 15 virtio NICs
telnet 127.0.0.1 5555       # guest serial console
```

## Repository

| Path | What |
|---|---|
| `docs/SPEC.md` | requirements spec |
| `docs/SPEC-ext-upgrade-and-vmm.md` | extension: signed A/B upgrades with rollback, minimal confined VMM |
| `docs/TASKS.md` | backlog, one task at a time |
| `docs/hardware-notes.md` | everything learned about the hardware |
| `docs/secure-boot-unlock.md` | how to make the box boot your own OS (reversible) |
| `build/` | build scripts; fetch and verify all sources |
| `rootfs/` | underlay init, switch config (`opt/bcm`), VM scripts (`opt/vm`) |
| `tools/com-bridge.ps1` | Windows helper that shares the serial console between a person and an agent |
| `CLAUDE.md` | rules for coding agents working on this repo |

## License

GPL-2.0-only, see [LICENSE](LICENSE). The repository holds no third-party code; components fetched at build
time keep their own licenses (Linux, OpenBCM, BusyBox, QEMU, flashrom, …), see
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) and [LICENSES/](LICENSES/).
