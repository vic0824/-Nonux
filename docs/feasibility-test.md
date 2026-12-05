# Feasibility test — prefix `/` in cbuild

Phase 0, step 5. 26 November 2026.

**Outcome: positive.** With a contained change to cbuild, three packages (one
autotools, one Meson, one CMake) build and produce `.apk` packages with no
files under `usr/`. Without the new option cbuild behaves as before.

## What was done

Change on the `nonux` branch of the cports fork, commit `e24d6d6`:
11 files, 177 lines added and 40 removed; 78 of the added lines are a new
module.

- **`src/cbuild/core/layout.py`** (new): the single place where the prefix is
  defined. It is chosen with the environment variable `CBUILD_TARGET_PREFIX`
  (`/usr`, the default, or `/`).
- **Build systems** (`gnu_configure.py`, `meson.py`, `cmake.py`,
  `makefile.py`): the install directories come from the module.
- **Path translation in the destdir.** Templates and hooks write
  `self.destdir / "usr/bin/foo"`. Instead of rewriting them all, the destdir
  has become an object that, with the prefix `/`, drops the `usr/` component
  by itself. The translation happens inside cbuild, not on the filesystem: it
  is not a compatibility symlink and does not violate L-3.
- **Adapted hooks**: path check of ELF files, lint of the top-level
  directories, debug files (`/lib/debug`), licence check.

## Results

Environment: standard Chimera bldroot (`cbuild binary-bootstrap`), x86_64.

| Package | Build system | Outcome | `.apk` packages produced |
|-----------|------------------|-------|----------------|
| `pkgconf` 2.4.3 | autotools | passes | 8 |
| `serd` 0.32.10 | Meson | passes | 8 |
| `cmocka` 1.1.8 | CMake | passes | 3 |

Checks:

- 19 `.apk` packages, 47 files: **none under `usr/`**. Top-level directories:
  `bin` (4), `include` (8), `lib` (24), `share` (11).
- With the prefix removed, the file list is identical to that of the normal
  build. The only intended difference: debug symbols move from
  `usr/lib/debug/usr/bin/x` to `lib/debug/bin/x`.
- Without `CBUILD_TARGET_PREFIX` the file lists are identical to those
  produced by unmodified cbuild.
- The templates of the three packages **were not touched**: the split into
  subpackages (`-devel`, `-libs`, `-progs`, `-man`, `-doc`) works thanks to
  the path translation.

## What it taught

1. **Category C of the inventory almost disappears.** The 3390 lines with
   literal `"usr/..."` paths in the templates go through the destdir and are
   translated by cbuild. No codemod is needed and nothing has to be redone at
   each sync: the recurring cost foreseen by R-8 drops a lot. The lines that
   build the path as a string (`f"{self.chroot_destdir}/usr/share/man"`) stay
   out; they are in categories D1 and D2.
2. **The CMake special case is confirmed.** With prefix `/`,
   `GNUInstallDirs` prepends `usr/` to all relative directories, even those
   passed by the user: on the first attempt `cmocka` installed into
   `usr/lib`. It is solved by passing absolute paths
   (`-DCMAKE_INSTALL_LIBDIR=/lib` etc.).
3. **The double slash exists, but only in generated files.** `.pc` files and
   CMake configuration files contain `prefix=/` and therefore
   `includedir=${prefix}/include`, that is `//include`. It works, but it is
   ugly and some program might compare paths as strings. It can be
   normalised in a post-install hook; cbuild already has one that rewrites
   `.pc` files.
4. **`/usr` in the sources: first real case.** `libpkgconf` contains the
   string `/usr/local/share:/usr/share`, the default value of
   `XDG_DATA_DIRS` hard-coded in the source. The configurable paths, on the
   other hand, are right (`/lib/pkgconfig:/share/pkgconfig`, `/include`,
   `/lib`). This is the kind of problem that `path-audit` will have to find
   and that requires a patch to the source.
5. **False positives for `path-audit`.** Static libraries contain
   `/usr/include/...` in their debug information, because they were compiled
   in an environment that still has `/usr`: this will disappear when the
   build environment also has the new layout. Documentation and comments
   (`README.md`, a comment in `cmocka-config.cmake`) mention `/usr` with no
   consequences. The audit will have to distinguish the three cases.

## Limits

- Three small packages without special dependencies: they show that the
  mechanism holds, not that it will hold on `llvm`, `musl` or `util-linux`.
- Only the layout of the produced packages changes. The build environment
  stays a normal Chimera, so the packages are not yet installable together:
  `base-files` is missing, and so is the staged transition described in the
  technical note (§7).
- Not adapted: sysroot for cross-compilation, Cargo, waf, `pkg-config`
  wrappers, the runtime dependency hooks for libraries, the
  `install_service`, `install_tmpfiles` and similar helpers (they work
  through translation, but the destination depends on decision D-18).
- Choosing the layout with an environment variable is provisional: it must
  move into the build profile or into `etc/config.ini`.
- The produced packages were neither installed nor run.

## How to repeat the test

```
cd cports
./cbuild keygen && ./cbuild binary-bootstrap          # once only
CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/pkgconf
CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/serd
CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/cmocka
```

cbuild must be run by a normal user, not by root, and requires `bwrap`, a
static Chimera `apk` and `ruff` (or `flake8` and `black`).
