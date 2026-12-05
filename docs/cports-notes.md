# Technical note — `/usr` in cports

Phase 0, step 3. Status: first version, 26 November 2026.

Base analysed: `chimera-linux/cports`, commit
`f4aac13d0426e3118e12bf4c4ff9f820eb8280aa` (26/11/2026).
The numbers come from `tools/usr-inventory/usr_inventory.py` and are
regenerated with:

```
tools/usr-inventory/usr_inventory.py <cports> \
    --csv usr-inventory.csv --md summary.md \
    --core-md docs/cports-cbuild-notes.md \
    --packages tools/usr-inventory/minimal.txt
```

## 1. Summary

- The `/usr` prefix **is not a parameter** of cports: it is hard-coded in
  every build style and in the template helpers. There is no single place to
  change, but the places are few and all in cbuild: 268 lines in 38 files.
- 1143 packages out of 3323 mention `usr`. Of these, 859 (75%) do so with
  literal paths relative to the destdir (`"usr/bin/foo"`), which can be
  rewritten mechanically, and 525 have only that kind of reference.
- The minimal system (27 packages) has 394 lines to touch, 312 of which are
  mechanical.
- apk-tools has no `/usr` in its code: it already uses `lib/apk`, `etc/apk`,
  `var/cache/apk`.
- The clang driver needs less than expected: one configuration option and a
  one-line patch (§5). Risk R-1 goes down.
- The biggest problem is not the prefix but `dinit-chimera`: boot shell
  scripts and defaults in `/usr/lib/*.d`, in conflict with A-1 and C-3 (§6).

**Indication for D-10:** the data favour Chimera, and the build test
([`feasibility-test.md`](feasibility-test.md)) succeeded on three packages.

## 2. Where the prefix is defined

Full list, line by line: [`cports-cbuild-notes.md`](cports-cbuild-notes.md).
The places that matter:

| What | File and lines | Content |
|------|--------------|-----------|
| autotools | `src/cbuild/util/gnu_configure.py:84-91` | `--prefix=/usr`, `--sbindir=/usr/bin`, `--bindir`, `--libdir`, `--libexecdir=/usr/lib`, `--mandir`, `--infodir` |
| libtool | `src/cbuild/util/gnu_configure.py:8` | `lt_cv_sys_lib_dlsearch_path_spec` with `/usr/lib64 /usr/lib32 /usr/lib /lib /usr/local/lib` |
| Meson | `src/cbuild/util/meson.py:84-92` | `--prefix=/usr` and seven derived directories |
| Meson, cross file | `src/cbuild/util/meson.py:36` | `llvm-config = '/usr/bin/llvm-config'` |
| CMake | `src/cbuild/util/cmake.py:103` | `-DCMAKE_INSTALL_PREFIX=/usr` |
| CMake, tools | `src/cbuild/util/cmake.py:83-85` | `CMAKE_AR`, `CMAKE_NM`, `CMAKE_RANLIB` in `/usr/bin` |
| Makefile | `src/cbuild/build_style/makefile.py:11,40` | `PREFIX=/usr` |
| waf | `src/cbuild/build_style/waf.py:12-13` | `--prefix=/usr`, `--libdir=/usr/lib` |
| Cargo | `src/cbuild/util/cargo.py:39,247,306` | install root `/usr` |
| Template helpers | `src/cbuild/core/template.py:2175-2485` | `install_bin`, `install_lib`, `install_man`, `install_license`, `install_completion`, `install_service`, `install_tmpfiles`, `install_sysusers`, `install_shell`, `uninstall` |
| Cross sysroot | `src/cbuild/core/profile.py:409` | `/usr/<triplet>` |
| LLVM paths | `src/cbuild/core/profile.py:172,217,241` | `/usr/lib/llvm<N>/...` |
| `PATH` in the bldroot | `src/cbuild/core/chroot.py:680` | `/usr/bin` |
| pkg-config wrapper | `src/cbuild/hooks/prepare/000_script_wrapper.py:25-40` | `{sysroot}/usr/lib/pkgconfig`, `/usr/bin/pkg-config` |
| Lint | `src/cbuild/hooks/pkg/098_lint.py:181-289` | forbids paths *under* `/usr` and moves things from `/etc` to `/usr`: logic to be turned around |
| Runtime dependencies | `src/cbuild/hooks/pkg/001_runtime_deps.py:75` | looks for libraries in `/usr/lib` |
| Python shebang | `src/cbuild/hooks/destdir/100_rewrite_python_shebang.py:7,35` | rewrites to `/usr/bin/python3` |
| FHS symlinks | `main/base-files/template.py:62-75` | `/bin → usr/bin`, `/lib → usr/lib`, `/sbin`, `/usr/sbin`, `lib64` |

## 3. Numbers

### Summary by category

| Cat. | Description | Lines | Files | Packages |
|---|---|---:|---:|---:|
| A | cbuild: build styles, util, hooks, profiles | 176 | 37 | — |
| B | cbuild: template helpers (core/template.py) | 92 | 1 | — |
| C | templates: literal path relative to the destdir | 3390 | 859 | 859 |
| D1 | templates: configuration argument | 613 | 314 | 314 |
| D2 | templates: absolute path in other logic | 266 | 145 | 145 |
| E | patches: added lines with /usr | 351 | 112 | 98 |
| G | auxiliary package files | 663 | 429 | 242 |

### Packages affected

| Repo | Templates | With at least one reference | Category C only |
|---|---:|---:|---:|
| main | 2384 | 861 | 411 |
| user | 939 | 282 | 114 |

### Packages of the minimal system

| Package | C | D1 | D2 | E | G | Total |
|---|---:|---:|---:|---:|---:|---:|
| main/base-files | 19 | 0 | 0 | 0 | 22 | 41 |
| main/musl | 18 | 1 | 0 | 1 | 0 | 20 |
| main/linux-headers | 3 | 0 | 0 | 0 | 0 | 3 |
| main/llvm23 | 25 | 5 | 4 | 3 | 2 | 39 |
| main/chimerautils | 12 | 1 | 1 | 0 | 3 | 17 |
| main/dinit | 0 | 1 | 0 | 0 | 0 | 1 |
| main/dinit-chimera | 8 | 1 | 4 | 0 | 5 | 18 |
| main/apk-tools | 7 | 0 | 0 | 0 | 0 | 7 |
| main/util-linux | 143 | 1 | 0 | 0 | 2 | 146 |
| main/linux-stable | 2 | 0 | 0 | 0 | 0 | 2 |
| main/zlib-ng-compat | 0 | 1 | 0 | 0 | 0 | 1 |
| main/openssl3 | 2 | 1 | 0 | 0 | 0 | 3 |
| main/zstd | 2 | 5 | 0 | 0 | 0 | 7 |
| main/xz | 3 | 0 | 0 | 0 | 0 | 3 |
| main/bzip2 | 11 | 0 | 0 | 0 | 2 | 13 |
| main/libarchive | 9 | 0 | 0 | 0 | 0 | 9 |
| main/ncurses | 21 | 2 | 1 | 0 | 0 | 24 |
| main/libedit | 11 | 0 | 0 | 0 | 0 | 11 |
| main/libxo | 1 | 0 | 0 | 0 | 0 | 1 |
| main/libcap | 0 | 4 | 0 | 0 | 0 | 4 |
| main/acl | 1 | 0 | 0 | 0 | 0 | 1 |
| main/attr | 2 | 0 | 0 | 0 | 0 | 2 |
| main/pkgconf | 6 | 0 | 0 | 0 | 0 | 6 |
| main/gmake | 1 | 0 | 0 | 0 | 0 | 1 |
| main/fakeroot | 1 | 0 | 0 | 0 | 0 | 1 |
| main/kmod | 1 | 0 | 0 | 0 | 7 | 8 |
| main/turnstile | 3 | 1 | 1 | 0 | 0 | 5 |
| **Total** | 312 | 24 | 11 | 4 | 43 | 394 |

### The 20 packages with the most references

| Package | Lines |
|---|---:|
| main/util-linux | 146 |
| main/samba | 116 |
| main/cryptsetup-scripts | 91 |
| user/gcc | 61 |
| main/initramfs-tools | 57 |
| main/qt6-qtbase | 53 |
| main/lvm2 | 51 |
| main/nfs-utils | 50 |
| user/postgresql16 | 50 |
| main/base-kernel | 48 |
| main/heimdal | 48 |
| main/qemu | 45 |
| main/base-files | 41 |
| main/php8.3 | 40 |
| main/qt6-qtdeclarative | 40 |
| main/llvm23 | 39 |
| main/udev | 34 |
| main/binutils | 32 |
| main/git | 32 |
| main/systemd-boot | 32 |

How to read the categories:

- **A, B** are fixed once, in cbuild.
- **C** needs no changes to the templates: in the feasibility test cbuild
  translates the `"usr/..."` paths relative to the destdir by itself. No
  codemod and no recurring cost at each sync (R-8).
- **D1** is almost always mechanical (`--libdir=/usr/lib`), but it must be
  read: some arguments say where to *look for* a dependency, not where to
  install.
- **D2, E, G** must be looked at one by one.

Limit of the inventory: it counts what is written in cports, not what is
written in the programs' sources. That cost can only be measured by building
(step 5) and with `path-audit` (phase 3).

## 4. apk-tools

Fixed paths in the code (read from the GitHub mirror, version 3.0.8; cports
packages 3.0.11, to be re-checked on the exact tarball):

| Path | Use |
|----------|-----|
| `lib/apk/db/` | Database of installed packages, lock |
| `lib/apk/exec/` | Package scripts |
| `etc/apk/` | `world`, `repositories`, `keys`, `arch`, `config`, `protected_paths.d` |
| `lib/apk/{keys,repositories.d,commit_hooks.d,config}` | Defaults provided by the distro, with overrides in `etc/apk/` |
| `var/cache/apk` | Cache |
| `var/log/apk.log` | Log |
| `/usr/sbin/uvol` | Only with uvol volumes (OpenWrt): does not concern us |

All compatible with the layout. Two observations:

- `var/log/apk.log` is a loose file, against A-6 (`/var/log/<service>/`): a
  small patch or a documented exception.
- apk too has the "defaults in `lib/apk`, overrides in `etc/apk`" pair: for
  C-3 it is enough not to install anything in `lib/apk/{keys,repositories.d}`.
  `lib/apk/db` is state, not configuration: it would belong in
  `/var/lib/apk`, but moving it requires an invasive patch. Proposal: leave
  it where it is.

Chimera's template installs `usr/lib/apk/config` and `base-files` creates
`usr/lib/apk/exec`: they become `lib/apk/...`, which is where apk already
looks for them.

**Indication for D-12:** apk, no obstacles.

## 5. Toolchain: clang and musl

clang driver (`clang/lib/Driver/ToolChains/Linux.cpp`, LLVM `main` branch; to
be re-checked on 23.1.6 as packaged by cports):

| Point | Behaviour | What is needed |
|-------|---------------|------------|
| C headers | Adds `/include` and then `/usr/include`. If, however, LLVM is configured with `-DC_INCLUDE_DIRS=...`, it uses only that list and skips both. | `-DC_INCLUDE_DIRS=/include` in the template: no patch. **Superseded:** Chimera's patch 0015 drops `/include` on musl, and `C_INCLUDE_DIRS` breaks `--sysroot`; a patch is used instead, see `phase-1-llvm.md` |
| `/usr/local/include` | Always added, before the rest | One-line patch |
| Libraries | `/lib` and `/usr/lib` added only if they exist (`addPathIfExists`) | Nothing: without `/usr` they disappear by themselves |
| musl loader | `/lib/ld-musl-<arch>.so.1` | Already compliant |
| libc++ headers | Searched relative to the compiler's directory | Depends on where LLVM is installed (below) |
| Multiarch | Already disabled on musl by Chimera's patch 0013 | Nothing |

Chimera installs LLVM in its own prefix, `/usr/lib/llvm23`, and puts symlinks
in `/usr/bin` and `/usr/lib`. The template (`main/llvm23/template.py`) has 39
lines with `usr` and contains the bootstrap logic
(`/usr/lib/llvm-bootstrap`): it is the most delicate template of the minimal
system. With our layout it becomes `/lib/llvm23/` (point H-7 of `hier.md`).

musl: `--prefix=/usr` in `main/musl/template.py:7`, plus a symlink
`lib → usr/lib` created inside the destdir (line 139) to make the loader end
up in `/usr/lib`. With `--prefix=/ --syslibdir=/lib` that trick is no longer
needed.

lld has no default search paths: it receives them from the driver.

## 6. dinit-chimera: the real conflict

`dinit-chimera` is the package that takes the system from kernel start to
login. Its repository (HEAD) has 55 services and **37 shell scripts** in
`early/scripts/`, plus compiled helpers. It also relies on a series of
default directories in `/usr/lib`:

| Directory | Used by | Packages involved |
|----------|----------|---------------------|
| `/usr/lib/dinit.d` | package services | 98 templates call `install_service` |
| `/usr/lib/tmpfiles.d`, `/usr/lib/sysusers.d` | creating files and users at boot | 81 templates |
| `/usr/lib/sysctl.d`, `modprobe.d`, `modules-load.d`, `binfmt.d` | kernel settings | dinit-chimera and a few others |

They all follow the scheme "package default in `lib`, administrator override
in `etc`", that is the cascade that C-3 wants to avoid, and the boot scripts
are against A-1.

It is not a phase 0 problem, but it affects the estimate for phase 4, which
in the plan speaks of "converting the services" as mechanical work. The
options:

1. **Keep dinit-chimera**, moving only the paths (`/lib/dinit.d` etc.). Low
   cost, but A-1 and C-3 stay violated at the heart of the system.
2. **Keep the helpers, rewrite the boot services** as declarative files that
   call the commands directly. Medium cost; the longest scripts (fsck, root
   rw, cryptsetup, zram) do not shrink to one line.
3. **Rewrite the boot** with a minimal set of our own services. High cost,
   but it is the only path fully consistent with the goals.

Decisions taken after reading the code: D-18 and D-18b in
[`decisions.md`](decisions.md). The description above is outdated on two
points: there are 36 scripts (about 790 lines, mostly wrappers), and the
chosen path is our own services package, written in phase 2.

## 7. The bldroot: a problem of ordering

cbuild builds inside an environment made of the same packages it produces.
As long as the environment is a normal Chimera, cbuild's absolute paths
(`/usr/bin/pkg-config`, `/usr/lib/llvm23`, the `PATH`) are correct; as soon
as the base packages change layout, the environment changes too. The
transition must therefore be done in three passes, like the staged bootstrap
cbuild already has:

1. standard Chimera environment → packages with the new layout;
2. environment made of those packages → rebuild of everything;
3. check that the result of pass 2 is identical when redone.

For this, cbuild must be able to tell the layout of the environment it runs
in from that of the packages it produces, at least during pass 1.

## 8. Effort estimate

Rough estimates, in hours of work, to be corrected after step 5.

| Work | Size | Estimate | Risk |
|--------|-----------|-------|---------|
| Make cbuild parametric (A + B) | 268 lines, 38 files | 10–15 h, a first part of which already done | Medium: must be maintained at each sync |
| Dual layout for the transition (§7) | profile + bootstrap | 10–20 h | High |
| Category C | 3390 lines, 859 packages | 0 h: translated by cbuild (see feasibility test) | Low |
| Minimal system templates (D1, D2, E, G) | 82 lines, 27 packages | 8–12 h | Medium |
| `llvm23` and `musl` | 59 lines, bootstrap logic | 15–30 h | High (R-1) |
| `base-files` | 41 lines | 3–5 h | Low |
| Our own boot services (D-18b) | about twenty services, few shell exceptions | to be estimated at the start of phase 2; much less than the 60+ h assumed at first | Medium |
| `/usr` in the programs' sources | unknown | to be measured in step 5 | — |

Outside the minimal system, the most expensive packages in cports are `samba`
(116 lines), `cryptsetup-scripts` (91), `gcc` (61), `initramfs-tools` (57),
`qt6-qtbase` (53), `lvm2` (51).

## 9. What is missing

- Re-check apk-tools and the clang driver on the exact packaged versions
  (3.0.11 and 23.1.6).
- Extend the build test to `base-files`, `musl` and a package with dinit
  services, and try installing the produced packages into an empty root.
