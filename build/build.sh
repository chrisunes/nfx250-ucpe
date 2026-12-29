#!/bin/bash
# Build the whole underlay from source on an Ubuntu (or WSL Ubuntu) host:
#   build/build.sh            release-style image (no remote services)
#   NFX_DEV_SSH_PUBKEY=~/.ssh/id_ed25519.pub NFX_DEV_MGMT=192.0.2.10/24 build/build.sh   dev image with SSH on mgmt
# Output: $NFX_BUILD/BOOTX64.EFI (default $HOME/nfx-build)
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
"$HERE/kernel/build-kernel.sh"
"$HERE/openbcm/build-openbcm.sh"
"$HERE/userland/build-flashrom.sh"
[ -n "${NFX_DEV_SSH_PUBKEY:-}" ] && "$HERE/userland/build-dropbear.sh"
"$HERE/qemu/package-qemu.sh"
"$HERE/image/build-initramfs.sh"
"$HERE/image/build-efi.sh"
"$HERE/test/qemu-efi-test.sh"
"$HERE/test/check-no-identity.sh"
