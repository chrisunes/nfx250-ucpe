#!/bin/sh
# vm-up.sh: run the selected guest (guest.sh; VyOS unless another is chosen) as a KVM guest on the NFX250 host, one NIC per front port: the port's SR-IOV VF
#   (nfx.datapath=vf, /run/nfx-ports from vf-up.sh; a virtio NIC for ports set transparent, R40) or else a
#   virtio NIC on a host bridge.
#   Guest NIC numbers match the front ports: eth0..eth11 = ge-0/0/0..11, eth12/eth13 = xe-0/0/12/13 (guest
#   PCI slots 0x3..0x10 in port order), eth14 = mgmt (slot 0x11, bridged with the I210 mgmt port)
#   Disk and ISO live in <guest name>/ on the installed disk's guest partition (/vm, T70), else on the boot stick.
#   Console: /opt/vm/console.sh (busybox microcom on the guest's pty; Ctrl-X detaches, works on any keyboard
#   layout). QEMU monitor on the FIFOs /run/vyos-mon.in/.out (no socket). Stop cleanly: /opt/vm/vm-down.sh
log() { echo "nfx-vm: $*" | tee -a /run/nfx.log > /run/nfx-console; echo "nfx-vm: $*"; }
Q=${Q:-/opt/qemu}
LD="$Q/lib/ld-musl-x86_64.so.1 --library-path $Q/lib"
# one start at a time (T140): Admin -> 1 while the boot starts the guest made two; the second failed and had replaced the
# monitor FIFOs of the first. The lock goes with this shell however it ends: what stays running is started with 8>&-
exec 8> /run/vm-up.lock; flock -n 8 || { log "a guest start is already under way"; exit 0; }
[ -e /run/vyos.pid ] && kill -0 $(cat /run/vyos.pid) 2>/dev/null && { log "VM already running"; exit 0; }
# ALM red when the start fails, wherever that is below; it goes off when a guest runs (fled.sh, T140)
# The lamps show a booting guest from here on, until its driver is up (linkwatch.sh) or no QEMU came of it (T145)
# fled.sh looks at vm-up.pid, not at the lock: taking that to test it, even for an instant, would turn a start away
RUN=""; trap 'r=$?; rm -f /run/vm-up.pid; [ -n "$RUN" ] || /opt/bcm/fled.sh guest none; [ $r = 0 ] || /opt/bcm/fled.sh alm major guest' EXIT; echo $$ > /run/vm-up.pid
/opt/bcm/fled.sh guest boot

. /opt/vm/guest.sh
if grep -q ' /vm ' /proc/mounts; then
  V=/vm
else
  # Boot stick: removable disk holding EFI/BOOT/BOOTX64.EFI
  U=/mnt/usb; mkdir -p $U
  if [ ! -e $U/EFI/BOOT/BOOTX64.EFI ]; then
    for b in /sys/block/sd*; do [ "$(cat $b/removable)" = 1 ] || continue
      for p in /dev/$(basename $b)1 /dev/$(basename $b); do
        mount -t vfat -o rw,noatime $p $U 2>/dev/null || continue
        [ -e $U/EFI/BOOT/BOOTX64.EFI ] && break 2; umount $U; done; done
  fi
  [ -e $U/EFI/BOOT/BOOTX64.EFI ] || { log "no guest storage: neither /vm nor the boot stick"; exit 1; }
  V=$U
fi
# NFX_VM_DIR=<name>: run the guest in <name>/ this once, without selecting it
GUEST=${NFX_VM_DIR:-$(guest_name)}; V=$V/$GUEST
mkdir -p $V
DISK=$V/vyos.qcow2; ISO=$(guest_iso $V)
# vm-up.sh auto (started at boot once the datapath is up): only a guest that is installed on its disk
# (guest_installed) starts by itself; an empty disk would only boot the installer ISO.
if [ "$1" = auto ]; then
  grep -q nfx.vm=off /proc/cmdline && { log "nfx.vm=off: VM not started"; exit 0; }
  guest_installed $V || { log "no installed guest on $DISK: VM not started (install it with vm-up.sh)"; exit 0; }
fi
[ -e $DISK ] || { rm -f $V/disk-image; $LD $Q/bin/qemu-img create -q -f qcow2 $DISK 3500M && log "created $DISK"; }

# the port datapath was changed in the menu (R40, T139): set the ports up again first, while no guest holds them
if [ -s /run/nfx-ports ]; then . /opt/vf/portmode.sh
  if [ -e /run/vf.redo ] || port_modes_changed; then
    log "port datapath changed: setting the ports up again (about 15 s)"
    /opt/vf/vf-up.sh redo < /dev/null; r=$?
    case $r in 0) ;; 2) log "ports not changed (see /run/nfx.log): the guest starts with the old ones";;
      *) log "port setup failed, see /run/nfx.log: VM not started"; exit 1;; esac
  fi
fi
NET=""
if [ -s /run/nfx-ports ]; then
# VF datapath (nfx.datapath=vf, T32): each front port's VF goes to the guest whole, through vfio-pci, at the
# same guest PCI slot as the virtio NIC of the bridge path, so VyOS numbers them the same (eth0 = ge-0/0/0).
# The guest sees an Intel X550 VF (ixgbevf); the host keeps no netdev for it.
# A transparent port (R40, T108) gets a virtio NIC at that slot instead, on the tap vpN that vf-up.sh wired
# to the port with tc (T38). Its speed, duplex and link follow the port, also while the guest runs
# (linkwatch.sh, T136; a copper port without link starts as 1000 full). The speed given is kept in spd-<index>.
. /opt/vf/portspeed.sh; mkdir -p /run/linkwatch
while read i name stag dev vf pci mac mode; do
  if [ "$mode" = transparent ]; then
    sp=$(port_speed $name); sp=${sp:-1000 full}; echo $sp > /run/linkwatch/spd-$i
    NET="$NET -netdev tap,id=p$i,ifname=vp$i,script=no,downscript=no,vhost=on -device virtio-net-pci,id=n$i,romfile=,netdev=p$i,mac=$mac,speed=${sp% *},duplex=${sp#* },addr=$(printf 0x%x $((3+i)))"
    continue
  fi
  [ "$(basename "$(readlink /sys/bus/pci/devices/$pci/driver 2>/dev/null)")" = vfio-pci ] || {
    [ -e /sys/bus/pci/devices/$pci/driver ] && echo $pci > /sys/bus/pci/devices/$pci/driver/unbind
    echo vfio-pci > /sys/bus/pci/devices/$pci/driver_override; echo $pci > /sys/bus/pci/drivers_probe; }
  [ "$(basename "$(readlink /sys/bus/pci/devices/$pci/driver 2>/dev/null)")" = vfio-pci ] || { log "vfio-pci bind failed for $name ($pci)"; exit 1; }
  NET="$NET -device vfio-pci,host=$pci,addr=$(printf 0x%x $((3+i)))"
done < /run/nfx-ports
else
# One bridge per front port: brpN = { <uplink>.<vlan>, tap vpN }
nic() { for n in /sys/class/net/*; do [ "$(basename $(readlink -f $n/device 2>/dev/null) 2>/dev/null)" = "$1" ] && basename $n; done; }
U1=$(nic 0000:03:00.0); U2=$(nic 0000:03:00.1)
UMTU=${UMTU:-9600}   # underlay MTU, same as switch-up.sh; the guest may use anything up to this
i=0
while read label sdk bcm bit v pf vf; do   # the port map (T21), in guest NIC order
  if [ $pf = A ]; then up=$U1; else up=$U2; fi
  [ -e /sys/class/net/$up.$v ] || { log "missing $up.$v (switch not up?)"; exit 1; }
  br=brp$i; tap=vp$i
  [ -e /sys/class/net/$br ] || brctl addbr $br
  [ -e /sys/class/net/$tap ] || tunctl -t $tap >/dev/null
  ip link set $up.$v mtu $UMTU; ip link set $tap mtu $UMTU
  brctl addif $br $up.$v 2>/dev/null; brctl addif $br $tap 2>/dev/null
  # as transparent as a Linux bridge can be: no STP, no IGMP/MLD snooping, forward the link-local
  # groups 01:80:c2:00:00:03..0f (802.1X, LLDP, ...). 00 (STP) passes with STP off.
  # LACP (02) and pause (01) can never pass a Linux bridge: see docs/TASKS.md T26.
  echo 0 > /sys/class/net/$br/bridge/stp_state    # busybox brctl has no "stp"
  echo 0 > /sys/class/net/$br/bridge/multicast_snooping
  echo 0xfff8 > /sys/class/net/$br/bridge/group_fwd_mask
  ip link set $br mtu $UMTU
  ip link set $up.$v up; ip link set $tap up; ip link set $br up
  NET="$NET -netdev tap,id=p$i,ifname=$tap,script=no,downscript=no,vhost=on -device virtio-net-pci,romfile=,netdev=p$i,mac=$(/opt/vf/unitmac.sh $i),addr=$(printf 0x%x $((3+i)))"
  i=$((i+1))
done < /run/ports.map
fi
# guest eth0 on the mgmt LAN: tap vmgmt in the bridge "mgmt" with the I210 (made by /init, T55)
[ -e /sys/class/net/vmgmt ] || tunctl -t vmgmt >/dev/null
# NFX_VM_MGMT=off: eth14 gets a link but no way out (a test guest that would serve DHCP on its LAN side)
if [ "${NFX_VM_MGMT:-}" = off ]; then [ -e /sys/class/net/vmgmt/master ] && brctl delif mgmt vmgmt; log "guest mgmt NIC isolated"
elif [ -e /sys/class/net/mgmt ]; then [ -e /sys/class/net/vmgmt/master ] || brctl addif mgmt vmgmt
else log "no mgmt bridge: guest eth0 has no link out"; fi
ip link set vmgmt up
NET="$NET -netdev tap,id=m,ifname=vmgmt,script=no,downscript=no,vhost=on -device virtio-net-pci,id=nm,romfile=,netdev=m,mac=$(/opt/vf/unitmac.sh 0x20),addr=0x11"   # unique per unit (T130)

# the installer ISO is attached only while the guest is not installed on its disk (same rule as auto);
# NFX_VM_CD=1 vm-up.sh attaches it anyway, e.g. to reinstall or upgrade from the ISO
guest_installed $V && [ "${NFX_VM_CD:-}" != 1 ] && ISO=""
CD=""; [ -n "$ISO" ] && CD="-drive file=$ISO,media=cdrom,readonly=on,if=ide"
# guest devices (R37, T101): the VFs, the mgmt NIC, the disk and a serial port. Off: PS/2, USB, SMBus, vmport,
# graphics, and SATA unless an install ISO needs the CD-ROM.
MACH="q35,accel=kvm,i8042=off,usb=off,smbus=off,vmport=off,graphics=off"; [ -n "$ISO" ] || MACH="$MACH,sata=off"
# confinement (R38, T102): QEMU opens KVM, the VFIO groups, the taps, disk, ISO, pty and monitor FIFOs as root,
# then drops to its own uid/gid (no capabilities) in an empty, read-only chroot under a seccomp filter (no
# obsolete calls, no scheduler/affinity changes). A guest escape lands there, not as root. Not usable:
# elevateprivileges=deny or =children (QEMU then fails at the setuid of the drop itself) and spawn=deny (blocks
# -daemonize); with no capabilities and no files in the chroot there is nothing to elevate to or start. VFIO pins guest RAM after the drop: the memlock limit is lifted first.
mkdir -p /run/vm-root; chmod 555 /run/vm-root; ulimit -l unlimited
JAIL="-sandbox on,obsolete=deny,resourcecontrol=deny -run-with user=${VM_UID:-900}:${VM_UID:-900},chroot=/run/vm-root"
# QEMU monitor on a pair of FIFOs, not a socket: the underlay listens on nothing (R20, T60).
# Commands go through mon.sh only, one caller at a time.
rm -f /run/vyos-mon.in /run/vyos-mon.out; mkfifo -m 600 /run/vyos-mon.in /run/vyos-mon.out
. /opt/vm/vm-conf.sh   # vCPUs, topology and RAM from /cfg/vm.conf or the host defaults (T48)
HW=$(vm_qemu_args); log "guest hardware: $HW"
# guest DMI/SMBIOS (T124): the guest sees the box it runs on, not a generic QEMU PC. System, board and chassis
# vendor/model come from the host's DMI, the CPU model from /proc/cpuinfo; OEM strings (type 11) name the
# underlay version and slot, the host firmware, CPU and RAM. Serial numbers, UUID and asset tag are not passed
# (they identify the unit). The guest firmware (type 0) stays what it is, SeaBIOS. QEMU wants "," doubled.
dmi() { sed 's/,/,,/g' /sys/class/dmi/id/$1 2>/dev/null; }
kv() { [ -n "$2" ] && printf ',%s=%s' "$1" "$2"; }
SLOT=$(/opt/install/slot.sh current 2>/dev/null); UVER=""
case $SLOT in A|B) p=$(findfs LABEL=NFX$SLOT 2>/dev/null) && mkdir -p /run/vm-slot \
  && mount -t vfat -o ro $p /run/vm-slot 2>/dev/null && { UVER=$(cat /run/vm-slot/version 2>/dev/null); umount /run/vm-slot; };; esac
CPU=$(sed -n 's/^model name[[:space:]]*: //p' /proc/cpuinfo | head -1 | sed 's/,/,,/g')
case $(sed -n 's/^vendor_id[[:space:]]*: //p' /proc/cpuinfo | head -1) in
  GenuineIntel) CPUV="Intel(R) Corporation";; AuthenticAMD) CPUV="Advanced Micro Devices,, Inc.";; *) CPUV="";; esac
BOARD="$(kv manufacturer "$(dmi board_vendor)")$(kv product "$(dmi board_name)")$(kv version "$(dmi board_version)")"
set -- -smbios "type=1$(kv manufacturer "$(dmi sys_vendor)"),product=$(p=$(dmi product_name); echo "${p:-NFX250}"),family=nfx250-ucpe" \
  -smbios "type=3$(kv manufacturer "$(dmi chassis_vendor)")" \
  -smbios "type=4$(kv manufacturer "$CPUV")$(kv version "$CPU")" \
  -smbios "type=11,value=nfx250-ucpe underlay ${UVER:-unknown version}$( [ -n "$SLOT" ] && echo ",, slot $SLOT")" \
  -smbios "type=11,value=host firmware: $(dmi bios_vendor) $(dmi bios_version) $(dmi bios_date)" \
  -smbios "type=11,value=host: $(nproc) threads,, $(( $(awk '/^MemTotal:/ {print $2}' /proc/meminfo) / 1024 )) MB RAM"
[ -n "$BOARD" ] && set -- "$@" -smbios "type=2$BOARD"
log "guest DMI: $(printf '%s ' "$@" | sed 's/-smbios //g')"
# read-only port/optics feed (R11b, T53): off unless VM_OPTICS_FEED=1; one virtio-serial port, org.nfx.ports
FEED=""; [ -s /run/vyos-feed.pid ] && kill $(cat /run/vyos-feed.pid) 2>/dev/null; rm -f /run/vyos-feed.in /run/vyos-feed.out /run/vyos-feed.pid
if [ "$VM_OPTICS_FEED" = 1 ]; then mkfifo -m 600 /run/vyos-feed.in /run/vyos-feed.out
  FEED="-device virtio-serial-pci,id=vser,addr=0x12 -chardev pipe,id=feed,path=/run/vyos-feed -device virtserialport,bus=vser.0,chardev=feed,name=org.nfx.ports"; fi
# own cgroup (T104): guest RAM + 1 GiB for QEMU itself, at most 512 tasks; and own mount, IPC and UTS
# namespaces. No PID namespace: with -daemonize its init would exit and take QEMU with it.
CG=/sys/fs/cgroup; grep -q " $CG cgroup2 " /proc/mounts || mount -t cgroup2 none $CG
for c in memory pids; do echo +$c > $CG/cgroup.subtree_control; done 2>/dev/null; mkdir -p $CG/vm
if [ -e $CG/vm/memory.max ] && [ -e $CG/vm/pids.max ]; then
  echo $(( (${HW##*-m } + 1024) * 1048576 )) > $CG/vm/memory.max; echo 512 > $CG/vm/pids.max
else log "cgroup memory/pids controllers missing: guest runs without limits"; fi
echo $$ > $CG/vm/cgroup.procs   # this shell, so QEMU starts inside; it moves back once QEMU has started
unshare -m -i -u $LD $Q/bin/qemu-system-x86_64 -name vyos -machine $MACH -cpu host $HW \
  $JAIL -nodefaults -no-user-config -display none -L $Q/share -boot order=cd,menu=off \
  -drive file=$DISK,if=virtio,cache=writeback,format=qcow2 $CD \
  -serial pty \
  -chardev pipe,id=mon,path=/run/vyos-mon -mon chardev=mon,mode=readline \
  $NET $FEED "$@" -daemonize -pidfile /run/vyos.pid -D /run/vyos-qemu.log > /run/vyos-start.log 2>&1 8>&- \
  || { echo $$ > $CG/cgroup.procs; log "QEMU failed, see /run/vyos-start.log and /run/vyos-qemu.log"; exit 1; }
echo $$ > $CG/cgroup.procs; RUN=1; /opt/bcm/fled.sh guest boot
# guest serial console = a pty; /run/vyos-console points at it (console.sh, vycmd.sh). Raw, no echo: an
# echoing pty would feed the guest's own output back to it as input. First of all: QEMU drops what the guest writes while
# nobody reads, and the health check (slot.sh) must see a login prompt that RouterOS prints only once (T138).
i=0; PTS=""; while [ -z "$PTS" ] && [ $i -lt 50 ]; do   # QEMU may print it just after daemonizing
  PTS=$(sed -n 's|.*redirected to \(/dev/pts/[0-9]*\).*|\1|p' /run/vyos-start.log | head -1); i=$((i+1)); sleep 0.1; done
[ -n "$PTS" ] && ln -sf $PTS /run/vyos-console && stty -F $PTS raw -echo || log "guest console pty not found"
# transparent ports whose cable is out start with their link down (the NIC comes up "on"); one monitor call for all
# of them, because each takes a second or more
OFF=""; [ -s /run/nfx-ports ] && while read i name stag dev vf pci mac mode; do
  [ "$mode" = transparent ] && [ "$(cat /run/linkwatch/vf-$dev-$vf 2>/dev/null)" = down ] && OFF="$OFF
set_link p$i off"
done < /run/nfx-ports
[ -n "$OFF" ] && /opt/vm/mon.sh "${OFF#?}" > /dev/null 8>&-
[ -n "$FEED" ] && { setsid /opt/vm/feed.sh $(cat /run/vyos.pid) < /dev/null > /dev/null 2>&1 8>&- & }
echo $V > /run/vyos.dir
log "guest $GUEST started (pid $(cat /run/vyos.pid)), console: /opt/vm/console.sh (Ctrl-X detaches)"
pidof linkwatch.sh > /dev/null || /opt/bcm/fled.sh guest up   # bridge datapath: nobody watches for the guest's driver (T145)
# the guest is up: a mgmt address the underlay held for a guest download (mgmt.sh, T40) is given back
/opt/vm/mgmt.sh down download > /dev/null
exit 0
