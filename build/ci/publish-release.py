#!/usr/bin/env python3
"""Publish BOOTX64.EFI and its sha256 as the release of the pushed tag, on GitHub or Forgejo (T132).

  publish-release.py <BOOTX64.EFI>

Run by .github/workflows/release.yml. Environment (set by the runner on both hosts): GITHUB_API_URL,
GITHUB_REPOSITORY, GITHUB_REF_NAME (the tag); RELEASE_TOKEN from the workflow. The release stays a draft until
every file is up, so a failed upload is never visible as a release. A published release is never changed.
A tag with a hyphen (v1.0-rc1) becomes a pre-release.
"""
import hashlib, json, os, sys, urllib.error, urllib.parse, urllib.request

API = os.environ["GITHUB_API_URL"].rstrip("/")
RELEASES = f"{API}/repos/{os.environ['GITHUB_REPOSITORY']}/releases"
TAG = os.environ["GITHUB_REF_NAME"]
GITHUB = API == "https://api.github.com"


def call(method, url, body=None, ctype="application/json"):
    if body is not None and not isinstance(body, bytes):
        body = json.dumps(body).encode()
    req = urllib.request.Request(url, data=body, method=method, headers={
        "Authorization": f"token {os.environ['RELEASE_TOKEN']}", "Content-Type": ctype, "Accept": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=300) as r:
            data = r.read()
    except urllib.error.HTTPError as e:
        sys.exit(f"publish: {method} {url}: HTTP {e.code} {e.read()[:300].decode(errors='replace')}")
    return json.loads(data) if data else None


def upload(release, name, data):
    if GITHUB:   # raw body to the upload host named in the release, e.g. ".../assets{?name,label}"
        url, ctype = release["upload_url"].split("{")[0], "application/octet-stream"
    else:        # Forgejo: a multipart form with one file
        url, b = f"{RELEASES}/{release['id']}/assets", "nfx-" + hashlib.sha256(data).hexdigest()
        ctype = f"multipart/form-data; boundary={b}"
        data = (f'--{b}\r\nContent-Disposition: form-data; name="attachment"; filename="{name}"\r\n'
                "Content-Type: application/octet-stream\r\n\r\n").encode() + data + f"\r\n--{b}--\r\n".encode()
    call("POST", url + "?name=" + urllib.parse.quote(name), data, ctype)
    print(f"publish: uploaded {name}")


with open(sys.argv[1], "rb") as f:
    image = f.read()
digest = hashlib.sha256(image).hexdigest()

for r in call("GET", RELEASES + "?per_page=50&limit=50"):
    if r["tag_name"] == TAG:
        if not r["draft"]:
            sys.exit(f"publish: release {TAG} exists already, not changed (this build: sha256 {digest})")
        call("DELETE", f"{RELEASES}/{r['id']}")     # left over from a run that failed half-way

release = call("POST", RELEASES, {
    "tag_name": TAG, "name": TAG, "draft": True, "prerelease": "-" in TAG,
    "body": f"Underlay image `BOOTX64.EFI` ({len(image)} bytes), built from this tag and boot-tested in QEMU.\n\n"
            f"sha256, as asked for by Admin → `u`:\n\n```\n{digest}\n```\n"})
upload(release, "BOOTX64.EFI", image)
upload(release, "BOOTX64.EFI.sha256", f"{digest}  BOOTX64.EFI\n".encode())
call("PATCH", f"{RELEASES}/{release['id']}", {"draft": False})
print(f"publish: {TAG} released, sha256 {digest}")
