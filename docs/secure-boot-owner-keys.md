# Secure Boot with your own keys (R27, T72)

[secure-boot-unlock.md](secure-boot-unlock.md) turns Secure Boot enforcement **off** so that any image boots.
This page goes one step further: replace the vendor keys with **your own** and turn enforcement back **on**,
so that the box boots only images you signed. It is optional (R27) and the base for signed upgrades
(R35, T90–T93).

> **Status: written, not yet done on a box.** The steps below use standard UEFI and Linux tools. Which menu
> entries the NFX250's firmware offers for key management has not been checked beyond what
> secure-boot-unlock.md records ("Administer Secure Boot", "Restore Secure Boot to Factory Settings"). Do the
> first run with the recovery options below at hand; T95 records the result.

## What it gives you, and what not

- Only EFI images signed with your `db` key start. A swapped USB stick or a modified `BOOTX64.EFI` is refused
  by the firmware before any of it runs.
- It does not protect a box whose firmware setup is open to an attacker at the console: set a firmware
  (supervisor) password too.
- The vendor OS no longer boots with your keys alone (its loader is signed by the vendor). To go back, use
  "Restore Secure Boot to Factory Settings" (below).

## Before you start

1. The flash backup from secure-boot-unlock.md, Step 4, kept off the box.
2. A working boot stick with the current unsigned image (recovery while keys are being changed).
3. A Linux machine for the keys, ideally one that stays offline. Tools: `openssl`, `efitools`
   (`cert-to-efi-sig-list`, `sign-efi-sig-list`, `efi-updatevar`, `KeyTool.efi`) and `sbsigntool`
   (`sbsign`, `sbverify`). On Debian/Ubuntu: `apt install openssl efitools sbsigntool`.

**Your private keys never go into this repo, onto the box or onto the boot stick.** The build and signing
scripts (T90) take a key path; nothing here generates keys for you.

## 1. Make the keys (once, on your machine)

Three key pairs: **PK** (platform key, owns the box), **KEK** (signs `db` updates) and **db** (signs boot
images). Drop `-nodes` to protect each private key with a passphrase.

```sh
mkdir -m 700 nfx-keys && cd nfx-keys
GUID=$(uuidgen); echo $GUID > owner-guid.txt          # identifies your entries in the key databases
for k in PK KEK db; do
  openssl req -new -x509 -newkey rsa:2048 -sha256 -days 3650 -nodes \
    -subj "/CN=nfx250-ucpe owner $k/" -keyout $k.key -out $k.crt
  cert-to-efi-sig-list -g $GUID $k.crt $k.esl
done
# signed update payloads: PK signs itself and KEK, KEK signs db
sign-efi-sig-list -g $GUID -k PK.key  -c PK.crt  PK  PK.esl  PK.auth
sign-efi-sig-list -g $GUID -k PK.key  -c PK.crt  KEK KEK.esl KEK.auth
sign-efi-sig-list -g $GUID -k KEK.key -c KEK.crt db  db.esl  db.auth
```

Keep `*.key` offline and backed up: losing `PK.key` means the only way to change keys again is the firmware's
own reset.

## 2. Sign the image

```sh
sbsign --key db.key --cert db.crt --output BOOTX64.EFI.signed BOOTX64.EFI
sbverify --cert db.crt BOOTX64.EFI.signed                 # must print "Signature verification OK"
```

Put the signed file on the stick as `EFI/BOOT/BOOTX64.EFI` (keep the unsigned one as `BOOTX64.PREV` until the
signed boot is proven). With enforcement still off, boot it once: a signed image must still boot.

## 3. Enrol the keys

The firmware accepts new keys only in **Setup Mode** (no PK enrolled). Order: `db`, then `KEK`, then **`PK`
last**. Writing PK ends Setup Mode.

> **Firmware integrity check.** Besides `PK`, `KEK`, `db` and `dbx` this firmware keeps a
> `JuniperSecureVariableHash` variable (and `PKDefault`/`KEKDefault`/`dbDefault`/`dbxDefault`, the factory set).
> Changing the key databases in a way the firmware does not expect may trip that check. Change keys only through
> Setup Mode and the steps below, and keep the flash backup ready.

1. **Enter Setup Mode** from the firmware menu (Administer Secure Boot). Insyde firmware usually calls this
   "Delete all Secure Boot variables", "Clear Secure Boot keys" or "Erase all keys"; the exact entry on the
   NFX250 is to be confirmed. If there is no such entry, stop here: this page does not cover changing keys from
   outside Setup Mode.
2. **Enrol**, either way:
   - **From the firmware menu**, if it offers "Enroll … from file": copy `db.auth`, `KEK.auth`, `PK.auth`
     (or the `.esl`/`.crt` forms it asks for) to a FAT stick and pick them in that order.
   - **With `KeyTool.efi`** (efitools) started from a stick, or **from a Linux live system** booted while in
     Setup Mode, with efivarfs mounted read-write:
     ```sh
     efi-updatevar -f db.auth  db
     efi-updatevar -f KEK.auth KEK
     efi-updatevar -f PK.auth  PK
     ```
     The underlay image does not carry these tools and mounts efivarfs read-only on purpose.
3. **Turn enforcement on** in the same menu ("Secure Boot: Enabled"). On the lab unit enforcement was turned
   off in the flash (secure-boot-unlock.md, Step 6); whether the menu turns it back on, or only
   "Restore … Factory Settings" does (which brings back the vendor keys), is to be found out on the first run.

## 4. Check

- Firmware: Secure Boot **enabled**, mode **User** (not Setup).
- The signed image boots. On the underlay, `SecureBoot` reads 1 and `SetupMode` 0 (the first 4 bytes are the
  variable attributes, the last one the value):
  `od -An -tu1 /sys/firmware/efi/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c` → `6 0 0 0 1`.
  The lab unit today (enforcement off, vendor keys installed): `SecureBoot` `6 0 0 0 0`, `SetupMode`
  `6 0 0 0 0`, and the firmware's own `SecureBootEnforce` variable `23 0 0 0 0`.
- An **unsigned** image (the `BOOTX64.PREV` renamed, on a second stick) is **refused**.

## Going back

- **Firmware menu:** Administer Secure Boot → Restore Secure Boot to Factory Settings: the vendor keys and
  enforcement come back; the vendor OS boots again, your images no longer do (until enforcement is turned off
  again as in secure-boot-unlock.md).
- **Flash:** write the backed-up sector or image back with `flashrom` (secure-boot-unlock.md).
- **Your own keys:** with `PK.key` you can sign an update that deletes your PK (an empty `PK.auth` made with
  `sign-efi-sig-list`), which puts the firmware back into Setup Mode.

## Updates later

Every new underlay image is signed with `db.key` (step 2) before it is copied to the stick or the SSD slot.
The signed-upgrade path (T90–T93) checks that signature before writing anything.
