# Phase 2 — More packages: filesystems, udev, RAID and LVM

Fourth step of phase 2 ([`phase-2-plan.md`](phase-2-plan.md)): the rest of
the minimal system, now that the image boots to a login prompt
([`phase-2-services.md`](phase-2-services.md)). Started on 8 December 2026.

**Status:** in progress. Each part is checked by booting the image with
`image/boot-qemu.sh --check` on GitHub (`.github/workflows/boot.yml`).

**Update, 11 December 2026 (D-36):** LVM is no longer in the base image.
`lvm2` stays in the repository as an optional package, and its `lvm`
service moved there (`main/lvm2/files-nonux/lvm`). `fsck` now waits for
whatever is linked in `/etc/dinit.d/storage.d`, where `lvm2` links that
service. The boot check makes its RAID 1 array without LVM. The text
below describes parts 1 to 3 as they were merged, with LVM.

## The parts

Agreed with Vic on 8 December 2026, one at a time:

1. **Filesystems:** `e2fsprogs`, a check of the filesystems before the root
   is made writable, the other filesystems of `/etc/fstab`, swap.
2. **udev** (D-35, taken by Vic): the device manager that `lvm2`, `mdadm`
   and `e2fsprogs` are built against in Chimera, and that loads the
   modules of the devices it finds.
3. **RAID and LVM** (D-20): `mdadm` and `lvm2`, with our own activation
   services.
4. **Leftovers:** modules from `/etc/modules-load.d`, the random seed, the
   clock, machine-id, loopback networking, `/etc/os-release` (it said
   Chimera) and empty passwords. Taken one point at a
   time with Vic, each with its pros and cons:
   - **Kernel modules by name** (Vic, 14 December 2026): two services,
     with `dinit-chimera`'s compiled `kmod` helper and no script.
     `modules-early` loads the modules of the kernel's `modules.devname`
     list, so that `/dev/fuse`, `/dev/net/tun` and `/dev/loop-control`
     exist (fuse, tun and loop are modules in our kernel); `modules` loads
     what `/etc/modules-load.d` lists (flatpak and kio-fuse ship `fuse`,
     slirp4netns `tun`, cdrkit `sg`). Both before `udevd`, which only
     waits for them. The boot check puts `nlmon` in
     `/etc/modules-load.d` and expects it loaded, and expects the three
     device files. A name with no module is skipped silently by the
     helper (upstream's choice).
   - **Random seed** (Vic, 15 December 2026): an `rng` service runs
     `dinit-chimera`'s compiled `seedrng` after `fstab` (a separate
     `/var` is mounted) and `tmpfiles` (`/var/lib` there), and again at
     shutdown; the seed lives in
     `/var/lib/seedrng`. `system` only waits for it: without a seed the
     kernel still has RDRAND and its jitter entropy, ready within about
     a second on x86_64. The boot check plants a seed in the image and
     expects `rng` started, one "Seeding" line in `dinitctl catlog rng`
     and a new seed saved. The checked boots and the RAID setup boot
     then remove the seed saved at start-up, so the boot after one of
     them proves the save at shutdown (the first storage boot does on
     every run). A disk image copied after it
     has booted carries the same saved seed; seedrng mixes in the time
     and fresh kernel randomness before saving.
   - **The clock** (Vic, 15 December 2026): `hwclock` and `swclock`
     services, with `dinit-chimera`'s compiled helpers and no script
     (Chimera's `clock.sh` reads `/etc/hwclock`; the helpers read
     `/etc/adjtime` by themselves). The kernel already sets the time from
     the RTC as UTC (`RTC_HCTOSYS`) and writes it back only under NTP
     (`RTC_SYSTOHC`). `hwclock` handles an RTC in local time and writes
     the RTC at shutdown; `swclock` keeps the time from going back across
     boots with a timestamp in `/var/lib/swclock`. Local time needs time
     zone data, which the image does not have yet: until then it means
     UTC. The review (D-26) found that upstream `swclock` trusts a saved
     RTC offset over its timestamp, so after a flat battery the clock
     stayed years behind, and that the offset, saved before `hwclock`
     wrote the RTC, made the clock gain up to a second at every boot. Two
     patches (proposable upstream) make the newer of the two win and
     ignore a one-second difference, and `hwclock` now stops before
     `swclock`. The boot check puts an offset in `/var/lib/swclock`,
     starts QEMU once with the RTC in 2005 and expects the kernel to have
     set 2005 from it (the root's last mount time), the time brought forward by `swclock`, both
     services started, and the RTC written when `hwclock` is stopped
     (e2fsck takes a time before 2010 as a broken clock and checks no
     time stamps).
   - **machine-id** (Vic, 16 December 2026, D-37): no boot service. The
     first package that reads `/etc/machine-id` makes it when it is
     installed (dbus, in phase 4). The boot check fails if the image has
     the file, before the boots and on each of them.
   - **Loopback** (Vic, 16 December 2026): a `loopback` service with
     `dinit-chimera`'s compiled `lo` helper, which only sets `lo` up; the
     kernel adds 127.0.0.1 and ::1. `system` only waits for it. The boot
     check expects `lo` up with both addresses (the image has no `ping`
     or `ip`: it reads `/sys/class/net/lo/flags`, `/proc/net/fib_trie`
     and `/proc/net/if_inet6`).
   - **os-release** (Vic, 16 December 2026, D-38): base-files names Nonux
     in `/etc/os-release` (`ID=nonux`, `ID_LIKE=chimera`), the login
     banner and `lsb_release`. `os-release` and `chimera-release` (kept
     for cmake's `lib` instead of `lib64`) are real files only in `/etc`,
     with no `/lib` copy and no boot link. The boot check reads `ID`
     from the running system and expects the banner before the login
     prompt.
   - **Empty passwords** (Vic, 21 December 2026): shadow's `login` checked
     `PREVENT_NO_AUTH` against the `x` of `/etc/passwd`, before reading
     `/etc/shadow`, so root with an empty password logged in (still so
     upstream on 18 December 2026). Patch 0004 reads the shadow password
     first. The image check fails on any account with an empty password
     field in `/etc/passwd` or `/etc/shadow`, and one last boot adds a
     second uid 0 account, `toor`, with root's password, runs `passwd -d
     root` and logs out. `login` must show its decoy password prompt
     (it hides that an account has no password; with the bug a shell
     starts at once) and then "Login incorrect"; `toor` then logs in,
     puts root's password back and is removed.

Networking, SSH, logs and cron stay in phase 4 (D-18b).

## Boot order

The services are in [`services/`](../services/README.md):

1. `pseudofs`, `run`: as in step 3.
2. `udevd` (`udevd --daemon`, which returns once its control socket
   listens), `udev-trigger` (`udevadm trigger --action=add --wait-daemon`),
   `udev-settle` (`udevadm settle`).
3. `mdraid`: `mdadm --incremental --run --scan`, which starts the arrays
   that udev could not complete (a disk missing) degraded. Complete arrays
   are assembled by udev itself, through mdadm's rules.
4. `lvm`: `vgchange --sysinit --activate ay`, for the volume groups udev
   did not activate (lvm2's rules activate a group when its last physical
   volume appears).
5. `fsck`: `fsck -A -C -a`, the root first, read-only (exception E-2:
   fsck's exit status is a bit mask). A repaired root reboots first; then
   errors left fail the boot (dinit offers recovery). It waits for 2 to 4 without
   needing them.
6. `root-rw`, then `fstab` (`mount -a`, not network filesystems) and
   `swap` (`dinit-chimera`'s helper).

## The packages

All built with `CBUILD_TARGET_PREFIX=/`.

| Package | Change for Nonux |
|---------|------------------|
| `e2fsprogs` | root prefix `/`; no udev rules, no `e2scrub` (bash, LVM snapshots, systemd or cron), no `e2initrd_helper` (no initramfs); patch: `PATH=/bin` for `badblocks`, no `/usr/bin` pager |
| `udev` | patch: rules, hwdb and drop-ins only from `/etc` and `/run`, `hwdb.bin` only `/etc/udev/hwdb.bin` (D-35); daemon `/lib/udev/udevd`; no initramfs hooks; trigger from `/bin` |
| `libaio` | its Makefile's own `prefix` set to `/` |
| `lvm2` | tools' paths in `/bin`, internal programs in `/lib/lvm2`, rules in `/etc/udev/rules.d`, `modprobe` as `/bin/modprobe`; `dmeventd` service after `system`; the bash scripts and `bash`, `jq`, `nvme-cli`, `ugetopt` in `lvm2-scripts` |
| `mdadm` | `/bin`, `/share/man`; patch: `/bin/readlink` and `/bin/basename` in the rules, no `/usr/bin/systemctl`; monitor service after `system` |
| `linux-nonux` | `CONFIG_BLK_DEV_DM=y`: nothing would load `dm-mod` before lvm opens `/dev/mapper/control` |
| `nonux-services` | the services above; depends on `e2fsprogs`, `udev`, `mdadm`, `kmod` (`lvm2` until D-36) |

cbuild:
- `udev/rules.d` and `udev/hwdb.d` join the package-default directories of
  D-18 (`layout.ETC_DIRS`); files a build system installs under
  `/lib/<directory>` are moved to `/etc/<directory>` right after
  `post_install`, before the subpackages take their files.
- The services of `nonux-services`, which is never installed in the build
  root, count as providers of `svc:` dependencies (for example `system`
  for `dmeventd`).

## The boot check

`image/boot-qemu.sh --check` now makes a disk with five partitions: the
root, `/home`, swap and two partitions for a RAID 1 array, with the first
three in `/etc/fstab`. Besides the step 3 checks it expects, at each boot:
`/home` mounted, swap on, `udevd` running, the `/dev/disk/by-partuuid` link
of the root, and fsck's line for each filesystem. On the first disk type:

1. `/home` damaged in a way `fsck -a` repairs (exit status 1, which the
   fsck script reports as "errors corrected"): the boot goes on and
   `/home` is left clean.
2. From the running system, with Nonux's tools: a RAID 1 array on the two
   partitions (found through udev's `/dev/disk/by-partlabel` links), an
   LVM volume on it, ext4, a line in `/etc/fstab` for `/mnt`. Since D-36:
   ext4 directly on the array, mounted by label (`LABEL=nonux-data`), and
   the check fails if LVM is in the base image.
3. A boot that must assemble the array, activate the volume, check and
   mount it.
4. The same boot with the second RAID partition wiped: `mdraid` must start
   the array degraded (`[U_]`), and the volume must still be mounted.
5. QEMU stopped while the system runs: the root must need recovery (the
   control of step 3).
6. `/home` damaged in a way `fsck -a` must not repair: the boot must stop
   at dinit's prompt, and recovery must ask for root's password.

The later disk types also expect the volume on `/mnt`.

## Adversarial review (D-26)

A separate agent tried to break the change on 9 December 2026, reading the
code and running the scripts and packages it could without a boot. No
blockers. Fixed:

- `udev-trigger` could run before `udevd` listened (`--wait-daemon` makes
  one connection attempt): `udevd` now starts with `--daemon`, as in
  Chimera's early boot, which forks only once the socket listens. The cost
  is that `udevd` is not supervised.
- With the root repaired and errors left elsewhere (status 6) the script
  went to recovery on a stale root: it now reboots first.
- The repairable damage could not tell status 1 from 0: the script prints
  "fsck: errors corrected", which the check expects; `tune2fs` (which
  replays a pending journal) now runs before `debugfs` damages `/home`.
- `CONFIG_MD` is only a menu switch and was checked for nothing; md stays a
  module (`md_mod`, loaded by mdadm). Arrays started by `mdadm -I` are
  `auto-read-only` until written: the check accepts that state.
- cbuild moved udev rules from `/lib` after `post_install`, so a template
  removing a rule by its `/usr` path there failed: the move now runs
  between `install` and `post_install`.
- `mdraid` and `lvm` now need `pseudofs` and `run`; `udev-settle` has a
  time limit above `udevadm settle`'s own 120 seconds; `nonux-services`
  went to pkgrel 1.

Tried without finding a problem: the fsck script for every status under
sh, dash and bash; `pass-cs-fd` with `reboot --use-passed-cfd` before the
control socket exists; dinit's failure prompt; the exit status of `mdadm
--incremental --run --scan` and `vgchange` with nothing to do; the data
offset of the RAID partitions (wiping 1 MiB leaves no stray LVM label);
partition offsets, `dd` and the regular expressions of the check; the
shorter `CONF_PATHS` of udev; the lvm2 configure arguments and
dependencies; the cbuild edge cases (symlinks, nested directories,
conflicts).

## Results

Boot workflow on GitHub, 9 December 2026 (run 48227180731, commit
5d69e08): `boot-qemu.sh --check` all good from virtio, SATA, IDE, NVMe,
USB and SCSI disks. On the first disk fsck repaired a damaged `/home`;
RAID 1 with LVM, made from the running system, was assembled by udev and
mounted on `/mnt` (`[UU]`), and again with one disk wiped (`[U_]`,
degraded); after QEMU was stopped mid-run the next boot replayed the
journals; with `/home` damaged beyond `fsck -a` the boot stopped at
sulogin's prompt. Alpine's GitLab refused the runner in this run, so
`check-root.sh` and the image ran without apk-tools and ca-certificates
(`WITHOUT_APK=1`).

The first runs on GitHub found four problems, all fixed:

- dinit-chimera's post_install still looked for its helpers in
  `lib/dinit.d`, which cbuild now moves to `etc/dinit.d` before
  post_install;
- pagure.io answers libaio's archive link with HTTP 404 and its old
  bytes cannot be rebuilt: the template now names Debian's orig
  tarball, which is `git archive` of the upstream tag;
- kmod was not in the image (no `/bin/modprobe`), so mdadm could not
  load `md_mod`: nonux-services now depends on kmod, and the check
  requires `/bin/modprobe`;
- the recovery control sent a newline after dinit's `e` key, which
  reached sulogin as an empty answer: the check now presses `e` alone
  and fails if sulogin does not wait for the password.

**Vic's laptop, 11 December 2026** (WSL2, Debian 13, packages from main
after cports#10 and -Nonux#28): `boot-qemu.sh --check` all good with
apk-tools in the root, from all six disk types, including RAID 1 (also
degraded), LVM, `/home` and swap.

On the laptop (11 December), the kernel build stopped at an `oldconfig`
question: `DM_INIT (NEW)`, which `BLK_DEV_DM=y` makes visible and
Chimera's config does not answer. On GitHub there is no terminal, so
`oldconfig` had silently taken the default (no). `nonux.config` now
answers it, and the `linux-nonux` template runs Kconfig's
`listnewconfig` before `oldconfig`: the build stops with the list of
options that `nonux.config` must answer instead of asking.

## OpenSSL 4 (14 December 2026)

On 13 December Chimera moved to OpenSSL 4: a new `openssl4` package, and
`ca-certificates` now depends on it. cbuild updates the build root from
Chimera's repository, and `openssl4` conflicts with `openssl3` (both
provide the `openssl` command), so every package that still asked for
`openssl3-devel` stopped building, on `nonux` too. As D-27 takes build
dependencies at Chimera's remote version, Nonux follows: `main/openssl4`
is Chimera's template with the same changes as `openssl3` (prefix from
cbuild, absolute `/lib` libdir, `pkgconf`), and `ca-certificates`,
`chimerautils`, `apk-tools` and `kmod` build against `openssl4-devel`
(pkgrel bumped, no version updates). The image uses `openssl4`;
`openssl3` stayed in the tree, unused, until the sync of 21 December
removed it as Chimera did ([`cports-sync.md`](cports-sync.md)).

## Open points

- libaio's source: pagure.io answers the archive link in the template
  (Chimera's too) with HTTP 404 since 9 December 2026, and its old archive
  bytes cannot be rebuilt. The template now fetches Debian's orig
  tarball, which is exactly `git archive` of the upstream tag (checked on
  GitHub). The change stays local to the fork.

- `udevadm` still has `/usr` strings in systemd code that udev does not
  run (`os-release`, `nologin`, the `/usr` update check); lvm2's rules keep
  a `systemd-run` line behind a test for `/run/systemd/system`; mdadm's
  rules set `SYSTEMD_WANTS`. Left for the path audit of phase 3. Update, 1
  January 2027: lvm2's line is gone; the rest is harmless
  (`phase-3-audit.md`).
- RAID arrays come back as `md127` (`/dev/md/nonux:0`), not as the `md0`
  they were created as: at udev time the host name is not set yet (the
  `hostname` service runs after `root-rw`), so mdadm sees them as foreign.
  Harmless for LVM and for `/etc/fstab` lines by UUID or LV path.
- `lvextend -r` (resize the filesystem too) needs `lvm2-scripts`, which
  is not installed by default (bash). Its scripts still name `/sbin/mdadm`,
  `/usr/bin/mountpoint` and a `PATH` with `/usr` (`blkdeactivate`,
  `fsadm`, `lvresize_fs_helper`, ...): to fix when they are used. Update, 1
  January 2027: fixed (`phase-3-audit.md`).
- `udev-hwdb update --usr` would write `/lib/udev/hwdb.bin`, which the
  patched udev does not read; the trigger uses plain `update`.
- `mdadm --monitor` (the `mdadm` service) is not enabled: it needs a mail
  address or a program to run, and logs to syslog, which comes in phase 4.
