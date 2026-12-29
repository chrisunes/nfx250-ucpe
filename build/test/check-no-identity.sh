#!/bin/bash
# Fail if the built artifacts carry the build user's name, host name or home path.
# (Kernel, initramfs and bcm.user otherwise embed them in version strings and __FILE__ paths.)
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); . "$HERE/../versions.env"
O=$NFX_BUILD/OpenBCM/$OPENBCM_SDK/build/linux/user/x86-smp_generic_64-2_6
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
zcat "$NFX_BUILD/initramfs.cpio.gz" > "$W/initramfs.cpio"
files=("$NFX_BUILD/BOOTX64.EFI" "$W/initramfs.cpio" "$O/bcm.user")
pat="$(id -un)|$(hostname)|$HOME"
fail=0
for f in "${files[@]}"; do
  n=$(strings -n 4 "$f" | grep -c -E "$pat")
  echo "$(basename "$f"): $n hits"; [ "$n" -eq 0 ] || { strings -n 4 "$f" | grep -E "$pat" | sort -u | head -5; fail=1; }
done
[ $fail -eq 0 ] && echo "PASS: no build identity" || { echo "FAIL: build identity in artifacts"; exit 1; }
