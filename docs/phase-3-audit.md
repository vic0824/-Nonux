# Phase 3 — The path audit

Point 4 of [`phase-3-plan.md`](phase-3-plan.md). The tracer
([`phase-3-tracer.md`](phase-3-tracer.md)) sees what a boot and the everyday
commands look up; it cannot see a program that nobody ran. The audit reads
the built packages instead: `tools/path-audit/path_audit.py` looks in every
file for the paths that [`hier.toml`](hier.toml) forbids. Decided by Vic on
21 December 2026: **fix what runs, list the rest.**

## What it does

Each forbidden path in a package is one of:

- **functional**: a program could use it. It must be in
  `tools/path-audit/exceptions.toml`, with the package, the file, the exact
  path and a reason, or the audit fails;
- **debug**: in the parts of an ELF file that are not loaded into memory;
- **documentation**: manual pages, `/share/doc`, translations, licenses
  (not an executable file there), and comments in text files.

It reads programs and libraries, static libraries (also LLVM bitcode),
scripts, configuration, `.pc` and CMake files, compressed files, the kernel
inside `vmlinuz` and its modules, the names of files, the targets of links,
and the trigger scripts inside the packages. A file it cannot read is an error.

The Boot workflow runs it on every package it builds, in the image or not,
and puts a table in the summary of the run. By hand, on built packages or on a
directory of downloaded ones (20 seconds):

```
tools/path-audit/path_audit.py cports/packages-nonux
```

A new error means: fix it with a patch if something looks the path up,
otherwise add an entry with the reason. An entry that is no longer needed is
reported, to be removed.

## What it found, and the fixes

In the 247 packages published on 31 December 2026: 173 functional paths, each
counted once for each file; 93 are fixed or come from a fixed program, the
other 80 are on the list.

| Package | Fixed |
|---------|-------|
| `linux-nonux` | starts `/bin/init` at once; runs `reboot`, `poweroff` and `request-key` from `/bin`, with only `/bin` in `PATH` |
| `shadow` | no `sss_cache`, `pam_tally2`, `btrfs`; no second skeleton directory; `/bin/nologin` |
| `chimerautils` | `whereis`, `look`, `calendar`, `ee`, `tip`, `vi` and `locate`: data in `/share`, locks in `/run/lock`, temporary files in `/tmp` |
| `bzip2`, `debianutils` | `PATH` in `bzmore` and `savelog` |
| `util-linux` | `fsck` without `PATH` looks for the checkers in `/bin`; `lsfd` reads `/run/netns` |
| `lvm2` | programs in the scripts (`blkdeactivate` did not find `mdadm` and `mountpoint`); no `systemd-run` in the udev rule |
| `libxo`, `openssl4` | `#!/usr/bin/env perl` |

The first lines of scripts are rewritten to `/bin` for every package by a
cbuild hook, `101_nonux_shebang.py`. What is on the list, with the reasons, is
in `exceptions.toml`: names that are only compared or printed, systemd code
that udev does not call (D-35), helpers of kernel modules whose programs Nonux
does not package, shell completions, and the two packages of static programs,
which contain the static musl of Chimera's build root (point 6 of the plan).

`SYSTEMD_WANTS` in mdadm's udev rules names no path: it sets a property that
only systemd reads, and stays.

## Limits

- A path put together at run time (`"/usr" + "/bin"`), or one so short that the
  compiler writes it into the instructions, is not found. The tracer sees
  those, if the program runs.
- In LLVM bitcode only the directory (`/usr`) can be told, not the whole
  path, so a second path under a directory already listed for that library is
  not noticed; the shared library beside it is read in full.
- `/lib64`, `/lib32`, `/opt`, `/media` and `/srv` are usual names inside other
  paths (`kernel/drivers/media`): they count only at the start of one, and not
  after a variable (`$ROOT/opt`).
- Text in UTF-16 and archives inside packages are not read.

## Adversarial review (D-26)

A separate agent tried to get paths past the audit and to break the patches.
Fixed, and covered by tests where a test can be written here:

- `useradd -P <prefix>` with the empty `USRSKEL=` that `useradd -D` writes
  would have copied the whole prefix, `/etc/shadow` included, into the new
  home: a mistake in the first version of our patch. Repeated by hand after
  the fix, with shadow built on the development machine: only `/etc/skel` is
  copied;
- strings in LLVM bitcode, packed in 7 bits, were not seen;
- trigger scripts were not read;
- `lsfd` was on the list, but looks `/var/run/netns` up at every run: now
  patched;
- C++ headers, strings that look like comments, and programs in `/share/doc`
  could pass for documentation;
- damaged files stopped the whole audit, and some texts made it very slow;
- nothing made `/run/lock`, where `tip` now keeps its locks: a `tmpfiles.d`
  line of `chimerautils-extra` does.
