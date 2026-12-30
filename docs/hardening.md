# Hardening checklist (P6)

One line per requirement: its state on a **release** image (no `NFX_DEV_SSH_PUBKEY`), how it was checked, and
the task that closes what is still open. Dev images add key-only SSH on the mgmt port and a password-less
shell entry (`d`) in the menu on purpose; they are never for production.

Legend: **green** = holds and was checked; **amber** = holds with a known gap; **red** = not done yet.

| # | Requirement | State | Evidence / what is missing |
|---|---|---|---|
| R20 | No remote services on the underlay | green | Release image: no dropbear or key in the root, `nfx.dev.mgmt` ignored, so no address on any port; the QEMU monitor is a FIFO pair, not a socket. On the box (dev image) `netstat -ltn`/`-lun`/`-lx` list only the dev SSH. T60 |
| R21 | The menu is the login shell, no shell escape | green | `inittab` runs `menu.sh` on ttyS0 with respawn; INT/QUIT/TSTP only redraw; a shell only through Admin (password) → recovery root shell. The menu's tools take numbers or fixed words, the log is shown with `tail` (no pager), the guest console is `microcom` (Ctrl-X returns, no command mode). T12, T43 |
| R22 | Admin password: no default, strong hash, delay | amber | Set on first use, sha512-crypt with a random salt in `/cfg/admin.pw`, 3 s delay after a wrong one, never echoed (QEMU menu test). Gap: on a boot stick's FAT `nfx-config/` the file mode cannot be 600 (it is on the SSD's ext2 `NFXCFG`); only root exists on the underlay. sha512-crypt is the R22 minimum, not argon2/scrypt (busybox has neither). T43 |
| R23 | Read-only root in RAM, small writable config | green | `/` is a squashfs on a loop device (`ro`); writable: `/run`, `/tmp` (RAM), `/cfg`, and `/vm` once installed. A reboot drops everything else. T28 |
| R24 | Static minimal userland, no package manager or interpreters | amber | busybox, `ip` (iproute2), `bcm.user`, `flashrom` (and dropbear in dev images) are static. Gap: QEMU is a dynamically linked stopgap package with its libraries bundled (61 MB), to be replaced by the VMM choice (T100, blocked) and the Buildroot image (T10). busybox still carries applets that are never started (`telnetd`, `httpd`, …): trim with T10/T61 |
| R25 | Unused kernel features off; BDE/KNET nodes root-only | green | `/dev/linux-kernel-bde` and `/dev/linux-user-bde` mode 600 (set by `switch-up.sh`); `/dev/mem` 600; no KNET module. `kptr_restrict=2`, `dmesg_restrict=1` set by `/init`. Kernel trimmed (T61, T114): no sound, wireless, network filesystems, debugfs, kprobes/ftrace, SysRq, kexec, VT, netfilter, audit, BPF syscall, netconsole/netpoll, HID/keyboard, CD-ROM, macvlan |
| R26 | IOMMU isolation guest ↔ underlay | green | `intel_iommu=on iommu=pt`, DMAR + interrupt remapping on, unsafe interrupts off, each of the 14 VFs alone in its IOMMU group bound to vfio-pci (box, T62). A guest DMA test outside its range is T103 |
| R27 | Owner Secure Boot keys (optional) | red | Not done: owner key enrollment doc (T72) and signed images (T90). Secure Boot enforcement is off on the lab unit (docs/secure-boot-unlock.md) |
| — | Guest devices only VFs, mgmt NIC, disk, serial (R37, extension) | green | No PS/2, USB, SMBus, vmport, graphics; SATA/CD only while installing (box `info pci`, T101). The optional port/optics feed (T53, off by default) adds one virtio-serial port; the guest can only read it |
| — | Guest confinement (R38, extension) | green | QEMU drops to uid 900, no capabilities, empty chroot, seccomp (T102); own mount/IPC/UTS namespaces, cgroup with memory and task limits (T104). No PID/network namespace, for the reasons in T104 |

P6 is met when every row is green: open are T10/T100 (R24), T72/T90 (R27, optional).
