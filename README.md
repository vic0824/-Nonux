# Nonux

[![CI](https://github.com/vic0824/-Nonux/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/vic0824/-Nonux/actions/workflows/ci.yml)
[![License: BSD-2-Clause](https://img.shields.io/github/license/vic0824/-Nonux)](LICENSE)
[![Status: experimental, phase 2](https://img.shields.io/badge/status-experimental%2C%20phase%202-red)](docs/phase-2-plan.md)
![Arch: x86_64](https://img.shields.io/badge/arch-x86__64-blue)
[![Based on Chimera Linux](https://img.shields.io/badge/based%20on-Chimera%20Linux-blue)](https://chimera-linux.org)
[![libc: musl](https://img.shields.io/badge/libc-musl-blue)](https://musl.libc.org)
[![No /usr](https://img.shields.io/badge/no%20%2Fusr-brightgreen)](docs/hier.md)
[![Last commit](https://img.shields.io/github/last-commit/vic0824/-Nonux)](https://github.com/vic0824/-Nonux/commits/main)
[![Stars](https://img.shields.io/github/stars/vic0824/-Nonux)](https://github.com/vic0824/-Nonux/stargazers)

No-nonsense Linux: an opinionated distribution whose filesystem has **one
folder for each kind of file** and the **bare minimum of system scripts**.

Nonux is built on [Chimera Linux](https://chimera-linux.org) (musl, clang,
apk, dinit, BSD userland) and targets x86_64 PCs. It is an early-stage
personal project: there is no installable image yet.

## Why Nonux?

**For users**

- **A system you can hold in your head.** One folder per kind of file and
  very few system scripts: there is no `/usr` versus `/`, `bin` versus
  `sbin` or `lib` versus `lib64` history to memorize, and configuration is
  read from one place only.
- **Lean and easy to audit.** musl, a single LLVM toolchain, mimalloc and
  boot services that call programs directly mean fewer moving parts and less
  to inspect. Less code installed and running also means a smaller attack
  surface, although Nonux adds no special hardening of its own and leaves
  out disk encryption (D-19). It suits small servers, appliances and
  dedicated x86_64 machines.
- **A good place to learn.** You can see how a Linux system fits together
  without decades of layers on top.

**For the wider community**

- **Proof that the layout can change.** GoboLinux and the `/usr` merge each
  questioned part of the traditional hierarchy. Nonux goes further, with no
  `/usr` at all, and documents what breaks along the way.
- **Fixes that can go upstream.** A program that hardcodes `/usr` is a
  portability bug. Our patches carry a header saying whether they can be
  proposed upstream, so software becomes easier to relocate for everyone.
- **A reference for small distributions.** The decision log and the build
  guides record each choice with its reasons, ready to reuse.

**Where all those folders came from**

The split is an accident of 1970s hardware. Around 1971 Ken Thompson and
Dennis Ritchie's PDP-11 kept the system on a small, fast disk, and users'
home directories under `/usr` on a bigger, slower one ([Ritchie's 1972
notes](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/notes.html)).
When the system outgrew the first disk, it spilled onto the second: `/usr`
gained its own `bin` and `lib`, home directories later moved to `/home`,
and `/bin` versus
`/usr/bin` stayed for half a century
([Rob Landley's account](https://lists.busybox.net/pipermail/busybox/2010-December/074114.html)).
`/sbin` came later, around 1989 with System V Release 4, mostly to move
programs out of `/etc`. Disks are no longer that small, so Nonux keeps one
folder per kind of file.

**The trade-offs, plainly**

Software built for mainstream distributions, such as proprietary apps and
many games, expects `/usr` and glibc, and will not run here: Nonux has no
compatibility symlinks by design. The package set will stay small, and
every sync with Chimera means carrying patches. Nonux is not meant to
replace Debian or Fedora for most people. It is for those who value
simplicity and clarity over compatibility.

## The numbers

<!-- measurements:begin -->
| | Nonux | Chimera, minimal | Chimera, default install |
|---|---:|---:|---:|
| Packages installed | 50 | 191 | 504 |
| Disk space | 238 MiB | 381 MiB | 1,414 MiB |
| Time from kernel to login | 2.7 s (2.7–2.8) | 3.5 s (3.5–3.5) | 3.6 s (3.5–3.6) |
| Memory in use when idle | 226 MiB (224–229) | 246 MiB (236–264) | 272 MiB (260–274) |
| Lines of shell run at boot | 28 | 2,822 | 2,816 |

Measured on 2027-01-01 (packages-20270101-128.1) in QEMU with KVM (2 processors, 1 GiB of memory, AMD EPYC 7763 64-Core Processor); median of 5 boots, lowest and highest in brackets.
<!-- measurements:end -->

The systems do not do the same things: Nonux has no networking, SSH or logs
yet, for example. What is compared, and how:
[`docs/measurements.md`](docs/measurements.md).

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
[`docs/decisions.md`](docs/decisions.md). The main ones:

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
- **A single LLVM version**, installed straight into `/bin` and `/lib` (H-7),
  without flang and MLIR (H-9). It is optional: the image contains only the
  C++ runtime libraries, a package of their own (D-40).

## Status

- **Phase 0 (specification and feasibility): closed** on 26 November 2026
  with a go on Chimera. See [`docs/phase-0-closure.md`](docs/phase-0-closure.md).
- **Phase 1 (toolchain): in progress.** Built and checked without `/usr` on
  an x86_64 laptop (29 November 2026):
  - `base-files` and `musl`, with mimalloc as the allocator: they install
    with apk into an empty root that contains only the allowed folders
    ([`docs/phase-1-base.md`](docs/phase-1-base.md));
  - the full LLVM toolchain (clang, lld, libc++, compiler-rt): in that root
    clang searches `/include` and `/lib` by itself and builds C and C++
    programs that run, with no extra options
    ([`docs/phase-1-llvm.md`](docs/phase-1-llvm.md)).

  Flang and MLIR were then dropped from the build (H-9).
  - LLVM's own dependencies (zlib-ng, zstd, libffi, libedit, ncurses,
    libatomic, fortify-headers), built in the cloud on 1 December 2026: a
    root with clang, lld and libc++ now installs with apk alone, with
    nothing copied from Chimera
    ([`docs/phase-1-deps.md`](docs/phase-1-deps.md)). Confirmed on the
    laptop the same day.
- **Phase 2 (minimal system): in progress.** First step, 4 December 2026:
  the shell, the core utilities and their libraries build without `/usr`
  and install with apk alone into an empty root, where `/bin/sh` starts
  with `PATH=/bin` and the tools work
  ([`docs/phase-2-root.md`](docs/phase-2-root.md)). With apk itself and
  `ca-certificates`, built on the laptop, the whole check passes.
- **Next steps and phases**, not started: the rest of a bootable system, our boot
  services, an audit of `/usr` references across packages, the
  administration stack, configuration conventions, and real-world use. The
  plan is in [`docs/phase-0-plan.md`](docs/phase-0-plan.md).

## Repository layout

| Path | What it is |
|------|------------|
| `docs/` | Specification, decision log, technical notes |
| `cports/` | Submodule: [vic0824/cports](https://github.com/vic0824/cports), branch `nonux`, a fork of Chimera's cports. Build system and package changes go there |
| `tools/usr-inventory/` | Inventory of `/usr` references in cports |
| `tools/tests/` | Tests for the specification (`hier.md`, `hier.toml` and `hier.7` must agree) |
| `image/check-host.sh` | Checks that a development machine has what the build needs |
| `image/check-musl.sh` | Checks musl and `base-files` after a build |
| `image/check-llvm.sh` | Checks LLVM and its dependencies after a build: no `/usr` in the packages, clang works in a root installed with apk alone |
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
./cbuild keygen
./cbuild binary-bootstrap
CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/base-files
CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/musl
cd ..
image/check-musl.sh

cd cports
CBUILD_TARGET_PREFIX=/ ./cbuild -K -r packages-nonux -j 6 pkg main/llvm23
CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/llvm
for p in fortify-headers libatomic-chimera zlib-ng-compat ncurses libedit \
         libffi8 zstd nonux-libcxx; do
    CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/$p
done
cd ..
image/check-llvm.sh
```

LLVM takes a few hours. Build the `llvm` metapackage only after `llvm23`
succeeds; if `llvm23` fails, part 4 of
[`docs/build-wsl2.md`](docs/build-wsl2.md) explains how to resume it without
starting over.

Without `CBUILD_TARGET_PREFIX`, the fork builds exactly like Chimera.

Checks on the specification and tools:

```sh
python3 -m pytest -q tools
ruff check tools image
mandoc -Tlint -Wwarning docs/man/hier.7
```

## License

BSD 2-Clause, see [`LICENSE`](LICENSE). Packages built from cports keep
their own licenses.
