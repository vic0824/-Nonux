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
pseudofs ─┬─ run ── root-rw ── tmpfiles ·· hostname ··┐
          └─ sysctl ··································┴─ system ── boot ── getty-tty1
                                                                     └─ (getty-ttyS0)
```

A solid line is `depends-on` (the service needs the other one started), a
dotted one `waits-for` (it waits for the other one to start or fail).
`system` needs the mounts and the writable root; it only waits for
`tmpfiles`, `sysctl` and `hostname`, so that a bad line in `/etc/sysctl.d`
or `/etc/tmpfiles.d` or a bad host name does not take the login prompt
away (dinit reports the failure on the console).

- `pseudofs`: `/proc`, `/sys`, `/dev`, `/dev/pts`, `/dev/shm` and the
  other kernel filesystems, by `/lib/dinit-chimera/mnt prepare`.
- `run`: `/run` as a tmpfs.
- `root-rw`: the root made writable (`mnt root-rw`), with the options of its
  `/etc/fstab` line if there is one. The kernel may mount the root read-only
  (`ro`): a filesystem check will go before this service.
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

Filesystem check of the root, other filesystems from `/etc/fstab`, swap,
modules from `/etc/modules-load.d`, a device manager (udev), the clock,
the random seed, loopback networking, machine-id. Each is added when a
later step needs it.
