# Phase 4 — Plan: a system you can run and administer

Status: **proposed**, 2 January 2027. Nothing here is decided. Vic decides
each point one at a time; the decision is then written under the point, and
no point is started before it has one.

Phase 3 ended on 2 January 2027: the image is audited, traced, measured and
published as signed packages. It still boots only in QEMU, which hands it
the kernel, and it has no network, no logs and no way in except the
console. Phase 4 makes it a system that starts by itself on a real PC, can
be reached and updated over the network, and keeps its logs.

## What phase 4 inherits

| From | What | Point |
|------|------|-------|
| D-16, D-22 | The UKI, with no initramfs; how the microcode is loaded | 1, 2 |
| D-21 | Booting an older kernel is the way back from a bad one | 3, 4 |
| D-29 | An upgrade must not remove the running kernel or the last one that booted, still without install scripts | 4 |
| D-12 | `apk.log` moves to `/var/log/apk/` | 5 |
| `phase-0-closure.md` | Network, firewall, logs, scheduler (devices are done: D-35) | 5, 6, 7, 9 |
| D-30 | OpenSSH and doas are built without PAM | 8 |
| D-37 | The first package that needs `/etc/machine-id` makes it | 6 |
| D-41 | No default package repository in the image until there is a network | 10 |
| D-33 | `nonux-services` from a tarball at a tag | 11 |
| D-34 | Graphical desktop without PAM | 12 |

The rules that weigh on every point: programs are called directly and a
shell script is an exception with a reason (A-1, D-18b); configuration and
services only in `/etc` (D-18); no PAM (D-30).

**Out of scope.** An installer: phase 4 ends with a disk image that can be
written to a USB stick or a disk; how to install next to another system is
needed before phase 7 (real use). Secure Boot. The build root without
`/usr`, which is its own phase right after this one (`phase-3-plan.md`,
point 6). Conventions for `.apk-new` files and for disabling a package's
service, which are phase 5.

## Booting

### Point 1 — Where the UKI is made

A UKI is one EFI file with the kernel and its command line. The command line
names the root, today `root=PARTUUID=...`, which is different on every disk.
So either each machine makes its own UKI, or the root gets a name that is the
same everywhere. Without an initramfs the kernel can find the root by
`PARTUUID` or by `PARTLABEL`, the name of a GPT partition
([`early-lookup.c`](https://gbmc.googlesource.com/linux/+/refs/heads/master/block/early-lookup.c)),
not by the label or UUID of the filesystem.

- **(A) Made when the package is built**, with `root=PARTLABEL=nonux-root`.
  The package contains the finished UKI. Recommended.
  - Pros: nothing runs on the machine when a kernel is installed (A-1,
    D-29), and no tool for making UKIs is installed; what CI boots is, byte
    for byte, what users boot.
  - Cons: the root partition must have that name; with two such disks
    attached (a USB stick with the image and the installed disk) the kernel
    takes the first it finds; the command line is changed in the boot menu
    or with a UKI of one's own. It changes D-22, which says `PARTUUID`.
- **(B) Made on each machine**, with its own `PARTUUID`.
  - Pros: no ambiguity between disks; a local command line is natural.
  - Cons: something must run at every kernel installation, which D-29 rules
    out; Chimera's tool, `ukify`, needs Python (8.6 MB compressed) and
    several libraries.
- **(C) No UKI:** the plain kernel, and a boot loader entry with the command
  line.
  - Pros: the simplest package; the command line is a text file.
  - Cons: gives up the UKI of the project plan; kernel, command line and
    microcode are separate files that can get out of step.

To check first: that apk can install and replace files on the EFI
partition, which is FAT and has no owners or permissions.

**Decision:** open.

### Point 2 — CPU microcode (closes D-16)

The three options of D-16, seen from point 1. Microcode comes from Chimera's
`ucode-intel` (13 MB) and `ucode-amd` (0.25 MB), each already an archive in
the form the kernel wants. A UKI has a
[section for it](https://man.archlinux.org/man/systemd-stub.7).

- **(a) The archive inside the UKI**, Intel and AMD together. Recommended,
  as D-16 preferred.
  - Pros: loaded before anything else runs; no script; one image for every PC.
  - Cons: each UKI grows from about 14 to about 28 MB; with point 1 (A), new
    microcode means a new UKI, so a new kernel package release (repackaging,
    not necessarily recompiling).
- **(b) Built into the kernel** (`CONFIG_EXTRA_FIRMWARE`).
  - Pros: no archive.
  - Cons: recompiles the kernel, hours on GitHub, for each update.
- **(c) Left to the PC's firmware.**
  - Pros: nothing to do, smallest image.
  - Cons: PCs that no longer get firmware updates stay without fixes for
    known CPU flaws.

It can only be checked on real hardware, so on Vic's laptop.

**Decision:** open.

### Point 3 — What starts the UKI

- **(A) systemd-boot**, one EFI program at the address every firmware tries
  by itself (`/boot/EFI/BOOT/BOOTX64.EFI`), installed by apk as a plain
  file. Recommended.
  - Pros: a menu with every UKI in `/boot/EFI/Linux`, without a
    configuration file per kernel; choosing the previous kernel (D-21) is a
    key press; nothing is written in the firmware's memory. Already in
    cports (`systemd-boot-efi`, 73 KB).
  - Cons: one more program in the boot, from systemd's sources (like udev).
    Chimera's shell script that writes its entries is left out.
- **(B) The firmware starts the UKI directly.**
  - Pros: no boot loader at all.
  - Cons: each kernel must be registered in the firmware with `efibootmgr`, a
    step at each installation; some firmware loses or ignores the
    entries; going back means the firmware's own menu.
- **(C) Limine or GRUB.**
  - Pros: can also start on PCs without UEFI.
  - Cons: a configuration file to keep in step with the kernels, and for GRUB
    a large set of scripts.

Nonux then needs UEFI with Secure Boot off. A Windows PC with disk encryption
may ask for its recovery key after Secure Boot is turned off: have
the key at hand before the laptop test.

**Decision:** open.

### Point 4 — Two kernels side by side (D-29)

D-29 suggested the kernel series in the package name (`linux-nonux-6.18`).
That is not enough: an LTS series lasts years, and the upgrade from 6.18.68 to
6.18.69 would still replace the only kernel. The full version must be in the
name: `linux-nonux-6.18.68`, with its own UKI and `/lib/modules` directory.
What is open is who removes the old one.

- **(A) Only the administrator.** `/etc/apk/world` names the kernels;
  a new one is added, and the old one removed, by name. Recommended.
  - Pros: an upgrade can never remove a kernel, which is exactly D-29;
    nothing hidden, no script; it is how D-12 treats every package.
  - Cons: `apk upgrade` does not bring kernel security fixes: one must know
    that there is a new kernel and ask for it. Old ones pile up (about
    200 MB each) until they are removed.
- **(B) A `linux-nonux` package that requires the newest and the one
  before.**
  - Pros: `apk upgrade` is enough and cleans up after itself.
  - Cons: whoever skips a release can lose the running kernel, which D-29
    forbids, unless it is also named in `world`; each published release must
    carry the previous kernel too, which nearly doubles its size.
- **(C) A copy of the running kernel made before each upgrade**, by a hook.
  - Pros: always right, whatever was skipped.
  - Cons: a script at each upgrade, and files that no package owns.

**Decision:** open.

## Administration

### Point 5 — Logs

dinit keeps each service's output, in memory or in a file, but programs that
call `syslog()` (sshd, login, dhcpcd) need a daemon that listens.

- **(A) sysklogd**, the BSD syslog daemon
  ([project page](https://www.github.com/troglobit/sysklogd)). Recommended.
  - Pros: small, in the BSD style of the rest of the system; takes the
    kernel's messages too; rotates its own files, so no `logrotate` and no
    scheduled job; works with musl.
  - Cons: not in cports: a template of our own to write and keep updated.
- **(B) syslog-ng**, Chimera's choice.
  - Pros: already in cports; powerful filters, remote destinations.
  - Cons: far more than needed (GLib, Python, JSON, SQL and message queues in
    its build, part of them as separate packages).
- **(C) No syslog:** only dinit's files.
  - Pros: no package.
  - Cons: failed logins and SSH messages are lost; nothing limits the files.

In all cases each log is in `/var/log/<service>/` (A-6) and `apk.log` moves
to `/var/log/apk/` (D-12).

**Decision:** open.

### Point 6 — Network

Two questions: what configures a wired card, and whether Wi-Fi is part of this
phase.

- **(A) dhcpcd in the image, for wired; Wi-Fi as an optional package (iwd).**
  Recommended.
  - Pros: one small C program (0.2 MB) for automatic and fixed addresses, IPv4
    and IPv6, with one file, `/etc/dhcpcd.conf`; no D-Bus in the image; a
    laptop can still have Wi-Fi.
  - Cons: dhcpcd runs a shell script at each change, which writes
    `/etc/resolv.conf` (the main one is 357 lines with its comments): a listed
    exception, cut to what is needed, or a small program of ours. iwd
    brings D-Bus and so `/etc/machine-id` (D-37), and Intel's Wi-Fi firmware
    is 109 MB.
- **(B) Wired only,** Wi-Fi after phase 4.
  - Pros: less work now; no D-Bus yet; enough for servers.
  - Cons: Vic's laptop, the only real PC for tests, would need a cable.
- **(C) NetworkManager** for both.
  - Pros: one tool, known to many.
  - Cons: D-Bus always running, many dependencies, made for desktops.

With each, `iproute2` comes in for `ip` and `ss`, and firmware for network
cards stays in optional packages. The services that wait for the network never
take the login prompt away.

**Decision:** open.

### Point 7 — Firewall

`nftables`, whose kernel modules Nonux already has. The service loads
`/etc/nftables.conf` by calling `nft` directly; Chimera's wrapper script
only checks that the file exists.

- **(A) On by default:** nothing comes in except replies, ping, DHCP and SSH;
  everything goes out. Recommended.
  - Pros: a service installed later is not exposed by mistake; the rules are
    one short file to read.
  - Cons: opening a port is one more step, and a surprise for those who do
    not know.
- **(B) Installed, off by default.**
  - Pros: no surprises; nothing but SSH listens in the image anyway.
  - Cons: protection depends on remembering to turn it on.
- **(C) Optional package.**
  - Pros: smallest image.
  - Cons: as (B), and it must be fetched over the network it should protect.

If the rules do not load, the proposal is to bring the network up all the same
and report the failure: a typing mistake would otherwise lock the owner out
of a remote machine.

**Decision:** open.

### Point 8 — SSH and doas

OpenSSH without PAM and Kerberos, with its configuration only in `/etc/ssh`:
Chimera moves the defaults to `/usr/share/ssh` and reads `/etc` on top, the
cascade that D-18 removes. Host keys are made on the first start by
`ssh-keygen -A`, called directly. `doas`, without PAM, lets a user run
commands as root.

- **(A) Installed, off; when turned on, keys only.** Recommended.
  - Pros: no machine is reachable before its owner decides so; no
    passwords to guess.
  - Cons: a PC without screen and keyboard needs the disk image prepared
    first (service enabled, key copied).
- **(B) Installed and on, keys only.**
  - Pros: with a key in the image, a server is reachable at its first boot.
  - Cons: an open port on every system, also where nobody wants it.
- **(C) On, with passwords too.**
  - Pros: works at once.
  - Cons: exposed to password guessing, which sshd can only slow down.

To check: without PAM, sshd refuses accounts
[whose password is locked](https://arlimus.github.io/articles/usepam) (`!` in
`/etc/shadow`), even with a good key. Accounts made without a password need
`*` instead, and `useradd` writes `!`.

**Decision:** open.

### Point 9 — Clock and scheduled jobs

Over the network the clock is kept by `chrony` (0.25 MB), running as a
daemon; Chimera's second service, a shell line that holds the boot until the
clock is right, is left out. The choice is about scheduled jobs, of which
the base has two candidates: trimming SSDs every week and checking RAID arrays every
month.

- **(A) snooze**, one dinit service per job. Recommended.
  - Pros: 7 KB, no daemon and no second list: `ls /etc/dinit.d` shows the
    jobs too; can catch up on a run missed while the PC was off.
  - Cons: unfamiliar; one waiting process per job; to remember the last run,
    each job must update a file itself; no jobs of ordinary users.
- **(B) cronie**, built without PAM.
  - Pros: everybody knows `crontab`; users have their own jobs.
  - Cons: one more daemon, several places for jobs (`/etc/crontab`,
    `cron.d`, `cron.hourly`, ...) and shell scripts to run them.
- **(C) Nothing in the image;** both stay optional.
  - Pros: smallest.
  - Cons: SSDs are not trimmed and arrays not checked unless someone does it.

**Decision:** open.

### Point 10 — Updates over the network

D-41 left the image without a default repository. With a network it can have
one in `/etc/apk/repositories`.

- **(A) The latest release of `main`.** Recommended.
  - Pros: `apk upgrade` works out of the box; the packages are signed and
    have booted in CI.
  - Cons: every merge on `main` reaches every installed system; if a new
    release comes out during an upgrade, the upgrade can fail and must then be
    repeated. Only five releases are kept, so going back further needs apk's
    cache.
- **(B) A fixed release,** changed by hand.
  - Pros: nothing changes unless asked; repeatable.
  - Cons: no fixes until the address is changed, and after five more releases
    it stops working.
- **(C) A separate `stable` release,** promoted by hand from `main`.
  - Pros: `main` can break without consequences for users.
  - Cons: one more step for Vic at each promotion; useful only once Nonux has
    users.

CI gets a new test: start from the previous published release, upgrade to the
new one and reboot, with the old kernel still bootable (point 4). apk does not
notice a package rebuilt with the same version, so a second check makes sure
that the version goes up when the contents change (see point 11).

**Decision:** open.

## Follow-ups

### Point 11 — `nonux-services` from a tarball (D-33)

D-33 kept the link to `services/` while they change often, with a tarball at a
tag as the later way.

- **(A) Keep the link, and have CI require a new package version when
  `services/` changes.** Recommended.
  - Pros: fixes the problem that matters once systems are upgraded: today a
    changed service with the same version never reaches them; a service
    change stays one pull request.
  - Cons: cports still builds this package only as a submodule of this
    repository.
- **(B) The tarball now.**
  - Pros: the usual cports way; builds from a lone clone; the version is the
    tag.
  - Cons: each change to a service becomes a tag, then a checksum in cports,
    then the submodule here. This phase and phase 5 change services often.
- **(C) Move the services into cports.**
  - Pros: one place, no tag and no link.
  - Cons: reverses D-18b, which keeps them here with their documentation and
    tests.

**Decision:** open.

### Point 12 — Graphical desktop (D-34)

- **(A) Not in phase 4;** D-34 stays open until after real use. Recommended.
  - Pros: the README's targets are servers, appliances and dedicated
    machines; a desktop needs graphics drivers and firmware, fonts, sound and
    sessions, a phase of its own.
  - Cons: on a laptop Nonux stays a text console.
- **(B) A small one now:** Sway or labwc started from the console, with
  `seatd`, as an optional package.
  - Pros: shows early whether a desktop without PAM works.
  - Cons: delays everything above, and adds many packages to each sync.
- **(C) Decide now that there will be none.**
  - Pros: a clear scope.
  - Cons: closes a door that costs nothing to leave open.

**Decision:** open.

## Done when

- The disk image starts by itself under UEFI, in QEMU on GitHub and from a USB
  stick on Vic's laptop, with the microcode loaded there.
- After an upgrade from the previous published release the new kernel boots,
  and the old one can still be chosen and boots too.
- The image gets an address, is reached over SSH with a key, and keeps its
  logs; the chosen firewall rules are checked from outside.
- `ls /etc/dinit.d/` shows every service (the criterion recalled in D-18), and
  every shell script run at boot or by the network is in
  `services/EXCEPTIONS.md`.
- The tracer and the path audit pass with the new packages, and
  `measurements.md` has new numbers: with network, SSH and logs, the
  comparison with Chimera becomes fairer.
- The README describes the system as it is (its status still says phase 2).

## Order

1 to 4 together, then 5 → 6 → 7 → 8 → 9 → 10; 11 before the first upgrade
test of point 10; 12 needs no work if it is postponed.

Booting comes first because it is the riskiest part and the only one that
needs real hardware. Logs come before the network so that its problems can be
read, and the firewall before SSH so that nothing listens without it. Updates
come last because they need the network and the two kernels. Changes to the
boot services and to the check scripts get the adversarial review of D-26.
