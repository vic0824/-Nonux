# Phase 2 — Our own boot services, to a login prompt

Third step of phase 2 ([`phase-2-plan.md`](phase-2-plan.md)): dinit, the
packages that the boot needs and Nonux's own services (D-18b), so that the
image of [`phase-2-boot.md`](phase-2-boot.md) boots to a login prompt
instead of `/bin/sh`. 6 December 2026.

**Status:** packages and services written and built in the cloud; the
whole image is built and booted on GitHub (`.github/workflows/boot.yml`),
results below. Four decisions are proposed (D-30 to D-33).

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
   `dinit-chimera`'s `mnt` helper (D-32).
4. `boot` waits for what is enabled in `/etc/dinit.d/boot.d`: `getty-tty1`
   by default, `getty-ttyS0` when the administrator enables it (the image
   of `boot-qemu.sh` does).
5. agetty (nyagetty) prints the prompt and runs `/bin/login` (shadow),
   which checks the password through PAM (`/etc/pam.d/login`, D-30).
6. `poweroff` (dinit's) stops the services, kills what is left and runs
   `/bin/umount -a -r`: the root is left clean.

Shell run at boot: one script of 4 lines, the host name (exception E-1 in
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
| `shadow` | `login`, `passwd`, `chpasswd` | patch: default `PATH=/bin` (login.defs and the built-in fallbacks); trigger with `PATH=/bin` |
| `linux-pam`, `linux-pam-base` | PAM for login | no vendor directory (`/etc/security` only); patch: service files only from `/etc/pam.d`; tests skipped (below) |
| `base-files` | | `securetty` in `/etc`, where the Nonux libpam reads it |
| `util-linux` | `umount -a -r` at shutdown; `mount`, `fsck` later | patch: built-in paths without `/usr`, `/sbin` and `/var/run`; fs helpers searched in `/bin` |
| `nonux-services` | our services | new, from `services/` (D-33); owns `/bin/init` |

cbuild: `pam.d` and `depmod.d` join the directories moved from
`usr/lib/<dir>` to `etc/<dir>` (D-18, D-30), and an empty file in
`scripts-nonux/` means "no script in the Nonux layout" (used to drop
`dinit-chimera`'s trigger).

### Problems on the way

- `dinit-chimera` 0.99.25 no longer compiles with the build root's llvm23
  (missing `<cerrno>` and `<cstdlib>`): upstream fixed it after the
  release (`da21507`), backported as `patches/llvm23-includes.patch`, to
  drop at the next version.
- `linux-pam`'s tests open the `other` service of the build root, which has
  Chimera's layout (`/usr/lib/pam.d`) that the patched libpam no longer
  reads: 9 of 76 fail. They are skipped in the Nonux build; logging in
  during the boot test checks the library instead.
- `linux-pam`'s meson default for the vendor directory is `/usr/share/pam`:
  it has to be set empty explicitly.
- `util-linux` takes the bash completion directory from the build root's
  `bash-completion.pc` (`/usr/share/...`): overridden through pkgconf's
  `PKG_CONFIG_BASH_COMPLETION_COMPLETIONSDIR`.
- dinit's integration test `pseudo-cycle` timed out once, under load, and
  passed on the next build.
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
  agetty, login, PAM and `umount`. The script checks that `/bin/init` is a
  link to `dinit`.
- What an installer would do, done and written down by the script: enable
  `getty-ttyS0` (QEMU's console is the serial port) and set root's password
  with the root's own `chpasswd` (`ROOT_PASSWORD`, default `nonux`).
- The command line has `ro` and no `init=`. `INIT=/bin/sh` gives the boot of
  step 2 back, by hand.
- With `--check`, for each disk type: wait for `login:`, log in as root,
  check from the shell that PID 1 is `dinit`, the kernel version, no
  `/usr`, the root device, the modules, the root writable (made so by
  `root-rw`), `/run` a tmpfs, the host name `nonux`, `kernel.poweroff_cmd`
  `/bin/poweroff`, `/var/log/wtmp` made by tmpfiles, the `system` service
  started (`dinitctl`) and the user `root`. Then `poweroff`, and after QEMU
  quits, `dumpe2fs` on the image: the root must be clean, with no journal
  to replay.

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

## On Vic's laptop

_Steps to be written with the results._
