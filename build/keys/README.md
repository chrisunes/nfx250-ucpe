# Pinned upstream signing keys (public keys only)

The build checks every downloaded source against one of these keys (`build/verify.sh`). Exported with
`gpg --export --export-options export-minimal -a <fingerprint>` on 2026-12-29.

| File | Fingerprint | Owner | Fetched from | Signs |
|---|---|---|---|---|
| `kernelorg-autosigner.asc` | `B886 8C80 BA62 A1FF FAF5 FDA9 632D 3A06 589D A6B1` | Kernel.org checksum autosigner (RSA 4096) | kernel.org WKD | `sha256sums.asc` for Linux, pciutils, iproute2 |
| `dropbear.asc` | `F734 7EF2 EE2E 07A2 6762 8CA9 4493 1494 F29C 6773` | Dropbear SSH Release Signing (RSA 4096) | matt.ucc.asn.au/dropbear/releases/dropbear-key-2015.asc | dropbear release tarballs |
| `buildroot.asc` | `18C7 DF28 19C1 733D 822D  599E A500 D6EE 9CB0 E540` | Arnout Vandecappelle, Buildroot release manager (RSA 4096) | gitlab.com/-/snippets/4836881 (named in the `.sign` files), 2026-12-30 | `.sign` checksum files of Buildroot releases |
| `flashrom.asc` | `6E6E F9A0 BA47 8006 E277 6E4C C037 BB41 3134 D111` | Stefan Reinauer, coreboot (DSA 1024, 2001) | keyserver.ubuntu.com | flashrom release tarballs |

Trust is "first use": each key was fetched once, matched the signature on the release we build, and is
pinned here. Check the fingerprints against another source before relying on them, and replace a key
only on purpose (a new release signed by another key fails the build).

Note: the flashrom key is DSA-1024, and flashrom 1.4.0 is signed with SHA-1. That is weak by current
standards; it still proves more than an unsigned checksum.
