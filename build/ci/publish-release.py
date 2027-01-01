#!/usr/bin/env python3
"""Publish BOOTX64.EFI and its sha256 as the release of the pushed tag, on GitHub or Forgejo (T132).

  publish-release.py <BOOTX64.EFI> [other file ...]      (the other files: source and licenses, T133)

Run by .github/workflows/release.yml. Environment (set by the runner on both hosts): GITHUB_API_URL,
GITHUB_REPOSITORY, GITHUB_REF_NAME (the tag); RELEASE_TOKEN from the workflow. The release stays a draft until
every file is up, so a failed upload is never visible as a release. A published release is never changed.
A tag with a hyphen (v1.0-rc1) becomes a pre-release.
"""
import hashlib, json, os, subprocess, sys, tempfile, urllib.error, urllib.parse, urllib.request

API = os.environ["GITHUB_API_URL"].rstrip("/")
RELEASES = f"{API}/repos/{os.environ['GITHUB_REPOSITORY']}/releases"
TAG = os.environ["GITHUB_REF_NAME"]
GITHUB = API == "https://api.github.com"
TOKEN = os.environ["RELEASE_TOKEN"]


def call(method, url, body=None):
    req = urllib.request.Request(url, data=json.dumps(body).encode() if body else None, method=method, headers={
        "Authorization": f"token {TOKEN}", "Content-Type": "application/json", "Accept": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=300) as r:
            data = r.read()
    except urllib.error.HTTPError as e:
        sys.exit(f"publish: {method} {url}: HTTP {e.code} {e.read()[:300].decode(errors='replace')}")
    return json.loads(data) if data else None


def upload(release, path):     # with curl, which streams the large source archive from disk
    name = os.path.basename(path)
    if GITHUB:   # raw body to the upload host named in the release, e.g. ".../assets{?name,label}"
        url = release["upload_url"].split("{")[0]
        body = ["-H", "Content-Type: application/octet-stream", "-X", "POST", "-T", path]
    else:        # Forgejo: a multipart form with one file
        url, body = f"{RELEASES}/{release['id']}/assets", ["-F", f"attachment=@{path}"]
    # the token goes in on stdin, not on the command line
    r = subprocess.run(["curl", "-sS", "--fail-with-body", "--max-time", "3600", "-K", "-", *body,
                        url + "?name=" + urllib.parse.quote(name)],
                       input=f'header = "Authorization: token {TOKEN}"\n', text=True, capture_output=True)
    if r.returncode:
        sys.exit(f"publish: upload of {name} failed: {r.stderr.strip()} {r.stdout[:300]}")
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
            f"sha256, as asked for by Admin → `u`:\n\n```\n{digest}\n```\n\n"
            "`source.tar` holds the source of everything in the image, `licenses.tar.gz` the license texts.\n"})
with tempfile.TemporaryDirectory() as d:
    with open(f"{d}/BOOTX64.EFI.sha256", "w") as f:
        f.write(f"{digest}  BOOTX64.EFI\n")
    for path in [*sys.argv[1:], f.name]:
        upload(release, path)
call("PATCH", f"{RELEASES}/{release['id']}", {"draft": False})
print(f"publish: {TAG} released, sha256 {digest}")
