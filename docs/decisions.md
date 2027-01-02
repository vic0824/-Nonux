# Decision log

Each decision has a status:

- **Proposed** — written recommendation, awaiting confirmation by Vittorio.
- **Taken** — confirmed; it changes only through a new entry that replaces it.
- **Rejected** — considered and turned down; the entry keeps the reasons.

Decisions D-1…D-7 are already taken in the project plan (§3.1) and are not
repeated here.

| ID | Topic | Status |
|----|-----------|-------|
| D-10 | Base: Chimera | taken |
| D-11 | libc: musl | taken |
| D-12 | Packages: apk, with the package list in `/etc/apk/world` | taken |
| D-16 | Boot: UKI and microcode | deferred to phase 4 |
| D-18 | Services and package defaults in `/etc` | taken |
| D-18b | Boot: our own services in phase 2, shell only as a documented exception | taken |
| D-19 | No disk encryption | taken |
| D-20 | LVM and software RAID yes; zram and kdump no | taken, LVM revised by D-36 |
| D-21 | ext4, no snapshots | taken |
| D-22 | No initramfs, root on a plain partition | taken |
| H-1 | `/tmp` in RAM, `/var/tmp` forbidden | taken |
| H-7 | Single-version LLVM | taken |
| H-8 | Shell profile fragments only in `/etc/profile.d` | taken |
| H-10 | Shells added by packages only in `/etc/shells.d` | taken |
| H-4 | Cross-compilers not packaged | taken |
| H-5 | Service homes in `/var/lib/<service>` | taken |
| H-6 | Licences in `/share/licenses/<package>` | taken |
| D-23 | QEMU boot test in CI that fails on any `/usr` access | taken, phase 3 |
| D-24 | Read-only root, one writable mount for changing state | rejected |
| D-25 | Published measurements: image size, boot time, idle RAM | taken, phase 3 |
| D-26 | Adversarial review of risky patches | taken |
| D-27 | Build dependencies at the version Chimera publishes | taken |
| D-28 | Nonux's `<paths.h>` ahead of the build root's headers | taken |
| D-29 | Our own kernel package, installed without Chimera's kernel scripts | taken |
| D-30 | No PAM: login, su and passwd check `/etc/shadow` themselves | taken |
| D-31 | The kernel starts dinit directly, which reads only `/etc/dinit.d` | taken |
| D-32 | From `dinit-chimera` only the helper programs, in `/lib/dinit-chimera` | taken |
| D-33 | `nonux-services` packaged from `services/` through a link in cports | taken |
| D-34 | Graphical desktop without PAM: which one, and how a session starts | open, later |
| D-35 | udev in the base system; its rules and hwdb sources only in `/etc/udev` | taken |
| D-36 | LVM out of the base image, an optional package; software RAID stays (revises D-20) | taken |
| D-37 | `/etc/machine-id` made by the first package that needs it, never at boot or in the image | taken |
| D-38 | `/etc/os-release` names Nonux (`ID_LIKE=chimera`), one real file only in `/etc`, no `/lib` copy | taken |
| D-39 | The cports fork is synced with Chimera by merging, not rebasing | taken |
| D-40 | The image takes only the C++ runtime from LLVM, built on its own; LLVM is optional | taken |

Reference data: [`cports-notes.md`](cports-notes.md) and
[`feasibility-test.md`](feasibility-test.md).

---

## D-10 — Base to fork: Chimera

**Status:** taken (Vittorio, 26 November 2026).

**Options:** Chimera, Oasis, from scratch (LFS style).

**Decision:** Chimera, through a fork of cports (`vic0824/cports`, branch `nonux`).

**Rationale**
- It already covers D-2 (dinit), A-8 (BSD userland), musl and clang.
- The `/usr` prefix is hard-coded but concentrated: 268 lines in 38 cbuild
  files.
- The feasibility test succeeded on autotools, Meson and CMake with 177 lines
  of changes, without touching the templates.
- The literal paths in the templates (3390 lines) are translated by cbuild:
  the recurring cost at each sync (R-8) is much lower than expected.
- Oasis has a layout closer to ours but a small software set and a build
  system that would have to be learned from scratch; from scratch means
  rewriting the recipes of thousands of packages.

**Consequences**
- We inherit `dinit-chimera`, which conflicts with A-1 and C-3 (see D-18).
- A fork must be maintained and periodically synced with upstream.

**When to revisit it:** if in phase 1 `llvm` or `musl` need patches that do
not survive a version update, or if the staged transition of the build
environment (technical note, §7) cannot be closed.

---

## D-11 — libc: musl

**Status:** taken (Vittorio, 26 November 2026).

**Options:** musl, glibc.

**Decision:** musl.

**Rationale**
- It is Chimera's libc: changing it would mean giving up the base.
- The loader is already in `/lib/ld-musl-x86_64.so.1`, and the clang driver
  looks for it there: no patch.
- It is configured with `--prefix=/ --syslibdir=/lib`; Chimera's template
  currently uses a temporary symlink in the destdir that our layout no longer
  needs.
- glibc has `/usr` and `/lib64` in many more places (ldconfig, locale, gconv,
  nss).

**Consequences:** the non-goal already stated about precompiled binaries for
glibc remains.

**When to revisit it:** not foreseen.

---

## D-12 — Package manager: apk

**Status:** taken (Vittorio, 26 November 2026).

**Options:** apk (apk-tools 3), a declarative Oasis-style solution.

**Decision:** apk, used declaratively: the list of required packages is the
file `/etc/apk/world`, which is under git with the rest of `/etc`. Installing
or removing a package means editing that file and having the system realign.

**Rationale**
- Its code has no `/usr`: it uses `lib/apk`, `etc/apk`, `var/cache/apk`.
- It is integrated into cbuild; changing it together with the layout
  multiplies the risks.
- It treats files under `/etc` as configuration and does not overwrite
  modified ones: this is needed for D-18.

**Consequences**
- `lib/apk/db` is system state inside `/lib`: it is left where it is, as a
  documented exception in `hier.md`, rather than maintaining an invasive patch.
- `var/log/apk.log` is a loose file against A-6: a small patch to move it to
  `var/log/apk/`, to be done in phase 4.
- Nothing is installed in `lib/apk/keys` and `lib/apk/repositories.d`: keys
  and repositories live only in `/etc/apk` (C-3).

**To re-check:** the analysis is on version 3.0.8; cports packages 3.0.11.

---

## D-16 — Boot: UKI and microcode

**Status:** deferred to phase 4, when UKI generation is written.

**Already settled by D-22:** the UKI contains the kernel and the command line,
with the root given by `PARTUUID`. It does not contain an initramfs.

**To decide: how the CPU microcode is loaded.**
- (a) A separate archive that contains only the microcode file, with no
  scripts or programs, which the kernel receives as an initrd and which the
  UKI includes. A microcode update does not require rebuilding the kernel.
- (b) Microcode built into the kernel, rebuilt at each update.
- (c) Not loading it and relying on the motherboard firmware.

The preferred one is (a). It depends on how the kernel is booted and can only
be verified on real hardware, because microcode does not load in a virtual
machine. To keep this option open, the phase 2 kernel keeps
`CONFIG_BLK_DEV_INITRD` enabled (D-22).

---

## D-18 — Services and package defaults: everything in `/etc`

**Status:** taken (confirmed by Vittorio on 26 November 2026). Closes points
H-2 and H-3.

**Problem.** Chimera installs files provided by packages in `/usr/lib/*.d`
(`dinit.d`, `tmpfiles.d`, `sysusers.d`, `sysctl.d`, `modprobe.d`,
`modules-load.d`, `binfmt.d`) and reserves `/etc/*.d` for the administrator's
changes. This is the "defaults in `lib`, overrides in `etc`" cascade that C-3
wants to avoid. It affects 98 templates with services and 81 with `tmpfiles`
or `sysusers`.

**Options**
1. `/lib/*.d` for packages, `/etc/*.d` for the administrator (like Chimera,
   without `/usr`).
2. Everything in `/etc/*.d`, a single directory per type.
3. Everything in `/lib/*.d`, no directory in `/etc`.

**Decision:** option 2.

**Rationale**
- Option 1 is the cascade that C-3 forbids: two levels, one overriding the
  other, and the defaults outside `/etc`.
- Option 3 has no cascade, but holds only if a service file is not considered
  configuration. It is: it contains command arguments, dependencies,
  automatic restart, log destination. Moreover, the administrator's changes
  would be overwritten by apk at each update and would not be covered by git.
- Option 2 is consistent with C-1 and C-3 and with the phase 4 acceptance
  criterion (`ls /etc/dinit.d/` shows all services).
- A single place to look to know what starts at boot.
- The risk of option 2, losing one's changes at an update, is covered twice:
  apk does not overwrite modified files in `/etc`, and `/etc` is under git
  (C-4).

**Consequences**
- In cbuild, with the layout without `/usr`, the `usr/lib/<directory>` paths
  of the seven listed directories are moved to `etc/<directory>` and the lint
  no longer rejects them in `/etc`. Done on the `nonux` branch of cports and
  verified with a test package: service in `/etc/dinit.d`, enablement in
  `/etc/dinit.d/boot.d`, `tmpfiles`, `sysusers` and `sysctl` in `/etc`.
- The packages' default enablement links end up in `/etc/dinit.d/boot.d`, the
  same directory in which the administrator enables services: disabling a
  service means deleting a file belonging to a package. To be settled in the
  style guide (phase 5).
- Other directories with the same scheme, which cbuild currently wants in
  `/usr/lib`, stay outside the decision: `pam.d`, `udev/rules.d`,
  `udev/hwdb.d`, `kernel.d`. To be decided when those packages are ported
  (`pam.d`: none, Nonux has no PAM, D-30; `udev/rules.d` and `udev/hwdb.d`:
  in `/etc/udev`, D-35).
- dinit, `sd-tools` and the `dinit-chimera` helpers must be configured to
  read a single directory.
- If a package updates a service that the administrator has modified, apk
  leaves a `.apk-new` file to compare by hand: a rule is needed in the style
  guide (phase 5).

### D-18b — Boot: our own services, shell only as a documented exception

**Status:** taken (Vittorio, 26 November 2026). Replaces the previous proposal
("move the paths now, convert in phase 4").

**Context.** `dinit-chimera` (read at commit `e7e37f5`) contains 36 shell
scripts totalling about 790 lines, 13 C++ helper programs totalling about
5300 lines, 55 service files, an 81-line `init` script and a 34-line shutdown
script. The scripts are of three kinds:

| Kind | How many | Fate |
|------|--------|---------|
| Excluded features (kdump, cryptsetup, zram, btrfs, ZFS, dmraid, binfmt, boot counting) | 9 scripts, 213 lines | Removed (D-19, D-20, D-21, D-22) |
| Wrappers that set up the environment and launch a C++ program | at least 11 | The service calls the program directly |
| Real logic (fsck, tmpfs, machine-id, LVM, RAID, hostname, …) | about fifteen, about 450 lines | See below |

**Options:** (A) keep the scripts, moving the paths; (B) direct services,
shell only where there is real logic; (C) zero shell, with the logic in a
compiled program.

**Decision**
1. **Option B, for now.** Services call programs directly. A shell script is
   allowed only where logic is needed that a service file cannot express, and
   it is a documented exception. Option C remains a later goal.
2. **No recovery options on the kernel command line** (`fastboot`,
   `forcefsck`, `fsck.mode`, `fsck.repair`, `dinit_skip_volumes`).
3. **Our own package.** The services live in the `services/` directory of
   this repository and are packaged separately. `dinit-chimera` is built
   without changes and only its helper programs are used: no fork of its
   services is maintained.
4. **In phase 2, not in phase 4.** Phase 2 of the plan already foresees
   writing the base services; adapting Chimera's scripts only to replace them
   later would be wasted work.

**Also removed** is the portability logic that a known system does not need:
"if the program is not installed, exit" checks, container detection,
alternative configuration file paths.

**Consequences**
- A-1 is respected with listed exceptions. The list of exceptions must be
  kept in `services/` next to the scripts, each with its reason.
- Without the command-line options, skipping or forcing a filesystem check
  requires booting another system or changing the configuration.
- Phase 2 grows and combines a new toolchain with a new boot. Mitigation: the
  services do not depend on the layout, so they are developed and tested on a
  normal Chimera in a virtual machine, in parallel with phase 1.
- Phase 4 shrinks: network, firewall, logs, scheduler, devices remain.
- The services package depends on the `dinit-chimera` programs: at each sync
  it must be checked that their arguments have not changed.

**To verify**
- Whether the `init` script can be removed by having the kernel start dinit
  directly.
- Which real-logic scripts remain as exceptions: only `root-fsck`, `lvm`,
  `mdadm`, `hostname`, `fs-fstab`, `tmpfiles` have been read in full.

---

## D-19 — No disk encryption

**Status:** taken (Vittorio, 26 November 2026).

**Options:** encrypted root, only `/home` encrypted, no encryption.

**Decision:** no encryption.

**Rationale:** an encrypted root requires an initramfs that asks for the
passphrase, and Chimera's (`initramfs-tools`, `cryptsetup-scripts`) is made of
shell scripts. Without encryption the boot is simpler and the minimal system
has fewer packages.

**Consequences**
- Anyone with physical access to the disk can read everything, including the
  Wi-Fi passwords saved by iwd and the SSH host keys.
- `cryptsetup` and the related `dinit-chimera` boot services do not enter the
  system.

**When to revisit it:** if the distro is installed on a laptop.

---

## D-20 — Volumes: LVM and software RAID yes, zram and kdump no

**Status:** taken (Vittorio, 26 November 2026). LVM revised by D-36
(11 December 2026): an optional package, not in the base image.

**Decision:** the system supports LVM and software RAID (`mdadm`). It
supports neither zram nor kdump.

**Consequences**
- `lvm2` and `mdadm` enter the system with their boot services. `lvm2` is
  among the most expensive packages in the inventory (51 lines with `usr`).
- The boot services for LVM and RAID are rewritten as our own services in
  phase 2 (D-18b); the `dinit-chimera` ones for cryptsetup, zram and kdump are
  removed.
- Swap, if needed, is a normal partition or volume.
- LVM and RAID are used for `/home`, `/var` and data, not for the root: see
  D-22.

---

## D-21 — ext4 filesystem, no snapshots

**Status:** taken (Vittorio, 26 November 2026).

**Options:** ext4 with the plan's two recovery mechanisms; btrfs with a
snapshot before each update.

**Decision:** ext4, no snapshots.

**Rationale:** snapshots do not replace git on `/etc` (C-4), so there would be
three recovery mechanisms; they require btrfs and a tool to write and
maintain.

**Consequences**
- Recovery stays as in the plan: rollback of `/etc` with git and booting a
  previous UKI.
- A failed package update is undone by reinstalling the previous versions:
  the apk cache must be kept.
- With LVM (D-20) volume snapshots remain possible, as a manual tool and not
  as part of the update procedure.

**When to revisit it:** after phase 7. Switching to btrfs requires a
reinstall.

---

## D-22 — No initramfs, root on a plain partition

**Status:** taken (Vittorio, 26 November 2026).

**Options:** root on a plain partition without initramfs; root on LVM or RAID
with initramfs.

**Decision:** the root is on a plain partition (ext4, D-21) and the kernel
mounts it by itself. There is no initramfs. LVM and RAID (D-20) are activated
by dinit services after boot and are used for `/home`, `/var` and data.

**Rationale:** without encryption (D-19) nothing forces an initramfs, and
Chimera's is made of shell scripts (`initramfs-tools`, 57 lines with `usr` in
the inventory), against A-1. Removing it eliminates a package, a generator and
a boot step.

**Consequences**
- We need our own kernel configuration, different from Chimera's: storage
  drivers and ext4 must be built into the kernel, not as modules. The common
  drivers are included (NVMe, SATA/AHCI, virtio, USB storage), not only those
  of one machine: the same kernel serves the virtual machine and real
  hardware, and changing disk does not require rebuilding it.
- The LVM and RAID drivers can stay modules: they are needed only after the
  root is mounted.
- **CPU microcode: choice deferred to D-16 (phase 4).** There are three
  options: (a) a separate archive that contains only the microcode file, with
  no scripts or programs, which the kernel receives as an initrd; (b)
  microcode built into the kernel, rebuilt at each update; (c) not loading it
  and relying on the motherboard firmware. The preferred one is (a), but it
  depends on how the kernel is booted and can only be verified on real
  hardware: microcode does not load in a virtual machine.
- **Constraint for phase 2:** the kernel configuration keeps support for
  archives loaded at boot (`CONFIG_BLK_DEV_INITRD`) enabled, even though there
  is no initramfs, so as not to rule out option (a).
- There is no emergency shell: if the root does not mount, the kernel stops
  and repairing it requires an external boot medium.
- Hibernation works only with a plain swap partition: the kernel alone does
  not resume from swap on an LVM volume or on software RAID.
- The kernel's default paths to `/sbin` (`modprobe`, shutdown) are set in the
  same configuration or via `sysctl` (see `hier.md`).
- The UKI (D-16) contains kernel and command line, with the root given by
  `PARTUUID`, plus the microcode archive if any (option a).
- The root cannot be resized with LVM nor have RAID redundancy.
- `/var` on a separate volume must be mounted early: services that write logs
  or state depend on its mount.
- The `initramfs-tools` packages and the templates' `install_initramfs` hooks
  are not used.

**When to revisit it:** if an encrypted or redundant root is needed, or
hibernation with swap on LVM or RAID. An alternative to evaluate in that case
is a minimal initramfs of our own, with a single program and no shell.

---

## Minor layout points

Points of `hier.md` not covered above. All confirmed by Vittorio on 26
November 2026, except H-7 and H-8, confirmed on 28 November 2026, and H-9,
confirmed on 29 November 2026.

| Point | Decision | Rationale |
|-------|--------------------|-------------|
| H-1 temporary directories | **Taken:** `/tmp` in RAM, `/var/tmp` forbidden | A single directory, nothing to clean up. Programs with large temporary files use `TMPDIR`; those with `/var/tmp` in the code must be fixed. |
| H-4 cross sysroot | **Taken:** do not package cross-compilers | The plan foresees only x86_64: without those packages the question does not arise. |
| H-5 service homes | **Taken:** `/var/lib/<service>` | It is already "service state" according to `hier.md`. |
| H-6 licences | **Taken:** `/share/licenses/<package>` | Like Chimera, without `/usr`. |
| H-7 LLVM | **Taken (28 November 2026):** a single version, installed directly in `/bin` and `/lib` | Avoids the exception to L-1. If the cost on the `llvm` template is too high, fall back to `/lib/llvm<N>/` as a documented exception. `llvm-bootstrap` stays in its own directory, only on build machines. |
| H-8 shell profile fragments | **Taken (28 November 2026):** only `/etc/profile.d`; packages that write to `/usr/lib/profile.d` end up there through cbuild's translation | Chimera reads both `/etc/profile.d` and `/usr/lib/profile.d`: it is the same "defaults in `lib`, overrides in `etc`" cascade that D-18 removes for services. It affects two templates, `base-files` and `bash`. |
| H-10 shells added by packages | **Taken (Vittorio, 5 December 2026):** only `/etc/shells.d`; packages that write to `/usr/lib/shells.d` end up there through cbuild's translation | Same cascade as H-8: Chimera builds `/etc/shells` from `/usr/lib/shells.d` (packages) and `/etc/shells.d` (administrator). `chimerautils` adds `/bin/sh` there; `base-shells` writes `/etc/shells` from `/etc/shells.d` with its own trigger without `/usr` (`scripts-nonux`). |
| H-9 flang and MLIR | **Taken (29 November 2026):** not built; `llvm23` and `llvm` drop them when `CBUILD_TARGET_PREFIX=/` is set | They roughly double the LLVM build (hours on the laptop) for features nobody needs yet, and nothing else in cports uses them (`openblas` has only a FIXME for flang). They can come back by removing one condition in the two templates; the flang-rt fix for `/include` stays in place for that. |

### H-7 in practice (29 November 2026)

How the `llvm23` template implements H-7 with `CBUILD_TARGET_PREFIX=/`.
Details and test: [`phase-1-llvm.md`](phase-1-llvm.md).

- **No `/lib/llvm<N>/` fallback needed.** LLVM installs with the `/` prefix
  and its own layout (`/bin`, `/lib`, `/lib/clang/<N>`, `/include`,
  `/share`) fits `hier.md` as it is.
- **clang's search paths are fixed with a patch, not with
  `-DC_INCLUDE_DIRS=/include`** (as `cports-notes.md` proposed). With
  `C_INCLUDE_DIRS` an absolute path loses the sysroot prefix, and Chimera's
  fortify directory and the musl order of clang's own headers are skipped.
  The patch in `patches-nonux` replaces only the paths that name `/usr`.
- **No `-default` subpackages and no global symlinks.** With one version
  there is nothing to choose between; the package names stay the same, so
  the rest of cports is unaffected.
- **scan-build helpers in `/lib/clang-analyzer/`**, as D-6 asks for a
  package's internal executables, instead of loose in `/lib`.


### Build root without Nonux packages (1 December 2026)

Until the phase after phase 4 the build root is Chimera's, with `/usr`,
and cbuild only changes the layout of the packages it produces. With
`CBUILD_TARGET_PREFIX=/` the build root therefore takes its packages,
build dependencies included, from Chimera's remote repositories only, never
from `packages-nonux`.

- **Why:** a Nonux package installed into the build root puts its headers in
  `/include` and its `.pc` files in `/lib/pkgconfig`, where the build root's
  clang and pkg-config do not look. It happened with `ncurses-devel` while
  building `libedit`, and would have broken the next `llvm23` build.
- **Consequence:** a Nonux build can only depend on packages that Chimera
  also publishes, at the same version. A missing one stops the build with
  an error. While Nonux packages are Chimera's with another layout this is
  always true.
- **Until when:** the phase after phase 4 (moved there from phase 3 on
  21 December 2026, `phase-3-plan.md` point 6), when the build root
  itself has no `/usr` and can use Nonux packages. Details:
  [`phase-1-deps.md`](phase-1-deps.md).

### D-27 — Build dependencies at the version Chimera publishes (4 December 2026)

**Status:** taken (Vittorio, 5 December 2026).

**Context.** The rule above says "at the same version". The fork's templates
are those of upstream commit `f4aac13` (26 November), and Chimera has
since moved `pkgconf` from 2.4.3 to 3.0.11: every Nonux build that needs
`pkgconf` stopped with "build dependencies not in the remote repositories",
and the same happens after every Chimera update until the fork is synced.

**Proposal.** With `CBUILD_TARGET_PREFIX=/`, when Chimera's repository has a
build dependency at another version than the template in the fork, cbuild
installs Chimera's version into the build root and says so in the log
("using the remote version"). A dependency missing from Chimera's
repository still stops the build. The `/usr` layout is unchanged.

**Pros**
- Nonux builds keep working between two syncs of the fork with Chimera.
- The build root is plain Chimera anyway: this is the version Chimera
  itself builds with.

**Cons**
- A `-devel` package newer than the fork's library could link a package to
  a soname that `packages-nonux` does not have. The check scripts catch it:
  apk cannot install the package, or a needed library is missing in `/lib`.

**Alternative.** Sync the fork with Chimera before each build. It is still
needed from time to time, in its own PRs, but it should not block every
build in between.

### D-28 — Nonux's `<paths.h>` ahead of the build root's headers (4 December 2026)

**Status:** taken (Vittorio, 5 December 2026).

**Context.** The build root compiles against Chimera's musl headers. The
macros of `<paths.h>` (`_PATH_DEFPATH`, `_PATH_STDPATH`, `_PATH_VI`,
`_PATH_VARRUN`, ...) then name `/usr`, `/sbin` and `/var/run` in the
programs, although Nonux's musl has them without (patch in
`main/musl/patches-nonux`). The first build of `chimerautils` gave `/bin/sh`
the default `PATH=/usr/local/bin:/bin:/usr/bin`.

**Proposal.** With `CBUILD_TARGET_PREFIX=/` cbuild puts a copy of Nonux's
`<paths.h>` (`src/cbuild/misc/nonux-include/`) ahead of the build root's
headers, through `C_INCLUDE_PATH` and `CPLUS_INCLUDE_PATH`, which clang
treats like `-isystem`. The `musl` build stops if the copy and the header it
installs differ, and `tools/tests/test_paths_h.py` compares the copy with
the musl patch, so the two cannot drift apart.

**Pros**
- One fix for every package, instead of a patch per program.
- The macros are the ones of the musl the programs will run with.

**Cons**
- A template that adds `-isystem /usr/include` or sets its own
  `C_INCLUDE_PATH` bypasses it; `image/check-root.sh` fails when a program
  still has the `PATH` of Chimera's `<paths.h>`.
- One file duplicated between cbuild and the musl patch (checked as above).

**Until when:** the build root has Nonux's musl: the phase after phase 4
(moved from phase 3 on 21 December 2026, `phase-3-plan.md` point 6).

### D-29 — Our own kernel package, installed without Chimera's kernel scripts (5 December 2026)

**Status:** taken (Vittorio, 5 December 2026), with the phase 4
requirement below.

**Context.** D-22 needs a kernel with the storage drivers and ext4 built in.
Chimera's kernel packages (`linux-lts`, `linux-stable`) build them as
modules, and they install in two steps: the package puts the kernel and the
modules in `/usr/lib/modules/<version>/apk-dist`, and the scripts of
`base-kernel` (`kernel-setup` and the hooks it runs, shell scripts with
`/usr` paths) copy them to `/boot` and `/usr/lib/modules`, run `depmod`
and keep the older kernels.

**Proposal.**
- A separate template, `main/linux-nonux`, x86_64 only: Chimera's
  `linux-lts` sources and patches (the `patches` directory is a link to
  `linux-lts`'s) with Chimera's x86_64 configuration plus the changes in
  `files/nonux.config`, applied when the kernel is configured. The build
  stops if Kconfig drops one of the changes (a missing dependency), and
  `tools/tests/test_kernel_config.py` checks the D-22 options and that the
  version stays the one of `linux-lts`. LTS rather than stable: fewer
  version bumps to rebase.
- The package installs the files where they are used, `/boot/vmlinuz-<v>`,
  `/boot/config-<v>` and `/lib/modules/<v>`, with the `depmod` files made at
  build time. No `apk-dist`, no dependency on `base-kernel`, no scripts.
- No `-devel` package with the headers for out-of-tree modules until one is
  needed (Nonux has no ZFS, D-21). The module signing key that each build
  makes is thrown away with them: modules are signed, signing is not
  enforced, and an out-of-tree module could not be signed for that build.

**Pros**
- Changing the configuration does not touch Chimera's templates: at each
  sync only `nonux.config` has to still apply, and the build says when it
  does not.
- No shell script runs to install a kernel (A-1); what apk installs is
  what boots.

**Cons**
- apk replaces the old kernel when it upgrades the package: until the
  reboot the running kernel has no modules on disk, and there is no older
  kernel to go back to. Chimera's scripts exist for this. For the phase 2
  boots in QEMU it does not matter; it must be settled with the UKI (D-16,
  phase 4), where booting the previous UKI is the planned recovery (D-21),
  for example with the kernel version in the package name.
- `pkgver` is written twice (in `linux-lts` and `linux-nonux`), and a
  change to the shared patches needs a `pkgrel` bump in both; the test
  catches a difference in either (`_lts_pkgrel`).

**Requirement for phase 4 (with the UKI, D-16).** An upgrade must not
remove the kernel that is running or the last one that booted: two kernels
are kept side by side, still without install scripts. The likely way is
the kernel series in the package name (for example `linux-nonux-6.18`),
so that a new series is installed next to the old one and the old one is
removed by hand or by a later upgrade.

**Alternative.** Patch `base-kernel`'s scripts for the layout without `/usr`
and change `linux-lts`'s configuration in place: it keeps Chimera's way of
keeping old kernels, but means patching shell scripts we want to remove
and a large diff to Chimera's configuration file at every sync.

### D-30 — No PAM (6 December 2026)

**Status:** taken by Vic on 6 December 2026 (phase 2 step 3). It replaces
the first proposal, PAM with its files only in `/etc/pam.d`.

**Context.** Chimera's `login`, `su` and `passwd` (shadow), and later
OpenSSH, doas, turnstile and elogind, are built with PAM. PAM adds a
library, a stack of service files per program and a vendor directory
(`/usr/share/pam`) with the administrator's copies in `/etc`: the cascade
that D-18 removed for services. Nonux is meant for small servers,
appliances and dedicated machines (README), which log in on a console and
over SSH with keys.

**Decision.**
- shadow is built `--without-libpam`: `login`, `su`, `passwd`, `chpasswd`
  and the rest check `/etc/shadow` themselves and read their settings from
  `/etc/login.defs` (PATH, umask, `securetty` through `CONSOLE`, nologin,
  failure logging). `ENCRYPT_METHOD SHA512` is set there: without it
  shadow falls back to DES. Chimera removed the keys its PAM files made
  useless (`NOLOGINS_FILE`, `FAIL_DELAY`, `LASTLOG_ENAB`, `MOTD_FILE`,
  `OBSCURE_CHECKS_ENAB`); a Nonux patch adds them back, or `/etc/nologin`
  would not stop logins and `passwd` would check nothing.
- util-linux is built without `runuser`, its only program that needs PAM.
- linux-pam is not part of Nonux. cbuild's lint rejects a Nonux package
  that installs PAM service files or modules (`pam.d`, `security`): such a
  package is built without PAM instead.
- Later ports follow the same rule: OpenSSH without PAM (keys, or
  passwords checked against `/etc/shadow`), OpenDoas `--without-pam`.

**Pros**
- One layer less: no libpam, no `pam.d` stack, no vendor directory, and one
  configuration file (`login.defs`) instead of a stack per program.
- Fewer packages and patches in the image (linux-pam needed two patches and
  had to skip its tests).
- Chimera's `chpasswd` PAM file (`pam_permit` only, which set no password)
  no longer matters.

**Cons**
- No PAM plug-ins: no two-factor or U2F login, no `pam_limits` (shadow has
  its own simpler limits file), no LDAP or Kerberos login.
- turnstile needs PAM (a build dependency, `pam_turnstile` and a PAM session
  in its daemon), so there are no per-user dinit services without a fork.
- Greeters (greetd, SDDM, GDM, LightDM) need PAM, and so do logind sessions
  (`pam_elogind`): a graphical desktop would need a new decision.
- `PREVENT_NO_AUTH superuser` does not stop root from logging in with an
  empty password in `/etc/shadow` (an upstream shadow bug: it tests the
  `x` of `/etc/passwd`). Chimera's PAM files allowed empty passwords too
  (`nullok`), so this is not a new hole, but the setting does not help.
  Update, 21 December 2026: fixed by shadow patch 0004 (login reads
  `/etc/shadow` first), and the boot check proves that root with an empty
  password cannot log in.
- Each later package that Chimera builds with PAM needs a build flag
  (OpenSSH, doas, cronie, ...), a small change at each sync.

**Alternative considered.** PAM with its files only in `/etc/pam.d` and no
vendor directory (the first proposal): it keeps Chimera's design and the
desktop open, at the cost of the layer above.

### D-31 — The kernel starts dinit directly, which reads only `/etc/dinit.d` (6 December 2026)

**Status:** taken by Vic on 8 December 2026 (phase 2 step 3). Answers the
first "to verify" of D-18b.

**Proposal.**
- `/bin/init` is a link to `dinit`, owned by `nonux-services`. The kernel
  looks for `/bin/init` by itself (`hier.md`), so the boot needs no
  `init=` option and no init script. Chimera's `init` script (81 lines)
  cleans the environment and sets `PATH`: dinit does the same from
  `/etc/dinit/environment` (`!clear`, `PATH=/bin`), which it reads at start.
- dinit reads services only from `/etc/dinit.d` and `/run/dinit.d` (one
  patch; upstream also reads `/usr/local/lib/dinit.d` and `/lib/dinit.d`),
  and the user instance only from `/etc/dinit.d/user` and the user's home.
  At shutdown dinit runs `/bin/umount -a -r` (util-linux) and
  `/bin/swapoff -a` (second patch: upstream runs `/sbin/swapoff`).

**Pros**
- No shell between the kernel and dinit (A-1); one directory of services.

**Cons**
- Options of the init script are lost: core dump limit, `--quiet`, log
  level and log file from `/etc/dinit/init`. If needed they can be given
  to dinit on the kernel command line, after `--` (the kernel passes what
  follows to init as arguments).

### D-32 — From `dinit-chimera` only the helper programs (6 December 2026)

**Status:** taken by Vic on 8 December 2026 (phase 2 step 3). Applies D-18b.

**Proposal.** With the Nonux layout the `dinit-chimera` package keeps only
its 12 C++ helpers (`mnt`, `sysctl`, `kmod`, `swap`, `hwclock`, ...), in
`/lib/dinit-chimera/` (internal programs, `hier.md`): no services, scripts,
`init`, tmpfiles, sysctl files or trigger, and so none of their
dependencies (`snooze`, `tzdb`, `sulogin`, ...). Its source gets two
patches, like every other package with paths: fragments (`sysctl.d`,
`modules-load.d`, `binfmt.d`) only from `/etc` and `/run`, and mount
helpers from `/bin`. D-18b said "built without changes": these patches
change paths only, not what the helpers do; no fork of its services is
kept.

**Pros**
- Our services call compiled programs, as D-18b wants, without rewriting
  what Chimera already wrote in C++ (about 5,300 lines).
- The changes are in the template and in two small patches: syncs with
  Chimera stay simple.

**Cons**
- The helpers' command-line arguments are an interface we depend on: at
  each sync, check that they have not changed (D-18b already says so).

### D-33 — `nonux-services` packaged from `services/` through a link (6 December 2026)

**Status:** taken by Vic on 8 December 2026 (phase 2 step 3), with the
alternative below kept as a follow-up for phase 4.

**Proposal.** The services live in `services/` of this repository (D-18b,
`CLAUDE.md`). The cports template `main/nonux-services` has its `files`
directory as a link to `../../../services`, which leads there when cports
is the submodule of this repository, as it always is for Nonux builds. The
template stops with a clear message when the link leads nowhere.

**Pros**
- A change to a service is one commit here, then a rebuild: no tarball, no
  checksum, no second PR in cports while the services change every day.

**Cons**
- The template builds only from the submodule, not from a lone clone of
  the fork.
- The package version does not follow the services: a laptop that already
  built `nonux-services` must rebuild it with `-f` after a change.

**Alternative, for later (follow-up, phase 4).** A source tarball of this repository at a tag
(`source = .../archive/<tag>.tar.gz`, with its `sha256`), the usual cports
way, once the services change rarely (phase 4).

### D-34 — Graphical desktop without PAM (6 December 2026)

**Status:** open, to be decided later (Vic, 6 December 2026), when a
desktop is ported. Recorded now because D-30 limits the choice.

**Context.** With no PAM (D-30) there are no greeters (greetd, SDDM, GDM
and LightDM all need PAM), no turnstile (it needs PAM) and no logind
sessions (elogind registers them through `pam_elogind`). GNOME and KDE
Plasma expect a logind session, so they are out unless PAM comes back.

**Option A (the likely one).** Log in on the console, then start a Wayland
compositor by hand or from the shell profile:
- a wlroots compositor (Sway or labwc, both in cports), which gets the
  seat (access to the GPU and input devices) from `seatd` through
  `libseat`, both in cports (`libseat-seatd`), with no logind;
- `swaylock`, which can check the password against `/etc/shadow` itself
  (its shadow backend, with the setuid bit);
- `XDG_RUNTIME_DIR` (`/run/user/<uid>`, owned by the user, mode 0700)
  created by Nonux itself, since turnstile and elogind would normally do
  it: how (a small root service at login, or `tmpfiles` per user) is part
  of this decision;
- a D-Bus session bus started with the compositor (`dbus-run-session`).

**Option B.** No graphical desktop: Nonux stays a console and SSH system,
as the README's targets (servers, appliances, dedicated machines) allow.

**Option C.** A full desktop (GNOME, KDE Plasma) or a greeter: needs PAM
and logind back, so D-30 would be reopened.

**To verify before deciding.** Which programs of the chosen desktop still
need logind or polkit (polkit decides "local user" from logind sessions);
whether `libseat` and the compositor build in the Nonux layout; how
user services (PipeWire, notifications) start without turnstile.

### D-35 — udev, with its rules and hardware database only in `/etc/udev` (8 December 2026)

**Status:** taken by Vic on 8 December 2026 (phase 2 step 4), choosing
"port udev now" with rules only in `/etc/udev/rules.d`. It closes the
`udev/rules.d` and `udev/hwdb.d` case that D-18 left open.

**Context.** LVM and software RAID (D-20) come in step 4. In Chimera
`lvm2`, `mdadm` and `e2fsprogs` are built against udev, and a PC also needs
a device manager to load the modules of the devices it finds (network
cards, sound, input) and to make the `/dev/disk/by-*` links. udev reads its
rules from `/etc`, `/run`, `/usr/local/lib` and `/usr/lib`, a cascade of
defaults with overrides of the kind D-18 removed.

**Options.** (A) Chimera's udev (the standalone build of systemd's udev);
(B) no device manager in step 4: `devtmpfs` only, `lvm2` and `mdadm`
without udev and activated by explicit calls at boot, udev postponed to
phase 4; (C) `mdevd`, a small device manager that `lvm2` and `mdadm` do
not expect.

**Decision.** Option A.
1. udev reads its rules, hwdb sources and other drop-in files only from
   `/etc` and `/run` (rules made at runtime), and its compiled `hwdb.bin`
   only from `/etc/udev/hwdb.bin`, where `udev-hwdb update` writes it
   (`patches-nonux` of `main/udev`).
2. Packages install their rules in `/etc/udev/rules.d` and their hwdb
   sources in `/etc/udev/hwdb.d`: both join the directories of D-18 in
   cbuild (`layout.ETC_DIRS`), and cbuild moves them there also when a
   build system installs them under its prefix, in `/lib/udev`.
3. udev's helper programs (`ata_id`, `scsi_id`, ...) and the daemon
   (`/lib/udev/udevd`, a link to `udevadm`) are internal programs of the
   package, in `/lib/udev` (`docs/hier.md`).
4. Our own services start `udevd` supervised, replay the devices found
   before it (`udevadm trigger --wait-daemon`) and wait for them
   (`udevadm settle`) before the filesystems are checked.

**Rationale.** It is the path Chimera maintains: `lvm2`, `mdadm` and the
rest keep their udev integration with no patch each, and module loading
and the disk links work as users expect. The cost is the size of udev
(systemd's code base) and one patch at each sync.

**Consequences.**
- As with D-18, a package's rule and the administrator's override share a
  directory: overriding a rule means editing a file of a package (apk
  keeps the edit and leaves a `.apk-new`). To be settled in the style guide
  (phase 5), with the other D-18 directories.
- `udevadm` still has strings with `/usr` in code that udev does not use
  (`os-release`, `nologin`, the `/usr` update check of systemd's shared
  code): left for the path audit of phase 3.

---

### D-36 — LVM out of the base image; software RAID stays (11 December 2026)

**Status:** taken by Vic on 11 December 2026, after a pros and cons
analysis in the project chat. It revises the LVM part of D-20.

**Context.** Step 4 brought LVM and software RAID in, as D-20 asked, and
both passed the boot check. Vic asked what Nonux would lose without LVM.
Without an initramfs (D-22) LVM cannot hold the root unless the kernel
sets it up from its command line (`dm-mod.create=`, `DM_INIT`), which Nonux
does not use; so LVM only serves `/home` and data disks.

**Pros of removing it from the base image.** Fewer system scripts and
services (A-1): lvm2 brings a boot service, udev rules, a large
configuration file and helper scripts that need bash and jq. A one-disk PC
rarely needs it, and plain partitions are easier to understand and to
repair. A smaller build and boot (no lvm2 or libaio in the image) and a
faster boot check.

**Cons.** No resizing or snapshots of volumes (D-21's manual snapshots go
with it; a filesystem with snapshots could come back later). Disks set up
with LVM by another system cannot be mounted until lvm2 is installed. Part
of the step 4 work stops being used by default.

**Decision.**
1. The base image (`nonux-services` and what it depends on) has no LVM.
   Software RAID (`mdadm`, the `mdraid` service) stays.
2. `lvm2` stays in the repository as an optional package, still built and
   kept without `/usr`. Its boot service (`lvm`, activating the volume
   groups that udev has not activated) moves from `services/` into the
   package (`main/lvm2/files-nonux`), like `dmeventd`.
3. Optional storage layers hook into the boot without a change to
   `nonux-services`: `fsck` waits for every service linked in
   `/etc/dinit.d/storage.d` (`waits-for.d`), and `lvm2` installs a link
   there. Installing `lvm2` is enough for its volumes to be activated
   before the filesystems are checked and mounted.
4. The device mapper stays built into the kernel (`BLK_DEV_DM=y`): it costs
   little, and LVM installed later, or disk encryption (D-19 revisited),
   needs it at boot without a module.

**Consequences.**
- The boot check makes its RAID 1 array without LVM: ext4 directly on the
  array, mounted on `/mnt` by label.
- The `Boot` workflow keeps building `lvm2`, so the optional package does
  not rot; a boot test with lvm2 installed is left for later.
- D-21's "snapshots with LVM" now needs `lvm2` installed by hand.
- A system installed before D-36 that uses LVM must run `apk add lvm2`
  before upgrading: lvm2 came in only as a dependency of
  `nonux-services`, so apk would remove it with the upgrade (found by the
  review; no such system exists yet).
- `lvm2`'s service needs the services of `nonux-services` (`mdraid`,
  `udev-settle`, ...): on Nonux, lvm2 is installed on top of the base
  image, never without it.
- The device mapper's targets (`dm-snapshot`, `dm-raid`, `dm-thin-pool`,
  ...) stay kernel modules, loaded on demand, so that `apk add lvm2` can
  open LVM disks made by other systems.

### D-37 — `/etc/machine-id` made by the package that needs it (16 December 2026)

**Status:** taken by Vic on 16 December 2026, after a pros and cons
analysis in the thread of phase 2 step 4.

**Context.** `/etc/machine-id` is a random identifier, one per
installation. dbus reads it, and so do Flatpak, some DHCP clients, loggers
and `%m` in tmpfiles.d lines. Nothing in the base image reads it.
Chimera makes it at every boot with a shell script (`machine-id.sh`):
a random value in `/run`, bind-mounted over `/etc/machine-id` on the
first boot or with a read-only root.

**Pros of waiting for a package.** No new boot script or service (A-1)
for a file nobody reads yet. dbus, its first user, can make it when it is
installed (`dbus-uuidgen --ensure`), as on Alpine and Void.

**Cons.** A program that expects the file finds none until then. A
package that reads it without making it needs a fix of its own.

**Decision.**
1. No boot service makes `/etc/machine-id`.
2. The first package that needs it makes it at install time, in its
   trigger or post-install script, if it is missing, empty or holds
   no valid identifier (Chimera writes "uninitialized"); dbus, in
   phase 4, is the expected one (`dbus-uuidgen --ensure`).
3. No image or package ships the file: copies of a disk image would share
   the same identifier. The boot check fails if the image has one, before
   and after its boots.

### D-38 — `/etc/os-release` names Nonux, one file only in `/etc` (16 December 2026)

**Status:** taken by Vic on 16 December 2026, after a pros and cons
analysis in the thread of phase 2 step 4.

**Context.** base-files still named Chimera in `os-release`, the login
banner (`/etc/issue`) and `lsb_release`. Chimera ships `os-release` and
`chimera-release` in `/usr/lib` (for Nonux, `/lib`) and links them from
`/etc` with tmpfiles.d lines run at boot: the "default in `/lib`,
override in `/etc`" pattern that D-18 and H-8 reject for other files.
cmake's `GNUInstallDirs` (Chimera's patch) reads `/etc/chimera-release`
to install libraries in `lib` instead of `lib64`.

**Pros of one file in `/etc`.** One place, as for every other default;
nothing is made at boot; the image has the file before its first boot.
The `/lib/os-release` fallbacks patched into agetty, sd-tools and
util-linux just find nothing, which they already handle.

**Cons.** `/etc/os-release` is a file apk tracks in `/etc`: if someone
edits it, upgrades leave an `.apk-new` beside it and the old text stays.
`os-release(5)` expects a vendor copy in `/usr/lib`; a tool that reads
only that path finds nothing on Nonux (none known in the image).
An installed system upgraded from base-files r1 keeps the two `/etc`
links that tmpfiles made, now dangling (apk leaves its files as
`.apk-new`), and cmake would then pick `lib64`. No Nonux system is
installed yet: images are built fresh, and the base-files of Chimera has
no pre- or post-upgrade scripts to clean this up. On such a system,
remove the two links and rename the `.apk-new` files.

**Decision.**
1. `/etc/os-release`: `NAME`, `PRETTY_NAME` "Nonux", `ID=nonux`,
   `ID_LIKE=chimera` (tools that know Chimera treat Nonux as kin),
   `HOME_URL` the -Nonux repository. The login banner and `lsb_release`
   say Nonux too.
2. `os-release` and `chimera-release` are real files only in `/etc`, with
   no copy in `/lib` and no tmpfiles.d link. `chimera-release` stays for
   cmake: without it cmake on Nonux would pick `/lib64`, which is
   forbidden.
3. The boot check fails if `/etc/os-release` is missing, a link, or does
   not say `ID="nonux"`, if `/lib/os-release` or `/lib/chimera-release`
   exists, or if the login banner does not name Nonux.

### D-39 — The cports fork is synced by merging, not rebasing (21 December 2026)

**Status:** taken (Vic, 22 December 2026, by merging the first sync).

**Context.** The phase 0 plan spoke of rebasing our commits on Chimera's.
Phase 3 starts with the first sync (`phase-3-plan.md`, point 1).

**Pros of merging.** `nonux` is published and every commit of this
repository names one of its commits: a rebase would rewrite them, and old
versions of Nonux could no longer be checked out once GitHub drops the
orphaned commits. Conflicts are resolved once, not again for each of our
commits.

**Cons.** Our changes are not a tidy stack on top of Chimera's; to see them
one compares the two branches (`git diff upstream/master nonux`). The pull
request of a sync must be merged with a merge commit: a squash would lose
the common ancestor.

**Decision.** Merge `chimera-linux/cports` `master` into `nonux`, as
[`cports-sync.md`](cports-sync.md) describes.

### D-40 — Only the C++ runtime from LLVM, built on its own (22 December 2026)

**Status:** taken (Vic, 22 December 2026).

**Context.** dinit is written in C++, and so are `ln`, `realpath`, `users`,
`pzstd` and the `dinit-chimera` helpers. They need three libraries at run
time, 1.4 MB in all: `libc++`, `libc++abi` and `libunwind`. Until now these
came out of the package of the whole compiler, so building the image meant
building LLVM (three hours on GitHub at each change of cbuild), although
nothing else of LLVM was in it.

**Options**
- *GNU libstdc++ instead of libc++.* It needs GCC, which Chimera does not
  have, and everything in C++ built with it: a second toolchain to avoid
  a part of the first.
- *Chimera's binary packages.* No build, but they install in `/usr`.
- *Programs without C++.* dinit is the init system (D-2), so no.
- *The three libraries built on their own*, from the same sources.

**Decision.** `main/nonux-libcxx` builds the three libraries with the build
root's clang, in about a minute, from the sources and with the options of
`main/llvm23`. Without `/usr`, `llvm23` leaves them out and depends on
`nonux-libcxx`, so there is one copy; `llvm-runtimes` does not exist.
`llvm23` and `llvm` stay in cports as optional packages for whoever wants a
compiler on Nonux, built and checked by their own workflow (`llvm.yml`),
started by hand.

**Cons**
- One more package to keep in step with `llvm23` at each sync:
  `tools/tests/test_libcxx.py` checks version, checksum, patches and
  options.
- Programs are compiled with the libc++ headers of Chimera's `llvm23` in the
  build root (D-27), which can become newer than our library between two
  syncs; `check-root.sh` looks for C++ symbols that the library lacks.
- A change that breaks `llvm23` without `/usr` is found only when the LLVM
  workflow is started.

**Consequence.** Build dependencies still come from Chimera (D-27), whose
`base-cbuild` depends on `llvm-runtimes`: the phase that gives the build
root our layout has to change that too.

### D-41 — Published packages: a signed release for each build of `main` (22 December 2026)

**Status:** taken (Vic, 22 December 2026).

**Context.** Phase 3, point 2 (`phase-3-plan.md`): the packages built from
`main` are published as a signed apk repository in GitHub Releases, and CI
boots from it when `cports` has not changed. The point left open how each
new set replaces the one before.

**Options**
- *A new release for each build.* Sets never mix, and the older ones stay
  for going back; old releases must be deleted.
- *One release, replaced in place.* One fixed address and nothing to
  delete; but a download during an update can mix two builds. apk 3.0.8
  does not notice: tested, it installs a package replaced by another build
  with the same version and key without a word.
- *GitHub Pages.* A usual repository address, updated all at once; at most
  1 GB, about 100 GB of downloads a month, and no going back.

**Decision.** A new release for each build, `packages-DATE-RUN`; the newest
five are kept. Its files never change after it is published.
- Only the `publish` job of `boot.yml` signs, only on `main`, after the boot
  test. The private key is a secret of the GitHub environment `packages`,
  whose settings allow only `main`: neither the build jobs nor a branch see
  it.
- Every package is signed again there, as well as the index: apk refuses a
  package signed only by the throwaway key of its build.
- A run without `apk-tools` (Alpine's GitLab refusing the runner) is not
  published.
- The release becomes the latest only after an image installed from it, with
  the signatures checked, has booted.
- `base-files` has the public key, in `/etc/apk/keys`. The image names no
  repository until there is a network (phase 4).

**Cons**
- A key to keep safe, and to replace if it leaks
  ([`phase-3-repository.md`](phase-3-repository.md)).
- Two builds of the same version differ (time, build root): a release says
  which commit it was built from, not that anyone can rebuild it identical.

---

## Proposals from the VibeOS comparison (4 December 2026)

Four ideas taken from [VibeOS](https://github.com/DimitriFourny/vibeOS), a
from-scratch Rust OS for arm64 that is also built by Claude agents from a
`CLAUDE.md` contract. They are **proposed**: each is discussed on its own,
its pros and cons are recorded here, and Vittorio decides whether it goes
into the plan.

### D-23 — QEMU boot test in CI

**Status:** taken, for phase 3 (Vittorio, 4 December 2026).

**Idea:** once there is a bootable image, CI boots it headless in QEMU
(x86_64) and fails if boot does not reach a known point, or if anything
tries to open a path under a forbidden directory (`/usr`, `/sbin`, `/lib64`,
...). VibeOS treats a change as done only when `cargo xtask test` boots the
system and passes.

**Pros**
- It sees what the static inventory cannot: paths compiled into binaries,
  `dlopen` paths, the kernel's own defaults (`/sbin/modprobe`).
- It enforces the "no compatibility symlinks" rule mechanically.
- It catches `/usr` paths that a Chimera sync brings back, on the next run.
- It is cheap: the repository is public and GitHub's Linux runners have KVM.

**Cons**
- It needs a bootable image, which does not exist before phase 2.
- CI cannot build the image (LLVM alone takes hours): it must download
  packages built elsewhere, so an apk repository has to be published.
- It covers only what runs at boot, plus any smoke commands we add.
- A missing `/usr` only gives `ENOENT`, which programs often ignore: the
  image needs a small tracer that logs lookups under forbidden paths. It is
  code to maintain, and boot tests can be flaky.

**Decision:** yes, in phase 3. Phase 2 is checked by hand on the laptop. The
CI test comes in phase 3, together with the build root without `/usr` and a
published package repository: first "boots to a login prompt", then the
forbidden-path tracer.

**Update (21 December 2026, `phase-3-plan.md`):** the build root without
`/usr` moves to its own phase after phase 4. The repository is published
from `main` as signed packages in a GitHub Release (point 2), and the
tracer uses the kernel's syscall tracepoints through tracefs (point 3).

**Update (1 January 2027):** the tracer is in `boot-qemu.sh --check`
(`phase-3-tracer.md`). It uses the kernel's tracing through tracefs, but with
kprobes on the directory lookup instead of the syscall tracepoints: those
miss relative paths and symlinks.

### D-24 — Read-only root with one writable mount

**Status:** rejected (Vittorio, 4 December 2026).

**Idea:** the system (`/bin`, `/lib`, `/include`, `/share`) is mounted
read-only, and all changing state lives under a single writable place.
VibeOS has a read-only image at `/` and everything that changes under
`/data` (`/data/etc`, `/data/tmp`). For Nonux it interacts with D-21, D-22,
H-5 and with where `/etc`, `/var` and `/home` live.

VibeOS's form cannot be copied: changing configuration in `/data/etc` next
to defaults in `/etc` is the cascade D-18 forbids, and without an initramfs
(D-22) `/etc` must stay on the root, because dinit reads it first. For Nonux
it would mean a root mounted read-only after boot, with `/var` and `/home`
writable and `/tmp` in RAM.

**Pros**
- System files cannot be changed by accident or by a misbehaving program
  (not real security: root can remount).
- A root that is never written survives power cuts without repair.
- Programs that write caches into `/lib` or `/share` fail at once, which
  exposes layout bugs.
- It fits the appliances and small servers the README names.

**Cons**
- Many programs write to `/etc` at run time (`resolv.conf`, `machine-id`,
  `adjtime`, `passwd` and `shadow`, apk's `world`): each needs a fix or a
  move to `/run`.
- Every configuration edit and `apk upgrade` needs a remount.
- Without snapshots (D-21) it gives none of the atomic updates that
  immutable distributions get from it.

**Decision:** no, neither as default nor as an optional mode. The root stays
writable like any Linux system.

### D-25 — Published measurements

**Status:** taken, for phase 3 (Vittorio, 4 December 2026).

**Idea:** the README carries a small table measured on each release: image
size, number of packages, time from kernel to login, RAM in use when idle,
lines of shell run at boot. VibeOS publishes such a table to back its
"light and fast" claim. The last measure is ours: it checks the "minimal
system scripts" goal directly.

**Pros**
- It backs the README's "lean" claim with facts.
- It catches regressions: a sync that grows the image or adds a boot script
  moves a number.
- It is almost free with D-23: the same QEMU boot gives boot time and RAM.

**Cons**
- Nothing to measure before the phase 2 image.
- QEMU is not real hardware and CI runners are noisy: the table must say how
  it was measured and use ranges, not exact milliseconds.
- Numbers written by hand go stale; they must come from a script.
- They invite unfair comparisons (VibeOS is not Linux).

**Decision:** yes, automated in phase 3 (Chimera measured as users get it,
with its initramfs: `phase-3-plan.md` point 5). The D-23 CI run measures the image
and updates the table in the README, with a plain Chimera image measured the
same way for comparison.

**Result** (1 January 2027): `image/measure.sh`, run by
`.github/workflows/measure.yml`; numbers and method in
[`measurements.md`](measurements.md). A change of the numbers arrives as a
pull request, not as a commit on `main`.

### D-26 — Adversarial review of risky patches

**Status:** taken, from now on (Vittorio, 4 December 2026).

**Idea:** changes to core packages (musl, clang's search paths, cbuild's
prefix handling, boot services) get a second, independent review whose
only goal is to break them with tests, and its findings go back to the
author before merging. VibeOS did this for the scheduler, memory,
cryptography, TLS and SSH.

**Pros**
- These bugs fail silently: `-DC_INCLUDE_DIRS` compiled hello world but
  skipped the fortify headers and musl's header order (see "H-7 in
  practice"). A reviewer who tries to break the change looks for exactly
  this.
- Vittorio does not have to read clang C++ patches line by line: the tests
  are the evidence.
- Findings become lasting checks in `check-llvm.sh`, `check-musl.sh` and
  later the D-23 run.
- Limited to a short list of areas, so most PRs are not slowed down.

**Cons**
- Extra time and tokens: one more review run per risky PR.
- The reviewer cannot always run what it attacks (an LLVM rebuild takes
  hours): for the toolchain it is mostly reading plus small tests on built
  packages, or tests on the laptop.
- A second Claude shares blind spots with the first: it is not a human
  audit.
- The list needs discipline, or the cost grows with it.

**Decision:** yes, from now on. The risky areas and the rule are in
`CLAUDE.md` ("Risky changes").
