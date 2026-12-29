#!/bin/sh
# vm-conf.sh: guest hardware settings (R18a, T48), sourced by vm-up.sh and the admin menu.
# Stored in /cfg/vm.conf (kept across reboots) as VM_CPUS, VM_THREADS (1 or 2 per core), VM_MEM_MB and
# VM_OPTICS_FEED (1 = read-only port/optics feed to the guest, T53; default 0, off).
# Defaults come from the host: all host threads with the host's threads-per-core, half of the host RAM.
# Guest RAM is pinned by VFIO, so it is capped to leave the underlay a reserve of VM_RESERVE_MB.
VM_CONF=/cfg/vm.conf
VM_RESERVE_MB=3072
HOST_CPUS=$(nproc)
HOST_TPC=$(cat /sys/devices/system/cpu/cpu0/topology/thread_siblings_list 2>/dev/null | tr ',' '\n' | grep -c .)
case $HOST_TPC in 1|2) ;; *) HOST_TPC=1;; esac
HOST_MEM_MB=$(( $(awk '/^MemTotal:/ {print $2}' /proc/meminfo) / 1024 ))
VM_MEM_MAX=$(( HOST_MEM_MB - VM_RESERVE_MB ))
VM_CPUS=$HOST_CPUS; VM_THREADS=$HOST_TPC; VM_MEM_MB=$(( HOST_MEM_MB / 2 / 1024 * 1024 ))
# read, not sourced: only plain numbers are taken from the file
vm_get() { v=$(sed -n "s/^$1=\([0-9][0-9]*\)$/\1/p" $VM_CONF 2>/dev/null | tail -1); [ -n "$v" ] && echo $v || echo $2; }
VM_CPUS=$(vm_get VM_CPUS $VM_CPUS); VM_THREADS=$(vm_get VM_THREADS $VM_THREADS); VM_MEM_MB=$(vm_get VM_MEM_MB $VM_MEM_MB)
VM_OPTICS_FEED=$(vm_get VM_OPTICS_FEED 0); [ "$VM_OPTICS_FEED" = 1 ] || VM_OPTICS_FEED=0
# vm_save <cpus> <threads> <mem MB> [<optics feed 0|1>, default: as now]
vm_save() { printf 'VM_CPUS=%s\nVM_THREADS=%s\nVM_MEM_MB=%s\nVM_OPTICS_FEED=%s\n' $1 $2 $3 ${4:-$VM_OPTICS_FEED} > $VM_CONF.new && mv $VM_CONF.new $VM_CONF && sync; }
# vm_check <cpus> <threads> <mem MB>: prints why a setting is refused, returns 1 then
vm_check() {
  case "$1$2$3" in *[!0-9]*|"") echo "numbers only"; return 1;; esac
  [ "$1" -ge 1 ] && [ "$1" -le "$HOST_CPUS" ] || { echo "vCPUs must be 1..$HOST_CPUS"; return 1; }
  [ "$2" = 1 ] || [ "$2" = 2 ] || { echo "threads per core must be 1 or 2"; return 1; }
  [ $(( $1 % $2 )) = 0 ] || { echo "vCPUs must be a multiple of the threads per core"; return 1; }
  [ "$3" -ge 1024 ] && [ "$3" -le "$VM_MEM_MAX" ] || { echo "RAM must be 1024..$VM_MEM_MAX MB (host $HOST_MEM_MB MB, underlay reserve $VM_RESERVE_MB MB)"; return 1; }
}
# QEMU options for the current settings; falls back to the defaults if the stored ones are no longer valid
vm_qemu_args() {
  vm_check "$VM_CPUS" "$VM_THREADS" "$VM_MEM_MB" >/dev/null || { VM_CPUS=$HOST_CPUS; VM_THREADS=$HOST_TPC; VM_MEM_MB=$(( HOST_MEM_MB / 2 / 1024 * 1024 )); }
  echo "-smp $VM_CPUS,sockets=1,cores=$(( VM_CPUS / VM_THREADS )),threads=$VM_THREADS -m $VM_MEM_MB"
}
