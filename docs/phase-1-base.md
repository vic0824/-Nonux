# Phase 1 — `musl` and `base-files` without `/usr`

First goal of phase 1 (`phase-0-closure.md`, next steps, point 2):
`base-files` and `musl` with the new layout, and a "hello world" compiled and
run in a root without `/usr`. 28 November 2026.

**Status:** `base-files` and `musl` build with cbuild and install with apk
into an empty root; a program compiled with cbuild's clang runs in there. The
musl build was done without mimalloc (see below), so the final package is
still to be built.

## Changes to cports

On the `nonux` branch of the fork. With `CBUILD_TARGET_PREFIX` unset, the
build stays identical to Chimera's.

- **Nonux-only patches.** cbuild also applies the patches in the template's
  `patches-nonux/` directory, after Chimera's, but only with the prefix `/`.
  This is for source fixes that cannot be applied to a normal Chimera, which
  phase 3 will make frequent.
- **`musl`.** The prefix is no longer hard-coded in the template but comes
  from cbuild, as for the other autotools packages. Without `/usr` the loader
  and `libc.so` both live in `/lib`, so the temporary symlink `lib → usr/lib`
  that Chimera creates during installation is not needed.
- **Patch `musl/patches-nonux/0001-paths-without-usr.patch`.** Removes
  `/usr`, `/sbin`, `/var/run` and `/var/tmp` from the paths hard-coded in
  musl's source:

  | Place | Before | After |
  |-------|-------|------|
  | Loader library search | `/lib:/usr/local/lib:/usr/lib` | `/lib` |
  | Default `PATH` of `execvp` | `/usr/local/bin:/bin:/usr/bin` | `/bin` |
  | `confstr(_CS_PATH)` | `/bin:/usr/bin` | `/bin` |
  | Time zones | `/usr/share/zoneinfo`, `/share/zoneinfo`, `/etc/zoneinfo` | `/share/zoneinfo` |
  | musl-locales locale (Chimera patch) | `/usr/share/i18n/locales/musl` | `/share/i18n/locales/musl` |
  | nscd socket | `/var/run/nscd/socket` | `/run/nscd/socket` |
  | `<paths.h>` | `/usr/...`, `/sbin`, `/var/run/`, `/var/tmp/` | `/bin`, `/share/man`, `/run/`, `/tmp/` |

- **`base-files`.** With the prefix `/` the template uses a separate
  function, so Chimera's part stays intact and does not cause conflicts at
  syncs. The root contains only the directories in `hier.md`. `/usr`,
  `/media`, `/sbin` and `/lib64` are not created, nor are the symlinks
  `/var/run`, `/var/lock` and `/var/tmp`. The files shared with Chimera
  (`tmpfiles`, `passwd`, `profile`) are translated during the build instead
  of being copied, because a copy would diverge at every sync. Only
  `profile.path`, which filters the `PATH`, is written from scratch: with a
  single directory for executables its logic comes down to ensuring `/bin`.
- **`cbuild.util.layout`.** Templates can only import modules from
  `cbuild.util`, so the layout is exposed there too.
- **`profile.d` in `/etc`** (H-8 in `decisions.md`). It is added to the
  directories that cbuild moves from `/usr/lib` to `/etc`, for the same
  reason as D-18.

## Test with cbuild

Environment: standard Chimera bldroot (`cbuild binary-bootstrap`), x86_64,
non-root user, `CBUILD_TARGET_PREFIX=/`.

1. **`base-files`**: builds. Without `CBUILD_TARGET_PREFIX` the file list is
   identical to that of Chimera's template (58 entries).
2. **`musl` 1.2.6**: builds, and our patch applies after Chimera's. The
   mimalloc source is on GitHub, and this environment's proxy blocks
   downloads from repositories outside the project. For the test the
   template was changed only locally: musl's `mallocng` allocator instead of
   mimalloc, with the two Chimera patches that touch mimalloc set aside. The
   layout does not depend on the allocator.
3. **Installation**: `apk --root <root> --initdb add base-files musl
   musl-devel` from the local repository. The root contains only `bin boot
   dev etc home include lib mnt proc root run share sys tmp var`, with no
   symlinks in the root. In `/etc`, `/share`, `/bin` and in `libc.so` there
   is no forbidden path, except in `profile.path`, which names them to remove
   them from the `PATH`.
4. **Hello world**: a program and a shared library compiled with cbuild's
   clang 23 (`--sysroot=<root>`), run with `chroot` (the messages, in Italian
   at the time, are shown here as `check-musl.sh` now prints them):

   ```
   hello from Nonux
   _CS_PATH=/bin _PATH_DEFPATH=/bin
   libhello.so found in /lib
   ```

   `ldd` resolves `libhello.so` and `libc.so` in `/lib`, `getconf PATH`
   gives `/bin`.

### What came out

- **clang looks for headers only in `<sysroot>/usr/include`.** With the
  Nonux root it does not even find `stdc-predef.h`; for the test
  `-isystem <root>/include` was passed. This confirms the point in the
  technical note (§5): the LLVM template must be configured with
  `-DC_INCLUDE_DIRS=/include`.
- **Chimera's clang always adds `-latomic`** (Chimera patch 0019, with
  `--as-needed`). It was missing in the test root, and an empty archive was
  enough; in the real system it comes with `libatomic-chimera`.
- **cbuild downloads sources with the bldroot's certificates**, not the
  machine's. Behind a proxy that inspects traffic (like the cloud
  environment) downloads fail even from allowed servers: this must be
  accounted for if builds are automated in CI.

## What remains

1. **musl with mimalloc**, that is the real package, on the personal machine
   or with the mimalloc sources placed by hand in `sources/musl-1.2.6/`.
   Procedure for Windows with WSL2 and check script: `build-wsl2.md` and
   `image/check-musl.sh`.
2. **clang looking in `/include`**: a change to the `llvm23` template. It is
   the next piece of phase 1, with a single LLVM version (H-7).
3. **Lint of `base-files`.** cbuild does not check this package; a check is
   needed that compares its root with `hier.toml`. It is the first piece of
   `tools/path-audit/`.
4. `base-files` points to confirm, left as in Chimera: `/var/mail` with the
   symlink `/var/spool/mail`, `/var/www`, and the symlinks in `/etc`
   (`os-release`, `profile`, `protocols`, `services`) to `/lib` and
   `/share`. None of them points to a forbidden path.
