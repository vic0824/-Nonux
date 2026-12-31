# Phase 3 — The published package repository

Point 2 of [`phase-3-plan.md`](phase-3-plan.md); the choices and their
reasons are in D-41 (`decisions.md`).

## Using it

A release is a flat directory with the packages, the signed index
`Packages.adb`, and `BUILD-INFO`. apk takes the address of the index and
looks for the packages next to it:

```
https://github.com/vic0824/-Nonux/releases/latest/download/Packages.adb
https://github.com/vic0824/-Nonux/releases/download/<tag>/Packages.adb
```

The first follows the latest release, the second never changes. To boot
Nonux without building anything (needs the `cports` submodule, for the
public key, and what `boot-qemu.sh` lists at its top):

```
PUBLISHED=latest image/boot-qemu.sh
```

Nonux is under development: a release of packages is not a release of the
system.

## How it is made

`.github/workflows/boot.yml`:

| Job | When | What |
|-----|------|------|
| `source` | always | compares the commit with the latest release (`find-published.sh`) |
| `kernel`, `packages` | on `main`, or if `cports`, `.github/ci` or `boot.yml` or the names of the services differ from the release | build everything; the kernel comes from its cache when its templates and cbuild are the same |
| `published` | otherwise | downloads the release, checks the signatures, rebuilds `nonux-services` if `services/` or `LICENSE` differ |
| `boot` | always | `check-root.sh` and `boot-qemu.sh --check` |
| `publish` | on `main`, after `boot`, if anything differs from the release or the run was started by hand | signs, publishes as a prerelease, boots from it, marks it as the latest, keeps the newest five |

The comparison uses `BUILD-INFO`: git's ids of `cports`, `services`,
`LICENSE`, `.github/ci` and `boot.yml`, and of the list of the services'
names, on which services of other packages (lvm2, mdadm) depend. A change in the build root (Chimera's
packages, D-27) is not in it: start the workflow by hand on `main` to
publish new builds of the same sources (the kernel stays the cached one).
If `main` has moved on to other packages in the meantime, a run does not
publish: the later run does.

If the boot from the release fails, the release stays a prerelease: nothing
uses it, and the next good run deletes it. A run that stops while uploading
leaves a draft, which only people with write access see.

## The sources of apk-tools and ca-certificates

Both are only on Alpine's GitLab, which refuses GitHub's runners (HTTP 418):
the first run on `main`, on 29 December 2026, built and booted the image but
had to leave out apk, so it published nothing. No mirror tried has the same
files, so the tarballs are kept in `.github/sources`. cbuild checks them
against the sha256 in the templates, as if it had downloaded them.

When a sync changes the version of one of the two,
`tools/tests/test_publish.py` fails until the new tarball is there: download
it with a browser from the address in the template (`source`), replace the
old file and commit it. On `main`, a run without them, which GitLab
refuses too, fails instead of publishing (job `not-published`).

## The key

- Private: secret `PACKAGES_KEY` of the environment `packages`, whose
  settings allow only the branch `main`; Vic keeps a copy outside GitHub. The
  limit is in the settings of the repository, not in the code: never store
  the key as a secret of the whole repository, which any branch can read.
- Public: `cports/main/base-files/files-nonux/keys/nonux-packages.rsa.pub`,
  installed in `/etc/apk/keys`.

`publish-packages.sh` stops if the two do not match.

To replace it, as a plan: add the new public key to `base-files` under
another name and publish that with the old key, so that installed systems
get it; then change the secret and the name in `publish-packages.sh`, and
remove the old public key in a later release. If the private key leaks, there
is no time for that: change the secret and both files at once and delete the
old releases; installed systems must then get the new key by hand.
