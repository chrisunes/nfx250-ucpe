# Working on nfx250-ucpe (instructions for coding agents)

The build spec is [docs/SPEC.md](docs/SPEC.md), extended by
[docs/SPEC-ext-upgrade-and-vmm.md](docs/SPEC-ext-upgrade-and-vmm.md) (immutable A/B upgrades, minimal VMM).
Never generate, store or commit signing keys: the owner holds them; scripts take a key path. The backlog is [docs/TASKS.md](docs/TASKS.md).
Hardware facts already established are in [docs/hardware-notes.md](docs/hardware-notes.md): read them
before touching the switch, kernel or boot path. Do not re-derive what is written there.

## One task at a time

1. Take the **first** task in `docs/TASKS.md` whose status is `TODO` (skip `NEEDS-OWNER`, `BLOCKED` and `OPTIONAL`).
   If the owner names a task, take that one instead.
2. Set it to `DOING`. Do only that task. If you find other work, add it as a new `TODO` row; do not do it.
3. Meet the task's acceptance criteria. Test on QEMU first; test on the box when the criteria need hardware.
4. Record evidence in the task row (short: what was run, what it showed). New hardware facts go into
   `docs/hardware-notes.md`.
5. Set `DONE` (or `BLOCKED (why)`), commit as `Txx: <summary>`, then stop and report to the owner.

## Hard rules

- **The underlay OS must be as light as possible.** It exists only to boot, program the switch, set up
  VFs/links and run the guest. Every added binary, library, kernel option, daemon or file has to be needed by
  a requirement; prefer a kernel feature or a few lines of shell over a new program; remove stopgaps once their
  replacement lands. Record the image size (`BOOTX64.EFI`, initramfs) in the evidence of any task that
  changes it, and explain growth. Size budget set by the owner: `BOOTX64.EFI` well under 512 MB, ideally
  under 100 MB.
- **Everything in the repo is written in English**: docs, comments, commit messages, task rows. (Talking to
  the owner may happen in any language.)
- **No vendor material, ever.** No Juniper/Insyde firmware, code, modules, keys, certificates, BIOS or flash
  dumps, Junos images, or offsets/hashes taken from them. Only open, redistributable sources, fetched at build time.
  For interoperability the owner may read vendor files on their own box and pass on a hint (where to look).
  A hint is not a fact: only what an independent test on the hardware confirms goes in the repo, written up
  as that test so anyone can repeat it without vendor software. Never copy vendor text, values, tables or code,
  never decompile vendor binaries, and never cite a vendor file as the source.
- **No personal data in the repo**: no real IP addresses, hostnames, user names, home paths, SSH keys, serials
  or MAC addresses of a specific unit. Use `192.0.2.0/24` / `198.51.100.0/24` for examples.
- **No third-party binaries committed.** Build scripts fetch and verify sources (checksums/signatures).
- **Ask the owner first** before: writing the SPI flash, writing or partitioning the internal SSD (it holds
  the vendor OS, or once installed the underlay's slots, `/cfg` and `/vm`), rebooting or power-cycling the box, kexec, or anything that sends traffic onto a network that is not
  the test LAN.
- **Never type passwords** (VyOS, BIOS, admin). Ask the owner to type them on the console.

## Talking to the test box

- Serial console: the owner runs `tools/com-bridge.ps1`, which owns the COM port. Agents use the control port
  `127.0.0.1:3334`; never open the COM port directly. The owner watches read-only on `127.0.0.1:3333` and can
  type only while `tools/allow-user-write.flag` exists — create it when the owner must type, remove it after.
- Dev images start key-only SSH on a fixed mgmt address at boot (`NFX_DEV_SSH_PUBKEY`, `NFX_DEV_MGMT`); release
  images start SSH only when the owner turns it on at the console (Admin → `h`, R20, T126).
- VyOS guest console: `/opt/vm/console.sh` on the underlay (Ctrl-X detaches); scripted with
  `/opt/vm/vycmd.sh <secs> <file>`. Stop the guest cleanly with `/opt/vm/vm-down.sh`.
