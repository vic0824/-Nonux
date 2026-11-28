# Nonux

No-nonsense Linux: an opinionated distribution whose filesystem has **one
folder for each kind of file** and the **bare minimum of system scripts**.

Nonux is built on [Chimera Linux](https://chimera-linux.org) (musl, clang,
apk, dinit, BSD userland) and targets x86_64 PCs. It is an early-stage
personal project: there is no installable image yet.

## The layout

There is no `/usr`. Everything is installed with prefix `/`:

| Folder | Contents |
|--------|----------|
| `/bin` | Every executable meant for `PATH`, system and user alike |
| `/lib` | Libraries, the dynamic loader, kernel modules, firmware; a package's internal executables in `/lib/<package>/` |
| `/include` | C/C++ headers |
| `/share` | Architecture-independent data (man pages, locales, licenses, ...) |
| `/etc` | Configuration, including dinit services and package defaults (`tmpfiles.d`, `sysusers.d`, `sysctl.d`, `modprobe.d`, `profile.d`, ...) |
| `/var` | Persistent variable data: logs, caches, service state, spools |
| `/run`, `/tmp` | Runtime data and temporary files, both in RAM |
| `/home`, `/root`, `/boot`, `/mnt` | User homes, root's home, the kernel (UKI), mount points |

Forbidden, not even as symlinks: `/usr`, `/usr/local`, `/sbin`, `/lib64`,
`/lib32`, `/libexec`, `/opt`, `/media`, `/srv`, `/var/run`, `/var/lock`,
`/var/tmp`. There are no compatibility symlinks: a program that needs one of
these paths gets fixed instead.

Package defaults live only in `/etc`. There is no "defaults in `/lib`,
overrides in `/etc`" cascade: you read the configuration in one place.

The normative specification is [`docs/hier.md`](docs/hier.md), with a
machine-readable copy in [`docs/hier.toml`](docs/hier.toml) and a man page in
[`docs/man/hier.7`](docs/man/hier.7).

## Other choices

All decisions, with their reasons, are recorded in
[`docs/decisioni.md`](docs/decisioni.md). The main ones:

- **Base: Chimera** (D-10), through a fork of cports. cbuild's `/usr` prefix
  is concentrated in a few hundred lines, and cbuild translates the literal
  paths in package templates, so the templates themselves are not rewritten.
- **musl** as the libc (D-11) and **apk** as the package manager, with the
  package list in `/etc/apk/world` under git (D-12).
- **Our own boot services** instead of `dinit-chimera`'s shell scripts:
  services call programs directly, and a shell script is allowed only as a
  documented exception (D-18, D-18b).
- **Simple storage:** ext4 without snapshots, LVM and software RAID but no
  disk encryption, zram or kdump, and no initramfs (D-19 to D-22).
- **A single LLVM version**, installed straight into `/bin` and `/lib` (H-7).

## Status

- **Phase 0 (specification and feasibility): closed** on 26 November 2026
  with a go on Chimera. See [`docs/fase-0-chiusura.md`](docs/fase-0-chiusura.md).
- **Phase 1 (toolchain): in progress.** `base-files` and `musl` build with
  cbuild without `/usr`, install with apk into an empty root that contains
  only the allowed folders, and a program built with clang runs inside it
  ([`docs/fase-1-base.md`](docs/fase-1-base.md)). That musl build used musl's
  own allocator instead of mimalloc, so the final musl package still has to
  be built. Next: making clang look for headers in `/include`, in the LLVM
  template.
- **Later phases**, not started: a minimal bootable system with our boot
  services, an audit of `/usr` references across packages, the
  administration stack, configuration conventions, and real-world use. The
  plan is in [`docs/fase-0-piano.md`](docs/fase-0-piano.md).

## Repository layout

| Path | What it is |
|------|------------|
| `docs/` | Specification, decision log, technical notes |
| `cports/` | Submodule: [vic0824/cports](https://github.com/vic0824/cports), branch `nonux`, a fork of Chimera's cports. Build system and package changes go there |
| `tools/usr-inventory/` | Inventory of `/usr` references in cports |
| `tools/tests/` | Tests for the specification (`hier.md`, `hier.toml` and `hier.7` must agree) |
| `image/check-host.sh` | Checks that a development machine has what the build needs |
| `image/verifica-musl.sh` | Checks musl and `base-files` after a build |
| `.github/workflows/ci.yml` | CI: lint, tests, man page, shell syntax, `/usr` inventory |

## Building

Builds run on Linux x86_64, as a non-root user, with cbuild's standard
requirements (Python 3.12+, bubblewrap, apk-tools 3). For Windows,
[`docs/build-wsl2.md`](docs/build-wsl2.md) walks through the whole setup with
WSL2 and Debian 13.

```sh
git clone --recurse-submodules https://github.com/vic0824/-Nonux
cd -Nonux
image/check-host.sh

cd cports
./cbuild binary-bootstrap
CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/base-files
CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/musl
cd ..
image/verifica-musl.sh
```

Without `CBUILD_TARGET_PREFIX`, the fork builds exactly like Chimera.

Checks on the specification and tools:

```sh
python3 -m pytest -q tools
ruff check tools
mandoc -Tlint -Wwarning docs/man/hier.7
```

## License

BSD 2-Clause, see [`LICENSE`](LICENSE). Packages built from cports keep
their own licenses.
