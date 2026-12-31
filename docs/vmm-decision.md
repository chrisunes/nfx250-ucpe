# VMM choice (T100)

Status: **decided 2026-12-31: keep QEMU** (Buildroot QEMU 10.2.0, musl, KVM only, seccomp, run
confined, T102/T104). Why: see Findings. The proposal and test plan below are kept as written in 2026-12-29;
`build/vmm/build-cloud-hypervisor.sh` still builds cloud-hypervisor for a later look, outside the image build.

## Requirements (SPEC R8, R13, R37–R39)

- KVM, VFIO passthrough of X552 VFs (one per front port, 14), one serial console, one disk.
- Boots the guests in R13: VyOS, OPNsense/pfSense (FreeBSD), RouterOS CHR — from their own installed disk
  (UEFI or BIOS boot loader), and from an installer ISO.
- Minimal device model, seccomp, runs unprivileged and confined (R38).
- Small and static, so the underlay stays light (`docs/image-size.md`: VMM budget < 6 MB).

## Candidates

| | cloud-hypervisor | QEMU, minimal static build | QEMU `microvm` machine |
|---|---|---|---|
| Language / size | Rust, one static binary (upstream ships `cloud-hypervisor-static`) | C, needs a custom `--target-list=x86_64-softmmu` + `--without-default-features` build | same binary as QEMU |
| VFIO | yes; vfio-pci, also iommufd / vfio-cdev (v52) | yes | microvm has no PCI by default; newer QEMU has a `pcie=on` option (to verify) |
| Device model | virtio only (net, blk, console, rng, vsock…), no legacy device zoo | anything; must be kept small by config | virtio-mmio, minimal |
| Firmware | Rust Hypervisor Firmware (small, PVH) or edk2 `CLOUDHV.fd` (UEFI) | SeaBIOS / OVMF | qboot / direct kernel |
| seccomp | built in, on by default; Landlock sandbox option | `-sandbox on` (coarse) | same |
| FreeBSD guests (OPNsense) | **to verify** — expected to need `CLOUDHV.fd` | known to work (q35 + OVMF) | unlikely |
| Installer ISO | as read-only virtio-blk + UEFI firmware | IDE/AHCI CD-ROM or virtio-blk | — |

## Proposal

1. **cloud-hypervisor** as the default VMM: it matches R37/R38 by design (virtio + VFIO only, seccomp built
   in, one static binary) and fits the size budget.
2. **Firmware:** edk2 `CLOUDHV.fd` for guests that boot through UEFI (VyOS GRUB-EFI, OPNsense, RouterOS);
   Rust Hypervisor Firmware only if a guest boots with it and it saves real space.
3. **Fallback:** a minimal static QEMU (q35, KVM only, virtio + vfio-pci, no TCG, no display/audio/USB) for any
   guest that does not run under cloud-hypervisor. Only built if T100 testing shows it is needed.
4. **Emulated NICs disappear** once VF passthrough works (T30–T32): the guest gets only VFs + serial + disk (R37).
   Until then the bridge/virtio path stays, and cloud-hypervisor supports it too (`--net tap=…`).

## Findings (2026-12-31, build host with Rust 1.101 + musl)

Since this proposal, QEMU itself shrank and R40 added needs (T10, T110, T108):

| | QEMU 10.2.0 now (Buildroot, musl, KVM only) | cloud-hypervisor v55.0 |
|---|---|---|
| Size raw | 31.8 MB (`qemu-system-x86_64` 25.4 MB, `qemu-img`, 9 libs, firmware) | 6.7 MB, one static-pie binary |
| Cost in the xz root (`root.sqfs`) | **5.0 MB** | **2.7 MB**, plus a UEFI firmware (`CLOUDHV.fd`, an edk2 build) still to add |
| virtio-net speed/duplex (R40: guest `ethtool` on transparent ports) | yes (`speed=`, `duplex=`) | **no**: `VirtioNetConfig` has the fields, but `VIRTIO_NET_F_SPEED_DUPLEX` is never offered |
| virtio-net link at runtime (R40: the guest NIC follows the cable) | yes (QMP / monitor `set_link`) | **no**: the status is always `LINK_UP` once the guest acks `F_STATUS`; no API call changes it (API: add/remove device, pause, resize, …) |
| Guests tested | VyOS, OPNsense, RouterOS CHR (T45) | none yet; FreeBSD under it unverified |

So cloud-hypervisor saves at most about 2 MB of a 23 MB image, and only after its own patches (offer speed/duplex,
an API call for the link state), an edk2 firmware build, and new guest tests. With an all-VF port map QEMU's
extra features are unused, but the hybrid map (R40) is the default design.

## Test plan (not run; kept for a later look at cloud-hypervisor)

1. `build/vmm/build-cloud-hypervisor.sh` → static binary; record its size in `docs/image-size.md`.
2. On the box, with **no network devices** (nothing reaches the front ports): boot the VyOS ISO
   (read-only virtio-blk) with `CLOUDHV.fd`, serial to a file; expect the VyOS login prompt.
3. Same with an OPNsense and a RouterOS CHR image downloaded and checksum-verified by hand.
4. With VFs (after T31): pass 14 VFs, check the guest sees them in port order.
