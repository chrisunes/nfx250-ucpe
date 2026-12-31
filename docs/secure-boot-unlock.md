# Booting your own OS on the Juniper NFX250

The NFX250's firmware enforces Secure Boot with the vendor's keys, so it boots only the vendor's OS. This page
describes how to turn that enforcement off, reversibly, so the box boots this project's underlay or any other
OS (VyOS, Debian, …) on bare metal: **without an external programmer** and **without modifying the BIOS code
region**. It was done on an NFX250-ATT-LS1 (ex-AT&T FlexWare hardware); other NFX250 variants likely work the
same way, but check each step.

The whole unlock comes down to flipping **one firmware variable** in the writable NVRAM
region. Everything is reversible from the firmware's own menu.

---

## ⚠️ Disclaimer

- This documents work done on a decommissioned unit owned by the person doing it, for
  **educational and interoperability purposes**. Do it only on hardware you own.
- **Not affiliated with, endorsed by, or supported by Juniper Networks or AT&T.** "NFX250",
  "MX150", "Junos" and "FlexWare" are used only to factually identify the hardware.
- **No warranty.** Writing to a flash chip can brick a device. You do this at your own risk.
- This repo contains **none of Juniper's or Insyde's firmware, code, modules, keys or
  certificates**, and no BIOS dumps. It   names publicly observable UEFI variables. It describes the process and the findings only. Do not add vendor
  binaries to it.
- Check your local law. In the EEA, reverse engineering for interoperability is relatively
  protected, but anti-circumvention rules can apply — doing this on your own device is very
  different from distributing anything that targets someone else's.

---

## What this achieves

- Native boot of an unsigned OS from USB or SSD on the NFX250.
- No external SPI programmer required (though you should have one as a recovery backstop).
- The proprietary BIOS code region is **never written** — only one byte in the NVRAM
  variable store changes.
- Fully reversible: a single setting in the firmware's "Administer Secure Boot" page restores
  the factory state.

The front-panel ports still need the on-board Broadcom switch programmed to be usable as
separate interfaces — see [Open problem: the switch](#open-problem-the-switch-solved-by-this-project).

---

## Does your box qualify?

This exact, programmer-free path works only if **all three** hold. If any fails, you're
looking at an external-clip reflash or a dead end.

1. **Intel Boot Guard is not fused in "verified" mode.** If the CPU enforces a verified boot
   chain, modifying firmware halts the CPU permanently. Check before anything else.
2. **"BIOS Lock" is a toggleable Setup option.** This is what makes the NVRAM region
   writable from the OS.
3. **The enforcement switch lives in a non–PR-locked NVRAM region.** On this hardware the
   relevant variable sits outside every SPI Protected Range, so the OS can write it.

On a modern Boot-Guard-fused platform, none of this applies.

---

## Tools

All open source / standard:

- [`flashrom`](https://flashrom.org/) — read/write the SPI flash (built static so one binary
  runs on both the stock kernel and your own).
- `msr-tools` / raw `/dev/cpu/*/msr` — read Boot Guard status.
- `setpci` (pciutils) — read the BIOS control register.
- [UEFITool / UEFIExtract](https://github.com/LongSoft/UEFITool) — inspect the NVRAM variable
  store and locate variables (understands Insyde `$VSS`).
- A serial console (9600 8N1 on the CON port) to watch boot and to use the firmware setup.
- **Recovery backstop:** a CH341A (or similar) SPI programmer with a SOIC-8 clip. Make sure
  it drives the data lines at **3.3 V** — many CH341A boards output 5 V, which can damage a
  3.3 V W25Q128.

---

## Step 1 — Confirm Boot Guard is not verified

Read `IA32_BOOT_GUARD_SACM_INFO` (MSR `0x13A`). Without `rdmsr` you can read it raw:

```sh
modprobe msr
python3 -c 'import os,struct;fd=os.open("/dev/cpu/0/msr",0);os.lseek(fd,0x13a,0);print(hex(struct.unpack("<Q",os.read(fd,8))[0]))'
```

The low-byte enforcement bits are what matter:

- **Verified-boot bit set** → stop. Do **not** touch the flash. (External reflash would brick it.)
- Verified and measured both clear → the CPU does not check the BIOS against a key. Safe to proceed.

On the lab unit the value had no enforcement bits set.

---

## Step 2 — Disable "BIOS Lock" in Setup

Enter Setup (serial console, `Esc` → Setup Utility; an admin password may be required).

**Advanced → PCH Chipset Configuration → BIOS Lock → `Disabled`.** Change only that item.
Save & Exit.

This clears **BLE** (BIOS Lock Enable). On this hardware **SMM_BWP** was also off, which is
what actually lets the OS write NVRAM.

---

## Step 3 — Verify what's writable

```sh
setpci -s 00:1f.0 DC.B    # BIOS_CNTL
```

- bit 0 = BIOSWE, bit 1 = BLE, bit 5 = SMM_BWP.
- After disabling BIOS Lock the lab unit read **`0x00`**: BLE and SMM_BWP both clear.

The BIOS **code** region is still protected by the SPI Protected Ranges (PR0–PR4) and
`FLOCKDN`, which cannot be cleared from the OS. That's fine — we never touch the code region.
The **NVRAM variable store** sits in a gap that no PR covers, so it's writable.

---

## Step 4 — Read-only backup first

Build/stage `flashrom`, then **read only** (never `-w`/`-E` yet):

```sh
flashrom -p internal -r backup-bios.bin        # read
flashrom -p internal -r backup-bios-2.bin       # read again
cmp backup-bios.bin backup-bios-2.bin           # must be identical
```

The descriptor and BIOS regions read fine; the Intel **ME** region is locked from OS reads
(normal) and will be filler in this dump. Since we only ever write inside the BIOS region,
this partial backup is enough to recover **this** change — but a full dump via the external
clip is the real safety net, so take one if you can before writing.

> Verify the flash chip and layout: on this hardware it's a **16 MB Winbond W25Q128**, with a
> standard Intel descriptor signature at the start.

---

## Step 5 — Find the enforcement variable

Open the dump in UEFITool/UEFIExtract. The variable store is Insyde **`$VSS`** (authenticated
variables), with a factory reserve store alongside it.

Among the Secure Boot variables you'll find a vendor-specific one that **gates enforcement**
(on the lab unit named **`SecureBootEnforce`**). Distinguish a real *control* from a read-only
*status mirror*:

- The standard `SecureBoot` and `SetupMode` variables are **read-only status** the firmware
  recomputes every boot — writing them does nothing.
- The vendor enforcement variable is the actual switch. Confirm by checking that firmware
  modules **read** it (not just write it) before relying on it.

> **Note on the vendor integrity check:** this firmware also stores a hash over the key
> variables and restores factory keys on mismatch — but only while Secure Boot is *being
> enforced*. Flipping the enforcement switch (keys untouched) does not trip it. This repo does
> **not** publish that hash, its inputs, or any firmware code.

---

## Step 6 — Flip the switch

Locate the variable's data byte and its 4 KB sector (offsets are **build-specific**: find
them in your own dump, never copy someone else's). Change the enforcement value to **0**. This is a pure `1→0` bit
change, so `flashrom` programs it **without erasing** the sector — confirm that in a verbose
dry run, because an erase would open a brief all-`0xFF` window that a power loss could corrupt.

```sh
# re-read and confirm the live flash matches your edited copy everywhere except the one byte
# write only the single sector, using a layout/region file
# read it back and verify
```

Keep the write to the **one sector**. Stable power. Serial console up. The write takes well
under a second.

---

## Step 7 — Reboot into freedom

After reboot:

- A previously **hidden "Administer Secure Boot"** entry appears in the boot menu.
- **Secure Boot Status: Disabled.** The key database is still "Installed and Locked" — keys
  intact, just not enforced.
- Set **Juniper Boot Mode → `UEFI Boot Order`** so the firmware follows standard UEFI boot
  entries.

Confirm end-to-end by booting an unsigned USB — the firmware prints **`Secure boot is not
enforced`** and boots it.

---

## Step 8 — Boot your OS

- To use this project: write `BOOTX64.EFI` to a USB stick and boot it (see the [README](../README.md#getting-started)).
- To check the hardware first, a **VyOS** live USB works too (all 4 cores / 8 threads come up). Without the
  switch programmed it sees only the two internal 10G links, not the front ports.

To check the hardware identity:

```sh
show hardware dmi             # VyOS: system / baseboard / BIOS (CBDE_SFP...)
lspci | grep -iE 'broadcom|ethernet'   # BCM56xxx switch + Intel X552 10G
```

---

## Reversing it (back to stock)

Any one of these:

- **Firmware menu:** Administer Secure Boot → **Restore Secure Boot to Factory Settings →
  Enabled**. Cleanest.
- **Flash:** write the original sector back from your backup with `flashrom`.
- The vendor "restore" hotkey variable, if set, re-enrolls factory keys on next boot.

The factory keys were never deleted, so the box can always go back to its signed, enforced
state.

---

## Open problem: the switch (solved by this project)

The front-panel ports (`ge-0/0/0..11`, `xe-0/0/12..13`) are wired to an **on-board Broadcom
switch** (BCM56063), which connects to the x86 side over **2× Intel X552 10G** links. With the
vendor control plane gone, nothing programs that switch, so a stock OS sees only the two
10G uplinks, not the individual front ports.

This is what the rest of this repository does: the underlay programs the switch once with the open
OpenBCM SDK (one private outer VLAN tag per front port toward the X552 uplinks), gives each front port its
own SR-IOV VF tagged with that port's VLAN, and passes the 14 VFs to the router OS guest, which sees one NIC
per front port. See the [README](../README.md), [hardware-notes.md](hardware-notes.md) and
[ssd-install.md](ssd-install.md).

---

## Credits

Process, flashrom build, NVRAM analysis and firmware tracing were done in agentic sessions with Claude Code,
with a person at the console. Built on open-source tools: flashrom, UEFITool, pciutils, VyOS.
