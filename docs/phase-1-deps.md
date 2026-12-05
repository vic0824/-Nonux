# Phase 1 — LLVM's dependencies without `/usr`

Third step of phase 1, after [`musl` and `base-files`](phase-1-base.md) and
[LLVM](phase-1-llvm.md): the libraries that LLVM loads at run time, and the
two packages that clang needs to build programs, built with
`CBUILD_TARGET_PREFIX=/`. 1 December 2026.

**Status:** all seven build and package in the cloud with no `/usr`, and
a root with base-files, musl, LLVM and these packages installs with apk
from `packages-nonux` alone. In that root clang builds and runs C and C++
programs, now also finding the fortify headers in `/include/fortify`.
Confirmed on Vic's laptop the same evening: `image/check-llvm.sh` ends with
"All good", run as a normal user.

## The packages

| Package | Why LLVM needs it | Change to the template |
|---------|-------------------|------------------------|
| `zlib-ng-compat` | `libz.so.1` | prefix from cbuild (was `--prefix=/usr`) |
| `zstd` | `libzstd.so.1` | prefix from cbuild (was `PREFIX=/usr`, five times) |
| `libffi8` | `libffi.so.8` | header directory from cbuild (was `--includedir=/usr/include`) |
| `ncurses` | `libncursesw.so.6`, also needed by `libedit` | pkg-config directory from cbuild, plus one patch (below) |
| `libedit` | `libedit.so.0` | none |
| `libatomic-chimera` | clang always links `-latomic` (Chimera patch 0019) | none |
| `fortify-headers` | clang searches `/include/fortify` | none |

`libedit`, `libatomic-chimera` and `fortify-headers` use the `makefile`
build style, which already passes the prefix from the layout. With
`CBUILD_TARGET_PREFIX` unset every template passes the same values as
before.

**`ncurses/patches-nonux/0001-system-include-directory-is-include.patch`.**
The `.pc` files and `ncursesw6-config` leave out `-I<includedir>` when the
header directory is the compiler's default, which ncurses takes to be
`/usr/include`. Without the patch every `.pc` file got `-I/include`: harmless
for a native build, but with `--sysroot` it points at the build machine's
headers. The patch compares with `/include` instead.

## Two changes to cbuild

**The build root never installs Nonux packages.** The first build of
`libedit` failed with `'termcap.h' file not found`. Its build dependency
`ncurses-devel` was now in `packages-nonux` with the same version as in
Chimera's repository, and apk picked the local one: the headers went to
`/include` and the `.pc` files to `/lib/pkgconfig` of the build root, where
its compiler and pkg-config do not look. The same would have happened to
`llvm23` on the next build, since it depends on six of these packages.

The build root keeps the Chimera layout until phase 3, so with
`CBUILD_TARGET_PREFIX=/` cbuild now ignores the local repository for
everything that goes into the build root (dependency lookup, installation,
world cleanup and updates) and takes Chimera's packages from the remote
repositories. The local repository is still where the packages are written
and where cbuild checks whether a package is already built. A build
dependency missing from the remote repositories stops the build with an
error instead of being built for a layout the build root cannot use. The
rationale is in [`decisions.md`](decisions.md), "Build root without Nonux
packages".

**No `//` in pkg-config files.** Build systems that write
`libdir=${exec_prefix}/lib` produce `//lib` when the prefix is `/` (zlib-ng,
zstd, libedit). A new destdir hook drops the slash after a variable whose
value is `/`:

```
prefix=/
exec_prefix=${prefix}
libdir=${exec_prefix}lib
includedir=${prefix}include
```

pkgconf expands these to `-L/lib` and `-I/include`, which it leaves out as
system directories once it is configured with Nonux's `/lib` and `/include`
(phase 3), as it leaves out `/usr/lib` today. The hook does nothing with
the `/usr` layout, and covers every future package with the same problem.

## Sources in the cloud

The cloud environment blocks GitHub `archive/` links and the GNU mirrors,
which is why the LLVM check used to copy these libraries from the build
root. Two ways around it give files with the same checksum as the
templates, so nothing is simulated:

- GitHub archives (zlib-ng, libedit, libatomic-chimera, fortify-headers,
  and mimalloc for musl): `git clone` works, and
  `git archive --format=tar --prefix=<name>-<version>/ <tag> | gzip -n`
  reproduces GitHub's tarball byte for byte.
- ncurses: Debian's packaging repository on salsa.debian.org keeps the
  original tarball as a `pristine-tar` delta, and `pristine-tar checkout`
  rebuilds it.

So musl was also built with mimalloc in the cloud this time, as on the
laptop.

## Test in the cloud

Environment: standard Chimera build root, x86_64, 4 cores, non-root user.

1. **The seven packages**, each with
   `CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/<name>`, in
   the order fortify-headers, libatomic-chimera, zlib-ng-compat, ncurses,
   libedit, libffi8, zstd. All build and package; the build dependencies
   (`ncurses-devel` for libedit, `zlib-ng-compat-devel` for zstd) now come
   from Chimera's repository. Their contents use only `bin`, `include`,
   `lib` and `share`, with no `RPATH`; the only `/usr` left in a binary or
   script is in `ncursesw6-config`, which lists `/usr/lib|/lib` as standard
   library directories to skip. ncurses has `/share/terminfo` compiled in.
2. **`base-files` and `musl`** with mimalloc (sources fetched as above).
3. **`llvm23`** again, with the new cbuild, without LTO (a local change,
   not committed, as in [`phase-1-llvm.md`](phase-1-llvm.md)): 1 h 23 min. Its
   build dependencies came from Chimera's repository even though six of
   them were in `packages-nonux`.
4. **[`image/check-llvm.sh`](../image/check-llvm.sh)**, now without the
   copy from the build root:

   - no forbidden directory in any package of `packages-nonux`;
   - `apk add base-files musl musl-devel llvm23 llvm23-binutils
     llvm23-clang llvm23-clang-rt-devel llvm23-lld llvm23-runtimes
     llvm23-runtimes-devel libatomic-chimera-devel` with only the local
     repository and no network: apk resolves the dependencies by itself and
     installs 24 packages, among them `zlib-ng-compat`, `zstd`, `libffi8`,
     `libedit`, `ncurses-libs` and `fortify-headers`;
   - every library that the programs in `/bin` and `/lib` need is in `/lib`:
     `libLLVM`, `libclang`, `libclang-cpp`, `libc++`, `libc++abi`,
     `libunwind`, `libc.so`, `libz`, `libzstd`, `libffi`, `libedit`,
     `libncursesw`;
   - clang's search list is now `/include/fortify`, `/include`,
     `/lib/clang/23/include` (before, `/include/fortify` did not exist in
     the root); a C and a C++ program build and run.

   In the cloud the script ran as root (with `sudo` available), because
   the container's normal user has no password-less sudo; on the laptop it
   runs as a normal user, as before.

## What is left

1. ~~The same check on Vic's laptop~~: done on 1 December 2026, with the
   llvm23 package already there from the earlier laptop build.
2. The other packages that a root needs to be useful (a shell, coreutils,
   apk itself) are phase 2 and 3 work.
3. The build root itself without `/usr` (phase 3): then cbuild can install
   Nonux packages into it again, and the rule above goes away.
