# Phase 1 — LLVM without `/usr`

Second step of phase 1, after [`musl` and `base-files`](phase-1-base.md):
`llvm23` built with `CBUILD_TARGET_PREFIX=/`, as a single LLVM installed
straight into `/bin`, `/lib`, `/include` and `/share` (decision H-7 in
[`decisions.md`](decisions.md)). 29 November 2026.

**Status:** the template builds and packages both in the cloud and in a
full build on Vic's laptop (with flang, MLIR and LTO), and a clang installed
in a root with no `/usr` compiles and runs C and C++ programs with no extra
options. After that build, flang and MLIR were dropped from Nonux builds
(decision H-9 in [`decisions.md`](decisions.md)): from now on `llvm23` is
built without them.

## Changes to cports

On the `nonux` branch of the fork. With `CBUILD_TARGET_PREFIX` unset the
template produces the same packages as Chimera: the dump of `llvm23` is
identical apart from the order of two configure arguments.

**`main/llvm23`**

- The install prefix comes from cbuild (`/`), not from the template, and
  there is no RPATH: the libraries are in `/lib`, where the loader already
  looks. Chimera uses `/usr/lib/llvm23` with symlinks in `/usr/bin` and
  `/usr/lib`.
- Inside the template, `_pfx` becomes `usr`, which cbuild translates to the
  root of the destdir. This keeps almost all of Chimera's code unchanged:
  `f"{_pfx}/bin/clang"` simply ends up in `bin/clang`.
- The runtimes (compiler-rt, libc++, libc++abi, libunwind) are a separate
  cmake project that does not get the install directories from cbuild. With
  a `/` prefix, `GNUInstallDirs` puts them under `usr/` (policy CMP0193), so
  the first build shipped `/usr/include/c++/v1` and `/usr/include/unwind.h`.
  The template now sets each of their directories explicitly. flang-rt,
  which LLVM 23 adds to the runtimes whenever flang is enabled, has no
  variable of its own and installs its headers in
  `${CMAKE_INSTALL_INCLUDEDIR}/flang-rt`: the template passes
  `CMAKE_INSTALL_INCLUDEDIR=/include` to the runtimes through
  `RUNTIMES_CMAKE_ARGS`. The cloud build has no flang, so this was found
  only by the full build on Vic's laptop, which compiled flang, MLIR and
  LTO and then stopped at packaging on 31 headers in
  `/usr/include/flang-rt/runtime`.
- No global links, no move of the runtimes into the default prefix and no
  `-default` subpackages: with a single version they have nothing to do.
  The `llvm` metapackage depends on the versioned subpackages instead
  (`llvm23-clang` instead of `llvm23-clang-default`). The package names do
  not change, so nothing else in cports needs to know.
- The scan-build helpers (`ccc-analyzer`, `analyze-cc` and four others) go
  to `/lib/clang-analyzer/` instead of directly into `/lib`, as D-6 asks for
  internal executables.
- Cross builds take the host tools from `/usr/lib/llvm23` of the build root,
  which keeps the Chimera layout. Nonux does not build cross compilers (H-4),
  so this is only kept correct, not tested.

**`main/llvm23/patches-nonux/`**, applied after Chimera's 28 patches:

- `0001-clang-headers-and-libraries-without-usr.patch`: the Linux driver
  of clang searches `<sysroot>/include/fortify` and `<sysroot>/include`
  instead of `/usr/local/include`, `/usr/include/fortify` and
  `/usr/include`, and libraries only in `/lib`. The libc++ headers are still
  found next to the compiler (`/bin/../include/c++/v1`).
- `0002-scan-build-internal-executables-in-lib-clang-analyzer.patch`:
  scan-build and analyze-build find their helpers in `/lib/clang-analyzer`.

**`cbuild`**: the template fields that hold paths (`broken_symlinks`,
`file_modes`, `file_xattrs`, `nopie_files`, `nostrip_files`,
`protected_paths`, `skip_dependencies`) are now translated like every other
path. The first packaging of `llvm23-clang` failed because
`broken_symlinks = ["usr/lib/ccache/bin/*"]` no longer matched. The same
fix covers the other 48 templates that use `broken_symlinks`.

### Why a patch and not `-DC_INCLUDE_DIRS=/include`

[`cports-notes.md`](cports-notes.md) (§5) proposed configuring LLVM with
`-DC_INCLUDE_DIRS=/include` and no patch. Reading the 23.1.6 driver with
Chimera's patches showed three problems:

- Chimera's patch 0015 already removes the `/include` that upstream clang
  adds, for musl triples, and puts `/usr/include/fortify` in its place. That
  is why the musl test only found headers in `<sysroot>/usr/include`.
- An absolute path in `C_INCLUDE_DIRS` is not prefixed with the sysroot, so
  `--sysroot` would stop working for headers.
- With `C_INCLUDE_DIRS` set the function returns early and skips both the
  fortify directory and clang's own headers, which on musl must come after
  the libc ones.

A patch of the four lines that name `/usr` keeps Chimera's order and
behaviour, and `--sysroot` keeps working.

## Test in the cloud

Environment: standard Chimera build root (`cbuild binary-bootstrap`),
x86_64, 4 cores, 15 GB of RAM, non-root user. The LLVM release tarball
downloads from GitHub here (release files pass the proxy, `archive/`
links do not).

1. **Build of `llvm23`** with two local changes, not committed: `mlir` and
   `flang` disabled (`_enable_mlir = False`) and `!lto`. The layout does not
   depend on either. About 1 h 35 min for 6,718 steps plus the runtimes.
   All 25 `llvm23` packages are produced (plus `-dbg`); cbuild's lint reports only
   warnings, all present in Chimera too except "`*-config` tools should be
   in the -devel package" for `/bin/llvm-config`, which in Chimera hides in
   `/usr/lib/llvm23/bin`.
2. **Build of `llvm`** (metapackage): it resolves to the versioned
   subpackages.
3. **`base-files` and `musl`** rebuilt as in [`phase-1-base.md`](phase-1-base.md),
   musl again without mimalloc.
4. **Check** with [`image/check-llvm.sh`](../image/check-llvm.sh):

   - the llvm packages use only `bin include lib share`, with no symlink
     pointing into `/usr`; the debug packages only `lib/debug`;
   - search paths of clang in the root, with no options:

     ```
     #include <...> search starts here:
      /include
      /lib/clang/23/include
     ```

     for C++ `/bin/../include/c++/v1` comes first; `-print-search-dirs`
     gives `programs: =/bin` and `libraries: =/lib/clang/23:...:/lib`;
   - a C and a C++ program (`<iostream>`, `std::string`) compiled in the
     root with `clang -O2` and `clang++ -O2`, with no `--sysroot` and no
     `-isystem`, both run; the C++ one links `libc++`, `libc++abi` and
     `libunwind` from `/lib`.

   Limit of the check at the time: the libraries that LLVM loads at run
   time were copied from the build root into the test root: `libz`,
   `libzstd`, `libffi`, `libedit`, `libncursesw` and `libatomic`. Since
   1 December 2026 they are built without `/usr` and the check installs
   everything with apk ([`phase-1-deps.md`](phase-1-deps.md)).

## What is proven and what is not

Proven in the cloud: the template, the two patches and the cbuild change
build, the packages have no `/usr`, clang searches `/include` and `/lib` by
itself, and C and C++ programs build and run in a root without `/usr`.

Proven on Vic's laptop on 29 November 2026: the full build, with flang,
MLIR and ThinLTO, packages with no `/usr` after the flang-rt fix, and
`image/check-llvm.sh` ends with "All good".

Not proven yet:

- **scan-build at run time.** The helpers are where the patched scripts
  look for them, but no analysis has been run.
- ~~The dependencies of LLVM without `/usr`~~: done on 1 December 2026,
  see [`phase-1-deps.md`](phase-1-deps.md).

## Build on the laptop

Steps for Vic: [`build-wsl2.md`](build-wsl2.md), part 4, which also explains
how to resume a build that failed. Without flang and MLIR (H-9) the build
is about half of the full one, which took several hours with LTO.

## The C++ runtime is a separate package (D-40)

Since 22 December 2026 `llvm23` built without `/usr` no longer packages
`libc++`, `libc++abi` and `libunwind`: they are in `main/nonux-libcxx`, so
that the image can have them without a build of LLVM. Their headers, linker
scripts and static libraries stay in `llvm23-runtimes-*devel*`.

## What is left

1. ~~LLVM's run-time dependencies without `/usr`~~: done, see
   [`phase-1-deps.md`](phase-1-deps.md).
2. `llvm-bootstrap` stays as in Chimera, in `/usr/lib/llvm-bootstrap` of the
   build root (H-7): it is only used to build, never installed on Nonux.
3. In cbuild, `cmake.py` still passes `CMAKE_PREFIX_PATH=<sysroot>/usr/lib/llvm<N>`
   for templates with `llvmflags`. That path is in the build root, which keeps
   the Chimera layout, so it is right for now; it has to change when the build
   root itself has no `/usr` (phase 3).
