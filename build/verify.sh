# Source verification helpers (R28). Sourced by the build scripts; needs gpgv (Ubuntu: package gpgv).
# Keys are pinned in build/keys/ (public keys only, see build/keys/README.md). A bad or missing signature
# stops the build.
NFX_KEYS=$(cd "$(dirname "${BASH_SOURCE[0]}")/keys" && pwd)

_nfx_keyring() {   # <key name> -> path of a temporary binary keyring holding only that key
  local kr; kr=$(mktemp); gpg --batch --dearmor < "$NFX_KEYS/$1.asc" > "$kr" || { rm -f "$kr"; return 1; }
  echo "$kr"
}

# verify_detached <file> <signature url> <key name>
verify_detached() {
  local f=$1 url=$2 key=$3 kr rc
  wget -q -O "$f.sig" "$url" || { echo "verify: cannot fetch $url"; return 1; }
  kr=$(_nfx_keyring "$key") || return 1
  gpgv --keyring "$kr" "$f.sig" "$f" 2>/dev/null; rc=$?; rm -f "$kr"
  [ $rc = 0 ] && echo "verify: $f signed by $key" || { echo "verify: BAD signature on $f (key $key)"; return 1; }
}

# verify_sha256_signed <file> <clearsigned sha256sums url> <key name>
# checks the file against a checksum list whose signature verifies; only signed lines are used
verify_sha256_signed() {
  local f=$1 url=$2 key=$3 kr rc
  wget -q -O "$f.sums.asc" "$url" || { echo "verify: cannot fetch $url"; return 1; }
  kr=$(_nfx_keyring "$key") || return 1
  gpgv --keyring "$kr" --output "$f.sums" "$f.sums.asc" 2>/dev/null; rc=$?; rm -f "$kr"
  [ $rc = 0 ] || { echo "verify: BAD signature on $url (key $key)"; return 1; }
  grep -E "^[0-9a-f]{64}  $(basename "$f")\$" "$f.sums" | sha256sum -c --quiet - \
    && echo "verify: $f matches signed checksum list ($key)" || { echo "verify: $f does not match $url"; return 1; }
}
