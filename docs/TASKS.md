# Task backlog

Work items derived from [SPEC.md](SPEC.md). Agents work **one task at a time**, in order, following
[../CLAUDE.md](../CLAUDE.md). Status: `TODO`, `DOING`, `DONE`, `BLOCKED (reason)`, `NEEDS-OWNER (decision)`.
Each DONE task records its evidence (command output summary, test result, commit).

Proven before this repo existed (do not redo, see [hardware-notes.md](hardware-notes.md)):
Secure Boot unlock, own kernel boots natively from USB, OpenBCM programs the BCM56063, per-port
S-tag (QinQ) to the X552 uplinks, VyOS guest sees 15 NICs (mgmt + 14 ports) via virtio.

## Phase 0 — Repository

| ID | Task | Spec | Status | Acceptance / evidence |
|----|------|------|--------|-----------------------|
| T01 | Repo skeleton; import proven bring-up (kernel config, OpenBCM build + patches, switch config, VM script, docs) with no personal data and no vendor material | R29 | DONE | first commit; `grep` for personal data and vendor files clean |
| T02 | Choose the project license; add `LICENSES/` with GPL-2.0 (kernel modules), the OpenBCM license text verbatim, and third-party notices | R29 | DONE | owner chose GPL-2.0-only; `LICENSE`, `LICENSES/` (GPL-2.0 from the kernel tree, OpenBCM `Legal/` verbatim at 6d2330ce), `THIRD-PARTY-NOTICES.md` |
| T03 | Reproducible build from a clean Ubuntu/WSL host with `build/build.sh`; verify `make-kflags.sh` reproduces the hand-made flags; verify all source signatures (flashrom, dropbear) | R28, R29 | TODO | clean build → `qemu-efi-test.sh` PASS; BOOTX64.EFI boots on the box |
| T04 | Dev workflow doc: serial bridge, test box access, safe-action rules | — | TODO | `docs/dev-workflow.md` |

## Phase 1 — Underlay boots (P1)

| ID | Task | Spec | Status | Acceptance / evidence |
|----|------|------|--------|-----------------------|
| T10 | Buildroot external tree: static busybox, our kernel config, initramfs, UEFI image; replace the host-busybox and packaged-QEMU stopgaps | R24, R28 | TODO | `make` builds BOOTX64.EFI tens of MB; QEMU test PASS; boots on box |
| T11 | Read-only root (squashfs, runs from RAM) + detection of a small writable config partition | R23 | TODO | reboot = clean state; config survives reboot |
| T12 | Serial menu skeleton as the console login shell (Enter VM / Port status / Admin / Lock) | R15, R16, R21 | TODO | P1 AC: menu on serial; `lspci` shows BCM56063 + 2× X552 |

## Phase 2 — Switch programmed (P2)

| ID | Task | Spec | Status | Acceptance / evidence |
|----|------|------|--------|-----------------------|
| T20 | Check the chip keeps forwarding after `bcm.user` exits; make switch-up one-shot so only the BDE module stays resident | R3 | TODO | traffic ge-0/0/0 → host continues after SDK exit |
| T21 | Port map as a config file (SDK port ↔ label ↔ S-tag ↔ uplink ↔ VF index); generate `vlans.soc` from it | R4 | TODO | no port numbers hard-coded in scripts |
| T22 | Guided port-discovery mode (plug cable → detect link-up port → record label) | R4 | TODO | discovery reproduces the known map |
| T23 | Verify customer C-tags pass through untouched (tagged frames on a front port arrive double-tagged on the uplink) | R2 | TODO | capture shows S-tag + original C-tag |
| T24 | Root-cause the disabled ingress TDM after SDK init (IARB_TDM_CONTROL.DISABLE=1, table not written) and replace the `tdm.soc` workaround with an SDK patch | R2 | TODO | init alone gives working forwarding |
| T25 | MTU +4 for the S-tag on switch ports and uplinks | R7 | TODO | 1500-byte C-tagged frame passes |

## Phase 3 — SR-IOV + passthrough (P3)

| ID | Task | Spec | Status | Acceptance / evidence |
|----|------|------|--------|-----------------------|
| T30 | R9 test: X552 VF with `vlan=<S-tag>` strips/inserts the outer tag and leaves the inner C-tag visible to the guest | R9 | TODO | test script + result in hardware-notes |
| T31 | 14 VFs balanced over both PFs, `spoofchk off`, `trust on`, MTU +4 | R5–R7 | TODO | `ip link show` matches port map |
| T32 | Bind VFs to vfio-pci and pass them to the guest; keep the bridge/virtio path as fallback | R8 | TODO | P3 AC: frame on port N arrives only on guest NIC N |

## Phase 4 — Guest orchestration + CLI (P4)

| ID | Task | Spec | Status | Acceptance / evidence |
|----|------|------|--------|-----------------------|
| T40 | Config-driven VM: OS type, user-supplied image URL + checksum/signature, disk vs ISO boot | R12–R14 | TODO | VyOS by URL boots with 14 NICs |
| T41 | VyOS install path (ISO → `install image` onto the VM disk) documented and repeatable | R13 | TODO | VM boots from its disk after reboot |
| T42 | "Enter VM serial console" with a detach key that works on non-US keyboards (Ctrl-] is not typeable on Nordic layouts) | R17 | TODO | attach/detach works from PuTTY with a Norwegian keyboard |
| T43 | Admin menu + password (no default, strong hash, delay on failure) | R18, R22 | TODO | — |
| T44 | First-boot setup mode | R19 | TODO | — |
| T45 | Test OPNsense/pfSense and RouterOS CHR guests | R13 | TODO | each sees 14 NICs |

## Phase 5 — Port-status agent (P5)

| ID | Task | Spec | Status | Acceptance / evidence |
|----|------|------|--------|-----------------------|
| T50 | Link watcher: front-port link → VF/guest NIC link state | R10, R11 | TODO | unplug port N → guest NIC N down |
| T51 | SFP/SFP+ EEPROM + DOM over the switch I2C path, read-only | R10b | TODO | vendor/PN/serial/Rx power shown |
| T52 | CLI "Port status / optics" view | R11b | TODO | — |
| T53 | OOB feed + guest helper (ethtool -m style), off by default | R11b, R11c | TODO | — |

## Phase 6 — Hardening (P6)

| ID | Task | Spec | Status | Acceptance / evidence |
|----|------|------|--------|-----------------------|
| T60 | Release build without dropbear, mgmt IP or any listener | R20 | TODO | `netstat -l` empty on release image |
| T61 | Trim kernel features/filesystems; BDE/KNET `/dev` nodes root-only | R25 | TODO | — |
| T62 | Verify IOMMU isolation for passed-through VFs | R26 | TODO | — |
| T63 | Hardening checklist, all green | P6 | TODO | `docs/hardening.md` |

## Phase 7 — Install, recovery, docs

| ID | Task | Spec | Status | Acceptance / evidence |
|----|------|------|--------|-----------------------|
| T70 | Install to the on-board SSD (GPT + ESP + efibootmgr), destructive step confirmed | R30 | TODO | boots without USB; USB recovery still works |
| T71 | Reversal / recovery doc | R31 | TODO | — |
| T72 | Owner Secure Boot key re-enrollment doc | R27 | TODO | — |
| T73 | Update `secure-boot-unlock.md` "Open problem: the switch" to point at this project | — | TODO | — |
