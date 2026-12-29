# Spec Extension — Upgradability (immutable A/B) & VM-boundary hardening

Extends `SPEC.md`. Apply **after** the core product (P1–P6) works; continues its R/P numbering.

**Goal:** keep the underlay locked-down and immutable in operation *while still being able to
patch CVEs* — in the kernel, OpenBCM, and especially the **VMM** (the guest-escape boundary).

**Design principle (read first):** immutability reduces *attack surface* and *tampering*, but it
does **not** remove latent CVEs in the shipped code — it only prevents patching them. An
unpatchable underlay with a known VMM/kernel escape is *less* safe than an upgradable one. So the
right posture is **immutable *and* upgradable**, not one or the other. This is how ChromeOS,
Android, OpenWrt and Flatcar work — and mirrors the box's own "Flash A/B" resilient boot, now
owner-controlled.

---

## A. Immutable root + signed A/B upgrade

- **R32 — A/B dual-slot layout.** On the on-board disk (R30), provision **two underlay image
  slots (A and B)** plus the shared **writable config partition** (admin password hash, OS
  choice/URL, port-map, agent config) and the **VM storage**. The running slot is read-only
  (R23); config and VM storage are **never** overwritten by an A/B swap.
- **R33 — Atomic upgrade to the inactive slot.** Receive a new underlay image (URL or file),
  verify its signature (R35), write it to the **inactive** slot, set it as next-boot, reboot.
  Never modify the running slot during upgrade.
- **R34 — Health-check + auto-rollback.** After booting a new slot it must pass a **health
  check** within a timeout — switch programmed, VFs up, guest VM boots — before a `boot-confirm`
  flag is set. If the health check fails (or the box doesn't confirm in time), the bootloader
  **reverts to the last known-good slot** automatically. A failed upgrade can never brick the box.
- **R35 — Owner-signed images only.** Underlay images are signed with the **owner's key**; the
  installer/upgrader verifies the signature before writing. Reuse the owner Secure Boot key
  (R27) so only owner-signed underlays both **boot** and **install** — the upgrade path is not
  itself an attack vector.
- **R36 — CLI.** Admin action `Upgrade underlay` (image URL/file → verify → stage to inactive
  slot → reboot), and a status view showing current slot, version, and health/confirm state.

## B. VM-boundary hardening

- **R37 — Minimal VMM.** Prefer a **minimal virtual machine monitor** (e.g. cloud-hypervisor, or
  QEMU in `microvm` mode with a minimal device set) over full-featured QEMU. Expose to the guest
  **only what it needs**: the VFIO VFs, one serial console, a minimal disk. No legacy/emulated
  device zoo — fewer emulated devices = fewer guest-escape vectors.
- **R38 — Confinement.** Run the VMM **unprivileged** where possible, **seccomp**-filtered, in
  its own **namespace/cgroup**, with access limited to the VFs + the guest disk + its console
  socket. Nothing else on the underlay is reachable from the VMM process.
- **R39 — Defense in depth + patchability.** IOMMU/VFIO (R26) is the hard isolation boundary; the
  minimal, confined VMM is the second layer. Because the underlay is now A/B-upgradable (A),
  VMM/kernel/OpenBCM CVEs — above all VMM escapes — can be closed by shipping a new signed image.

---

## Phases (continue from P6)

- **P7 — A/B layout.** Install provisions A/B slots + shared config + VM storage; running root is
  immutable. *AC: `Upgrade underlay` lists both slots and their versions; config/VM storage
  persist across a slot switch.*
- **P8 — Signed atomic upgrade + rollback.** *AC: upgrading to the inactive slot with a valid
  owner-signed image boots and confirms; a deliberately broken image **auto-rolls-back** to the
  known-good slot; an unsigned or wrong-key image is **refused** before any write.*
- **P9 — Minimal VMM.** Replace/configure the VMM to a minimal device set, seccomp/namespace-
  confined. *AC: the guest runs under the minimal VMM with only VFs + serial + disk; the guest
  still gets its 14 NICs and the port/optics features (SPEC R10–R11c) still work.*

---

*All open-source components; no Juniper/Insyde code, dumps, keys, or router-OS images included
or redistributed. Owner-signing keys are generated and held by the operator, not committed.*
