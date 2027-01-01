#!/bin/bash
# What goes with a published image (T133, THIRD-PARTY-NOTICES.md): the source of everything in it and the license
# texts. Run after build/build.sh, from a git checkout. Output in $NFX_BUILD/release:
#   source.tar        this repository, Buildroot, and per component the upstream source with our patches
#   licenses.tar.gz   the license texts and the list of components
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); . "$HERE/../versions.env"; REPO=$(cd "$HERE/../.." && pwd)
"$HERE/../buildroot.sh" legal-info > "$NFX_BUILD/legal-info.log" 2>&1 || { tail -20 "$NFX_BUILD/legal-info.log"; exit 1; }
L=$NFX_BUILD/br/legal-info; O=$NFX_BUILD/release; W=$O/work; rm -rf "$O"; mkdir -p "$W/source" "$W/licenses"

# licenses: Buildroot's collection for what runs on the target, ours, and Intel's for the microcode
cp -r "$L/licenses" "$W/licenses/components"; cp "$L/manifest.csv" "$REPO/THIRD-PARTY-NOTICES.md" "$W/licenses/"
cp -r "$REPO/LICENSES" "$W/licenses/project"; cp "$REPO/LICENSE" "$W/licenses/project/"
curl -sfL --max-time 60 -o "$W/licenses/intel-microcode-license.txt" "$INTEL_UCODE_REPO/$INTEL_UCODE_COMMIT/license"
echo "$INTEL_UCODE_LICENSE_SHA256  $W/licenses/intel-microcode-license.txt" | sha256sum -c --quiet -

# source: Buildroot's collection (upstream archives and patches), Buildroot itself, and this repository, which
# holds our OpenBCM patches, all configurations and the build scripts
cp -rl "$L/sources" "$W/source/components"
cp -l "$NFX_BUILD/buildroot-$BUILDROOT_VERSION.tar.xz" "$W/source/"
git -C "$REPO" archive --format=tar.gz --prefix=nfx250-ucpe/ -o "$W/source/nfx250-ucpe.tar.gz" HEAD

# every component of the image must be there: stop rather than publish an incomplete set
for p in linux musl busybox iproute2 qemu libglib2 pixman libffi pcre2 libzlib libseccomp dtc seabios flashrom pciutils openbcm-sdk dropbear; do
  ls -d "$W/source/components/$p"-*/*.tar.* > /dev/null 2>&1 || { echo "package-source: no source for $p"; ls "$W/source/components"; exit 1; }
done
tar -C "$W" --owner=0 --group=0 --numeric-owner --sort=name -cf "$O/source.tar" source
tar -C "$W" --owner=0 --group=0 --numeric-owner --sort=name -czf "$O/licenses.tar.gz" licenses
rm -rf "$W"; ls -l "$O"
