# Phase 2 — A basic root without `/usr`

First step of phase 2: the packages that make a root usable — a shell, the
core utilities and apk itself — built with `CBUILD_TARGET_PREFIX=/` and
installed with apk alone into an empty root. 4 December 2026.

**Status:** everything except `apk-tools` and `ca-certificates` builds in
the cloud, and a root with `/bin/sh`, the core utilities, sd-tools and
their libraries installs with apk alone into an empty directory, runs its
triggers, and works: `image/check-root.sh` passes with `WITHOUT_APK=1`.
The sources of `apk-tools` and `ca-certificates` cannot be fetched in the
cloud. On Vic's laptop the same night (5 December) both built with their
patches, and the full `image/check-root.sh` ended with "All good": 25
packages installed by apk alone, and apk inside the root installs another
package that then runs.

## The set

Chimera's own choices, as phase 0 foresaw (`tools/usr-inventory/minimal.txt`):

| Package | Why | Change for Nonux |
|---------|-----|------------------|
| `chimerautils` | `/bin/sh` (FreeBSD sh) and the core utilities, from FreeBSD | internal programs in `/lib/chimerautils`, shell `/bin/sh` registered in `/etc/shells.d`, `/etc` copies in `/share/chimerautils`; two patches: `sort` uses `/tmp`, and `diff`, `diff3`, `sdiff`, `zgrep`, `gzexe` run their helpers from `/bin` |
| `apk-tools` | apk itself | patch: scripts run with `PATH=/bin`, `uvol` in `/bin` |
| `ca-certificates` | needed by apk for https repositories | patch: certificates in `/share/ca-certificates`, the administrator's in `/etc/ca-certificates/local`; files moved out of `/usr`; trigger without `/usr` |
| `sd-tools` | `sd-tmpfiles` and `sd-sysusers`, which chimerautils and base-files need | three patches (below), trigger without `/usr` |
| `base-shells` | writes `/etc/shells` from `/etc/shells.d` | trigger without `/usr` |
| `debianutils` | `run-parts`, `ischroot`, `savelog` | none |
| `openssl4` | `libcrypto` for chimerautils, apk and kmod | prefix from cbuild; absolute `/lib` libdir, so libcrypto looks for its modules in `/lib/...` and not `//lib/...`. It was `openssl3` until 14 December 2026, when Chimera moved to OpenSSL 4 (`docs/phase-2-packages.md`) |
| `libcap` | for sd-tools | directories from cbuild, also at build time (they go into `libcap.pc`) |
| `bzip2` | `libbz2` | `bzip2.pc` with `prefix=/` |
| `xz`, `acl`, `attr`, `libxo` | libraries of chimerautils | none |
| `nonux-libcxx` | `libc++`, `libc++abi`, `libunwind`: `ln`, `realpath` and `users` are C++ | new package, only these three libraries (D-40). Until 22 December 2026 they came from `llvm23` and `llvm` |
| `base-files`, `musl`, `zlib-ng-compat`, `zstd`, `ncurses`, `libedit` | phase 1 | none |

With `CBUILD_TARGET_PREFIX` unset every template gives the same `cbuild
dump` as before, and the code paths for the `/usr` layout are unchanged.

### sd-tools

Three patches in `main/sd-tools/patches-nonux`, one per problem:

1. Fragments are read only from `/etc` and `/run`: no `/usr/lib` defaults
   with `/etc` overrides (H-3, D-18).
2. Built-in paths without `/usr`: `/lib/os-release`, `/bin/nologin` for
   system users, `/share/factory`, `/share` as XDG data directory. The list
   of nologin shells that sd-sysusers recognises keeps its `/usr` entries:
   it only reads them.
3. `/tmp` instead of `/var/tmp` (H-1).

Its test suite passes with the patches (the sysusers test uses
`/run/sysusers.d` where it used `/usr/lib/sysusers.d`).

## Changes to cbuild

**Build dependencies at Chimera's version (D-27, proposed).** The fork's
templates date from 26 November; Chimera has since moved `pkgconf` to
3.0.11, and every build that needed it stopped. cbuild now installs the
version Chimera publishes and says so in the log. A dependency missing from
Chimera still stops the build.

**Nonux's `<paths.h>` in the build (D-28, proposed).** The first build of
`chimerautils` gave `/bin/sh` the default `PATH=/usr/local/bin:/bin:/usr/bin`:
programs compile against the build root's musl headers, which are
Chimera's. A setup hook now puts a copy of Nonux's `<paths.h>`
(`src/cbuild/misc/nonux-include/`) ahead of them through `C_INCLUDE_PATH`
and `CPLUS_INCLUDE_PATH`. Through `CFLAGS` it leaked into `libxo-config`,
which prints the flags libxo was built with; the environment does not. The
`musl` build stops if the header it installs and the copy differ.

**Triggers.** Trigger paths are translated like the other path fields
(`/usr/lib/tmpfiles.d` becomes `/etc/tmpfiles.d`). A trigger script that
names `/usr` gets a counterpart in `scripts-nonux/`, next to
`patches-nonux/`; a script that names a directory missing from the layout
stops the build.

**`shells.d` in `/etc` (H-10, proposed).** Chimera builds `/etc/shells`
from `/usr/lib/shells.d` and `/etc/shells.d`, the cascade that D-18 and H-8
remove; with no `/usr` there is only `/etc/shells.d`.

## Sources in the cloud

As in [`phase-1-deps.md`](phase-1-deps.md), every source has the checksum of
the template; nothing is simulated:

- GitHub archives (`chimerautils`, `sd-tools`, mimalloc, ...): `git archive`.
- `acl` and `attr`: Ubuntu's archive has the upstream `.tar.xz`, with the
  upstream signature; `gzip -9n` of the same tar gives the `.tar.gz` byte
  for byte.
- `bzip2`, `libcap` and `debianutils`: the same files in Ubuntu's archive.
- `ncurses`: `pristine-tar` from Debian.

**`apk-tools` and `ca-certificates` cannot be fetched in the cloud**:
`gitlab.alpinelinux.org` is blocked and the GitHub mirrors stop at older
versions. Their patches were written against those older sources (3.0.8
and a 2020 snapshot) and the two packages are built on Vic's laptop.

## Test in the cloud

Environment: standard Chimera build root, x86_64, 4 cores, 15 GB of RAM,
non-root user for cbuild.

1. **Builds**, each with `CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux
   pkg main/<name>`: base-files, musl (with mimalloc), zlib-ng-compat, zstd,
   ncurses, libedit, xz, bzip2, attr, acl, libxo, libcap, debianutils,
   sd-tools, chimerautils, base-shells, openssl3 and, again, `llvm23` (no
   LTO, a local change as in phase 1; 1 h 18 min) and `llvm`. All build
   and package; cbuild's lint passes. sd-tools' tests pass. openssl3's test
   suite fails only `test_bio_dgram`, which needs IPv6 that the cloud
   sandbox does not have (built with `--check-fail`).
2. **`WITHOUT_APK=1 image/check-root.sh`** (run as root in the cloud, as
   the container's normal user has no password-less sudo):
   - no forbidden directory, and no symlink into one, in any package of
     `packages-nonux` (relative links are resolved too);
   - `apk add base-files base-shells musl chimerautils` with only the
     local repository installs 22 packages, with no error or warning from
     apk or the triggers; the root has only allowed directories;
   - the 178 ELF files in `/bin` and `/lib` need 14 libraries, all in
     `/lib`;
   - no file carries Chimera's `<paths.h>` defaults; the paths left are
     listed below;
   - `/bin/sh` started with no `PATH` has `PATH=/bin`; `/etc/shells`
     (written by the base-shells trigger) lists `/bin/sh`;
   - `ls`, `awk`, `sed`, `find`, `sort`, `realpath`, `gzip`, `xz`, `bzip2`,
     `run-parts` and the others are found through that `PATH` and work;
   - the sd-tools trigger created `/etc/phones` and `/etc/remote` from
     `/share/chimerautils`, and `/lib/tmpfiles.d` does not exist.

   The first run found `sort` falling back to `/var/tmp` and five tools
   calling helpers in `/usr/bin`: hence the two chimerautils patches.

**Adversarial review (D-26).** A separate agent tried to break the cbuild
changes, the templates and `check-root.sh` without fixing them. Its
findings and what became of them:

- Fixed and turned into checks: the script passed with no `readelf`
  installed, and `apk info` could not fail (pipeline); relative symlinks
  into `/sbin`, `/var/run` and the like were missed; `lib/chimerautils/tiny`
  was not scanned; nothing failed when a program kept Chimera's
  `<paths.h>`; `/etc/shells` was never checked; the root was not
  re-checked after apk ran inside it; `RADICE` was shared with the other
  scripts and its directory deleted as root without a check (now
  `CHECK_ROOT`, and a non-empty directory that is not a test root is
  refused); the `<paths.h>` copy is now also compared with the musl patch
  in `tools/tests/test_paths_h.py`.
- Fixed in cbuild: D-27 also when the highest-priority repository has
  another version, and the newest version by apk's comparison; trigger
  paths normalised; scripts checked for every forbidden directory, not
  only `/usr`; ca-certificates fails if its Makefile leaves anything
  unexpected in `/usr`; base-shells got a trigger without `/usr`.
- Found on the laptop: the package that apk installs inside the root,
  `zstd-progs`, needs `liblz4`, which is not built; the check now uses
  `acl-progs`, whose dependencies are all in the root.
- Known limits, not fixed: a template that adds `-isystem /usr/include`
  or overwrites `C_INCLUDE_PATH` bypasses D-28 (the check script then
  fails on the `<paths.h>` strings, for `PATH` at least); D-27 can give a
  build root newer than the fork's templates (see the decision).

## Built-in paths left

`image/check-root.sh` lists, for information, every file in the root that
still names a forbidden directory. Each one is explained here:

| File | Path | Why it stays |
|------|------|--------------|
| `sd-tmpfiles` | `/var/run/` | it rewrites old `/var/run/` lines to `/run/` |
| `sd-sysusers` | `/usr/bin/nologin`, `/usr/sbin/nologin`, `/usr/bin/false`, `/usr/bin/true` | it only recognises these as "no login" shells in existing entries; it writes `/bin/nologin` |
| `whereis` | `/usr/src` | where it looks for source trees; nothing there in Nonux |
| `look` | `/usr/share/dict/words` | default word list; Nonux has none (`look` takes a file argument) |
| `bzmore` | `PATH="/usr/bin:$PATH"` | a missing directory in front of `PATH`: harmless |
| `savelog` | `PATH=$PATH:/sbin:/bin:/usr/sbin:/usr/bin` | the same, at the end of `PATH` |

Update, 1 January 2027: `whereis`, `look`, `bzmore`, `savelog` and the
shebangs are fixed; the paths that stay, in all packages, are listed in
`tools/path-audit/exceptions.toml` ([`phase-3-audit.md`](phase-3-audit.md)).

## On Vic's laptop

In the cports directory, on the branch of this step:

```
for p in base-files musl zlib-ng-compat zstd ncurses libedit xz bzip2 attr \
    acl libxo libcap openssl4 debianutils sd-tools nonux-libcxx chimerautils \
    base-shells ca-certificates apk-tools; do
    CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/$p || break
done
```

Packages built before this step must be rebuilt (add `-f`): they were
compiled against Chimera's `<paths.h>`. Delete the `llvm23-runtimes` and
`llvm-runtimes` packages of earlier builds from
`packages-nonux/main/x86_64`: `nonux-libcxx` replaces them (D-40). Rebuild
`chimerautils` with `-f`, and `llvm23` and `llvm` too if you use them: they
changed without a new version. If a patch of `apk-tools` or
`ca-certificates` does not apply, the build stops at the patch step: the
header of each patch says what it changes.

Then, from the Nonux directory: `image/check-root.sh`. It should end with
"All good".

## What is left

1. ~~`apk-tools` and `ca-certificates` built and checked on the laptop~~:
   done on 5 December 2026; their patches apply to 3.0.11 and 20261020.
2. The rest of the minimal system in the next steps of phase 2, in the
   order of [`phase-2-plan.md`](phase-2-plan.md): first the kernel and a
   manual QEMU boot, then dinit and our boot services, then more packages.
3. ~~Shebangs and scripts that name `/usr/bin`~~: done in phase 3
   ([`phase-3-audit.md`](phase-3-audit.md)).
