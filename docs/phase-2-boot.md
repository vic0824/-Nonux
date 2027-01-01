# Phase 2 — Kernel without initramfs and a QEMU boot

Second step of phase 2 ([`phase-2-plan.md`](phase-2-plan.md)): our own
kernel configuration with no initramfs (D-22), packaged with
`CBUILD_TARGET_PREFIX=/`, and the basic root of
[`phase-2-root.md`](phase-2-root.md) booted from a plain ext4 partition in
QEMU, with `init=/bin/sh`. 5 December 2026.

**Status:** done on 5 December 2026. The kernel package builds, and the
root of step 1 boots in QEMU with no initramfs to `/bin/sh` as PID 1, from
six kinds of disk: virtio, SATA, IDE, NVMe, USB and SCSI. First in the
cloud, then on Vic's laptop the same evening with the committed template
built from scratch (kernel.org source) and apk-tools in the root.

## The kernel: `main/linux-nonux` in cports

A new template, not a change to Chimera's (D-29, taken):

- **Sources and patches:** Chimera's `linux-lts` (6.18.62 when this was
  written; it moves with each [sync](cports-sync.md)). `patches` is a
  link to `linux-lts/patches`. `pkgver` and `sha256` must match
  `linux-lts`, and `_lts_pkgrel` must match its `pkgrel` (Chimera bumps it
  when it changes the patches): `tools/tests/test_kernel_config.py` checks
  all three.
- **Configuration:** Chimera's `config-x86_64.generic` with the lines of
  `files/nonux.config` put in its place when the kernel is configured.
  After `make oldconfig` the template compares the result with the
  fragment and stops if Kconfig changed any line. That check caught one
  case already: `MMC_BLOCK=y` needs `RPMB=y`.
- **Install:** `/boot/vmlinuz-<v>`, `/boot/config-<v>` and
  `/lib/modules/<v>`, with the `depmod` files made at build time. No
  `apk-dist`, no `base-kernel` scripts, no headers package (D-29). The
  kernel version is `6.18.62-0-nonux`.

### What `nonux.config` changes

| What | Options | Why |
|------|---------|-----|
| Boot archives | `BLK_DEV_INITRD=y` (unchanged) | microcode option (a) of D-16 |
| Root filesystem | `EXT4_FS`, `JBD2`, `FS_MBCACHE` | D-21; Chimera has them as modules |
| SCSI disk layer | `SCSI`, `BLK_DEV_SD` | SATA, USB storage and virtio-scsi disks are SCSI disks |
| NVMe | `BLK_DEV_NVME` (already built in), `VMD` | Intel VMD hides NVMe disks on many recent laptops |
| SATA and IDE | `ATA`, `SATA_AHCI`, `ATA_PIIX` | AHCI controllers; PIIX is the IDE controller of QEMU's default machine |
| virtio | `VIRTIO`, `VIRTIO_PCI`, `VIRTIO_BLK`, `SCSI_VIRTIO` | QEMU and other hypervisors |
| USB storage | `USB`, `USB_XHCI_*`, `USB_EHCI_*`, `USB_OHCI_*`, `USB_UHCI_HCD`, `USB_STORAGE`, `USB_UAS` | booting from a USB disk |
| eMMC and SD | `MMC`, `MMC_BLOCK`, `RPMB`, `MMC_SDHCI`, `MMC_SDHCI_PCI`, `MMC_SDHCI_ACPI` | cheap laptops and mini PCs boot from eMMC |
| Keyboard | `HID`, `HID_GENERIC`, `USB_HID` | a USB keyboard works in a shell before any module is loaded |
| Kernel paths | `MODPROBE_PATH="/bin/modprobe"`, `UEVENT_HELPER` off | `hier.md` |

Left as modules, because they are not needed to mount the root: LVM and
RAID (D-22), graphics, network, sound. Also left as modules: VMware's
PVSCSI and Xen's block front end (not common on a desktop), and the
Renesas USB 3 firmware loader.

## The image and the boot: `image/boot-qemu.sh`

1. Installs `base-files base-shells musl chimerautils linux-nonux` (and
   `apk-tools`, unless `WITHOUT_APK=1`) with apk alone into an empty root,
   `~/.cache/nonux/boot-root`, and checks it: no forbidden directory, one
   kernel in `/boot`, its modules, `/dev` for devtmpfs, and the D-22
   options built in according to `/boot/config-<v>`.
2. Makes `~/.cache/nonux/boot.img`: a GPT with one partition, ext4 made by
   `mkfs.ext4 -d` from the root. No loop device and no mount.
3. Boots QEMU with the kernel from the root's `/boot` (`-kernel`) and
   `root=PARTUUID=<partition> rootfstype=ext4 rootwait rw console=ttyS0
   init=/bin/sh panic=-1`: the root given by `PARTUUID`, as the UKI will do
   (D-16).

Without `--check` you get the shell in the terminal; `exit` stops the
kernel and QEMU quits. With `--check` the script types into the shell
itself and boots once per disk type: virtio, SATA (AHCI), IDE (PIIX), NVMe,
USB (xHCI and usb-storage) and SCSI (virtio-scsi). In each it checks that
the shell is PID 1, that `uname -r` is the packaged kernel, that `/usr`
does not exist, that the root partition has the expected device name, that
`/lib/modules/<v>/modules.dep` exists and that the root is writable. With
`--check` the kernel prints only warnings and worse (`loglevel=4`), or its
messages would land in the middle of the shell's answers.

## Test in the cloud

Environment: standard Chimera build root, x86_64, 4 cores, 15 GB of RAM,
non-root user for cbuild, QEMU 8.2 with no KVM (TCG).

1. **Kernel source.** `cdn.kernel.org` is blocked in the cloud. The
   6.18.62 tag of the stable tree from GitHub (`gregkh/linux`), archived
   with `git archive`, has the same files but not the same `.tar.xz`, so
   the build used a local `sha256` for it, not committed. On the laptop
   and on GitHub the template downloads kernel.org's tarball as usual.
2. **Build:** `CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg
   main/linux-nonux`, about 4 h 40 min on 4 cores shared with the LLVM
   build. Configure kept every line of `nonux.config` (after the `RPMB`
   fix). The first install stopped: cbuild's `build_dbg` made
   `chimera-buildkernel` put the unstripped `vmlinux`, `System.map` and
   the module debug files in `usr/lib/debug`. The template now passes
   `SPLIT_DBG=0`; the build in the cloud was resumed at the install step
   with the same setting changed in the prepared tree (it affects only the
   install), not rebuilt from scratch. cbuild's lint passes.
3. **The package:** 170 MB; `/boot/vmlinuz-6.18.62-0-nonux` (14 MB),
   `/boot/config-6.18.62-0-nonux`, and 6,779 modules (`.ko.zst`, 173 MB)
   in `/lib/modules/6.18.62-0-nonux` with the `depmod` files. Nothing else
   at the top level.
4. **The root of step 1**, rebuilt from scratch (19 packages, LLVM without
   LTO as in phase 1): `WITHOUT_APK=1 image/check-root.sh` passes.
5. **`WITHOUT_APK=1 image/boot-qemu.sh --check`** (as root in the cloud,
   as with `check-root.sh`): apk installs the root with the kernel, with
   no error or warning; the image is 664 MiB; all six boots answer
   `pid=1 kver=6.18.62-0-nonux usr=no root=<device> mods=yes rw=w`; 54
   seconds for the whole script. A boot by hand on the virtio disk:
   `Run /bin/sh as init process` 2.5 s after the kernel starts, on TCG.

Excerpt of that boot:

```
[    0.000000] Linux version 6.18.62-0-nonux (chimera@chimera) (clang version 23.1.6, LLD 23.1.6) #1 SMP PREEMPT_DYNAMIC Sat Dec  5 12:35:11 UTC 2026
[    0.000000] Command line: root=PARTUUID=B2A07F0C-B354-4EB6-9950-F5B16624E883 rootfstype=ext4 rootwait rw console=ttyS0 init=/bin/sh panic=-1
[    1.957412]  vda: vda1
[    2.284307] EXT4-fs (vda1): mounted filesystem 0fb787ec-34e8-4b97-a528-466f78909703 r/w with ordered data mode. Quota mode: none.
[    2.284931] VFS: Mounted root (ext4 filesystem) on device 254:1.
[    2.287579] devtmpfs: mounted
[    2.536289] Run /bin/sh as init process
# echo hello from $(uname -r) as pid $$; ...
hello from 6.18.62-0-nonux as pid 1
```

### What failed on the way, and what is left

- `MMC_BLOCK=y` silently became a module (it needs `RPMB=y`): caught by
  the template's check, fixed in `nonux.config`.
- The debug split (above): fixed with `SPLIT_DBG=0`.
- With `init=/bin/sh` nothing mounts `/proc`, `/sys` or `/run`, and nothing
  unmounts the root: after `exit` the kernel stops, and the next boot
  replays the ext4 journal ("recovery complete"). `mount` (util-linux) is
  not in the root yet. Both are step 3 (dinit and our services).
- `/etc/os-release` still says `NAME="Chimera"` (base-files): to change
  when Nonux has a name in the package, not part of this step. Update,
  16 December 2026: it says Nonux (D-38).
- apk-tools is left out in the cloud (its source cannot be fetched); the
  laptop run below includes it.

## Paths into `/sbin` left in the kernel

The configuration fixes `/sbin/modprobe` and `/sbin/hotplug`.
`kernel.poweroff_cmd` (`/sbin/poweroff`) has a sysctl, to be set by the
boot services in step 3. Two paths are hard-coded with no setting:

- `/sbin/reboot`, run by `orderly_reboot()` on hardware protection events;
- `/sbin/request-key`, run when the kernel needs a key (NFS, for example).

Neither is used by a boot to a shell. They need a kernel patch (one per
problem, in `main/linux-nonux/patches-nonux`), or the decision that these
features stay unsupported: to settle in step 3. The cgroup v1 release
agent, nfsd and ocfs2 also name `/sbin`; Nonux does not use them.

Update, 1 January 2027: a kernel patch moves both, and the default of
`kernel.poweroff_cmd`, to `/bin` ([`phase-3-audit.md`](phase-3-audit.md)).

## Adversarial review (D-26)

A separate agent tried to break the template, the fragment, the script and
the test without fixing them. Findings and what became of them:

- Fixed and checked: the answer from the shell was read when the console
  echoed the typed command, before the answer itself, and missed when it
  came after a prompt (input typed ahead); the texts waited for are now
  computed by the shell and looked for anywhere in a line. Kernel messages
  could land inside the answer: `loglevel=4` with `--check`. A fragment
  line such as `#CONFIG_X is not set` was ignored as a comment: now an
  error, in the template and in the test. An option to be "not set" whose
  dependencies are unmet stopped the build: now accepted. A patch change in
  `linux-lts` reached `linux-nonux` with no version change: `_lts_pkgrel`.
  eMMC was missing. The PIIX controller was never booted: IDE disk type.
  Bad `DISKS` values and cache paths with spaces or commas fail at once.
  The guest now runs `sync` before `exit`.
- Documented: the module signing key is thrown away with the headers
  (D-29); `hier.md` claimed a sysctl for `/sbin/reboot` and did not list
  `/sbin/request-key` (corrected, section above).
- Not changed: `cbuild generate-configs` does not work for `linux-nonux`
  (the configuration is not a full file to regenerate); the safety check
  before deleting the test root is the one of `check-root.sh`.

## On Vic's laptop

**Done on 5 December 2026** (WSL2, Debian 13, KVM): the committed template
built from scratch with kernel.org's source in 2 h 42 min (the ThinLTO
link prints a few "stack frame size exceeds limit" warnings, as in the
cloud); `image/boot-qemu.sh --check`, this time with apk-tools in the
root and KVM, ended with "All good" after the six boots. The steps were:

On the branch of this step, with the packages of step 1 already built:

1. Install the tools for the image (once):
   `sudo apt install -y qemu-system-x86 fdisk e2fsprogs`, then
   `image/check-host.sh`: the lines for QEMU, `sfdisk` and `mkfs.ext4`
   must start with `ok`. KVM is used if `/dev/kvm` is accessible; without
   it the boots are slower but work.
2. Build the kernel (some hours on the laptop; it downloads the source from
   kernel.org): in `cports`,
   `CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/linux-nonux`.
   This is the first build of the committed template from scratch, with
   `SPLIT_DBG=0` from the start.
3. From the Nonux directory: `image/boot-qemu.sh --check`. It should end
   with "All good" after six boots, this time with apk-tools in the root.
   Run it two or three times: the review asked for it on a slower console.
4. Then `image/boot-qemu.sh` alone gives the shell in the terminal; `exit`
   leaves.

Vic chose on 5 December that long builds go to GitHub: a workflow that
builds `linux-nonux` and runs `boot-qemu.sh --check` is the natural
next step, and also the start of D-23 (phase 3).
