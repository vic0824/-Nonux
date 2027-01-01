# Phase 3 — Plan: prove there is no `/usr`, automatically

Status: **decided**, 21 December 2026. Each point was proposed and decided
by Vic one at a time; the decisions are written under each point.

Phase 2 ended on 21 December 2026: the image boots to a login on six disk
types with our own services, checked by hand on Vic's laptop and by
`.github/workflows/boot.yml` on GitHub. What it does not yet prove is that
nothing on the system *looks for* `/usr` and the other forbidden paths: a
missing `/usr` only gives `ENOENT`, which most programs ignore. Phase 3 is
the phase that makes this visible and keeps it visible.

## What phase 3 inherits

From the project plan and the decisions already taken:

- **Path audit** (project plan, phase 3; `phase-0-closure.md`): an audit of
  the built packages that tells three cases apart: functional `/usr` paths
  in the sources, build-environment leftovers in debug symbols, and mentions
  in documentation and comments. Tools foreseen in `CLAUDE.md`:
  `tools/path-audit/` and `tools/shebang-fix/`.
- **D-23** (taken, phase 3): QEMU boot test in CI, from a published package
  repository, first to a login prompt, then with a tracer that fails on any
  access to a forbidden path.
- **D-25** (taken, phase 3): image size, package count, kernel-to-login
  time, idle RAM and lines of shell run at boot, measured by a script on the
  D-23 run, next to a plain Chimera image measured the same way.
- **Build root without `/usr`** ("Build root without Nonux packages", D-28,
  `phase-1-deps.md`, `phase-1-llvm.md`): until phase 3 the build root is
  Chimera's. When it has Nonux's layout, cbuild can install Nonux packages
  as build dependencies again, the `<paths.h>` workaround (D-28) and the
  `CMAKE_PREFIX_PATH=<sysroot>/usr/lib/llvm<N>` line in `cmake.py` go away,
  and pkgconf is configured with `/lib` and `/include` as system directories.

Leftovers that phase 2 explicitly handed to the audit:

| Where | What | Source |
|-------|------|--------|
| `udevadm` | `/usr` strings in systemd code udev does not run | D-35, `phase-2-packages.md` |
| lvm2, mdadm udev rules | `systemd-run`, `SYSTEMD_WANTS` | `phase-2-packages.md` |
| `lvm2-scripts` | `/sbin/mdadm`, `/usr/bin/mountpoint`, `PATH` with `/usr` | `phase-2-packages.md` |
| `bzmore`, `savelog` | `/usr` in `PATH` | `phase-2-root.md` |
| shebangs | `#!/usr/bin/...` in packaged scripts | `phase-2-root.md` |
| `useradd` | `/usr/etc/skel`, `/sbin/nologin` | `phase-2-services.md` |
| kernel | `/sbin/reboot`, `/sbin/request-key` | `phase-2-boot.md` |

Out of scope, as before: networking, SSH, logs, cron, the firewall and the
UKI (D-16) are phase 4; configuration conventions are phase 5.

## Proposed steps

Each step ends with the Boot workflow green on GitHub. Long runs stay on
GitHub (decided 5 December 2026).

### Point 1 — Sync the fork with Chimera first

The fork is still at upstream `f4aac13` (26 November 2026). On 21 December
Chimera's `master` is 666 commits ahead; the fork carries 69 commits of its
own on top. Twice already Chimera's moving repository broke our builds
without any change of ours (pkgconf 3, OpenSSL 4): D-27 papers over it,
but every week adds drift.

**Proposal:** a first full sync as step 1, in its own PRs, before any other
phase 3 work, written up as a repeatable procedure
(`docs/cports-sync.md`) that records how many of our commits conflicted.

- Pros: phase 3 then audits the packages Chimera actually ships today; the
  sync cost (risk R-8) is measured for the first time instead of guessed;
  the later steps (build root, audit) would otherwise multiply the drift.
- Cons: the kernel and LLVM caches are rebuilt (about 4 h each on GitHub);
  a sync can bring back `/usr` paths that the tracer of point 3 is not yet
  there to catch (the Boot workflow and the check scripts still are).
- Alternative: sync at the end of phase 3, with the tracer already in
  place to catch regressions.

**Decision (Vic, 21 December 2026): sync first.** The sync is step 1 of
phase 3, in its own PRs, with `docs/cports-sync.md`.

**Result:** [`cports-sync.md`](cports-sync.md), sync of 21 December 2026.

### Point 2 — Publish a package repository, boot from it in CI

D-23 assumed CI could not build the image. Since phase 2 it can:
`boot.yml` builds every package on GitHub, with the kernel cached (LLVM too, until D-40).
The open question is whether a *published* repository is still worth it.

**Proposal:** `boot.yml` on `main` signs the packages with a key kept as an
Actions secret and publishes them as a GitHub Release (`packages-latest`)
of this repository; the public key goes into `base-files`. A new workflow
boots the image from that repository for changes that do not touch
`cports` (services, image scripts, tracer), in minutes instead of a full
package build.

- Pros: quick boot checks for most PRs; a fixed set of packages for the
  measurements of point 5; anyone can try Nonux without building it.
- Cons: a signing key to keep safe and rotate; Release assets are not an
  apk repository layout out of the box (index and file names must match
  what apk expects); a published repository invites users before the
  system is ready.
- Alternative: keep building everything in `boot.yml` and skip publishing;
  D-23 is then rewritten to say so.

**Decision (Vic, 21 December 2026): publish from `main`.** Signed
packages as a GitHub Release, key as an Actions secret; PRs that do not
touch `cports` boot from it.

**Result:** [`phase-3-repository.md`](phase-3-repository.md); a new release
for each build instead of a single `packages-latest` (D-41).

### Point 3 — The forbidden-path tracer (D-23, second half)

The boot check fails today only if something visibly breaks. The tracer
must log every lookup of `/usr`, `/sbin`, `/lib64`, `/libexec`, `/opt`,
`/var/run`, ... during boot, login and a set of smoke commands, and the
check fails on any entry not on a short, reasoned allow-list.

Options:

- **(A) Kernel tracing, no user-space tool.** Enable syscall tracepoints in
  `linux-nonux` and, during the check only, filter the path-taking
  syscalls (`openat`, `execve`, `stat` family, `access`, `readlink`, ...)
  on their file name with tracefs (`filename.ustring ~ "/usr*"`). The check
  reads the trace buffer before poweroff. Recommended.
  - Pros: sees everything, static binaries and the kernel's own helpers
    included; no new package; the real kernel, not a test one.
  - Cons: a few tracing options added to the kernel (as in Chimera's
    kernel); relative paths and `*at` lookups from an open directory need
    care; one kernel rebuild.
- **(B) `LD_PRELOAD` shim** wrapping libc's path functions.
  - Pros: no kernel change; simple C.
  - Cons: misses static binaries, the kernel and anything that calls
    syscalls directly; dinit (PID 1) cannot be preloaded.
- **(C) bpftrace / eBPF.**
  - Pros: flexible.
  - Cons: LLVM-sized dependencies to port without `/usr`; much more to
    maintain than the thing it checks.

**Decision (Vic, 21 December 2026): (A), kernel tracing with tracefs.**
Chimera's x86_64 configuration, which `nonux.config` extends, already has
`FTRACE_SYSCALLS` and `KPROBE_EVENTS`; whether `linux-nonux` needs a change
is checked when the tracer is built.

**Result:** [`phase-3-tracer.md`](phase-3-tracer.md); no kernel change was
needed. The probes are on the kernel's directory lookup instead of the system
calls, which also covers relative paths and symlinks.

### Point 4 — Path audit and fixes

**Proposal:** `tools/path-audit/` reads built `.apk` files (ELF strings,
scripts, configuration, `.pc` and CMake files) and sorts each forbidden
path into the three cases of `phase-0-closure.md`, plus "listed
exception", with `hier.toml` as the source of what is forbidden. It runs
in CI on every package `boot.yml` builds and fails on a new functional
path. `tools/shebang-fix/` becomes a cbuild destdir hook (next to
`100_rewrite_python_shebang.py`) that rewrites `#!/usr/bin/X` and
`#!/usr/bin/env X` to `/bin`. Then the leftovers in the table above are
fixed, one patch per problem; the kernel's `/sbin/reboot` and
`/sbin/request-key` get either a patch or a recorded "unsupported".

- Pros: catches what the tracer cannot, because it is never run at boot
  (scripts, rarely used programs); gives the "functional vs harmless"
  numbers the README can quote.
- Cons: ELF strings are noisy (debug paths, messages); the first allow-list
  will be long, and every entry needs a reason.
**Decision (Vic, 21 December 2026): fix what runs, list the rest.** Every
path the tracer or a smoke command hits is fixed, with the shebangs and the
phase 2 leftovers above; any other functional path in the image goes on the
audit's list with a reason, and CI fails on a new one.

**Result:** [`phase-3-audit.md`](phase-3-audit.md).

### Point 5 — Measurements against plain Chimera (D-25)

**Proposal:** `image/measure.sh` boots the image in QEMU with KVM, takes the
numbers of D-25 (kernel-to-login from the console timestamps, idle RAM
from `/proc/meminfo` after a fixed wait, image and package sizes from apk,
lines of shell from the services that run a script), runs five times and
keeps min/median/max. The same script builds a plain Chimera root with the
same functions (Chimera's packages and services, its own `linux-lts` with
its initramfs) from `repo.chimera-linux.org` and measures it the same way.
The result goes into `docs/measurements.md` through a PR that the workflow
opens, linked from the README.

- Pros: backs the README's "lean" claim with numbers; a sync that grows the
  image or adds a boot script moves a number.
- Cons: GitHub runners are noisy (ranges, not milliseconds); "the same
  functions" in Chimera is a judgement that must be written down; a bot PR
  per run is noise, so only when a number leaves its range.
**Decision (Vic, 21 December 2026): Chimera as users get it**, with its own
kernel, initramfs and services; the initramfs Nonux drops (D-22) is part
of the difference being measured.

**Result:** [`measurements.md`](measurements.md). Chimera is measured twice:
as its installation guide installs it, and with the packages of its own
minimal live image, which is closer to what Nonux does today.

### Point 6 — A build root without `/usr`

**Proposal:** cbuild's `bootstrap` command, with `CBUILD_TARGET_PREFIX=/`,
builds a build root from Nonux packages (`base-cbuild` and what the image's
packages need to build: about a hundred packages, Python, Perl, CMake and
Meson among them). Then the "build root never installs Nonux packages"
rule, D-28's `<paths.h>` copy, the `/usr/lib/llvm<N>` line in `cmake.py`
and D-27's fallback to Chimera's versions go away, and pkgconf gets `/lib`
and `/include` as system directories.

- Pros: Nonux builds itself; build tools are checked too, not only what is
  installed; ends three workarounds that each needed a decision.
- Cons: by far the largest step: every build tool needs a `/usr`-free
  build, the bootstrap takes many hours on GitHub, and each sync with
  Chimera then touches more packages.
- Alternative: move it to its own phase after phase 4, and close phase 3
  with points 1–5 (the image is fully audited and measured, while built by
  Chimera's tools).

**Decision (Vic, 21 December 2026): its own phase, after phase 4.** Phase 3
closes with points 1–5. Until then the build root stays Chimera's, and the
rule "build root without Nonux packages", D-27 and D-28 stay as they are.
Nothing the build root contains is installed on Nonux.

## Done when

- The Boot workflow fails when anything in the boot, the login or the smoke
  commands touches a forbidden path not on the allow-list (D-23).
- The path audit runs in CI on every built package and the functional paths
  it finds are fixed or listed with a reason.
- `docs/measurements.md` has Nonux's and Chimera's numbers, produced by a
  script (D-25).
- The fork is synced with Chimera and `docs/cports-sync.md` describes how
  (point 1).
- Signed packages are published from `main`, and PRs that do not touch
  `cports` boot from them (point 2).

## Order

1 → 2 → 3 → 4 → 5; point 6 is its own phase after phase 4. Point 3 before
point 4 because the tracer shows which audit findings are real; point 5
after both, so the numbers are of an audited image.
