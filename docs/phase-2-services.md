# Phase 2 — Our own boot services, to a login prompt

Third step of phase 2 ([`phase-2-plan.md`](phase-2-plan.md)): dinit, the
packages that the boot needs and Nonux's own services (D-18b), so that the
image of [`phase-2-boot.md`](phase-2-boot.md) boots to a login prompt
instead of `/bin/sh`. 6 December 2026.

**Status:** packages and services written and built in the cloud; the
whole image is built and booted on GitHub (`.github/workflows/boot.yml`),
results below. D-30 (no PAM) is taken; D-31 to D-33 are proposed.

## How the boot goes

1. The kernel mounts the root read-only (`ro` on the command line) and runs
   `/bin/init`, which it looks for by itself: a link to `dinit` (D-31). No
   initramfs (D-22), no init script.
2. dinit reads `/etc/dinit/environment` (`!clear`, `PATH=/bin`) and starts
   the `boot` service from `/etc/dinit.d`, the only directory it reads
   besides `/run/dinit.d` (D-31).
3. Our services ([`services/`](../services/README.md)) bring the system
   up, calling programs directly: `pseudofs` (`/proc`, `/sys`, `/dev`,
   `/dev/pts`, `/dev/shm`, ...), `run` (`/run` tmpfs), `root-rw`,
   `tmpfiles`, `sysctl`, `hostname`. The mounts are done by
   `dinit-chimera`'s `mnt` helper (D-32). The mounts and the writable root
   are required; `tmpfiles`, `sysctl` and `hostname` are only waited for, so
   that a bad configuration line does not take the login prompt away. If a
   required service fails, dinit offers `recovery` (`sulogin`).
4. `boot` waits for what is enabled in `/etc/dinit.d/boot.d`: `getty-tty1`
   by default, `getty-ttyS0` when the administrator enables it (the image
   of `boot-qemu.sh` does).
5. agetty (nyagetty) prints the prompt and runs `/bin/login` (shadow),
   which checks the password against `/etc/shadow` itself: Nonux has no
   PAM (D-30), and login's settings are in `/etc/login.defs`.
6. `poweroff` (dinit's) stops the services, kills what is left and runs
   `/bin/umount -a -r`: the root is left clean.

Shell run at boot: one script of 11 lines, the host name (exception E-1 in
[`services/EXCEPTIONS.md`](../services/EXCEPTIONS.md)). Chimera runs about
790 lines of shell in `dinit-chimera`'s scripts, plus its 81-line `init`.

## The packages

All built with `CBUILD_TARGET_PREFIX=/`; each change applies only to the
Nonux layout, except one backported fix.

| Package | Why | Change for Nonux |
|---------|-----|------------------|
| `dinit` | service manager, PID 1 | in `/bin`; patches: services only from `/etc/dinit.d` and `/run/dinit.d`; `/bin/swapoff` at shutdown |
| `dinit-chimera` | the compiled helpers (`mnt`, `sysctl`, `kmod`, ...) | only the helpers, in `/lib/dinit-chimera`; no services, scripts, trigger or their dependencies; patches: fragments only from `/etc` and `/run`, mount helpers from `/bin`. Upstream's llvm23 include fix backported (both layouts) |
| `kmod` | `libkmod` for the `kmod` helper; `modprobe` for the kernel | patch: `modprobe.d` and `depmod.d` only from `/etc` and `/run`; `depmod.d/search.conf` in `/etc`; no initramfs hook |
| `nyagetty` | agetty | no wrapper scripts and services; patch: `os-release` from `/lib`, `issue` only from `/etc` and `/run` |
| `shadow` | `login`, `passwd`, `chpasswd` | built without PAM (D-30); patches: default `PATH=/bin` (login.defs and the built-in fallbacks), `ENCRYPT_METHOD SHA512` (shadow's default without PAM is DES), and the login.defs keys Chimera removed because PAM did their work (`NOLOGINS_FILE`, `FAIL_DELAY`, `LASTLOG_ENAB`, `MOTD_FILE`, `OBSCURE_CHECKS_ENAB`); trigger with `PATH=/bin` |
| `base-files` | | `securetty` in `/etc`, where shadow's `login` reads it (`CONSOLE`) |
| `util-linux` | `umount -a -r` at shutdown; `mount`, `fsck` later | patch: built-in paths without `/usr`, `/sbin` and `/var/run`; fs helpers searched in `/bin`; `uuidd`'s service and user from `files-nonux`; no `runuser` (it needs PAM) |
| `nonux-services` | our services | new, from `services/` (D-33); owns `/bin/init` |

cbuild: `depmod.d` joins the directories moved from `usr/lib/<dir>` to
`etc/<dir>` (D-18); the lint rejects PAM service files and modules in a
package (D-30); an empty file in
`scripts-nonux/` means "no script in the Nonux layout" (used to drop
`dinit-chimera`'s trigger); and the lint rejects forbidden paths in the
files of `etc/dinit.d`, `etc/sysusers.d` and `etc/tmpfiles.d`, which the
path translation does not touch.

### Problems on the way

- `dinit-chimera` 0.99.25 no longer compiles with the build root's llvm23
  (missing `<cerrno>` and `<cstdlib>`): upstream fixed it after the
  release (`da21507`), backported as `patches/llvm23-includes.patch`, to
  drop at the next version.
- The first version kept PAM, with its files only in `/etc/pam.d`: libpam
  needed two patches, an explicit empty vendor directory and its tests
  skipped. Vic dropped PAM on 6 December (D-30), and those changes went
  with it.
- `util-linux` takes the bash completion directory from the build root's
  `bash-completion.pc` (`/usr/share/...`): overridden through pkgconf's
  `PKG_CONFIG_BASH_COMPLETION_COMPLETIONSDIR`.
- dinit's integration test `pseudo-cycle` times out now and then under
  load (once in the cloud, once on GitHub): the workflow builds a package
  a second time after a failure, and a second failure stops the run.
- On GitHub's Ubuntu 26.04 runners AppArmor confines bwrap, and apk could
  not run the packages' scripts in cbuild's build root ("execve:
  Permission denied"): the workflow unloads AppArmor.

### Sources in the cloud

GitHub archive links and kernel.org are blocked in the cloud; the
templates are unchanged and the sources were made locally:
`git archive | gzip -n` of the tags gives the same checksum as GitHub for
`dinit`, `dinit-chimera` and `nyagetty`; `util-linux`'s tarball comes
byte-identical from Debian's `pristine-tar`. `kmod`'s has no identical
copy: it was built from its git tag with a local checksum, not committed.
GitHub and the laptop download all of them as usual.

## The image and the test: `image/boot-qemu.sh`

Changes from step 2:

- The root has `nonux-services` too, which brings dinit, the helpers,
  agetty, login and `umount`. The script checks that `/bin/init` is a
  link to `dinit`, and that there is no PAM in the root (no PAM package
  in apk's database; no `/etc/pam.d`, `/etc/security`, `/lib/security`,
  `/share/pam`, `unix_chkpwd` or `libpam*`).
- What an installer would do, done and written down by the script: enable
  `getty-ttyS0` (QEMU's console is the serial port) and set root's password
  with the root's own `chpasswd` (`ROOT_PASSWORD`, default `nonux`). The
  script checks that the hash is SHA-512 (`$6$`), so a `login.defs`
  without `ENCRYPT_METHOD` (DES) fails the test.
- The command line has `ro` and no `init=`. `INIT=/bin/sh` gives the boot of
  step 2 back, by hand.
- With `--check`, for each disk type: wait for `login:`, log in as root,
  check from the shell that PID 1 runs `/bin/dinit` (`/proc/1/exe`: its
  name is `init`, the one the kernel ran), the kernel version, no
  `/usr`, the root device, the modules, the root writable (made so by
  `root-rw`), `/run` a tmpfs, the host name `nonux`, `kernel.poweroff_cmd`
  `/bin/poweroff`, `/var/log/wtmp` made by tmpfiles, the `system` service
  started (`dinitctl`) and the user `root`. Then `poweroff`, and after QEMU
  quits, `dumpe2fs` on the image: the root must have no journal to replay
  (`needs_recovery`; an ext4 with a journal says "clean" even while
  mounted). After the first disk, a control boot stops QEMU without a power
  off and expects the check to see a dirty root, so the check is shown to
  be able to fail.

## GitHub: `.github/workflows/boot.yml`

Vic decided on 5 December that long runs go to GitHub. The workflow runs on
pushes and pull requests that touch `cports`, `services/`, `image/` or the
workflow itself:

- `kernel` and `llvm` build `linux-nonux` and `llvm23` + `llvm`; their
  packages are cached under a key made from their templates and cbuild, so
  they are rebuilt only when those change.
- `packages` builds everything else of `check-root.sh`'s list and of this
  step, every time.
- `boot` gathers the three, indexes them (`apk mkndx`) and runs
  `check-root.sh` and `boot-qemu.sh --check`, with KVM.

It is not D-23 (phase 3): that needs a published repository and the
forbidden-path tracer.

## Adversarial review (D-26)

A separate agent tried to break the services, the packages, the script and
the workflow without fixing them; it could not boot (no kernel in the
cloud) and worked on the built packages, chroots and the sources. Findings
and what became of them:

- Fixed and checked: `chpasswd` set no password (above): `-c SHA512`, and
  the script already fails when root has no hash. PID 1's `comm` is
  `init`, never `dinit`: the test reads `/proc/1/exe`. Any failure of
  `tmpfiles`, `sysctl` (one unknown key) or `hostname` left the machine
  with no login prompt and no way in: they are only waited for now, and
  `recovery` and `single` exist (`tools/tests/test_services.py` checks
  both). The host name script took CRLF, comment lines and blank first
  lines literally and failed on an empty file: it now skips them and falls
  back to `nonux`, tested under sh, dash and bash. Chimera's `-dinit`
  subpackages still install with `dinit-chimera`, and `uuidd`'s service
  and user named `/usr/bin`: Nonux copies in `util-linux/files-nonux`, and
  a new cbuild lint rejects forbidden paths in `etc/dinit.d`,
  `sysusers.d` and `tmpfiles.d` (tried: the old `uuidd` file fails the
  build). `pam_nologin` and `pam_faillock` used `/var/run`: a second
  linux-pam patch (gone with PAM, D-30). The clean check could not fail
  ("clean" is shown while mounted): `needs_recovery`, plus the control
  boot. Without `--check` the script went on into the checks after the manual session: it exits.
  Typing into a QEMU that stopped killed the script silently (SIGPIPE): it
  now reports. The workflow cancelled a running build on a new push
  (losing its cache): it queues instead; packages with the same name from
  two jobs now fail the run; the setup script is part of the cache keys.
- Tried without finding a problem: `dinit-check` on the services in a
  chroot; the `starts-rwfs` and `/run` order; `!clear` in the environment
  file; the `mnt` helper's `prepare`, `try` and `root-rw`; login in a
  chroot on a pty with every PAM include and module present (before D-30
  dropped PAM); the paths in
  every built binary; the `dinit-chimera` package's contents and the
  backport against upstream; the empty `scripts-nonux` convention in both
  layouts.
- Left, written down under "Open points": `/usr/etc/skel` and
  `/sbin/nologin` strings in `useradd`, `base-kernel`'s trigger on
  `/usr/lib/depmod.d` (not built for Nonux), and Chimera's moving
  bootstrap repository, which the cache keys cannot see.

Second review, of dropping PAM (D-30), by another agent on the built
packages in a test root:
- Chimera's `login_defs.patch` had removed `NOLOGINS_FILE`, `FAIL_DELAY`,
  `LASTLOG_ENAB`, `MOTD_FILE` and `OBSCURE_CHECKS_ENAB` (PAM did their
  work): without PAM `/etc/nologin` was ignored and `passwd` checked
  nothing. A third shadow patch adds them back.
- `PREVENT_NO_AUTH` misses empty passwords kept in `/etc/shadow`
  (upstream bug): written in D-30 and under "Open points".
- The lint missed `share/pam`, `etc/security` and dangling links, and
  printed a second, contradictory message for `etc/pam.d`: fixed, tried
  on a package that installs `pam.d` and `share/pam`. The boot check now
  asks apk's database too.
- Tried without finding a problem: every hashing program (`chpasswd`,
  `chgpasswd`, `newusers`, `gpasswd`, `passwd`) reads `ENCRYPT_METHOD`
  (`$6$`; DES when the line is commented out, which the boot check
  catches); no package of the image links or depends on libpam; nothing
  needs `runuser`; no `/usr` or `/sbin` path in `login`, `su`, `passwd`,
  `chpasswd`, `sulogin`, `newgrp` (except `sss_cache`, run only if
  present); setuid modes as before.
- Not changed: `shadow` and `util-linux` keep their `pkgrel`, so on the
  laptop they must be rebuilt with `-f` (the boot check fails on an old
  PAM build).

## Results

_Filled in when the first full run ends._

## Open points

- Filesystem check of the root before `root-rw`: needs `e2fsprogs` and
  probably a second exception script (D-18b lists `root-fsck` among the
  real-logic scripts).
- `/etc/fstab` mounts, swap, modules from `/etc/modules-load.d`, udev, the
  clock, the random seed, loopback networking, machine-id: added when a step
  needs them (step 4 brings LVM and RAID).
- `/sbin/reboot` and `/sbin/request-key` in the kernel (see
  `phase-2-boot.md`): still open.
- `/etc/os-release` still says Chimera (base-files).
- `useradd`'s `/usr/etc/skel` and `/sbin/nologin` strings: unused by the
  boot, to fix when those programs matter.
- shadow's `PREVENT_NO_AUTH` does not catch an empty password in
  `/etc/shadow` (upstream bug, D-30): root with an empty password logs in
  on the console. A boot check for empty passwords, or a patch, is still
  to do.

## On Vic's laptop

_Steps to be written with the results._
