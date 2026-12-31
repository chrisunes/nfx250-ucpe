# Optional: LACP, LLDP and STP from the guest on VF ports

This project does not change the guest. This page is for people who want LACP, LLDP, STP or 802.1X *sent by
the guest* on VF ports, at line rate and without host CPU. Everyone else can use a **transparent** port for that
(Admin → `p`), which works with any unmodified guest.

## The limitation

On a VF port the guest receives frames to `01:80:c2:00:00:0x` (STP, LACP, LLDP, 802.1X), but cannot send them.
The X552 NIC and the switch pass them both ways (tested, T27). The guest's own VF driver, Linux `ixgbevf`,
drops every such frame before it reaches the NIC, on purpose: upstream Linux does not let a VM send link-local
control frames into the physical network.

This is a limit of the guest's driver, not of this project or the hardware, and the project does not work
around it in the guest.

## The opt-in patch

[`0003-ixgbevf-allow-link-local.patch`](../build/buildroot-ext/board/nfx250/patches/linux/0003-ixgbevf-allow-link-local.patch)
adds one module parameter, `ixgbevf.allow_link_local`, with the default unchanged (off). With
`allow_link_local=1` the driver sends these frames like any other.

What has been tested: on the NFX250, a VF driven by the patched `ixgbevf` on the *host* sent STP, STP with a
C-tag, LACP, LLDP and EAPOL through a loop cable, byte-identical in both directions (0 % before, 100 % with the
parameter on). It has **not** been run inside a router OS guest (T37).

Before you turn it on, know what it means: the guest can then send STP, LACP and 802.1X into whatever is
connected to that port, as a physical router would.

## Getting it into a guest (your choice, untested)

The patch has to be in the **guest's** kernel, matching the exact kernel version the guest runs, and it has
to be redone on every guest kernel update. Ways to do that:

1. **Out-of-tree module.** On a build machine with the guest's kernel headers (the router OS's build
   environment, or the same distribution and kernel version):

   ```sh
   # source of the guest's exact kernel version
   cp -r linux-<version>/drivers/net/ethernet/intel/ixgbevf ixgbevf && cd ixgbevf
   patch -p6 < 0003-ixgbevf-allow-link-local.patch        # -p6 strips a/drivers/net/ethernet/intel/ixgbevf/
   make -C /lib/modules/<guest kernel>/build M=$PWD modules
   ```

   Install `ixgbevf.ko` in the guest in place of the stock one, and set the parameter
   (`options ixgbevf allow_link_local=1` in `/etc/modprobe.d/`, or `ixgbevf.allow_link_local=1` on the kernel
   command line if the driver is built in). Check with `cat /sys/module/ixgbevf/parameters/allow_link_local`.
2. **Your own router OS image** with the patch in its kernel, if the router OS lets you build it (VyOS does).
3. **Upstream.** A change of this kind would have to be accepted by the Linux `ixgbevf` maintainers; until
   then, 1 or 2.

Some router OSes verify or overwrite their kernel modules on update; then the module has to be installed
again after each update.
