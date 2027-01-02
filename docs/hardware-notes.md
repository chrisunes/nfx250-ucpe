# Hardware notes: NFX250 "LS1" with an open underlay

Facts established on a real unit. Each item says how it was found, so it can be re-checked.
Nothing here is copied from vendor firmware or software.

## Platform

- Intel Pentium D1517 (Broadwell-DE), 4C/8T, VT-x + EPT + VT-d, 32 GB. Insyde UEFI.
- Intel Boot Guard: not in verified mode (MSR `0x13A`, no enforcement bits). See [secure-boot-unlock.md](secure-boot-unlock.md).
- PCI: `01:00.0`/`01:00.1` Broadcom BCM56063 `14e4:b063`; `03:00.0`/`03:00.1` Intel X552 10G KR `8086:15ab`
  (SR-IOV, 64 VFs each); `08:00.0` Intel I210 (front mgmt port); `00:1f.2` AHCI with the internal SSD.

## Booting our own kernel

- **Native UEFI boot** works once Secure Boot enforcement is off: a single `BOOTX64.EFI` (kernel with EFI stub,
  embedded initramfs, builtin command line) on a FAT32 GPT stick. Some sticks are not offered as boot devices;
  a stick with a plain GPT + FAT32 partition works.
- **Do not use `memmap=` reservations** with the EFI stub: the stub may place boot data inside the reserved
  range and the kernel then faults in `boot_params_ksysfs_init`. Our BDE driver allocates its own DMA pool
  (`dmasize=16M`), so no reservation is needed.
- **Serial clock**: the ACPI `_DSD` for COM1 reports `clock-frequency = 2457600`. Linux 6.x 8250_pnp honours it,
  so 9600 baud comes out wrong. Our kernel builds without `SERIAL_8250_PNP` (needs `EXPERT`) and uses the legacy
  1.8432 MHz base. Console 9600 8N1. Guests such as VyOS use 115200.
- **Console IRQ (T135)**: COM1 (`0x3f8`) uses IRQ 4, as its ACPI/PNP resources say. With `SERIAL_8250_DETECT_IRQ` the
  kernel guesses instead, and on this box the guess fails for `ttyS0` (`irq = 0` in the boot log; `ttyS1` gets 3). The
  driver then polls the port every 17 ms, and the 16-byte receive FIFO is full after 16.7 ms at 9600 baud: typing works,
  a paste loses characters, often from the 17th on (`oe:` counts up in `/proc/tty/driver/serial`). Lowering
  `rx_trig_bytes` to 1 does not help, as nothing waits for the trigger. Keep the option off.
- **x2APIC**: the vendor OS leaves the CPU in x2APIC mode; a kernel kexec'd from it needs `CONFIG_X86_X2APIC`.
- **kexec from the vendor OS** additionally needs the vendor FPGA driver unloaded first (its reboot notifier
  triggers a board reset) and the TCO watchdog stopped. Native boot avoids all of this.
- **Watchdog**: the iTCO watchdog may be armed by firmware; the underlay feeds it (`watchdog -T 60 -t 10`).
  **A TCO reset leaves no trace (T47, 2026-12-30)**: with the feeder killed (`kill -9`, no magic close) the box
  resets about 60 s later and boots normally, and afterwards SECOND_TO_STS (TCO2_STS bit 1) is already clear
  when the driver probes (tested with a patched `iTCO_wdt` that reads it first: bootstatus stayed 0) and the
  PCH GEN_PMCON bytes (LPC config `0xa0..0xa7`) are unchanged. So a watchdog reset looks like any warm reboot
  to the next boot: tell it apart by the serial console and an SSH poll. A `reboot` prints
  `reboot: Restarting system` and the kernel is up ~39 s later; a watchdog reset prints nothing (the
  `watchdog did not stop!` line appears only because the feeder was killed by hand) and the next kernel line
  comes ~97 s after the feeder stopped. For a hang SSH dies with the console; when only the feeder died, SSH
  keeps answering until the reset. A kernel panic prints on the console (loglevel 3 keeps emerg..crit) and
  reboots after 10 s (`panic=10`); OOM kills (KERN_ERR) do not reach the console.
- Busybox on the underlay has no `pkill`, `nohup` or `ip link add type vlan`: use `kill`, `setsid`, `vconfig`.
  Its `dmesg` has no `-l` (level filter): use `dmesg -r | grep -E '^<[0-3]>'` for err..emerg.
- **Boot order (T07, read only, efivarfs mounted `ro`)**: the firmware has four load options, `Boot0000`
  `HDD00.1` and `Boot0003` `HDD00.8` (two entries on the internal SSD), `Boot0001` `ETH00` (PXE on the mgmt
  port; its name carries the unit's MAC, which Linux does not see on the I210) and `Boot0002` `USB00`.
  `BootOrder` is already `0002 0000 0003 0001` (USB first) and `BootCurrent` is `0002` after picking USB00
  by hand, yet a boot without a pick does not take the stick: the firmware does not follow `BootOrder` in its
  default Juniper boot mode. Vendor variables next to the standard ones: `BootType` (one byte, `02` here),
  `JnprBootNext` (2 bytes, `0000`), `JSetup` (8 bytes, zero), plus `RestoreFactoryDefault`, `CustomSecurity`.
  **Fix (verified 2026-12-29):** BIOS setup **Juniper Boot Mode → UEFI Boot Order** (see
  secure-boot-unlock.md, step 7). After that the box boots the stick unattended (fresh boot, no key pressed,
  underlay up with switch, VFs and uplinks). None of the OS-visible variables changed (`BootType` still `02`,
  `JSetup` zero, same `BootOrder`): the option lives in a setup variable the firmware does not expose at
  runtime. With the stick removed the firmware falls through to the next entries (internal SSD); keep it in
  mind when the stick is pulled.
- **Boot entries after the SSD install (T74, T121)**: the firmware keeps entries added from Linux ("NFX A",
  "NFX B"), but when the set of boot devices changes (stick pulled or plugged) it rebuilds `BootOrder` from its
  own entries only: `HDD00.1` (the SSD's `NFXESP` default path), `ETH00`, and `USB00` first while a stick is
  in. `BootNext` is still honoured for one boot for an entry that is not in `BootOrder` (`BootNext` = NFX A
  from the stick: `BootCurrent` = that entry, then `BootNext` gone, `BootOrder` unchanged). The firmware's
  own `HDD00.1` entry has a normal hard-drive device path node with the partition's GPT GUID, so the partition
  a boot came from can be read from `BootCurrent` (what `slot.sh current` does).
- busybox init: the console shell must be bound to the tty (`ttyS0::respawn:/bin/cttyhack /bin/sh -l`);
  `::respawn:-/bin/sh` on `/dev/console` dies at once and the console accepts no input.
- **No fds 0-2 at boot (T110)**: the initramfs has no `/dev/console` node, so the kernel starts stage1-init, and
  through `switch_root` also `/init`, with fds 0-2 closed. A daemon started from there gets its first socket as
  fd 0 and its own `daemon()` then `dup2`s `/dev/null` over it: Buildroot's dropbear 2026.91 lost its listening
  socket that way and spun at 100 % CPU on `accept(0)` = `ENOTSOCK` (seen with a ptrace RIP sample; SSH dead,
  console fine). `/init` now opens `/dev/null` on any missing fd 0-2 right after mounting devtmpfs.

## Switch: BCM56063 (Greyhound) with OpenBCM

- OpenBCM `sdk-6.5.27` supports it with the **BCM53400_A0** driver (`BCM_53400_A0 = 1`). The 56063 has one fixed
  SKU config in `greyhound.c`; no `bcm53400_init_port_config` needed.
- Build on Linux 6.12 / gcc 15: use the kernel's own compile flags for the BDE modules (`make-kflags.sh`), a
  `MAX_ORDER` shim (renamed in 6.8), `-Wno-error -std=gnu11 -fcommon` for user space, `libnsl` for linking.
  KNET does not build on 6.12 (not needed so far).
- **Port numbering** (BCM logical port → front panel), from the vendor's own switch log and confirmed by
  link-up with a cable:

  | Front port | BCM port | Name in bcm.user | PHY / SerDes |
  |---|---|---|---|
  | ge-0/0/0..7 | 2..9 | ge0..ge7 | BCM54282 octal PHY, MDIO `0x00`..`0x07` |
  | ge-0/0/8..11 | 10..13 | ge8..ge11 | BCM54296 quad PHY, MDIO `0x29`..`0x2c` |
  | xe-0/0/12, 13 | 26, 27 | xe0, xe1 | TSC (TSCE4) lanes, SFI (SFP+) |
  | uplink → X552 `03:00.0` | 28 | xe2 | TSC, **10GBASE-KR** |
  | uplink → X552 `03:00.1` | 29 | xe3 | TSC, **10GBASE-KR** |

  ge-0/0/10 and 11 are 1G optical (SFP) ports (seen on the front panel: SFP cages, no RJ45); they sit on the BCM54296 like
  ge-0/0/8/9.
- **Front-panel LEDs** (T59):
  - **SFP+ (xe-0/0/12/13)**: driven by the switch LED processor LEDUP0 (the chip has one; `led 1` is
    refused). It is off after a plain init (`CMIC_LEDUP0_CTRL=0x88`, LEDUP_EN=0; `rc.soc` loads no program).
    The board's LED chain is 32 bits per refresh; only the SFP+ LEDs are on it. Found by shifting out test
    patterns (`push`/`pack`/`send 32`) while a person watched the LEDs: bits 24/26 = xe-0/0/12 left/right LED,
    28/30 = xe-0/0/13 left/right, 1 = on; the odd bits and bits 0..23 light nothing (all-0 and all-1 tests).
  - The chip's LED scan fills the LEDUP0 data RAM (`CMIC_LEDUP0_DATA_RAM(i)`, BAR2 + `0x20400` + 4i) with
    two status bytes per port by itself, also with no SDK: `pushst` bit 7 (LINKUP) follows the cable
    (`0xf8` → `0x78` on unplug); bit 8 (LINKEN) is set on every port, up or down, so it is no link indicator.
    Our program (`build/buildroot-ext/package/openbcm/nfx-led.asm`, loaded by `sdk-detach.sh`) keeps running after `bcm.user`
    exits. Program RAM: BAR2 + `0x20800` + 4i; control: BAR2 + `0x20000` (`0x89` = running).
  - **Copper (ge-0/0/0..9)**: driven by the PHYs. The BCM542xx PHYs are in RDB addressing mode after the SDK
    init, so legacy shadow reads through reg `0x1c` return 0; read RDB registers by writing the address to
    reg `0x1e` and reading reg `0x1f`. LED selectors (RDB `0x01d`/`0x01e`) hold the SDK defaults
    (LED1 = LINKSPD[1], LED2 = LINKSPD[2], LED3 = activity, LED4 = interrupt); LED control (`0x019`) `0x08`.
    1G ports light; on the 100 M port one LED goes dark after a while (not resolved).
  - ge-0/0/10/11 had no link at all before T64 (below), so their LEDs were dark for that reason.
  - **ge-0/0/10/11 front LEDs = BCM54296 LED1 (left) and LED2 (right)** of their lanes (MDIO `0x2b`/`0x2c`;
    T109, found by forcing each LED pin off while a person watched the LEDs). LED3 of these lanes is wired to the
    module's RX_LOS line (T64), not to a front LED. With the SDK defaults (LED1/LED2 = LINKSPD[1]/[2]) both
    are steady at a 1G link and nothing shows activity; `sdk-detach.sh` sets LED2 to ACTIVITY (RDB `0x01d`
    = `0x3430`), so the right LED blinks with traffic and the left one shows link. Selector value layout: RDB
    `0x01d` = `0x34` + LED2 nibble + LED1 nibble, `0x01e` = `0x38` + LED4 + LED3; `0xE` = off, `0xF` = on.
  - Copper ports (BCM54282, checked on ge-0/0/0/2/3): the right LED is activity (blinks; steady under a
    line-rate burst), the left one link.
  - **ge-0/0/8/9** (copper lanes of the BCM54296, MDIO `0x29`/`0x2a`) are wired the other way round from
    10/11: LED2 = left, LED1 = right (T65: with LED2 set to ACTIVITY the left LED blinked). With the SDK
    defaults nothing showed activity (left off, right steady at 1G). `sdk-detach.sh` sets RDB `0x01d` =
    `0x3403` (LED1 = ACTIVITY, LED2 = LINKSPD[1]): left = link, right = activity, as on ge-0/0/0..7.
  - **SFP+ xe-0/0/12/13**: the LED program (`nfx-led.asm`) already gives left = link, right = activity
    (T65, traffic between the two over a DAC).
  - **LED selector codes** (RDB `0x01d`/`0x01e`, one nibble per LED, as in Linux `brcmphy.h`): 0 = LINKSPD[1],
    1 = LINKSPD[2], 3 = activity, 4 = full duplex, 6 = interrupt, E = off, F = on. LINKSPD[2:1] are low = on:
    00 = 1000, 01 = 100, 10 = 10, 11 = no link, so LINKSPD[1] alone is dark at 100 Mb/s. No code means "link at any speed"; T111 sets the left LED per
    port from the aux status summary (RDB `0x009`, bit 2 link, bits 8-10 speed: 7/6 = 1000 full/half, 5/3 = 100,
    2/1 = 10). Code A = multicolor 1, chosen in RDB `0x034` bits 3-0 (`0x0000` at boot): 5 = on, 6 = alternate
    (blinks), 7 = flash did not blink (flash rate RDB `0x035` = `0x01c1`, LED control `0x019` = `0x2408`). Copper
    ge-0/0/0..7 (BCM54282): left = LED1, right = LED3, boot values `0x01d` = `0x3410`, `0x01e` = `0x3863`.
    The mode views (T118, `pled.sh`) change only these nibbles; checked on the box with the owner watching.
  - The LED program reads its view from data RAM bytes `0xF0` (view) and `0xF1`/`0xF2` (xe-0/0/12/13 flags:
    bit 0 = 10G, bit 1 = transparent), written by `pled.sh`; the chip's LED scan does not use them.
  - Test traffic for LED checks: `tx <n> pbm=<port> len=512` in the idle SDK shell through a loop between two
    ports. It fails ("Could not send pkt with dv_vcnt = 0") on a port that was down when the SDK handed over
    (`sdk-detach.sh`): the SDK keeps that link state. Plug the loop in before boot. About 2 frames/s blink
    visibly; about 150 frames/s look steady.
- **1G SFP cages ge-0/0/10/11 (T64)**:
  - The BCM54296 lanes (MDIO `0x2b`/`0x2c`) are left in copper mode (RDB `0x021` mode bits 2:1 = 00,
    auto-medium off in `0x23e` = `0x79e0`) with the 1000BASE-X side powered down (1000X MII control `0x1940`;
    reach it by setting bit 0 of RDB `0x021`, then MII regs 0..; clear it again after). RDB `0x021` bit 4 =
    fiber signal detect, bit 5 = copper energy.
  - **The SFPs have TX_DISABLE asserted**: SFF-8472 status byte 110 (A2h, `0x6e`) reads `0x82` on both
    modules (bit 7 TX_DISABLE pin high, bit 1 RX_LOS), Tx power about 0. The modules are powered (EEPROMs
    answer). Fiber mode in RAM (auto-medium, forced fiber, GBIC mode, SD override, both SD polarities) does
    not change it, so no link is possible until board logic drives TX_DISABLE low.
  - Host I2C: one bus, `SMBus I801` (`i2c-0`). PCA954x-style mux at `0x70` (idle `0x00`): channel 0 = PMBus
    regulators `0x60`, `0x62`, `0x71` (do not write); 2 = ge-0/0/10 SFP (`0x50`/`0x51`); 3 = ge-0/0/11 SFP;
    4/5 = the SFP+ cages xe-0/0/12/13; 6 = `0x0c`, temperature sensors `0x49`/`0x4a`; 1, 7 empty. Outside
    the mux: `0x44`, `0x48`, `0x59`. Note busybox `i2cget`/`i2cset` read numbers as hex. The i801 adapter has
    no plain I2C transfers (`i2ctransfer`: "adapter does not support I2C transfers"); SMBus byte reads
    (`i2cdump -r 0x00-0x7f 0 0x50 b`) read a whole SFP page in a few ms (T51).
  - The PHY LED pins carry SFP signals: forcing ge-0/0/11's LED3 low (RDB `0x01e` LED3 = `0xF`) makes the
    module report RX_LOS = 0 (repeatable), so LED3 sits on the RX_LOS line. LED1, LED2, LED4 forced low do not
    release TX_DISABLE.
  - Not the TX_DISABLE source (no change on SFP removal, or driving them changed nothing): CMIC GPIO
    (`0x2000`.., all 0), iProc ChipcommonG/S GPIO (all 0), LPC generic decode `0x0ca0`..`0x0caf` (reads
    `0xff`), and PCH GPIOs (base `0x500`): none changes on SFP removal; driving each high GPIO output
    (16, 18, 24, 28, 29, 32, 36, 58, 72) low for 0.5 s left TX_DISABLE asserted and the box running. PCH GPIO
    22 and 62 toggle by themselves. No FPGA/CPLD shows on PCI.
  - **Under the vendor OS the module transmits** (ge-0/0/11 laser output 0.265 mW, read 2026-12-29 with the
    vendor OS booted from the SSD, read-only). That OS is a KVM guest; the hardware belongs to its Linux
    host, which drives a **memory-mapped FPGA on LPC at `0xfc800000`..`0xfc80ffff`** (`/proc/iomem`
    `lpc-fpga`; registers only in the first 4 KiB, the rest reads 0). PCH GPIO levels, use-select and
    direction are identical under both OSes, so TX_DISABLE comes from this FPGA. Offsets `0x100`..`0x17f`
    and `0x200`..`0x217` hold a copy of the board ID EEPROM (serial, MACs): never record their values.
  - **Solved: FPGA `0x84` holds the SFP control and status bits.** After power-on it reads `0xbe000010`
    (both SFPs in), `0x3e000010` under the vendor OS. **Bit 31 = TX_DISABLE of ge-0/0/11, bit 27 =
    TX_DISABLE of ge-0/0/10** (1 = disabled); clearing them makes the module report TX_DISABLE = 0 and
    transmit (0.27 / 0.33 mW). Bits 24..26 change by themselves when a module is pulled or inserted (with
    ge-0/0/10 out: bits 27..24 = `1110`, in: `1011`), so they are status (presence / LOS), not controls:
    clearing 24 or 25 changed nothing. The released TX_DISABLE bits stay released across an SFP hot-plug.
    Other differences between our image and the vendor OS, written as a test and found not to matter:
    `0x8c` (`0x000b0b15` here, `0x000a0a15` there; writing the vendor value changed nothing; put back) and
    `0x98` (status, ignores writes).
  - **SFP+ cages (T67): FPGA `0x88` bit 3 = TX_DISABLE of xe-0/0/12, bit 7 = xe-0/0/13** (1 = disabled, set
    after power-on). Bits 0..2 / 4..6 are the cage status (empty `110`, 1000BASE-SX module in `001`), and `0x98`
    bit 8 follows module presence in xe-0/0/12. Clearing bit 3 made the module report TX_DISABLE = 0 (A2h byte
    110 bit 7) and transmit (-5.8 dBm), and it stays clear across a hot-plug. DACs ignore TX_DISABLE, so the
    SFP+ ports linked with a DAC before this was found. The same register carries the ALM LED (bit 18): change
    only bits 3 and 7.
  - **SFP+ ports at 1G**: the TSCE4 SerDes takes `if=gmii speed=1000` (1000BASE-X) and `if=sgmii` (XLMAC
    `SPEED_MODE` 2). After the SDK exits, the CMIC hardware link scan reads a single 0 every few seconds on
    such a port while the link is up (the SDK software link scan sees it steady); `linkwatch.sh` debounces it.
    1G partners (seen: a 1000BASE-SX switch port) need CL37 autoneg: with `an=off` their frames stop.
  - **Changing an SFP+ port speed later** (T106) needs the SDK's own `port` command: writing the registers that
    differ (XLMAC_MODE, XLMAC_RX_LSS_CTRL, TSC lane 0xc050/0xc181/0xc184/0xc186) is not enough, and warm boot is
    not in our SDK build. With the front ports out of the SDK's link scan, that command rewrites
    `EPC_LINK_BMAP` to CPU + uplinks and leaves the port's MAC in soft reset; both must be written back at once.
  - **The PHY lanes must be locked in fiber mode** (these are optical-only cages; ge-0/0/8/9 are separate
    copper ports): RDB `0x021` = `0x7e0b` (mode bits 2:1 = 01, fiber; bit 0 = 1 so MII registers 0.. are the
    1000BASE-X ones, which makes the CMIC link scan see the fiber link), then 1000X MII control `0x1340`
    (power up, autoneg enable + restart). Auto-medium (`0x23e`) stays off. Result: 1000X status `0x01ed`,
    partner 1000 FD, CMIC link bits 12/13 set, VF ping across a ge-0/0/10 ↔ ge-0/0/11 fiber loop 5/5.
    `sdk-detach.sh` does both steps at boot.
- **Front-panel SYS / ALM / MST LEDs** (T66): driven by the same LPC FPGA. FPGA `0x88` reads `0x00110111`
  with no alarm; pulling the mgmt cable raised a Major alarm in the vendor OS, ALM turned red and `0x88`
  became `0x00150111` (bit 18), and it went back with the cable. FPGA `0x90` changes by itself (`0x3939`/`0x393a`).
  **Map (T66, one bit written at a time while a person watched the panel, cage bits 0-7 kept):** bit 8 = SPD, 9 = DX,
  10 = EN (the port-LED mode lamps), 16 = SYS green, 17 = SYS green blinking (the value at power-on, `0x00020066`
  here: the FPGA blinks it by itself), 18 = ALM red, 19 = ALM amber, 20 = MST green, 21 = MST green blinking.
  Bits 11 and 24-27 hold a written value but light nothing seen; 12-15, 22, 23 and 28-31 read back 0. The front
  panel also has a PH lamp that none of these bits lit (rechecked 2026-12-31: bits 11, 22-31 written with the
  owner watching, PH stayed dark; PH is not in `0x88`, T123). **The mode button is a latch: FPGA byte `0x93` bit 0
  (= bit 24 of the 32-bit word at `0x90`)** (T120, 2026-12-31, read 20 times a second with the owner pressing):
  it reads 0 at rest; a short press sets it to 1 and it stays 1, further presses change nothing; writing `0x93`
  with bit 0 at 0 (the other bits as read) clears it, and the next press sets it again. So software polls the bit
  and clears it after each press. This explains the earlier hunt: the bit read 1 for a long time because a press
  was never cleared, and scans that looked for a change on press, or for a 1-to-0 edge, saw nothing (the ~5 s
  hold that dropped it to 0 twice is not understood). `0x90` bits 0, 8 and 9 and `0x98` bit 11 change by themselves.
  An earlier note here named `0x84` bit 29 as the button: wrong. That bit pulses low for ~10 ms every couple
  of seconds while ge-0/0/11 holds a module, and sits at 1 without one, whatever the button does; `0x84`
  bits 28 and 30 also change when that module is removed. The button below the mode button is the hardware
  reset: pressing it reboots the box at once.
  BCM ports 14..17 exist in the chip but are not wired: exclude them with `pbmp_valid=0x3c003ffd`.
  Ports 26..29 default to HiGig: `pbmp_xport_xe=0x3c000000`.
  The PHY addresses were found by reading MDIO ID registers 2/3 at all addresses (`phy raw`, read-only).
  The BCM5428x/5429x drivers need `phy_port_primary_and_offset_<port>` (primary port in bits 15:8, lane offset in 7:0).
- **Uplinks**: xe2/xe3 must be `if=KR an=on` (CL73 autoneg) to link with the X552. With autoneg off the link stays down.
  Flow control is on in both directions on both (`XLMAC_PAUSE_CTRL` TX/RX enable, X552 `MFLCN` `0xA`): while the
  switch sends pause, nothing leaves the NIC on that uplink, for any of its front ports.
- **Frames sent to the switch's CPU port stop a whole uplink (T142).** The SDK allows 12 frames held per input port
  (`IBPPKTSETLIMIT`, set for the BCM56063 in `_soc_greyhound_mmu_init`) and packet aging is off. Nothing collects frames
  on the CPU port, so 12 frames for it put their input port into pause until the next boot. Seen 2027-01-02 on xe3, from
  about 87 s after boot: `IBPPKTCOUNT.xe3` 12, `COSPKTCOUNT(0).cpu0` 11, no other queue in use; every odd front port
  received but sent nothing. xe2: 0 held, 695 frames in, 350 + 345 out.
  Which frames: VLAN 1 is the default VLAN of the uplinks and still had the CPU port. A VF frame gets its S-VLAN from its
  source MAC; one with a source MAC that has no `vlan mac` entry has none and goes to VLAN 1. `l2 show` listed four such
  addresses learned on xe3 in VLAN 1, none of them a guest NIC's.
  Test, with TX pause off on xe3: CPU out of `EPC_LINK_BMAP` (`0x3c003ffc`), 593 frames in about 40 s, none held; CPU in
  again, 6 of 14 frames held; CPU out of VLAN 1 instead, 40 frames in about 30 s, none held. Both are in the image.
  Raising `IBPPKTSETLIMIT` while in pause and flushing port 0 (`MMUFLUSHCONTROL`) did not release anything: a reboot does.
  With the fix such frames are dropped instead of held (259 of those 593). After the boot with the fix, all ports VF: in
  212 s xe3 took 142 frames and sent 25 out of ge-0/0/9 and 56 out of ge-0/0/11; the 61 others all came from the VF of
  ge-0/0/11 (117 sent by the guest). Which
  frames they were was not read. Owner's test, 2027-01-02: a macvlan in CHR on that port got no DHCP lease while the port was
  VF, and got one after the port was set to transparent (T143).
- **Ingress TDM (solved, T24)**: the SDK programs the ingress (`IARB_TDM_TABLE`) and MMU TDM calendars in
  `_soc_greyhound_tdm_init`, which runs from `soc_mmu_init`, i.e. the diag shell's `init mmu`. Our first `rc.soc`
  had `init soc`, `init misc`, `init bcm` without `init mmu`: `init soc` resets the chip, and
  `IARB_TDM_CONTROL` then keeps its reset value `0x97` (`DISABLE=1`, `TDM_WRAP_PTR=75`) and nothing is forwarded
  (MACs count RX, no learning). With `init mmu` the SDK writes `gh_tdm_cascade` itself (96 entries, read back
  identical to the earlier hand-written `tdm.soc`), the control reads `0xbe` (`DISABLE=0`, `WRAP_PTR=95`), and the
  MMU buffers get their real setup too (`CFAPCONFIG` 0x3fff). Not an SDK bug; no patch needed.
- **Per-port S-tag (QinQ) design**: each front port is an untagged member of its own VLAN with
  that VLAN as PVID; the uplink is a tagged member. `dtag mode <front ports> external` (customer) and
  `dtag mode xe2,xe3 internal` (provider), TPID 0x8100. Without dtag, frames that already carry a tag are
  classified by their own VID and dropped. Default map: even ge ports → xe2, odd → xe3,
  S-tags 513/512, 613/612 … 1013/1012, xe-0/0/12 → 1113, xe-0/0/13 → 1112 (our choice: any free VLAN IDs
  work, one per front port).
- **Uplink balance** (checked with `vlan show` / `pvlan show` on the running switch): even front ports
  ge-0/0/0,2,4,6,8,10 and SFP+ xe-0/0/12 → xe2 → X552 `03:00.0`; odd ports ge-0/0/1,3,5,7,9,11 and xe-0/0/13 →
  xe3 → X552 `03:00.1`. So the two SFP+ ports sit on **different** 10G uplinks, and 10G in on xe-0/0/12 and out on
  xe-0/0/13 uses one uplink in each direction without sharing. Each uplink carries up to 6×1G + 10G = 16G of
  front-port capacity (oversubscribed only when the SFP+ port and its six copper ports are all busy at once).
  The switch and uplinks are not the limit for 10G↔10G; the host path is: bridge + vhost-net + virtio through
  the guest is not expected to reach 10G line rate on the D1517. SR-IOV VF passthrough (T30–T32) is the path to
  line rate; throughput is measured in T33.
- **Transparency defaults found on the running switch** (`ps`, `l2 cache show`):
  front ports ge0..ge11 come up with max frame **1518**, xe ports with 16356. `init bcm` installs L2 cache
  entries 0, 1, 126, 127 that send `01:80:c2:00:00:00`, `:10`, `:00/fff0` and `:20/fff0` (STP, LACP, LLDP,
  802.1X, GARP/GVRP, …) to the CPU, where nothing consumes them: such frames never reach the guest.
  `transparent.soc` sets `FrameMax=9700` on the front ports and runs `l2 cache clear`.
- On the host, defaults were MTU 1500 on X552, VLAN interfaces, bridges and taps; bridges with
  `group_fwd_mask=0` and IGMP snooping on. A Linux bridge never forwards LACP (`:02`) or pause (`:01`),
  whatever `group_fwd_mask` says.
- **The underlay must not talk on customer ports.** With IPv6 in the kernel, every VLAN interface got a
  link-local address and sent DAD, router solicitations and MLD reports (~10 frames per port after boot,
  `/proc/net/vlan/*` "total frames transmitted"), i.e. into the customer's network. The underlay kernel is
  built without IPv6; VLAN, bridge and tap interfaces carry no addresses.
- `bcm.user` reads `config.bcm` and `rc.soc` from its working directory. Kept alive with
  `tail -F cmd.in | bcm.user` so commands can be appended to `cmd.in`, until `sdk-detach.sh` ends it (T54).
  Started in a directory with `config.bcm` only, it attaches without resetting the chip: a read-only probe.
- **Ports that are link-down when the SDK exits must be re-enabled first (T54).** SW linkscan's link-down
  handling disables more than the MAC (COMMAND_CONFIG / XLMAC_CTRL reset): it also clears the port's bit in
  `MMUPORTENABLE` (seen: `0x33ffc065` with ge4-ge11 down), resets the RX FIFO and stops the PHY, and
  `EPC_LINK_BMAP` holds only up ports. Hand-set registers were tried but those tests also had the port's VF
  left in `state disable` (see below), so they prove nothing either way. What is verified: take the front
  ports out of linkscan (`linkscan ... HwPortBitMap=none`, ports not in SW either): the SDK then enables
  each port fully as link-forced (MAC, MMU bit, out of reset). Doing so also clears the CMIC MIIM scanner, so the three words
  hardware linkscan had set are saved before and written back after (BAR2 + 0x11000 + `0x008` control,
  `0x00c` enable, `0x03c` scan-port bitmap `0x14003ffc`). The CMIC then keeps the link bitmap at
  BAR2 + `0x11018` current in hardware (bit N+2 = ge-0/0/N; bit 26 = xe-0/0/12, bit 28 = xe-0/0/13). The
  SFP+ bits are real (T58): with a loop cable xe-0/0/12 ↔ 13 both read 1 and traffic passed; with one end
  pulled both went to 0 (`0xFFFFC037` → `0xEBFFC037`) and came back on re-insert, no SDK running. Unscanned
  bits (14-25, 27, 29-31) read 1 and mean nothing.
- **SFP+ ports pass traffic with and without the SDK (T58).** SDK software linkscan: xe0/xe1 up 10G SFI;
  `phy diag xe0 dsc`: signal detect, CDR lock, eye open. VF ↔ VF ping across the loop 5/5 with the SDK
  running and 5/5 after `sdk-detach.sh` (right after and 30 s later). The SFP+ port LEDs stay dark (T59):
  LEDs are no sign of link on this box once the SDK has exited.
  BAR0 is 32 kB only and reads `0xffffffff` there.
- **10/100 M copper links without the SDK (T57).** By default the UniMAC speed is set by software only: with
  the SDK gone, ge-0/0/6 with a 10/100 partner had link but its MAC stayed at 1000 M (`COMMAND_CONFIG`
  ETH_SPEED=2, `0x180005b`) and received nothing (`GRPKT=0`). Setting ETH_SPEED=1 by hand was not enough.
  `COMMAND_CONFIG.ENA_EXT_CONFIG=1` makes the MAC take speed and duplex from the QSGMII SerDes, which
  follows the PHY's in-band status: frames arrive at 100 M and 10 M (PHY advertisement cut to 10 M with
  `phy raw 0x6 0x4 0x0461` + AN restart), 0 FCS/alignment errors, and 1G ports keep working. The ETH_SPEED
  field is then ignored. The PHY's own speed: resolve MII registers 4/5 (10/100) and 9/0x0a (1000).
- **The VF's link state must be "auto" for traffic.** ixgbe VF `state disable` drops everything. T54's
  test with the full sequence failed until the ge4 VF, left disabled by a stopped `linkwatch.sh`, was set
  to `auto`; then ping over the port, down at SDK exit, went through at once.
- **The chip forwards on its own after the SDK exits (T20).** `exit` in the shell ends `bcm.user` without
  resetting the chip: VF ↔ VF ping across the loop cable ge-0/0/2 ↔ ge-0/0/3 kept 5/5 at 5 s and 70 s, both
  10G-KR uplinks stayed up. A 1G copper port that loses its cable comes back by itself when it is plugged in
  again (7 s of loss, no SDK running): the PHY and MAC renegotiate in hardware. Not tested: a link partner at
  another speed (10/100 M). Without the SDK the MAC is not reconfigured for another speed, so such a port
  probably passes no traffic.

## X552 SR-IOV VFs (T30)

Tested with a loop cable ge-0/0/2 ↔ ge-0/0/3: VF A on `03:00.0` with port VLAN 613, VF B on `03:00.1` with port
VLAN 612, `spoofchk off`, `trust on`, MTU 9600 (`build/test/vf/t30-vf-test.sh`).

- **Receive (wire → VF) is transparent** for all 11 frame types: 1500, 9000, C-tag, C-tag + MPLS, QinQ
  (0x88a8), broadcast, CDP, LLDP, STP, LACP, EAPOL. The X552 strips the S-tag and keeps the inner tags.
  Multicast reaches the VF only when the VF is in promisc/allmulti, and ixgbe refuses VF promisc unless the
  **PF is promiscuous too** (`Enabling VF promisc requires PF in promisc`).
- **Send (VF → wire) is not transparent**:
  - frames that already carry a **0x8100 C-tag** (plain C-tag, C-tag + MPLS) are dropped by the X552 when the
    VF has a port VLAN. They count as "Spoofed packets" (SSVPC) even with every `PFVFSPOOF` bit cleared
    (`spoofchk off`). With the port VLAN removed the same frames leave the NIC. 0x88a8 outer tags pass.
  - frames to **01:80:c2:00:00:0x** (STP, LACP, LLDP, EAPOL) never reach the NIC: the guest's own **ixgbevf
    driver drops them** (`is_link_local_ether_addr()` in `ixgbevf_xmit_frame_ring`). With passthrough that
    driver runs in the guest kernel (VyOS), which we do not build.
    **The X552 itself sends them (T27):** with that check made optional (`ixgbevf.allow_link_local=1`,
    `build/buildroot-ext/board/nfx250/patches/linux/0003-ixgbevf-allow-link-local.patch`) a VF sends STP, STP with a C-tag, LACP, LLDP
    and EAPOL byte-identical through the loop in both directions (VF with port VLAN, `spoofchk off`; no
    ethertype anti-spoof bits set in PFVFSPOOF). So a guest whose ixgbevf carries that patch is fully
    transparent for L2 control protocols; the underlay needs nothing else.
  - untagged, jumbo 9000, QinQ 0x88a8, broadcast and CDP pass.
- The VF must be up before its MTU can go above 1500: ixgbevf negotiates the mailbox API (and takes the
  admin MAC) on open.
- `sriov_numvfs` changes reset the PF: the KR uplink drops and is back at 10G within ~5 s.
  The SDK's link scan (uplinks only after the hand-over) sees that and writes `EPC_LINK_BMAP` with the CPU, the uplinks
  and only the front ports that have link then (T139, seen four times: `0x30002c05` with link on ge-0/0/0, 8, 9, 11;
  `0x3c003ffd` before). A port that gets a cable later would stay out, so `vf-up.sh redo` writes it back (since T142
  without the CPU, `0x3c003ffc`).
- CHR 7.25.3 resets every VF whose link is `disable` about every 4 s (`VF Reset msg received from vf N` in the host's
  `dmesg`); VFs with link are left alone. With kernel patch 0004 (T141) it resets each VF once at its start only.

- **Double-VLAN mode does not help (T34, option b).** Setting `DMATXCTL.GDV` (0x04A80 bit 3; upstream ixgbe
  never sets it) on the sending PF, through BAR0 with `build/test/vf/nicreg`:
  - frames that already carry a 0x8100 tag now leave the NIC (no SSVPC count);
  - untagged and 0x88a8 frames are dropped as "spoofed": in this mode the NIC expects every TX frame to carry
    a tag of `DMATXCTL.VT` already;
  - the port VLAN (VMVIR) is inserted as the **inner** tag. A VF frame `8100/100 | 88b5` left the NIC as
    `8100/100 8100/613 | 88b5` (seen by letting VLAN 100 through the switch for the test). The X552 cannot
    put a port VLAN outside a customer tag.
  RX was not touched (`CTRL_EXT` extended VLAN stays off). The register is restored by a PF reset or a write.

- **Why C-tagged frames are dropped:** with a port VLAN (VMVIR "always insert", and also with "never insert")
  the X552 drops VF frames that already carry a tag of the NIC's VLAN ethertype. It is not VLVF membership
  and not QDE hide-VLAN (both tested). With `VMVIR = 0` the frames pass, while the port VLAN still sorts and
  strips on receive.
- **Fix found (T34): a private TPID for the underlay tag.** Use **0x9100** for the S-tag on the link between
  switch and X552 only: switch `dtag tpid xe2,xe3 0x9100`; X552 `DMATXCTL.VT` (0x04A80 bits 31:16) and
  `VLNCTRL.VET` (0x05088 bits 15:0) = 0x9100 on both PFs; port VLAN on the VF as usual. The customer's
  0x8100 (and 0x88a8) tags are then just payload to the NIC. Result, VF A ↔ VF B through the loop,
  byte-identical in both directions: 1500, 9000, C-tag, C-tag + MPLS, QinQ 0x88a8, broadcast, CDP.
  Still lost: guest → wire 01:80:c2:00:00:0x (STP, LACP, LLDP, EAPOL; guest ixgbevf driver). 0x9100 never
  appears on a front port.
  Consequences: Linux 8021q VLAN devices only speak 0x8100/0x88a8, so the PF's own `<uplink>.<S-tag>`
  interfaces (bridge path) stop working while 0x9100 is set on that PF; ixgbe programs both registers
  itself, so the setting must come from a small ixgbe patch, not a register poke.
- **In the image since T35**: `ixgbe.underlay_tpid=0x9100` (kernel patch `build/buildroot-ext/board/nfx250/patches/linux/0001`, applied
  in `ixgbe_configure_tx`, so it survives PF resets) and `dtag tpid xe2,xe3 0x9100` in the generated `vlans.soc` (`portmap.sh`). The PF's
  own `<uplink>.<S-tag>` 8021q interfaces keep working: with hardware VLAN offload the NIC inserts and strips
  the 0x9100 tag for them too.
- **Guest VLAN sub-interfaces on a VF do not work** (e.g. VyOS `vif 100`): ixgbevf has VLAN filter/RX/TX
  offload fixed on (not in `hw_features`, so `ethtool -K … txvlan off` cannot change it); creating the VLAN
  device asks the PF to add the VID, which ixgbe refuses for a VF with a port VLAN ("attempted to override
  administratively set VLAN configuration"); and a tag handed to the NIC in the descriptor is replaced by
  the port VLAN in "always insert" mode. Frames the guest tags in software (raw, bridges) pass. See T36.
- **VF mode with guest VLANs (T36): S-VLAN by source MAC.** `ixgbe.underlay_mac_vlan=1` (patch 0002; runtime
  writable, applied at the next PF reset): VMVIR = 0 for every VF (the NIC never inserts the S-tag),
  `DMATXCTL.VT` stays 0x8100 (descriptor tags from the guest go out as normal C-tags), `VLNCTRL.VET` = 0x9100
  (the S-tag from the switch is still recognised, sorted to the VF and hidden), VF VLAN requests are
  accepted as a no-op. The switch puts VF frames on their S-VLAN with `vlan mac add MACaddress=<VF MAC>
  VLan=<S-tag>` (Greyhound `VLAN_MAC` table, key = source MAC only). Tested 2026-12-29: raw frame set both
  ways 7/7, and a guest-style 8021q sub-interface on the VF (`vconfig add eth3 100`, hardware offload)
  sends C-tag 100 byte-identical and receives C-tag 100 frames untagged on the sub-interface.
  - `VLAN_MAC` entries are global. On a front port a frame with a VF's source MAC (here: the loop cable)
    is put on that VF's S-VLAN and **loops forever** (seen: ~70 kpps on ge2/ge3 until `vlan mac clear`).
    The generated `vlans.soc` therefore sets `PORT.MAC_BASED_VID_ENABLE=0` on all front ports; only xe2/xe3 use it.
  - The S-VLAN follows the VF MAC: the guest must keep the MAC the underlay assigned. `trust on` (needed
    for VF promisc/allmulti) also lets the guest change it, which would break the mapping.
  - In this mode the PF's own `<uplink>.<S-tag>` interfaces cannot send (their tags go out as 0x8100 and
    the PF MAC has no S-VLAN), so it is VF-only on that PF.
- **Transparent ports (T38): the host sends with an 802.1ad tag, the uplinks accept it.** Linux (8021q, tc
  `vlan push`) can write only 0x8100 or 0x88a8 tags, and ixgbe has no 802.1ad TX offload, so the kernel puts a
  0x88a8 tag into the frame itself. The switch has four outer TPID registers (`ING_OUTER_TPID_0..3` = 0x8100,
  0x9100, 0x88a8, unused) and a per-port bitmap `PORT.OUTER_TPID_ENABLE` of the ones it parses (bit n =
  register n). The uplinks run with `2` (0x9100 only). Tested 2026-12-30 with a guest 802.1ad sub-interface
  (VLAN 613 = ge-0/0/2's S-tag) on the ge-0/0/8 VF: with `2` the frame left ge-0/0/8 (the 0x88a8 tag is payload,
  the VF MAC picks the S-VLAN); with `modify PORT 28 2 OUTER_TPID_ENABLE=6` (0x9100 + 0x88a8) it left ge-0/0/2.
  So the uplinks take an 0x88a8 S-tag from the host, at the cost that guest QinQ (outer 0x88a8) on VF ports is
  switched by its own tag while this is on. On receive the PF's `<PF>.<S-tag>` 8021q device gets the port's
  frames (the NIC strips the 0x9100 tag and reports the VID).
- **Hardware S-tag for transparent ports when no port uses a VF (T128).** With `underlay_mac_vlan=0`,
  `DMATXCTL.VT` stays at the underlay TPID after a PF reset, and a tc `vlan push protocol 802.1Q` becomes a
  hardware tag: the X552 writes it as **0x9100** (tested 2027-01-01: the ge-0/0/2↔3 loop passed while the uplinks
  parsed 0x9100 and 0x88a8 but not 0x8100 as outer tag, so the frames carried 0x9100). TSO then stays in the NIC.
  Host datapath cost at ~930 Mbit/s through the loop, guest offloads on, 3 runs each alternating on the same
  PF state: 802.1Q hardware tag 105-115 % of one thread (mean 110), 802.1ad software tag 118-127 % (mean 123).
  Not usable with any VF port: `DMATXCTL.VT` is per PF and VF ports need 0x8100 for the guest's own C-tags (T36).
- **ixgbe refuses XDP while SR-IOV is on** (`ixgbe_xdp_setup`, kernel 6.12: `-EINVAL` when
  `IXGBE_FLAG_SRIOV_ENABLED`), so the transparent path cannot use native XDP on the PF (T128).
- **Do not use the SDK's `port <p> enable=0/1` once the SDK has detached** (seen 2026-12-30 on ge-0/0/8):
  disabling clears the port's bit in `EPC_LINK_BMAP` and puts its MAC in reset (`COMMAND_CONFIG`
  `0x1c0005b` -> `0x1c02058`: SW_RESET set, TX_ENA/RX_ENA clear); enabling brings the PHY link back but neither
  of those, so the port has link and passes nothing. A reboot restores it. A cable pulled and put back is not
  affected (the bit and the MAC stay as they are).
- The static iproute2 `ip` (and `tc`) must be built with `SHARED_LIBS=n`: link types, qdiscs, filters and
  actions are otherwise looked up with `dlsym`, which a static binary does not have. `ip link add ... type vlan`
  then fails with "Garbage instead of arguments".
- **Never reset an X552 function through sysfs** (`/sys/bus/pci/devices/<PF>/reset`): the FLR clears TX
  enable and the VLAN filter (VFTA/VLVF) and ixgbe does not notice; a link down/up restores TX but not the
  filter. `echo 1 > sriov_numvfs; echo 0 > sriov_numvfs` forces a full reinit and restores both.
- No NIC on this board has a programmed MAC under Linux: the X552 ports and the I210 all read as an Intel
  OUI with the low three bytes `00:00:00`, the same on every unit (the unit MACs are not in the NICs).
- **Unit MAC block (T131).** The board ID EEPROM holds the unit's MAC block. Test: read the 128 bytes of the
  EEPROM on I2C bus 0 at `0x59` (SMBus byte reads; busybox `i2cget` takes the register number in hex) and the
  FPGA's copy at `0xfc800100` (`devmem … 8`), and search both for the MAC on the chassis label. On the lab unit
  it sits at byte 56 in both; bytes 54-55 read `0x0100` (256), taken as the size of the block. The FPGA's
  second copy at `0x200` holds it at byte 17. `rootfs/opt/vf/unitmac.sh` uses base + index when the two
  copies agree (ports `00`..`0d`, the guest's mgmt NIC `20`, the underlay's I210 `30`), else a per-unit hash
  `02:4e:` + 3 bytes of md5(DMI UUID and serial) + index (the VF scheme of T32; T130 put the guest's mgmt NIC
  and the bridge datapath on it, which had fixed MACs before). Never record the values.
- VFIO passthrough of the VFs works with the stock options (`intel_iommu=on iommu=pt`): every VF sits in
  its own IOMMU group; the guest drives it with ixgbevf (T32).
- Loop tests leave learned test MACs on the wrong ports (`l2 show`); clear them (`l2 clear MACaddress=…`)
  between test runs or unicast is dropped as "same port" (RDBGC0).

So a VF with a port VLAN and the default TPID cannot replace the bridge/virtio path where the customer sends C-tagged frames or
L2 control protocols (R9). The bridge path passes C-tags; it loses LACP and pause (see above).

## Guest

- QEMU/KVM with vhost-net works on the underlay kernel. With one Linux bridge per front port
  (`<uplink>.<S-tag>` + tap) and virtio NICs in fixed PCI slots, a VyOS rolling guest sees eth0 = mgmt and
  eth1..eth14 = ge-0/0/0..11, xe-0/0/12..13 in order, and receives front-port traffic. A fresh install
  numbers its NICs in guest PCI slot order; since T56 the ports sit in slots 0x3..0x10 and mgmt in 0x11, so
  ethN = front port N and eth14 = mgmt. An installed VyOS keeps its names by MAC (`hw-id`), whatever the slot.
- VyOS rolling ISOs are minisign-signed; key `RWSIhkR/dkM2DSaBRniv/bbbAf8hmDqdbOEmgXkf1RxRoxzodgKcDyGq`
  (docs.vyos.io and `minisign.pub` in vyos/vyos-nightly-build agree).
- Telnet's `Ctrl-]` escape cannot be typed on a Norwegian keyboard in PuTTY: the CLI detach key must be
  something else (T42).
