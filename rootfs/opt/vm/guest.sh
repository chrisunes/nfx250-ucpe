#!/bin/sh
# guest.sh: which guest runs and where its files are (R13, R18, T134); sourced by vm-up.sh, fetch.sh, slot.sh,
# install-disk.sh and the menu. Every guest is a directory <name>/ in the guest storage (/vm, else the boot
# stick). Its disk is vyos.qcow2 whatever the OS (the name underlays before T134 look for), next to it an
# installer *.iso, and the empty file disk-image when the disk came ready-made instead of from an installer.
# The guest to run is the name in /cfg/guest.name; without one it is vyos.
guest_root() { if grep -q ' /vm ' /proc/mounts; then echo /vm; elif grep -q ' /mnt/usb ' /proc/mounts; then echo /mnt/usb; else return 1; fi; }
# small letters, digits and "-", at most 24; not the stick's own directories
guest_ok() { case $1 in ""|-*|*[!a-z0-9-]*|efi|nfx-config) return 1;; esac; [ ${#1} -le 24 ]; }
guest_name() { n=$(head -n 1 /cfg/guest.name 2>/dev/null); guest_ok "$n" && echo "$n" || echo vyos; }
guest_select() { guest_ok "$1" && [ -d /cfg ] && echo "$1" > /cfg/guest.name.new && mv /cfg/guest.name.new /cfg/guest.name && sync; }
# guest_installed <dir>: a ready-made disk image, or more than 64 MB used (an empty qcow2 is far smaller)
guest_installed() { [ -e "$1/vyos.qcow2" ] || return 1; [ -e "$1/disk-image" ] && return 0
  [ "$(ls -l "$1/vyos.qcow2" | awk '{print $5}')" -gt 67108864 ]; }
guest_iso() { ls "$1"/*.iso 2>/dev/null | head -n 1; }
guest_state() { if guest_installed "$1"; then echo installed; elif [ -n "$(guest_iso "$1")" ]; then echo iso; else echo none; fi; }   # <dir>
guest_list() { for d in "$1"/*/; do d=${d%/}; n=${d##*/}; guest_ok "$n" && [ "$(guest_state "$d")" != none ] && echo "$n"; done; }   # <storage>
# the directory of the guest that runs now (vm-up.sh writes /run/vyos.dir); fails when none runs
guest_running() { [ -s /run/vyos.pid ] && kill -0 $(cat /run/vyos.pid) 2>/dev/null && cat /run/vyos.dir 2>/dev/null; }
