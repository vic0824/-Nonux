# hier — Nonux filesystem layout

Status: draft (phase 0, step 1). This document is the normative reference
for the layout. The same specification exists in machine-readable form in
[`hier.toml`](hier.toml) and as a man page in [`man/hier.7`](man/hier.7).

## Principles

1. A single directory for each type of file (L-1).
2. No `/usr` hierarchy (L-2): the install prefix is `/`.
3. No compatibility symlinks to FHS paths (L-3).
4. All executables, system and user, in `/bin` (L-4).

## Allowed directories

| Directory | Content | Notes |
|----------|-----------|------|
| `/bin` | All executables meant for the `PATH` | No subdirectories |
| `/lib` | Shared and static libraries, dynamic loader, kernel modules (`/lib/modules`), firmware (`/lib/firmware`), `pkgconfig` files | |
| `/lib/<package>/` | Internal executables not meant for the `PATH` (the equivalent of `libexec`) | Decision D-6 |
| `/include` | C/C++ headers | |
| `/share` | Architecture-independent data: man, locale, icons, fonts, package data | |
| `/etc` | Configuration, including dinit services and package defaults (`dinit.d`, `tmpfiles.d`, `sysusers.d`, `sysctl.d`, `modprobe.d`, `depmod.d`, `modules-load.d`, `binfmt.d`), shell profile fragments (`profile.d`) and the shells packages add to `/etc/shells` (`shells.d`), udev's rules and hardware database (`udev/rules.d`, `udev/hwdb.d`) | Under git. Decisions D-18, H-8, H-10 and D-35 |
| `/var` | Persistent variable data: `log/`, `cache/`, `lib/` (service state), `spool/` | |
| `/run` | Runtime data | tmpfs |
| `/tmp` | Temporary files | tmpfs |
| `/home` | User homes | Inside the homes XDG applies (`~/.local/bin` etc.) |
| `/root` | root's home | |
| `/boot` | Kernel (UKI), ESP | No initramfs (D-22) |
| `/mnt` | Single place for manual and automatic mounts | |
| `/dev` | Kernel virtual filesystem | Not modifiable |
| `/proc` | Kernel virtual filesystem | Not modifiable |
| `/sys` | Kernel virtual filesystem | Not modifiable |
| `/src` | Sources, including the kernel | Optional |

Any other entry in the root is an error.

## Forbidden paths

They must not exist, not even as symlinks, and must not appear in the files
installed by packages (binaries, scripts, data files).

| Path | Instead |
|----------|--------------|
| `/usr` | `/` |
| `/usr/local` | `/` |
| `/sbin` | `/bin` |
| `/lib64` | `/lib` |
| `/lib32` | `/lib` |
| `/libexec` | `/lib/<package>` |
| `/opt` | `/` |
| `/media` | `/mnt` |
| `/srv` | `/var/lib/<service>` |
| `/var/run` | `/run` |
| `/var/lock` | `/run/lock` |
| `/var/tmp` | `/tmp` |

`/var/run` and `/var/lock` are not in the original plan: they are the two
most common compatibility symlinks and fall under rule L-3. `/var/tmp` is
forbidden because there is only one temporary directory (point H-1).

## Build system variables

Values that the build profile must pass to every package.

| Variable | Value | autotools | Meson | CMake (`GNUInstallDirs`) |
|-----------|--------|-----------|-------|--------------------------|
| `prefix` | `/` | `--prefix=` | `--prefix=/` | `CMAKE_INSTALL_PREFIX=/` |
| `bindir` | `/bin` | `--bindir` | `--bindir` | `CMAKE_INSTALL_BINDIR` |
| `sbindir` | `/bin` | `--sbindir` | `--sbindir` | `CMAKE_INSTALL_SBINDIR` |
| `libdir` | `/lib` | `--libdir` | `--libdir` | `CMAKE_INSTALL_LIBDIR` |
| `libexecdir` | `/lib` | `--libexecdir` | `--libexecdir` | `CMAKE_INSTALL_LIBEXECDIR` |
| `includedir` | `/include` | `--includedir` | `--includedir` | `CMAKE_INSTALL_INCLUDEDIR` |
| `datarootdir`, `datadir` | `/share` | `--datarootdir`, `--datadir` | `--datadir` | `CMAKE_INSTALL_DATAROOTDIR` |
| `mandir` | `/share/man` | `--mandir` | `--mandir` | `CMAKE_INSTALL_MANDIR` |
| `infodir` | `/share/info` | `--infodir` | `--infodir` | `CMAKE_INSTALL_INFODIR` |
| `localedir` | `/share/locale` | `--localedir` | `--localedir` | `CMAKE_INSTALL_LOCALEDIR` |
| `docdir` | `/share/doc` | `--docdir` | — | `CMAKE_INSTALL_DOCDIR` |
| `sysconfdir` | `/etc` | `--sysconfdir` | `--sysconfdir` | `CMAKE_INSTALL_SYSCONFDIR` |
| `localstatedir` | `/var` | `--localstatedir` | `--localstatedir` | `CMAKE_INSTALL_LOCALSTATEDIR` |
| `sharedstatedir` | `/var/lib` | `--sharedstatedir` | `--sharedstatedir` | `CMAKE_INSTALL_SHAREDSTATEDIR` |
| `runstatedir` | `/run` | `--runstatedir` | — | `CMAKE_INSTALL_RUNSTATEDIR` |

`pkg-config` searches in `/lib/pkgconfig` and `/share/pkgconfig`.

Points to verify in phase 1 (prefix `/`):

- **autotools:** with `--prefix=/` the derived variables become `//bin`,
  `//lib`. This is avoided by always passing every directory explicitly, as
  cbuild already does for almost all of them.
- **CMake:** with the prefix `/`, `GNUInstallDirs` prepends `usr/` to all
  relative directories. Confirmed in the feasibility test: they must be
  passed as absolute paths (`-DCMAKE_INSTALL_LIBDIR=/lib` etc.).
- **Generated files:** `.pc` files and CMake configuration files contain
  `prefix=/` and therefore paths like `//include`. To be normalised in a hook.
- **`libexecdir=/lib`:** packages that install directly into `$libexecdir`
  instead of `$libexecdir/<package>` end up in `/lib`. This is Chimera's
  current behaviour (`/usr/lib`); `path-audit` will have to flag loose
  executables in `/lib`.

## Paths the kernel expects

| Path | Status |
|----------|-------|
| init | `linux-nonux` starts `/bin/init` (`CONFIG_DEFAULT_INIT`); only if that fails it tries `/etc/init`, `/bin/init` and `/bin/sh`, no longer `/sbin/init`. `/bin/init` is a link to `dinit`, from `nonux-services` (D-31). |
| `/lib/modules` | Already compliant. |
| `/lib/firmware` | Already compliant. |
| `/sbin/modprobe`, `/sbin/hotplug` | Default paths of `kernel.modprobe` and of the uevent helper: set to `/bin/modprobe` with `CONFIG_MODPROBE_PATH` (or sysctl), and disable the uevent helper. |
| `/sbin/poweroff` | Default of `kernel.poweroff_cmd`: `/bin/poweroff` in `linux-nonux`, by a patch. `nonux-services` also sets it via sysctl (`/etc/sysctl.d/10-nonux.conf`), for another kernel. |
| `/sbin/reboot`, `/sbin/request-key` | Hard-coded in the kernel (`orderly_reboot()`, used on hardware protection events, and key requests from the kernel, e.g. NFS), with no sysctl: in `/bin` in `linux-nonux`, by the same patch. Those of modules whose programs Nonux does not package (bridge, drbd, nfsd, ocfs2, uvesafb) are on the list of the path audit ([`phase-3-audit.md`](phase-3-audit.md)). |

## Special cases

Cases that §2 of the plan did not cover. The decisions, with their rationale,
are in [`decisions.md`](decisions.md). They are all closed.

| # | Question | Decision |
|---|---------|----------|
| H-1 | `/var/tmp` (temporary files that survive a reboot) | **Closed:** forbidden; `/tmp` stays the only temporary directory, in RAM. |
| H-2 | dinit services provided by packages | **Closed (D-18):** all in `/etc/dinit.d`. |
| H-3 | Defaults for `sysctl`, `modprobe`, `tmpfiles`, `sysusers` that Chimera puts in `/usr/lib/*.d` | **Closed (D-18):** all in `/etc/<directory>`. |
| H-4 | Cross-compiler sysroots (`/usr/<triplet>` in cports) | **Closed:** cross-compilers are not packaged (x86_64 only). |
| H-5 | Service users' homes | **Closed:** `/var/lib/<service>`. |
| H-6 | Package licences | **Closed:** `/share/licenses/<package>`. |
| H-7 | Side-by-side installs of several versions (e.g. LLVM in `/usr/lib/llvm23`) | **Closed:** a single LLVM version, directly in `/bin` and `/lib`. Fallback, only if the template makes it necessary: `/lib/llvm<N>/` as a documented exception. |
| H-8 | Shell profile fragments (Chimera: `/usr/lib/profile.d` and `/etc/profile.d`) | **Closed:** only `/etc/profile.d`, like D-18. |
| H-10 | Shells that packages add to `/etc/shells` (Chimera: `/usr/lib/shells.d` and `/etc/shells.d`) | **Closed:** only `/etc/shells.d`, like H-8. |
