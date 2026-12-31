#!/bin/bash
# Build cloud-hypervisor from source as one static (musl) binary, see docs/vmm-decision.md.
# Needs: a Rust toolchain with the x86_64-unknown-linux-musl target and musl-tools (not installed by this script).
#   rustup target add x86_64-unknown-linux-musl   |   apt install musl-tools
# Not yet part of build/build.sh: enable it once T100 is done.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); . "$HERE/../versions.env"
command -v cargo >/dev/null || { echo "cargo not found: install a Rust toolchain first"; exit 1; }
mkdir -p "$NFX_BUILD"; cd "$NFX_BUILD"
if [ ! -d cloud-hypervisor ]; then
  git clone -q --depth 1 --branch "$CLOUD_HYPERVISOR_TAG" "$CLOUD_HYPERVISOR_REPO" cloud-hypervisor
fi
cd cloud-hypervisor
git describe --tags
# --locked: use the dependency versions pinned in upstream's Cargo.lock
cargo build --release --locked --target x86_64-unknown-linux-musl --bin cloud-hypervisor \
  > "$NFX_BUILD/cloud-hypervisor-build.log" 2>&1 || { tail -30 "$NFX_BUILD/cloud-hypervisor-build.log"; exit 1; }
B=target/x86_64-unknown-linux-musl/release/cloud-hypervisor
strip "$B"; file "$B" | grep -q -E 'statically linked|static-pie linked' || { echo "not static"; exit 1; }
ls -l "$B"; "$B" --version
