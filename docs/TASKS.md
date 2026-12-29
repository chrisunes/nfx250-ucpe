# Task backlog

Work items derived from [SPEC.md](SPEC.md) (R1–R31, P1–P6) and
[SPEC-ext-upgrade-and-vmm.md](SPEC-ext-upgrade-and-vmm.md) (R32–R39, P7–P9). Agents work **one task at a time**, in order, following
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
| T03 | Reproducible build from a clean Ubuntu/WSL host with `build/build.sh`; verify `make-kflags.sh` reproduces the hand-made flags | R28, R29 | DONE | fresh work dir (`NFX_BUILD=~/nfx-build-t03`, same host packages): `build.sh` exit 0 in 6m14s; QEMU/OVMF test PASS (TCG fallback, no /dev/kvm); `check-no-identity.sh` PASS; BOOTX64.EFI 65136128 B, initramfs.gz 52614590 B; make-kflags.sh = hand-made flags (106/106). Fixed on the way: `make vmlinux modules` for a fresh tree, KVM-less test, build identity leaks (OpenBCM patch 0002, KBUILD_BUILD_*, prefix maps, libpci IDSDIR). Native boot on the box (dev variant: same build + dropbear/key): kernel `nfx250-ucpe@build`, switch up, both uplinks 10G, FrameMax 9700 on 14 front ports, VLAN interfaces 9600, L2 cache empty, /opt/qemu and /opt/vm present. The firmware stopped in Setup; the owner picked USB00 in Boot Manager (see T07) |
| T05 | Size baseline: per-component size of the image (kernel, busybox, OpenBCM `bcm.user` + BDE, QEMU + libs, flashrom), written to `docs/image-size.md`; set a size budget for later tasks | — | DONE | `docs/image-size.md`: bcm.user 174 MB raw / 32 MB gz (60 % of initramfs), QEMU package 62 MB raw / 18.5 MB gz, kernel ≈ 12 MB; budget: release EFI < 20 MB |
| T06 | Verify upstream release signatures, not only checksums, for flashrom and dropbear (GPG keys pinned in the repo) | R28 | DONE | `build/verify.sh` (gpgv, one pinned key per check, no user keyring): flashrom and dropbear by detached `.asc`; Linux, pciutils and iproute2 by the signed kernel.org `sha256sums.asc` (before: unsigned grep). Keys in `build/keys/` with fingerprints and source. WSL 2026-12-29: all 5 sources pass; tampered dropbear tarball → BAD, rc 1; dropbear checked with the flashrom key → BAD, rc 1; tampered iproute2 → no match, rc 1. Build-only change, image unchanged. Weak spot noted: flashrom key is DSA-1024 with SHA-1 |
| T07 | Make the box boot the USB stick (or later the ESP) without the owner picking it in Boot Manager: check EFI boot order / "Juniper Resilient Boot" mode / "Automatic Failover"; document, change nothing in flash without the owner | R30 | DONE | `BootOrder` already had USB00 first (read only, efivarfs `ro`); the firmware ignored it in its default Juniper boot mode. Owner set BIOS setup Juniper Boot Mode → UEFI Boot Order; 2026-12-29 the next boot came up from the stick with no key pressed (uptime 55 s, switch ready, 14 VFs, uplinks up). OS-visible variables unchanged, the option is in a hidden setup variable (hardware-notes "Boot order"). Not yet tested: a cold power cycle (this was a reboot) |
| T28 | The underlay never transmits on front-port interfaces: IPv6 off in the kernel (it sent DAD/RS/MLD, ~10 frames per port, into customer networks), no addresses on VLAN/bridge/tap interfaces; check TX counters stay 0 | R2 | DONE | before: `eth1.513 tx=10` after boot with IPv6 on. Kernel built without IPv6: QEMU test PASS, BOOTX64.EFI 65136128 → 64792064 B (−344 KB). On the box: no /proc/sys/net/ipv6, 0 inet6 addresses, TX=0 on all 14 front-port VLAN interfaces at 101 s uptime |
| T08 | Greyhound-only `bcm.user` (`NFX_OPENBCM_PROFILE=greyhound`, `build/openbcm/Make.local.greyhound`) | R25 | DONE | stripped 174 MB → A (BCM_PTL_SPT) 67.8 MB → B (+ minimal FEATURE_LIST) 59.2 MB → C (+ on-board PHYs only, no unwind tables) 51.2 MB; gzip 32.1 → 14.1 MB. C keeps 542xx, TSCE, Viper, QSGMII, IARB_TDM_TABLE, dtag. Staged on the box: /opt/test/bcm.user.greyhound + `build/test/bcm-profile-test.sh` (compares ps/vlan/l2 cache before/after). Box test 2026-12-29 (`bcm-profile-test.sh /opt/test/bcm.user.greyhound`): rc.soc completed, 0 error/fail lines, `ps`/`vlan show`/`l2 cache show` identical to the full build (diff -w), FrameMax 9700 on all 14 front ports, both uplinks at 10G, traffic from ge-0/0/0 arrives on eth1.513 |
| T09 | Make the Greyhound profile the default, then try a phymod SerDes subset (TSCE/VIPER/QSGMIIE only) | R25 | DONE | `PHYMOD_CHIPS = TSCE EAGLE VIPER QSGMIIE` + `USER_DEFINED_PHYMOD_CHIPS` (TSCE links against the EAGLE PMD; without it 403 undefined references): libphymod.a 101 → 16 MB, bcm.user 51.2 → 39.9 MB stripped (gzip 9.7 MB). Box test 2026-12-29 with `bcm-profile-test.sh`: PASS, identical ps/vlan/l2 state, 0 error lines, uplinks 10G, ge-0/0/0 traffic reaches eth1.513. `build-openbcm.sh` default profile is now `greyhound` (`full` kept for comparison). Release build: `BOOTX64.EFI` 64 792 064 → 42 743 296 B, initramfs gzip 30 159 866 B; QEMU boot PASS, identity check PASS |
| T04 | Dev workflow doc: serial bridge, test box access, safe-action rules | — | DONE | `docs/dev-workflow.md`: lab layout, COM bridge ports and write flag, dev SSH and file/script patterns, switch shell channel, guest scripts, image update with rollback (`.PREV`/`.OLD`), free / ask-first / never lists. Written from the procedures used on the box through T46; doc only |

## Phase 1 — Underlay boots (P1)

| ID | Task | Spec | Status | Acceptance / evidence |
|----|------|------|--------|-----------------------|
| T10 | Buildroot external tree: static busybox, our kernel config, initramfs, UEFI image; replace the host-busybox and packaged-QEMU stopgaps | R24, R28 | TODO (plan in `docs/buildroot-plan.md`; starts after T100) | `make` builds BOOTX64.EFI tens of MB; QEMU test PASS; boots on box |
| T11 | Read-only root (squashfs, runs from RAM) + detection of a small writable config partition | R23 | DONE | Initramfs = busybox + `stage1-init` + `root.sqfs` (xz); stage 1 loop-mounts it read-only and `switch_root`s (the loop keeps the file in RAM). Writable: `/run`, `/tmp` (tmpfs), `/cfg` = partition labelled `NFXCFG` (ext4 or vfat) on a removable disk, else `nfx-config/` on the boot stick (one FAT partition fills the stick today); never the internal disk. Applet links and `/etc/dropbear` → `/run/dropbear` made at build; init waits up to 10 s for USB disks. Kernel: `SQUASHFS`, `SQUASHFS_XZ`. Dev EFI 44 373 504 → 40 764 928 B, initramfs 31.8 → 27.5 MB. QEMU: test now attaches a removable `NFXCFG` ext4 disk and requires "root read-only" and "config: /dev/sdX (NFXCFG)": PASS; identity check also scans the unpacked root: PASS. Box 2026-12-29: `/` = loop0 squashfs ro, `touch /etc/x` and `/opt/x` → read-only; `/cfg` = stick `nfx-config/`; 14 VFs on vfio, VyOS autostarted to `login:`; after a reboot `/cfg/t11-test` kept, `/run/t11-test` gone |
| T12 | Serial menu skeleton as the console login shell (Enter VM / Port status / Admin / Lock) | R15, R16, R21 | TODO | P1 AC: menu on serial; `lspci` shows BCM56063 + 2× X552 |

## Phase 2 — Switch programmed (P2)

| ID | Task | Spec | Status | Acceptance / evidence |
|----|------|------|--------|-----------------------|
| T20 | Check the chip keeps forwarding after `bcm.user` exits; make switch-up one-shot so only the BDE module stays resident | R3 | TODO | traffic ge-0/0/0 → host continues after SDK exit |
| T21 | Port map as a config file (SDK port ↔ label ↔ S-tag ↔ uplink ↔ VF index); generate `vlans.soc` from it | R4 | TODO | no port numbers hard-coded in scripts |
| T22 | Guided port-discovery mode (plug cable → detect link-up port → record label) | R4 | TODO | discovery reproduces the known map |
| T23 | Verify customer C-tags pass through untouched (tagged frames on a front port arrive double-tagged on the uplink) | R2 | DONE | Covered by T30/T35/T31: C-tag, C-tag + MPLS and QinQ 0x88a8 frames pass port ↔ VF byte-identical both ways over the ge-0/0/2 ↔ ge-0/0/3 loop (2026-12-29); on the uplink the S-tag is 0x9100 outside the customer tags (T34) |
| T24 | Root-cause the disabled ingress TDM after SDK init (IARB_TDM_CONTROL.DISABLE=1, table not written) and replace the `tdm.soc` workaround with an SDK patch | R2 | TODO | init alone gives working forwarding |
| T25 | Jumbo underlay: guest may use MTU up to 9600 on every port (front FrameMax 9700, X552 9710, VLAN/bridge/tap 9600) — scripted in `transparent.soc`, `switch-up.sh`, `vm-up.sh` | R7 | DONE | VF datapath 2026-12-29: 9000-byte frames port ↔ VF both ways (T30/T31); from VyOS over the loop: 8972-byte DF ping 3/3 (switch GT9216/GR9216 +3 on ge2/ge3), and 8968-byte DF ping over vif 100 2/2 (T32). Bridge path: MTUs applied and read back earlier, no jumbo frame sent through it |
| T26 | Fully transparent L2 on the bridge path: pass LACP (01:80:c2:00:00:02) and every other frame untouched | R2, R8 | NEEDS-OWNER | Superseded: the VF datapath (T31/T32) passes everything except guest-sent 01:80:c2:00:00:0x (T27, guest ixgbevf); the tc mirred alternative is T38. Owner decision 2026-12-29: LACP from the guest is a documented limitation (README) |
| T27 | Transparency test: STP BPDU, LLDP, LACP, 802.1X, CDP, IGMP, jumbo and double-tagged frames sent into a front port arrive unchanged on the guest NIC, and the reverse; the guest sees no underlay frames (no LLDP/STP from the host or switch) | R2 | DONE (underlay) | VF datapath, box 2026-12-29. Wire → guest: all 11 types pass (T30/T35). Guest → wire: the only blocker is the guest's ixgbevf, which drops 01:80:c2:00:00:0x before the NIC. Patch 0003 (`ixgbevf.allow_link_local`, default off) makes that optional; with it on, a VF on the host sent STP, STP + C-tag, LACP, LLDP and EAPOL through the loop byte-identical both ways (0 % before, 100 % after). The X552, the PF settings and the switch need no change. The guest (VyOS) kernel must carry the same patch: T37. The host has no netdev on the VFs, so it sends nothing into the guest's ports; the switch runs no L2 protocol of its own |
| T37 | Guest side of T27: get the 0003 `allow_link_local` change into the guest kernel (out-of-tree ixgbevf module built against the router OS kernel, or upstream it) and run T27 from the guest: LLDP neighbour, STP BPDU and an LACP bond across the loop | R2, R9 | NEEDS-OWNER | Owner decision 2026-12-29: not done; it means patching the router OS on every update. Documented as a known limitation in README.md (only if LACP/LLDP/STP from the guest is wanted) |
| T38 | Fully transparent virtio port without a Linux bridge: `tc mirred` redirect between `<uplink>.<S-tag>` and the guest tap (both ways), selectable per front port next to the VF datapath, so LACP/LLDP/STP from an unmodified guest pass; measure throughput and host CPU | R2, R9 | NEEDS-OWNER | Optional fix for the README limitation. AC: LACP bond from VyOS across the loop negotiates; T27 frame set passes both ways; Mbit/s and CPU % recorded |

## Phase 3 — SR-IOV + passthrough (P3)

| ID | Task | Spec | Status | Acceptance / evidence |
|----|------|------|--------|-----------------------|
| T30 | R9 test: X552 VF with `vlan=<S-tag>` strips/inserts the outer tag and leaves the inner C-tag visible to the guest | R9 | DONE (answer: RX yes, TX no) | Box 2026-12-29, loop cable ge-0/0/2 ↔ ge-0/0/3, `t30-vf-test.sh setup/run` + per-hop counters. Wire → VF: all 11 types arrive byte-identical (C-tag, C-tag+MPLS, QinQ, 9000, LLDP/STP/LACP/EAPOL/CDP; multicast needs PF promisc). VF → wire: untagged, 1500/9000, QinQ 0x88a8, broadcast, CDP pass; **0x8100 C-tagged frames dropped by the X552** when a port VLAN is set (SSVPC "Spoofed packets" with spoofchk off; pass with port VLAN removed); **01:80:c2:00:00:0x dropped by the guest ixgbevf driver**. Details in hardware-notes. Harness fixes: VF up before MTU, PF promisc in setup |
| T34 | Choose the fast data path given T30: options (a) VF without port VLAN + switch classifies by VF MAC, (b) X552 double-VLAN/outer-tag mode in the PF driver (patch), (c) VF only for ports marked "no C-tags/L2 protocols", virtio bridge for the rest. Prototype the chosen one with the T30 harness | R8, R9 | DONE | Box 2026-12-29 with `nicreg` (RAM-only register writes, restored). (b) rejected: GDV inserts the port VLAN as inner tag and drops untagged frames. (a) not needed: found the cause (X552 drops VF frames already tagged with its own VLAN ethertype when a port VLAN is set) and a fix: **private underlay TPID 0x9100** on switch xe2/xe3 and X552 VT/VET. T30 frame set VF A ↔ VF B both ways: 1500, 9000, C-tag, C-tag+MPLS, QinQ 0x88a8, broadcast, CDP PASS; only guest-sent STP/LACP/LLDP/EAPOL lost (guest ixgbevf). See hardware-notes |
| T35 | Implement the underlay TPID 0x9100: ixgbe patch (module parameter for VT/VET, kept across PF/VF resets), `dtag tpid xe2,xe3 0x9100` in `vlans.soc`, VF setup with port VLAN + PF promisc; decide what replaces the PF `<uplink>.<S-tag>` interfaces of the bridge path (8021q cannot use 0x9100) | R8, R9 | DONE | `build/kernel/patches/0001-ixgbe-underlay-tpid.patch` (applied by build-kernel.sh), cmdline `ixgbe.underlay_tpid=0x9100` (build-efi.sh), `dtag tpid xe2,xe3 0x9100` (vlans.soc). Box 2026-12-29, dev `BOOTX64.EFI` 43 537 920 B (unchanged): at boot VT/VET = 0x9100 on both PFs and switch TPID 0x9100, also after the PF reset of `sriov_numvfs`; T30 harness without register writes: VF A → VF B and VF B → VF A all 7 non-link-local types PASS, 0 spoof drops. Bridge path kept: PF 8021q interfaces still pass ISP traffic (HW offload uses 0x9100). New limit found → T36 |
| T36 | Guest VLAN sub-interfaces on a VF (VyOS `vif`): ixgbevf offloads the tag (fixed feature), the PF refuses the VID with a port VLAN, VMVIR "always insert" replaces descriptor tags. Options: (1) ixgbe patch + VMVIR combination; (2) VT 0x8100 + VET 0x9100 + VMVIR 0 and the switch assigns the S-VLAN by source MAC; (3) document "no vif on VF ports" | R8, R9 | DONE | Option (2). `build/kernel/patches/0002-ixgbe-underlay-mac-vlan.patch` (`ixgbe.underlay_mac_vlan`, off by default, runtime writable), `vlans.soc` disables MAC-based VLAN on all front ports (after a loop storm in testing). `build-kernel.sh` now applies patches to a fresh tree (stamp file). Box 2026-12-29: mode on at runtime → VT 0x8100, VET 0x9100, VMVIR 0; raw frame set VF A ↔ VF B 7/7 both ways; `vconfig add eth3 100` accepted, TX C-tag 100 byte-identical, RX 2/2 on the sub-interface; 0 spoof/override warnings. Dev `BOOTX64.EFI` 43 537 920 B (unchanged) |
| T31 | 14 VFs balanced over both PFs in `underlay_mac_vlan` mode (T36): port VLAN = S-tag per VF, fixed VF MAC + `vlan mac add` per VF on the switch, `spoofchk off`, `trust on` (multicast), PF promisc, MTU 9600; no `<uplink>.<S-tag>` interfaces on the host (like the vendor stack); the bridge path stays a separate fallback mode | R5–R7 | DONE | `rootfs/opt/vf/vf-up.sh`, started by `switch-up.sh` when the command line has `nfx.datapath=vf` (build: `NFX_DATAPATH=vf`); VFs stay unbound on the host (`sriov_drivers_autoprobe=0`); map in `/run/nfx-ports`; MACs `02:4e:<I210 MAC bytes 4-6>:<index>`. Static iproute2 `ip` added to the image (busybox `ip` cannot set VF MAC/VLAN/trust): dev `BOOTX64.EFI` 43 537 920 → 44 369 408 B (+831 kB). RAM test on the box 2026-12-29: 14 VFs with the right S-tag/MAC, 14 `VLAN_MAC` entries; the ge-0/0/2 and ge-0/0/3 VFs bound for the test pass the frame set 7/7 both ways over the loop cable, vif 100 TX/RX pass. Boot test 2026-12-29 (dev image `NFX_DATAPATH=vf`): host netdevs only `eth0 eth1 eth2 lo`, 14 VFs unbound with the right S-tag (`/run/nfx-ports`), `underlay_mac_vlan=Y`, 14 `VLAN_MAC` entries, MAC-based VLAN on xe2/xe3 only, uplinks up; loop pair ge-0/0/2 ↔ ge-0/0/3 (VFs bound only for the test, unbound after) 7/7 both ways, vif 100 TX/RX pass. Port pairs without a cable not tested end to end. Not yet: front-port link → VF link (T50), guest LLDP/STP/LACP TX (T27), VFs into the guest (T32) |
| T32 | Bind VFs to vfio-pci and pass them to the guest; keep the bridge/virtio path as fallback | R8 | DONE | `vm-up.sh`: with `/run/nfx-ports` (VF datapath) each VF is bound to vfio-pci and passed with `-device vfio-pci` at the guest slot the virtio NIC had (eth1 = ge-0/0/0 … eth14 = xe-0/0/13); without it the bridge path runs as before. Kernel unchanged (VFIO, KVM_VFIO, INTEL_IOMMU already in), each VF has its own IOMMU group. Box 2026-12-29, VyOS rolling 2026.12.24 live ISO: `show interfaces` lists eth1–eth14 up with the VF MACs in front-port order; eth3 (ge-0/0/2) ↔ eth4 (ge-0/0/3, own VRF) over the loop cable: ping 3/3, 8972-byte DF ping 3/3 (switch counters GT9216/GR9216 +3 on ge2 and ge3), vif 100 ping 3/3 and 8968-byte DF 2/2. Port pairs without a cable not tested. VF MACs now hashed from the DMI UUID (no NIC has a programmed MAC under Linux). Dev `BOOTX64.EFI` 44 369 408 B (unchanged) |
| T33 | Throughput: 10G in xe-0/0/12 → guest routes → out xe-0/0/13 (iperf3 / traffic generator), virtio-bridge vs VF passthrough; 1G copper ports at line rate | R8 | TODO | numbers per path, 1500 and 64-byte frames, in hardware-notes |

## Phase 4 — Guest orchestration + CLI (P4)

| ID | Task | Spec | Status | Acceptance / evidence |
|----|------|------|--------|-----------------------|
| T40 | Config-driven VM: OS type, user-supplied image URL + checksum/signature, disk vs ISO boot | R12–R14 | TODO | VyOS by URL boots with 14 NICs |
| T41 | VyOS install path (ISO → `install image` onto the VM disk) documented and repeatable | R13 | DONE | Box 2026-12-29, VF datapath, VyOS rolling 2026.12.24: owner ran `install image` (console S, /dev/vda) on the live system; `vyos.qcow2` on the stick 196 kB → 757 MB. VM restarted: GRUB shows the installed image, root from `vda3` (`vyos-union`), boot order disk before ISO needs no change. Config persistence: host-name + eth3 description set, `commit`/`save`, VM stopped hard and restarted → login prompt `nfx-vyos`, "Configuration success". Added `vm-down.sh` (ACPI `system_powerdown` via QEMU monitor, now TCP 127.0.0.1:5556 because busybox nc has no unix sockets): clean guest power-off in 7 s. Found: `telnet` to the console sends CR NUL and VyOS prompts read the NUL as an empty answer (`install image` aborts at once); use `stty raw -echo; nc 127.0.0.1 5555`. Documented in README. vm-up/vm-down RAM-tested; in the image with the next build |
| T42 | "Enter VM serial console" with a detach key that works on non-US keyboards (Ctrl-] is not typeable on Nordic layouts) | R17 | DONE | Guest serial moved from QEMU telnet:5555 to `-serial pty` (`/run/vyos-console`, set raw/no echo by `vm-up.sh`; QEMU prints the pty name on stdout just after daemonizing). `/opt/vm/console.sh` = busybox `microcom`, Ctrl-X detaches; no new binary. `vycmd.sh` reads/writes the same pty. Box 2026-12-29: owner in PuTTY with a Norwegian keyboard: attach, login, y/N prompt answered correctly (no stray NUL as with telnet), Ctrl-X back to the host shell, VM kept running; vycmd reads `nfx-vyos login:` |
| T43 | Admin menu + password (no default, strong hash, delay on failure) | R18, R22 | TODO | — |
| T44 | First-boot setup mode | R19 | TODO | — |
| T45 | Test OPNsense/pfSense and RouterOS CHR guests | R13 | TODO | each sees 14 NICs |
| T46 | Start the installed guest at boot once the ports are up (R19), opt-out `nfx.vm=off` | R19 | DONE | `vm-up.sh auto` at the end of `vf-up.sh` (VF datapath) and `switch-up.sh` (bridge datapath); starts only when the guest disk holds an installed system (> 64 MB), never the bare installer. `vm-down.sh` now repeats the ACPI button every 15 s (a booting guest misses it). Box 2026-12-29 (RAM): auto with installed disk → VM up; with the disk moved aside → "no installed guest", nothing started; stop during guest boot → clean power-off after 34 s. Image with it on the stick (dev `BOOTX64.EFI` 44 373 504 B); real reboot: VM up by itself (pid 425, started at boot by `vf-up.sh`), `nfx-vyos login:` on the console 3 min after power-on, nothing typed |

## Phase 5 — Port-status agent (P5)

| ID | Task | Spec | Status | Acceptance / evidence |
|----|------|------|--------|-----------------------|
| T50 | Link watcher: front-port link → VF/guest NIC link state | R10, R11 | DONE | `rootfs/opt/vf/linkwatch.sh`, started by `vf-up.sh`: polls `ps` once a second (bcm.user prints no link events) and sets `vf N state disable` / `auto` (ixgbe has no `enable`; each change resets the VF in the guest). `switch-up.sh` now follows `cmd.in` with `tail -F` and opens `live.log` O_APPEND so the watcher can rotate both (busybox `tail -f` does not survive truncation, `tail -F` follows a replaced file). RAM test on the box 2026-12-29 with VyOS running: `port ge2 enable=false` → VyOS eth3 and eth4 `u/D` (ge3 is the other end of the cable), `enable=true` → both `u/u`, ping 3/3; uncabled ports (eth6) stay `u/D`. Cost ~1 % CPU, live.log +42 kB/min (rotated at 512 kB). Dev `BOOTX64.EFI` 44 369 408 B (unchanged). Boot test 2026-12-29: watcher and `tail -F` up from boot, all 14 ports reported (cabled ge0/ge2/ge3 up, others down); first rotation after 694 s (live.log 523 kB → 0, cmd.in rotated, `cmd.old` removed); after it the bcm channel answers and a ge2 flap sets VF 1 `link-state disable` then `auto`. Not done: a physical cable pull (port disable takes the PHY link down the same way) |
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

---

The phases below come from [SPEC-ext-upgrade-and-vmm.md](SPEC-ext-upgrade-and-vmm.md) and start only
after Phases 1–7 work. Owner signing keys are made and kept by the owner; never generated into or committed
to the repo.

Where the extension changes earlier tasks (apply when those tasks are taken):
- **T10** Buildroot builds the VMM chosen in T100, not the packaged-QEMU stopgap; do T100's decision first.
- **T30/T32** With R37 the guest gets *only* VFs, so VF passthrough must also give the transparency of
  T25–T27: test that a VF passes jumbo (9600), C-tags, LLDP, STP and LACP (needs `trust on`, allmulti).
  If it does, VFs replace the bridges and T26 (tc redirect) becomes the fallback only.
- **T70** Install straight into the A/B layout of T80, so no box has to be reinstalled later.
- **T72** Owner key enrollment is a prerequisite for T90.
- **T60** No listening services still holds: the upgrader only makes outbound fetches, from the mgmt port.

## Phase 8 — A/B layout (spec P7)

| ID | Task | Spec | Status | Acceptance / evidence |
|----|------|------|--------|-----------------------|
| T80 | Disk layout design doc: ESP + slot A + slot B (read-only images) + config + VM storage on the internal SSD; sizes; what each holds; how it extends T70 | R32 | TODO | `docs/ab-layout.md` reviewed by owner |
| T81 | Boot selection with boot counting: systemd-boot + Unified Kernel Images (UKI) with `+N-M` boot-assessment names, or an own EFI chooser; prove the Insyde firmware boots it and keeps the counter across resets | R32, R34 | TODO | QEMU+OVMF, then box: A→B→A switch by flag only |
| T82 | Installer provisions both slots + config + VM storage (extends T70); running slot mounted read-only | R32, R23, P7 | TODO | P7 AC: both slots listed with versions; config and VM disk survive a slot switch |

## Phase 9 — Signed atomic upgrade + rollback (spec P8)

| ID | Task | Spec | Status | Acceptance / evidence |
|----|------|------|--------|-----------------------|
| T90 | Image format + signing: UKI signed for Secure Boot (sbsign) with the owner key from T72, plus a detached signature over the image the upgrader checks before any write; build script takes the key path, never stores it | R35, R27 | TODO | signed image boots under owner-enrolled Secure Boot; unsigned refused by firmware |
| T91 | Upgrader: fetch URL/file → verify signature → write inactive slot → mark next boot (one-shot) → reboot; never touches the running slot | R33 | TODO | upgrade A→B works; running slot unchanged (hash before/after) |
| T92 | Health check + `boot-confirm`: switch programmed, VFs up, guest boots, within a timeout; else reboot back to the known-good slot | R34 | TODO | P8 AC: broken image auto-rolls back; good image confirms |
| T93 | Refuse unsigned / wrong-key images before any write | R35 | TODO | P8 AC: both refused, disk unchanged |
| T94 | CLI `Upgrade underlay` + slot status view (slot, version, health/confirm) | R36 | TODO | — |

## Phase 10 — Minimal, confined VMM (spec P9)

| ID | Task | Spec | Status | Acceptance / evidence |
|----|------|------|--------|-----------------------|
| T100 | Choose the VMM: cloud-hypervisor vs QEMU `microvm`/minimal q35; must support VFIO VFs, one serial, virtio-blk, UEFI or direct boot for VyOS/OPNsense/RouterOS; record the decision | R37 | BLOCKED (owner: install a Rust toolchain + musl-tools on the build host; sudo needs a password) | proposal in `docs/vmm-decision.md` (cloud-hypervisor v55.0, CLOUDHV.fd, minimal QEMU as fallback); `build/vmm/build-cloud-hypervisor.sh` written, not run; next: build, then boot the VyOS ISO on the box with no network devices |
| T101 | Guest gets only VFs + serial + disk (no emulated NICs, no USB/VGA/legacy devices) | R37 | TODO | guest `lspci` lists only those devices |
| T102 | Confinement: VMM as an unprivileged user, seccomp filter, own namespaces/cgroup, access limited to its VFIO groups, disk and console socket | R38 | TODO | from inside the VMM's context nothing else on the underlay is reachable |
| T103 | Defense-in-depth check: IOMMU groups isolate each VF; guest DMA attempt outside its range faults | R39, R26 | TODO | P9 AC: guest still has 14 NICs and port/optics features |
