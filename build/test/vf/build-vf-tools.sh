#!/bin/bash
# Build the T30/T34 test tools into $NFX_BUILD/test-tools/: ethraw, nicreg (static), ip (static iproute2), t30-vf-test.sh.
# Copy that directory to /opt/test on the underlay (it is not part of the image).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); . "$HERE/../../versions.env"
O=$NFX_BUILD/test-tools; mkdir -p "$O"
gcc -O2 -Wall -Wextra -static -o "$O/ethraw" "$HERE/ethraw.c"; strip "$O/ethraw"
gcc -O2 -Wall -Wextra -static -o "$O/nicreg" "$HERE/nicreg.c"; strip "$O/nicreg"
"$HERE/../../userland/build-iproute2.sh"
cp "$NFX_BUILD/iproute2-$IPROUTE2_VERSION/ip/ip" "$O/ip"
cp "$HERE/t30-vf-test.sh" "$O/"; chmod 755 "$O"/*
ls -l "$O"
