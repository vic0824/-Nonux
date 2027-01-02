# Nonux

Linux distribution derived from Chimera, without `/usr` and with a single
directory for each type of file. Work plan: `docs/phase-0-plan.md`;
phase 2 order: `docs/phase-2-plan.md`; phase 3:
`docs/phase-3-plan.md`; phase 4 (proposed): `docs/phase-4-plan.md`.

## Layout: non-negotiable rules

The normative specification is `docs/hier.md` (machine-readable form:
`docs/hier.toml`). In short:

- Install prefix `/`. Executables in `/bin`, libraries in `/lib`,
  headers in `/include`, data in `/share`, configuration in `/etc`.
- A package's internal executables in `/lib/<package>/`.
- dinit services and package defaults (`tmpfiles.d`, `sysusers.d`,
  `sysctl.d`, `modprobe.d`, `depmod.d`, `modules-load.d`, `binfmt.d`,
  `profile.d`, `shells.d`) only in `/etc`: never a defaults
  directory in `/lib` with overrides in `/etc` (D-18, H-8, H-10).
- No PAM (D-30): programs check `/etc/shadow` themselves; packages are
  built without PAM.
- Forbidden: `/usr`, `/usr/local`, `/sbin`, `/lib64`, `/lib32`, `/libexec`,
  `/opt`, `/media`, `/srv`, `/var/run`, `/var/lock`, `/var/tmp`.
- **Never add compatibility symlinks** to the forbidden paths, not even as a
  temporary workaround. If a program requires them, fix the program.

If the layout changes, `hier.md`, `hier.toml` and `man/hier.7` must be
updated together: `tools/tests/test_hier.py` checks this.

## Structure

- `docs/` — specification, decisions, technical notes.
- `cports/` — submodule: fork of `chimera-linux/cports`, branch `nonux`.
  Changes to the build system and to packages are made there.
- `services/` — our own dinit boot services (D-18b), packaged by
  `cports/main/nonux-services` (its `files` is a link here, D-33). They
  call programs directly; a shell script is allowed only as an exception
  listed in `services/EXCEPTIONS.md`. Of `dinit-chimera` only the helper
  programs are used (D-32); its services are not forked.
- `tools/usr-inventory/` — inventory of the references to `/usr` in cports.
- `tools/path-audit/` — finds the forbidden paths in built packages and fails
  on one not in `exceptions.toml`; run by `boot.yml` on every package
  (`docs/phase-3-audit.md`).
- `tools/tests/` — tests of the specification.
- `image/check-host.sh` — checks the requirements of the development machine.
- `image/check-musl.sh` — checks musl and base-files after the build
  (guide for Vic's laptop with WSL2: `docs/build-wsl2.md`).
- `image/check-llvm.sh` — checks LLVM without `/usr` after the build
  (`docs/phase-1-llvm.md`).
- `image/check-root.sh` — checks the basic root (shell, core utilities,
  apk) without `/usr` after the build (`docs/phase-2-root.md`).
- `image/boot-qemu.sh` — builds a disk image from the basic root, the
  `linux-nonux` kernel and `nonux-services`, and boots it in QEMU with no
  initramfs to a login prompt, with `/home`, swap, and RAID 1
  (`docs/phase-2-boot.md`, `docs/phase-2-services.md`,
  `docs/phase-2-packages.md`).
- `image/trace/` — the forbidden-path tracer of `boot-qemu.sh --check`: it
  fails on any lookup of `/usr` and the like not in `allow.toml`
  (`docs/phase-3-tracer.md`).
- `image/measure.sh`, `image/measure/` — measures Nonux and plain Chimera the
  same way (D-25) and writes the tables of `docs/measurements.md` and the
  README: never edit those numbers by hand. Run by
  `.github/workflows/measure.yml` after each green Boot on `main`, which
  opens a pull request when a number leaves its range.
- `.github/workflows/ci.yml` — CI: lint, tests, man page, inventory.
- `.github/workflows/boot.yml` — builds the packages of the image (kernel
  cached) and runs `check-root.sh` and `boot-qemu.sh --check` on
  GitHub; `.github/ci/setup-cbuild.sh` prepares the runner and
  `.github/ci/fetch-alpine-sources.sh` takes the sources that Alpine's
  GitLab refuses to give cbuild from `.github/sources`, `.github/ci/fetch-musl-source.sh` musl's
  from a mirror (musl's server is unreliable). On `main` it also signs the
  packages and publishes them as a GitHub Release; elsewhere it takes them
  from the latest release when `cports` and the build scripts are the same
  (D-41, `docs/phase-3-repository.md`).
- `.github/workflows/llvm.yml` — builds the optional LLVM packages and runs
  `check-llvm.sh`; started by hand, because the image needs only
  `cports/main/nonux-libcxx`, not LLVM (D-40).

The directory foreseen by the plan and not yet created
(`etc-template/`) is added when it has content; `tools/shebang-fix/`
became a cbuild hook in `cports`. The CI lives in `.github/workflows/` instead of `ci/`,
because that is where GitHub Actions looks for it.

## Risky changes (D-26)

A change in one of these areas gets an adversarial review before its PR is
marked ready:

- musl and other libc patches;
- clang's and the linker's search paths (the `llvm` templates and their
  patches);
- cbuild's prefix handling (`CBUILD_TARGET_PREFIX`, path translation);
- boot services in `services/`;
- the check scripts in `image/` and the tests in `tools/tests/`.

A second, independent agent (a subagent or a separate thread; this rule
allows it) tries to break the change with tests and edge cases, without
fixing it. Its findings go back to the author; real ones are fixed and
turned into checks, and the PR says what was tried. When the change cannot
be built in the cloud, the review reads the code and tests the built
packages, or lists the tests to run on Vic's laptop. Do not extend the list
without a new entry in `docs/decisions.md`.

## Commands

```
python3 -m pytest -q tools                 # tests
ruff check tools image                     # lint
mandoc -Tlint -Wwarning docs/man/hier.7    # man page
tools/path-audit/path_audit.py cports/packages-nonux   # built packages
tools/usr-inventory/usr_inventory.py cports \
    --packages tools/usr-inventory/minimal.txt   # inventory of /usr
```

Building a package with the layout without `/usr` (as a non-root user, see
`docs/feasibility-test.md`):

```
cd cports && CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/<name>
```

## Conventions

- Documentation, commit messages and pull requests in English (since
  28 November 2026). Older commits are in Italian: the
  history is not rewritten. File, script and variable names were renamed
  to English on 5 December 2026.
- Architectural decisions are recorded in `docs/decisions.md` with their
  rationale, never only in the code.
- Patches to package sources: one patch per problem, with a header that
  explains why it is needed and whether it can be proposed upstream.
- Changes to cports: small and separate from version bumps, to reduce
  conflicts at each sync with Chimera.
- `docs/cports-cbuild-notes.md` is generated and captures upstream cports at
  commit `f4aac13`, before our changes: it is not edited by hand. Updated
  numbers for the submodule are published by the CI.
- The fork is synced with Chimera by merging, as in `docs/cports-sync.md`.
