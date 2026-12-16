# Nonux boot services

Nonux's own dinit services, from the kernel to a login prompt (D-18b). They
are packaged by `cports/main/nonux-services`, whose `files` directory is a
link to this one, and installed as:

| Here | Installed as |
|------|--------------|
| `dinit.d/*` | `/etc/dinit.d/*` |
| `dinit/environment` | `/etc/dinit/environment` |
| `sysctl.d/*` | `/etc/sysctl.d/*` |
| `tmpfiles.d/nonux-services.conf` | `/etc/tmpfiles.d/nonux-services.conf` |
| `lib/*` | `/lib/nonux-services/*` |

The package also makes `/bin/init` a link to `dinit`, which the kernel runs
by itself (D-31).

## Boot order

```
pseudofs ─┬─ modules-early ·· modules ·· udevd, sysctl   (modules needs run; udevd waits for both)
          ├─ run ─┬─ udevd ── udev-trigger ── udev-settle ·· mdraid ·· storage.d
          │       │  (fsck waits for udev-settle, mdraid and storage.d)
          │       └────────────────────────── fsck ── root-rw ─┬─ fstab ─────────────────┬─ system ── boot ── getty-tty1
          │                                                    │    ├─ swap ·············┤                 └─ (getty-ttyS0)
          │                                                    │    ├─ rng ··············┤
          │                                                    │    └─ swclock ··········┤   (swclock waits for tmpfiles; hwclock for swclock)
          │                                                    └─ tmpfiles ·· hostname ··┤
          ├─ loopback ···································································┤
          ├─ hwclock ····································································┤
          └─ sysctl ·····································································┘
```

A solid line is `depends-on` (the service needs the other one started), a
dotted one `waits-for` (it waits for the other one to start or fail).
`system` needs the mounts, the writable root and the filesystems of
`/etc/fstab`; it only waits for `swap`, `tmpfiles`, `sysctl`,
`hostname`, `rng`, `hwclock`, `swclock` and `loopback`, so that a bad
swap line, a bad line in `/etc/sysctl.d` or `/etc/tmpfiles.d`, a bad host
name, a lost seed, a missing hardware clock or no `lo` does not take the
login prompt away (dinit reports the failure on the console).

- `pseudofs`: `/proc`, `/sys`, `/dev`, `/dev/pts`, `/dev/shm` and the
  other kernel filesystems, by `/lib/dinit-chimera/mnt prepare`.
- `run`: `/run` as a tmpfs.
- `modules-early` and `modules`: kernel modules loaded by name, with
  `dinit-chimera`'s compiled `kmod` helper (D-32). `modules-early` loads
  the modules behind device files that exist only once their module is
  loaded (`/dev/fuse`, `/dev/net/tun`, `/dev/loop-control`; the kernel's
  `modules.devname`); `modules` loads those listed in
  `/etc/modules-load.d` (and `/run/modules-load.d`). `udevd` only waits
  for them, so a module that fails to load does not stop the boot;
  `sysctl` waits for `modules`, whose modules may add settings. The
  helper reads only regular files there (a link is skipped).
- `udevd`: udev's daemon (`/lib/udev/udevd --daemon`), with the rules of
  `/etc/udev/rules.d` (D-35): device links and permissions, and kernel
  modules for the devices found. `--daemon` returns only once its control
  socket listens, so nothing talks to it too early; it is not supervised.
- `udev-trigger` and `udev-settle`: the devices that were there before
  `udevd` started are replayed to it (`udevadm trigger --wait-daemon`),
  and the boot waits until it has handled them (`udevadm settle`).
- `mdraid`: once udev has settled, the RAID arrays still missing a disk
  are started degraded (`mdadm --incremental --run --scan`); complete
  arrays are assembled by udev itself, through mdadm's rules (D-20).
- `storage.d`: a directory, not a service. Optional storage layers link
  their service here, and `fsck` waits for each one. The base image has
  none. `lvm2`, which is optional (D-36), installs its `lvm` service
  there; that service activates the volume groups not yet activated by
  udev, after `mdraid`.
- `fsck`: the filesystems of `/etc/fstab` checked with `fsck -A -a`, in
  the order of their pass numbers, the root first while it is still
  read-only; a filesystem with pass number 0, or not in `/etc/fstab`, is
  not checked (exception E-2). Errors that `fsck -a` may not repair fail
  the boot, so dinit offers `recovery`; a repaired root reboots the
  machine first. No time limit; ^C on the console skips the check. It waits for
  `udev-settle`, `mdraid` and what is in `storage.d`, without needing them: a failing udev
  does not stop the boot, a filesystem it was needed for does.
- `root-rw`: the root made writable (`mnt root-rw`), after `fsck`, with the
  options of its `/etc/fstab` line if there is one. The kernel mounts the
  root read-only (`ro`).
- `fstab`: the other filesystems of `/etc/fstab` mounted with `mount -a`,
  except network ones (unmounted by dinit's `umount -a -r` at shutdown).
- `swap`: the swap devices of `/etc/fstab` turned on, by `dinit-chimera`'s
  `swap` helper (dinit runs `swapoff -a` at shutdown).
- `rng`: the kernel's random pool fed with the seed saved by the last
  boot or shutdown, and a new seed saved, in `/var/lib/seedrng`, by
  `dinit-chimera`'s compiled `seedrng` (D-32). After `fstab`, so that a
  separate `/var` is mounted, and after `tmpfiles`, which makes
  `/var/lib` there; it runs again at shutdown, before the unmounts. Its
  messages are in `dinitctl catlog rng`; the console shows only that it
  failed.
- `hwclock` and `swclock`: the clock, by `dinit-chimera`'s compiled
  helpers (D-32). The kernel sets the time from the hardware clock (RTC)
  at boot, as UTC. `hwclock` tells the kernel the time zone, corrects the
  time if `/etc/adjtime` says `LOCAL` (an RTC kept in local time, as
  Windows keeps it), and writes the time back to the RTC at shutdown.
  `swclock` saves a timestamp in `/var/lib/swclock` at shutdown and, at
  boot, moves the time forward to it if the clock is behind (a flat
  battery, no RTC); it runs after `fstab` and `tmpfiles`. `hwclock` waits
  for `swclock`, so at shutdown it writes the RTC first and `swclock`
  saves no stale RTC offset. Two patches of ours fix upstream `swclock`:
  a newer timestamp wins over the RTC plus a saved offset, and a
  one-second difference is not saved as an offset.
- `loopback`: the `lo` interface up, by `dinit-chimera`'s compiled `lo`
  helper (D-32); the kernel gives it 127.0.0.1 and ::1, which
  `/etc/hosts` (base-files) names `localhost`.
- `tmpfiles`: `sd-tmpfiles --create --remove --boot`.
- `sysctl`: `/etc/sysctl.d`, including `kernel.poweroff_cmd = /bin/poweroff`.
- `hostname`: the host name from `/etc/hostname` (exception E-1).
- `boot`: waits for the services enabled in `/etc/dinit.d/boot.d`.
  `getty-tty1` is enabled by the package; `getty-ttyS0` is not.
- `recovery` and `single`: `sulogin` on the console. dinit offers
  `recovery` when the boot fails; the kernel option `single` starts
  `single` instead of `boot`.

At shutdown dinit stops the services, kills the remaining processes and
runs `/bin/umount -a -r` (util-linux), which leaves the root read-only and
clean.

## Not here yet

`/etc/machine-id` is not made at boot: the first package that needs it
makes it (D-37). Networking beyond loopback comes in phase 4.
