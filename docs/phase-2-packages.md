# Phase 2 — More packages: filesystems, udev, RAID and LVM

Fourth step of phase 2 ([`phase-2-plan.md`](phase-2-plan.md)): the rest of
the minimal system, now that the image boots to a login prompt
([`phase-2-services.md`](phase-2-services.md)). Started on 8 December 2026.

**Status:** in progress. Each part is checked by booting the image with
`image/boot-qemu.sh --check` on GitHub (`.github/workflows/boot.yml`).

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
   clock, machine-id, loopback networking, `/etc/os-release` (it still
   says Chimera) and a check for empty passwords.

Networking, SSH, logs and cron stay in phase 4 (D-18b).

## Boot order

The services are in [`services/`](../services/README.md):

1. `pseudofs`, `run`: as in step 3.
2. `udevd` (supervised), `udev-trigger` (`udevadm trigger --action=add
   --wait-daemon`), `udev-settle` (`udevadm settle`).
3. `mdraid`: `mdadm --incremental --run --scan`, which starts the arrays
   that udev could not complete (a disk missing) degraded. Complete arrays
   are assembled by udev itself, through mdadm's rules.
4. `lvm`: `vgchange --sysinit --activate ay`, for the volume groups udev
   did not activate (lvm2's rules activate a group when its last physical
   volume appears).
5. `fsck`: `fsck -A -C -a`, the root first, read-only (exception E-2:
   fsck's exit status is a bit mask). Errors left fail the boot (dinit
   offers recovery); a repaired root reboots. It waits for 2 to 4 without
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
| `nonux-services` | the services above; depends on `e2fsprogs`, `udev`, `lvm2`, `mdadm` |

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

1. `/home` damaged in a way `fsck -a` repairs: the boot goes on and `/home`
   is left clean.
2. From the running system, with Nonux's tools: a RAID 1 array on the two
   partitions (found through udev's `/dev/disk/by-partlabel` links), an
   LVM volume on it, ext4, a line in `/etc/fstab` for `/mnt`.
3. A boot that must assemble the array, activate the volume, check and
   mount it.
4. The same boot with the second RAID partition wiped: `mdraid` must start
   the array degraded (`[U_]`), and the volume must still be mounted.
5. QEMU stopped while the system runs: the root must need recovery (the
   control of step 3).
6. `/home` damaged in a way `fsck -a` must not repair: the boot must stop
   at dinit's prompt, and recovery must ask for root's password.

The later disk types also expect the volume on `/mnt`.

## Results

To be filled in.

## Open points

- `udevadm` still has `/usr` strings in systemd code that udev does not
  run (`os-release`, `nologin`, the `/usr` update check); lvm2's rules keep
  a `systemd-run` line behind a test for `/run/systemd/system`; mdadm's
  rules set `SYSTEMD_WANTS`. Left for the path audit of phase 3.
- `mdadm --monitor` (the `mdadm` service) is not enabled: it needs a mail
  address or a program to run, and logs to syslog, which comes in phase 4.
