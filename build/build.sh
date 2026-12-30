#!/bin/bash
# Build the whole underlay from source on an Ubuntu (or WSL Ubuntu) host:
#   build/build.sh            release-style image (no remote services)
#   NFX_DEV_SSH_PUBKEY=~/.ssh/id_ed25519.pub NFX_DEV_MGMT=192.0.2.10/24 build/build.sh   dev image with SSH on mgmt
# Output: $NFX_BUILD/BOOTX64.EFI (default $HOME/nfx-build)
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
"$HERE/buildroot.sh"                 # toolchain, kernel, OpenBCM, userland, QEMU (T10, T110)
"$HERE/qemu/package-qemu.sh"
"$HERE/image/build-initramfs.sh"
"$HERE/image/build-efi.sh"
# a release image (no dev SSH key) keeps the console quiet: test it as such (T49)
if [ -n "${NFX_DEV_SSH_PUBKEY:-}" ]; then "$HERE/test/qemu-efi-test.sh"; else NFX_TEST_RELEASE=1 "$HERE/test/qemu-efi-test.sh"; fi
"$HERE/test/check-no-identity.sh"
