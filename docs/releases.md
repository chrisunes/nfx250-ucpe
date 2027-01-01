# Release builds

`.github/workflows/release.yml` builds `BOOTX64.EFI` from source in a clean Ubuntu container, boots it in QEMU
(release test) and publishes it. The same file runs on Forgejo Actions and GitHub Actions.

| Trigger | Result |
|---|---|
| push a tag `v*` | build, test, and a release with `BOOTX64.EFI` and `BOOTX64.EFI.sha256`; the release text holds the sha256 that Admin → `u` asks for |
| manual run on a branch | build and test only, nothing is published (the log shows the sha256) |
| manual run on a tag `v*` | the same as pushing the tag |

```sh
git tag v1.0 && git push origin v1.0      # v1.0-rc1 (with a hyphen) becomes a pre-release
```

- The image is the `NFX_DATAPATH=vf` release variant: no dev key, no dev address.
- A release is a draft until both files are up. A published release is never changed: to fix one, use a new tag.
- If one host mirrors its tags to the other and both run Actions, both build and publish on their own.
- No secrets to set up: the job's own token creates the release, and the build step does not get to see it. The
  image is not signed.

## What the host needs

| | Forgejo | GitHub |
|---|---|---|
| Actions | on for the repository, and a registered runner that runs jobs in containers (Docker or Podman) | on for the repository |
| Runner label | `docker`; another one: set the repository variable `NFX_RUNNER` | `ubuntu-latest`; `NFX_RUNNER` works here too |
| Disk | about 25 GB free | the runner has too little, so the job first empties two preinstalled SDKs |
| Time | the instance and the runner each stop a job after 3 h by default. A clean build is about 12 min on 16 cores, so a runner with 1 or 2 cores may need both limits raised | 2 cores (private repository) or 4 (public) |

Without `/dev/kvm` in the container the boot test uses emulation, which is slower but checks the same things.

Forgejo reads `.github/workflows` only when `.forgejo/workflows` does not exist, so do not add that directory.

## Before a release is public

Whoever can download the image must also be offered the source of its GPL parts
([THIRD-PARTY-NOTICES.md](../THIRD-PARTY-NOTICES.md)). The workflow does not attach that source (T133), so keep
the releases private until it does.
