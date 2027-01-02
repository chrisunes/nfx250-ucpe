# Requirements Spec — Open uCPE Underlay for Juniper NFX250

A minimal, hardened Linux "underlay" OS that turns a repurposed Juniper NFX250 into a
vendor-neutral uCPE. Its **only** job: program the on-board Broadcom switch and present each
physical front port to a guest VM as its own NIC, then run a user-chosen router OS (VyOS,
OPNsense, pfSense, RouterOS, …) as that guest.

This document is the build spec. Implement it in phases; each phase has acceptance criteria.

---

## 0. Current state & prerequisites (already proven — build on this, don't re-derive)

- Secure Boot enforcement is **disabled** (reversible via the firmware menu); the target boots
  unsigned OSes natively as a normal UEFI/`efibootmgr` target.
- A **custom Linux kernel boots** on the hardware (all cores up); `ixgbe` sees both X552 10 G
  NICs.
- **OpenBCM SDK runs and initializes the on-board BCM56063 switch.** VyOS has live-booted on
  bare metal.
- So kernel + switch bring-up is **done**. This spec builds the *product layers* on top:
  switch VLAN/QinQ config → SR-IOV → VFIO → guest orchestration → CLI → install → hardening.
  Do not re-solve the kernel/switch bring-up; reuse what works.
- Do **not** include, fetch, or redistribute any Juniper/Insyde firmware, code, modules, keys,
  certificates, BIOS dumps, or the Junos image. Build only from open/redistributable sources.

## 1. Target hardware

- NFX250 "LS1" class: Intel Pentium **D1517** (Broadwell-DE), 4 cores / 8 threads, 32 GB RAM.
- **Switch:** on-board Broadcom **BCM56063** (PCI `14e4:b063`), driven via OpenBCM SDK
  (Linux BDE/KNET kernel modules + userspace). Not in the SDK's advertised device list but
  present in `devids.h`; init is known to work.
- **Host NICs:** 2× Intel **X552** 10 GbE (`ixgbe`) — the two switch↔x86 uplinks ("sxe0/1").
- **Front ports:** 14 total — `ge-0/0/0..11` (12× 1 GbE) and `xe-0/0/12..13` (2× 10 GbE),
  all wired behind the BCM56063.
- IOMMU/VT-d available; stock kernel used `intel_iommu=on iommu=pt`.

## 2. Architecture

```
                 ┌──────────────────────────────────────────┐
  front ports ──►│ BCM56063  (S-tag per port → trunk to HG)  │
   (14)          └───────────────┬──────────────────────────┘
                                 │ 2× 10G (X552 PFs, sxe0/1)
                 ┌───────────────┴──────────────────────────┐
                 │  UNDERLAY (minimal Linux, stays resident) │
                 │   OpenBCM (program once) + BDE module      │
                 │   SR-IOV: 14 VFs, VF.vlan = port S-tag     │
                 │   link-watcher daemon                      │
                 │   serial CLI menu                          │
                 │   QEMU/KVM + VFIO                          │
                 └───────────────┬──────────────────────────┘
                                 │ 14 VFs via VFIO passthrough
                 ┌───────────────┴──────────────────────────┐
                 │  GUEST VM = user-chosen router OS          │
                 │   sees 14 NICs, one per physical front port│
                 └────────────────────────────────────────────┘
```

The underlay never has an IP on the data path and never parses network traffic — VFs go
straight to the guest. The underlay is isolated from the (internet-facing) guest by the IOMMU.

## 3. Functional requirements

### 3.1 Boot & switch programming
- **R1** On boot, load `ixgbe`, `vfio-pci`, KVM, and the OpenBCM BDE/KNET modules.
- **R2** Run OpenBCM **once** to program BCM56063: assign **one unique outer S-tag (QinQ)
  per front port**, trunked toward the HG/uplink port(s) that face the X552. Persist as a
  `config.bcm` + init script (`rc.soc`). Customer inner C-tags must pass through untouched.
- **R3** After programming, the heavy SDK process exits; only the **BDE module stays loaded**.
  Forwarding is autonomous in the chip.
- **R4** A **port-map** (SDK port ↔ front-panel label ↔ S-tag ↔ VF index) is discovered
  empirically (cable in a port → `ps` link-up) and stored as config. Do not hard-code offsets
  or port numbers; provide a guided discovery mode.

### 3.2 SR-IOV & passthrough
- **R5** Create **14 SR-IOV VFs** across the two X552 PFs (balance by bandwidth: keep the two
  10 G front ports and heavy ports off a single oversubscribed PF).
- **R6** For each VF, set `vlan = <that port's S-tag>`, `spoofchk off`, `trust on`.
- **R7** Set MTU **+4** (for the S-tag) end to end (PF, VF, switch) so full-size customer
  frames are not clipped.
- **R8** Bind all 14 VFs to `vfio-pci` and pass them to the single guest VM. Keep
  `intel_iommu=on iommu=pt` on the underlay kernel cmdline.
- **R9** **QinQ↔VF-VLAN behavior must be verified on this X552**: outer S-tag handled by the
  VF VLAN (HW strip/insert), inner C-tag visible to the guest. Add a test that confirms this
  before relying on it.
- **R40** **Per-port datapath: VF or transparent ("hybrid").** The default is a VF on every port
  (R5-R8). The admin can switch single ports to a **transparent** path, so that the guest can run
  **LACP and LLDP** (and STP, 802.1X) on them with an unmodified router OS. A VF cannot do this: the
  guest's `ixgbevf` drops every frame it sends to `01:80:c2:00:00:0x`. A transparent port is a virtio
  NIC whose host side is joined to the port's S-VLAN interface without a Linux bridge (`tc mirred`
  both ways), so every frame passes as is. Requirements:
  - Set per port in the `Admin` menu and kept in the config area. Applied at the next guest start,
    without rebuilding the image. "All VF" stays the default.
  - The guest's NIC order stays the same in every mode: NIC *n* is front port *n* (0-13), and NIC 14
    is mgmt.
  - Transparent ports keep jumbo frames (R7), C-tags, link-state reflection (R10, via the host side's
    carrier) and the port/optics data (R11c).
  - The cost is host CPU per packet. Document the measured throughput and CPU next to the VF numbers.
  - Uses only kernel features (`tc`, tap/vhost-net). No new resident daemon.
  - The VMM (R37) must offer virtio-net for these ports. With "all VF" it adds no device.
  - What the guest's `ethtool` shows on a transparent port, with no change to the guest:
    - **Link state.** The port agent (R10) sets the virtio link down and up (QEMU: QMP `set_link`).
      The guest sees carrier loss, and `ethtool` shows `Link detected`.
    - **Speed and duplex.** These come from virtio-net's speed/duplex feature (QEMU `speed=`/`duplex=`,
      read by Linux since 4.15) and follow the port while the guest runs (10/100/1000 on copper, 1G/10G on
      SFP+; T136). The guest driver reads them when its link comes up, so the port agent sets them while the
      link is down. Stock QEMU takes them only at start: a small patch lets them change later.
    - **No optics (`ethtool -m`) and no switch-port counters (`ethtool -S`).** virtio has no
      module-EEPROM operation. A VF has none either (`ixgbevf`). On both kinds of port, optics and
      port counters come from `nfx-ports` in the guest (R11c).
    - The chosen VMM must support virtio-net speed/duplex and link control (T100: QEMU does, kept).

### 3.3 Port-status agent (link + optics)
- **R10** A small resident agent polls **per-front-port link status** from the switch (SDK/BDE
  path) and reflects it into the guest by setting the matching VF link state
  (`ip link set <pf> vf <n> state enable|disable`) — a VF's link otherwise follows the PF, not
  the physical port. So guest NIC N goes down when physical port N goes down.
- **R10b** For the **optic-capable ports** (the SFP 1 G dual-media `ge` ports and the SFP+
  10 G `xe` ports), read the transceiver over the switch's I2C/PHY path (**SFF-8472**),
  **read-only, never write**: presence, vendor, part number, serial, type/connector,
  wavelength, nominal bitrate; plus **DOM** live diagnostics (temperature, Vcc, Tx bias,
  Tx power, Rx power) and alarm/warning flags where the module supports them.
- **R11** The agent is minimal and is the only resident userspace besides the CLI. Poll
  intervals configurable (link fast ~1 s, DOM slower ~5–10 s).
- **R11b** Surface link + optics in the underlay CLI `Port status / optics` view. Optionally
  expose it **read-only** to the guest over a single out-of-band channel (vsock / virtio-serial
  or a read-only file); **off by default** to keep attack surface minimal.
- **R11c** **Guest-side link/optics.** The agent (R10b) is the single source of SFP + link data;
  no X552 driver can read the front-port SFP from hardware (it's on the Broadcom switch), so the
  guest is always *fed*.
  - **Default — OOB feed + guest helper (portable, no kernel changes).** Underlay sends
    link/speed + raw SFF-8472 bytes over one read-only OOB channel; a small guest helper formats
    them like `ethtool -m` and maps each NIC to its front port (R4). Works on any guest that can
    run the helper; FreeBSD/locked OSes degrade to whatever they allow.
  - **Optional — patched `ixgbe`/`ixgbevf` for native `ethtool`.** For Linux guests you control
    (VyOS, Debian), optionally patch the PF/VF drivers to serve the SFP EEPROM + real link/speed
    over the **PF↔VF mailbox**, so `ethtool -m <iface>` and `ethtool <iface>` work natively (no
    helper). This is a kernel fork to maintain; keep it **opt-in**, versioned mailbox message,
    and the VF driver must degrade gracefully against an unpatched PF (so the same guest image
    still runs on a stock X552).

### 3.4 Router-OS selection (guest payload)
- **R12** The user **provides the image URL themselves**; the repo bundles **no** router-OS
  images. Verify a user-supplied **checksum/signature** before use.
- **R13** Supported guest types and how they run:
  - **VyOS** (Linux) — VM.
  - **OPNsense / pfSense** (FreeBSD) — **VM only** (cannot run OpenBCM; must stay a guest).
  - **MikroTik RouterOS / CHR** (locked Linux) — **VM only**.
  - **Custom** — user-supplied image + type (linux/bsd/other), run as VM.
- **R14** All router OSes run as a **guest VM** with the 14 VFs attached; the underlay keeps
  owning the switch. (No "boot away" into the router OS — that would drop the switch config.)

### 3.5 CLI (serial console only)
- **R15** The CLI is a **menu** on the local serial console. No network management service of
  any kind on the underlay.
- **R16** Top-level menu:
  1. `Enter VM serial console`
  2. `Port status / optics` (read-only: per-port link + SFP/DOM)
  3. `Admin` (password-gated)
  q. `Lock`
- **R17** `Enter VM serial console`: bridge the physical TTY to the guest's QEMU serial
  (`-serial unix:…sock`). Provide a clear **detach key** (e.g. `Ctrl-]`) to return to the
  menu, shown on screen. The user must never get stuck in the guest console.
- **R17a** **Quiet console in release images.** The menu appears on the serial console by itself at
  boot (no login, no Enter). A release image writes no kernel or underlay log messages to the console:
  the kernel boots with `quiet` and a console loglevel of 3 or lower, and the underlay's own messages
  (`nfx-*`) go to a log file instead of `/dev/console`; that log can be read from the menu. Dev images
  may keep console messages. (Seen: an `ixgbe … VF Reset msg received from vf 0` line printed in the
  middle of the guest console after a commit in the guest.)
- **R18** `Admin` menu (after auth): `(Re)boot VM`, `Change router OS / image URL`, `VM hardware`
  (R18a), `Port / network settings`, `Install to on-board disk` (R30), `Shutdown / reboot box`,
  `Recovery root shell`.
- **R18a** **VM hardware from the menu.** The guest's vCPU count and topology (cores × threads, up to
  all host threads, e.g. 8 = 4 × 2 with hyper-threading) and its RAM are set from the CLI menu. Defaults
  are derived from the host, not hard-coded. RAM is capped so the underlay keeps a reserve (all guest RAM
  is pinned by VFIO). Settings are stored in `/cfg` and used at the next VM start.
- **R19** First boot with no config → **setup mode**: set admin password, choose OS + URL,
  run port-map discovery, program switch, boot VM.

## 4. Security / minimal attack surface (non-functional, mandatory)

- **R20** **No remote service unless the owner turns it on at the console.** By default the underlay
  listens on nothing, has no address and sends nothing from the mgmt port. The one remote service is SSH
  (T126): off by default, turned on in Admin, key-only, no forwarding, and a login runs the console menu (R21);
  it can be on until reboot or always, with an optional timeout. An address is taken only while a download, an
  upgrade or SSH needs it (T125). No web or API service. Remote management of the network is the guest's job.
- **R21** The CLI menu **is the login shell** on the serial TTY — **no shell escape**. A root
  shell is reachable only via the admin-gated `Recovery root shell` option.
- **R22** **Admin password**: no hardcoded default; first boot forces a set or generates a
  random one shown once. Store a strong **hash** (argon2/scrypt/bcrypt; sha512-crypt minimum),
  never plaintext, in a tiny persistent config partition. Add a delay on wrong attempts.
- **R23** **Read-only root** running from RAM (squashfs/overlay). Only a small config area is
  writable. Reboot = clean state.
- **R24** **Statically linked** minimal userland (busybox); no package manager and no
  interpreters at runtime unless strictly required. Minimize installed binaries → minimize CVE
  surface.
- **R25** Disable unused kernel features, filesystems, and auto-mounts. Lock down the BDE/KNET
  `/dev` nodes to root.
- **R26** IOMMU isolation between the guest and the underlay must hold (no guest DMA into
  underlay memory).
- **R27** (Optional, recommended) Support **re-enrolling the owner's own UEFI Secure Boot
  keys** (or whitelisting the underlay image hash) so the box boots only the user's signed
  underlay. Document, do not require.

## 5. Build & packaging (non-functional)

- **R28** Build the underlay with **Buildroot** (or equivalent): kernel + initramfs/squashfs,
  target size in the tens of MB. Output a bootable UEFI image for USB and SSD install.
- **R29** Ship **source + build scripts** that fetch open components at build time; do not
  commit third-party binaries. Include each component's license (GPLv2 for kernel/GPL modules,
  the Broadcom/Avago OpenBCM license verbatim with its notices, your own license for your
  code). Keep all proprietary notices intact.
- **R30** **Install to the on-board disk (internal SATA SSD, not the SPI/BIOS flash).** Provide
  an `Install to on-board disk` action (from the Admin CLI and first-boot setup) that writes the
  underlay to the internal SSD and makes it **UEFI-bootable** (GPT + ESP + `efibootmgr` entry),
  so the box boots from disk without the USB. On-disk layout:
  - **ESP** (FAT32): bootloader + kernel + underlay image.
  - **Underlay**: read-only (squashfs), runs from RAM.
  - **Config** partition (small, writable): admin password hash, router-OS choice + URL,
    port-map, agent config.
  - **VM storage**: the guest router-OS disk image(s) + guest persistent config.
  Installing overwrites the existing (Junos) contents — **confirm the destructive step first**.
  Keep the **USB-live** image working as an independent recovery path.
- **R31** Provide a **reversal/recovery** doc: restore stock via the firmware's "Restore
  Secure Boot to Factory Settings", and external-programmer recovery notes (reference only;
  no vendor binaries).

## 6. Out of scope / known-hard / verify-first

- Port-map discovery on BCM56063 is empirical (R4) — no datasheet; build the guided mode.
- QinQ↔VF-VLAN hardware behavior (R9) must be tested before the design is trusted.
- Bandwidth: all VFs on one PF share that PF's 10 G (same constraint as the stock NFX).
- Intel ME region is not readable/writable from the OS; it is never touched.

## 7. Suggested phases (acceptance criteria)

- **P1 — Underlay boots.** Buildroot image boots via UEFI to the serial CLI menu; read-only
  RAM root; `ixgbe` + BDE/KNET load. *AC: menu appears on serial, `lspci` shows BCM56063 +
  2× X552.*
- **P2 — Switch programmed.** OpenBCM assigns S-tag per port, trunk to uplink; port-map
  discovery mode works. *AC: cabling a front port shows the expected SDK port link-up and the
  mapped S-tag egresses on the uplink.*
- **P3 — SR-IOV + passthrough.** 14 VFs, VF.vlan=S-tag, spoofchk/trust, MTU+4, VFIO-bound.
  *AC: a test guest sees 14 NICs; a frame on front port N arrives only on VF N with the C-tag
  intact (R9 test passes).*
- **P4 — Guest orchestration + CLI.** Router-OS selection (user URL + checksum), VM boot,
  `Enter VM serial` with detach key, admin menu + password. *AC: pick VyOS by URL → VM boots →
  14 interfaces usable → serial attach/detach works.*
- **P5 — Port-status agent.** Front-port link changes reflect into the guest; optics read for
  SFP/SFP+ ports; guest-side helper exposes link/optics. *AC: unplugging front port N marks the
  guest's NIC N down; the CLI `Port status / optics` view and the guest helper both show
  vendor/PN/serial + live Rx/Tx power for a plugged optic (ethtool-m-style in the guest).*
- **P6 — Hardening pass.** No remote services, menu-as-shell (no escape), password hashing,
  read-only root, static userland, IOMMU verified. *AC: a hardening checklist in the repo all
  green.*

---

*Everything above is implemented from open-source components only. No Juniper/Insyde code,
dumps, keys, or router-OS images are included or redistributed.*
