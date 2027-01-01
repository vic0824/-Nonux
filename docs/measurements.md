# Measurements: Nonux next to plain Chimera

The numbers behind the README's "lean" claim (D-25, point 5 of
[`phase-3-plan.md`](phase-3-plan.md)). A script takes them, never a person:
`image/measure.sh` installs each system from its published packages, boots
it in QEMU and measures it, and `image/measure/report.py` writes the tables
below and the one in the README from `docs/measurements.json`.

<!-- measurements:begin -->
Measured on 2027-01-01 (packages-20270101-128.1) in QEMU with KVM (2 processors, 1 GiB of memory, AMD EPYC 7763 64-Core Processor); median of 5 boots, lowest and highest in brackets.

| | Nonux | Chimera, minimal | Chimera, default install |
|---|---:|---:|---:|
| Packages installed | 50 | 191 | 504 |
| Disk space | 238 MiB | 381 MiB | 1,414 MiB |
| Time from kernel to login | 2.7 s (2.7–2.8) | 3.5 s (3.5–3.5) | 3.6 s (3.5–3.6) |
| Memory in use when idle | 226 MiB (224–229) | 246 MiB (236–264) | 272 MiB (260–274) |
| Lines of shell run at boot | 28 | 2,822 | 2,816 |

In more detail:

| | Nonux | Chimera, minimal | Chimera, default install |
|---|---:|---:|---:|
| Kernel and its modules | 187 MiB | 208 MiB | 208 MiB |
| Initramfs | none | 50 MiB | 61 MiB |
| Firmware | none | none | 590 MiB |
| Everything else on disk | 51 MiB | 123 MiB | 554 MiB |
| Kernel, until it starts the first program | 0.8 s (0.8–0.8) | 0.6 s (0.6–0.6) | 0.6 s (0.6–0.6) |
| Shell files read at boot | 2 | 63 | 61 |
| Lines of shell in the initramfs | 0 | 1,204 | 1,204 |
| Kernel version | 6.18.68-1-nonux | 6.18.68-0-generic | 6.18.68-0-generic |
<!-- measurements:end -->

## What is compared

| System | Packages |
|--------|----------|
| Nonux | the image of `image/boot-qemu.sh`: `base-files`, `base-shells`, `musl`, `chimerautils`, `linux-nonux`, `nonux-services`, `apk-tools` |
| Chimera, minimal | `base-minimal`, `base-full-kernel` and `linux-lts`: what Chimera's own minimal live image contains (`mklive-image.sh -b minimal`, with the LTS kernel) |
| Chimera, default install | `base-full` and `linux-lts`: what [the installation guide](https://chimera-linux.org/docs/installation/install) installs |

Chimera is measured as its users get it (decided by Vic, 21 December 2026):
its own kernel, initramfs, services and recommended packages. Our kernel is
Chimera's with almost the same configuration (`phase-2-boot.md`).

**The systems do not do the same things.** Read the numbers with this in
mind:

- Nonux has no network configuration, SSH or logs yet (phase 4), no PAM and
  no manual pages. Chimera's default install has them all, and also
  firmware for real hardware, NetworkManager and sound. Much of the
  distance between the two in packages and disk space is work Nonux has not
  done yet, not a saving.
- Most of those programs are installed but not turned on: SSH, the logs and
  NetworkManager do not run until the user enables them, so they do not
  weigh on the boot time, the memory and the shell of Chimera. Of the
  services that the minimal one lacks, the default install runs the clock
  synchronization (chrony), D-Bus, elogind and polkit.
- Chimera, minimal is the closer comparison. It still has tools that Nonux
  leaves out: btrfs, XFS and F2FS tools, manual pages, locales, network
  tools, PAM and a session manager. Nonux has software RAID, which it does
  not.
- Part of the difference in boot time and disk space is the initramfs,
  which Nonux does without (D-22). That works on the disks whose drivers are
  built into our kernel; Chimera's initramfs also covers the others.

## What each number means

- **Packages installed**: what `apk info` lists.
- **Disk space**: the space the installed files take on disk, measured
  before the first boot, with the kernel, its modules and the initramfs. No
  bootloader in any of them.
- **Time from kernel to login**: from the moment the kernel's clock starts
  to the first `login:` on the serial console. Firmware and bootloader are
  not in it. The kernel's own share is the time until it starts the first
  program, which in Chimera is the initramfs.
- **Memory in use when idle**: the machine's 1 GiB less `MemAvailable`, 30
  seconds after root logged in. It includes what the kernel reserves for
  itself, which the usual "used" figure hides.
- **Lines of shell run at boot**: the lines, without blanks and comments, of
  every shell file that was executed or sourced from the start of the first
  program to 10 seconds after the login prompt, in the initramfs too. Each file counts once,
  and as a whole, even if only part of it ran. The kernel's own trace says
  which files: nothing is taken from a list written by hand, and a file that
  the script cannot classify stops the run. Commands given to `sh -c` are in
  no file and do not count. In Chimera about a third of the lines are
  `setupcon`, one long script that sets up the keyboard and the console font
  and of which only a part runs. Without a network chrony waits for the time
  for minutes, so two short scripts of the default install (6 lines) start
  after the count ends.

Each system boots once to settle in (the first boot makes seeds and caches) and once with the trace on, which would slow down a timed boot. Then
all the systems boot in turn, so that a slow moment of the machine does not
fall on one of them alone.

## How precise they are

Packages, disk space and lines of shell do not change from run to run. Time and memory are not:
GitHub's runners are shared machines with different processors, and QEMU is
not a PC. Compare the columns of one run with each other, not the times of
two runs, and do not read them as the times of a real computer.

## When they change

`.github/workflows/measure.yml` measures after each green Boot on `main`,
and when started by hand. It opens a pull request only when a number has
left its range: for Nonux any change in the packages or the lines of shell,
2% in disk space, 10% in memory, 30% in time; for Chimera, whose packages
change every day, 10% in the first three, 20% in memory, 30% in time. If a
later run is back in the range, it closes the pull request. GitHub starts no
CI for a pull request that a workflow opened: closing and reopening it does.

By hand, on a machine with KVM:

```
image/measure.sh                      # all three, about 15 minutes
image/measure.sh -n 3 nonux           # only Nonux, three boots
LOCAL=1 image/measure.sh nonux        # the packages just built in cports
image/measure/report.py ~/.cache/nonux/measure/results.json --print
```
