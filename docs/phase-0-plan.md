# Phase 0 — Operational plan

Reference: *Project plan*, §4 Phase 0 and §8 "Next steps".
Status: draft, 26 November 2026.

Progress:
- Step 1 (layout specification): done — `hier.md`, `hier.toml`, `man/hier.7`.
  The open points H-1…H-7 listed in `hier.md` remain.
- Step 3 (technical note): first version in `cports-notes.md`.
- Step 2 (repository): done — `CLAUDE.md`, cports as a submodule
  (`vic0824/cports`, branch `nonux`, at upstream commit `f4aac13`).
- Step 5 (feasibility test): done, positive outcome — `feasibility-test.md`.
- Step 4 (decisions): done. Only H-7 remains deferred to phase 1. The status
  of each is in the table at the top of `decisions.md`.
- Effect on the later phases: the boot services are written in phase 2
  (D-18b) and phase 4 shrinks accordingly; there is no initramfs (D-22).
- Step 6 (environment): `image/check-host.sh` written; to be run on the
  personal machine.
- Step 7 (CI): done — `.github/workflows/ci.yml`.
- Step 8 (closure): done, outcome go — `phase-0-closure.md`.

Goal of the phase: have a written layout specification, decisions
D-10/D-11/D-12 closed with rationale, a precise map of the places where
cports assumes `/usr`, and a repository ready for the later phases.
The phase closes with the go/no-go decision on the base (risk R-2).

---

## 0. First survey of cports (already done)

Shallow clone of `chimera-linux/cports` (commit `f4aac13`, 26/11/2026).
Raw data, to be refined in step 3:

| Point | Where | Observation |
|-------|------|--------------|
| autotools prefix | `src/cbuild/util/gnu_configure.py:84-91` | `--prefix=/usr`, `--bindir`, `--sbindir=/usr/bin`, `--libdir`, `--libexecdir=/usr/lib`, `--mandir`, `--infodir` hard-coded |
| Meson prefix | `src/cbuild/util/meson.py:84-92` | Same list, hard-coded; also `llvm-config = '/usr/bin/llvm-config'` (line 36) |
| CMake prefix | `src/cbuild/util/cmake.py:103` | `-DCMAKE_INSTALL_PREFIX=/usr`; lines 83-85 tools in `/usr/bin` |
| Makefile / waf | `build_style/makefile.py:11,40`, `build_style/waf.py:12-13` | `PREFIX=/usr` |
| Template helpers | `src/cbuild/core/template.py:2314-2444` | `install_bin`, `install_lib`, `install_man`, `install_license`, `install_service` (→ `usr/lib/dinit.d`), completions, etc. write to `usr/...` |
| Cross sysroot | `src/cbuild/core/profile.py:409` | `/usr/<triplet>` |
| LLVM paths | `src/cbuild/core/profile.py:172,217,241` | `/usr/lib/llvm<ver>/...` |
| Lint | `src/cbuild/hooks/pkg/098_lint.py:181-215` | List of forbidden paths *under* `/usr`: must be turned around (forbid `/usr` itself) |
| Python shebang | `hooks/destdir/100_rewrite_python_shebang.py` | Rewrites to `/usr/bin/python3`: a useful base for the phase 3 `shebang-fix` |
| FHS symlinks | `main/base-files/template.py:62-75` | Creates `/bin → usr/bin`, `/lib → usr/lib`, `/sbin`, `lib64`: Chimera is *usr-merged the opposite way* from us |
| musl | `main/musl/template.py:7,137-163` | `--prefix=/usr`, loader in `usr/lib` |

Count: 210 occurrences of `"usr...` in `src/cbuild`; **820 templates out of
2384** in `main/` and **251 out of 939** in `user/` contain `usr` explicitly;
634 patch files in `main/` mention it.

First consequences:
- The prefix **is not parametric**: a single source of truth must be
  introduced (e.g. `self.prefix` / profile variables) and used by all build
  styles and helpers. This is the "generic" patch that can be proposed
  upstream (R-8).
- The 820 templates with explicit `usr` fall into two classes to be measured:
  mechanical substitution (`"usr/bin"` → helper) and cases with their own
  logic.
- Conflict to clarify with C-1: Chimera installs services in
  `/usr/lib/dinit.d` (package default) and leaves `/etc/dinit.d` to the admin.
  With rule C-3 ("no hidden defaults") we must decide whether package
  services go in `/etc/dinit.d` or in `/lib/dinit.d` → new decision **D-18**.
- The cross sysroot `/usr/<triplet>` exists only on the build host, but under
  L-2 it must be moved anyway (e.g. `/lib/cross/<triplet>` or outside the
  tree).

---

## Steps

Order chosen to bring forward the information needed for the go/no-go.
Each step has an output and a "done" criterion.

### Step 1 — Layout specification (`docs/hier.md`, `hier(7)`)

1. Transcribe §2 of the plan into `docs/hier.md`, adding for each directory:
   the corresponding build variables (`prefix`, `bindir`, `sbindir`,
   `libdir`, `libexecdir`, `includedir`, `datadir`, `sysconfdir`,
   `localstatedir`, `runstatedir`, `mandir`, `infodir`, `pkgconfigdir`) and
   the expected values for autotools, Meson and CMake.
2. Close the cases not covered by §2: `/var/tmp`, `/var/run` (forbidden or
   not), `/lib/firmware`, `/share/licenses`, service homes, `/etc/skel`, the
   place of package dinit services (D-18), cross sysroot.
3. Derive the `hier(7)` man page in mdoc (BSD style, consistent with A-8).
4. Produce a machine-readable version (`docs/hier.toml`: allowed/forbidden
   list) that `path-audit` will use in phase 3 and the CI here.

**Done when:** `docs/hier.md` and `hier.7` exist, `mandoc -Tlint` passes,
`hier.toml` is validated by a test.

### Step 2 — `CLAUDE.md` and repository structure

1. Create the structure of §6.2: `docs/`, `tools/path-audit/`,
   `tools/shebang-fix/`, `services/`, `etc-template/`, `image/`, `ci/`.
2. `CLAUDE.md`: allowed/forbidden layout (pointer to `hier.md`), the "never
   compatibility symlinks" rule, patch conventions (header with rationale,
   one patch per problem), commands for lint and audit.
3. Decide how to include cports: **submodule** on a fork
   (`<user>/cports`, branch `nonux`) — recommended, keeps the upstream
   history separate and simplifies rebases (R-8) — or subtree.

**Done when:** structure and `CLAUDE.md` committed; cports attached to the
upstream reference commit.

### Step 3 — Technical note on cports (`/usr` inventory)

This is the acceptance criterion "exact place (file and lines)". Work suited
to Claude Code.

1. A `tools/usr-inventory/` script (Python) that scans cports and produces a
   CSV/Markdown report: file, line, category.
2. Categories:
   - **A — cbuild core** (build styles, util, hooks, profile): to be made
     parametric;
   - **B — template helpers**: fixed once in `template.py`;
   - **C — templates with a literal path that can be replaced mechanically**;
   - **D — templates with their own logic** (symlink, move, sed on files);
   - **E — upstream patches** that contain `/usr`;
   - **F — packages that "force" `/usr` in their build system**
     (to be discovered with test builds in step 5).
3. Effort estimate per category (hours, risk) and for the ~30 packages of the
   phase 2 minimal system (musl, llvm, chimerautils, dinit, dinit-chimera,
   apk-tools, base-files, util-linux, dash/sh, kernel, …) listed by name.
4. Analysis of apk-tools: fixed paths (`/lib/apk/db`, `/etc/apk`,
   `/usr/lib/apk/exec`) — input for D-12.
5. Analysis of the clang driver (`clang/lib/Driver/ToolChains/Linux.cpp`,
   Chimera's patches in `main/llvm/patches/`): how many `/usr` paths and
   whether `DEFAULT_SYSROOT`/config file is enough — anticipates R-1.

**Done when:** `docs/cports-notes.md` contains the table of points with
file:line, the classification and the estimate.

### Step 4 — Decision log D-10, D-11, D-12 (+ D-18)

Lightweight ADR format in `docs/decisions.md`: context, options, decision,
rationale, consequences, conditions for revision.

- **D-10 base**: comparison Chimera / Oasis / from scratch in the light of
  step 3. Proposed quantitative criterion: if categories A+B+C cover the
  large majority of the occurrences of the minimal system, Chimera is go.
- **D-11 libc**: musl; only check that `--syslibdir=/lib` is enough.
- **D-12 packages**: apk, with the list of fixed paths found.
- **D-18 package dinit services**: `/lib/dinit.d` vs `/etc/dinit.d`.

**Done when:** the four decisions are recorded with rationale.

### Step 5 — Feasibility experiment (spike)

So as not to decide the go/no-go on grep alone:

1. A branch of the cports fork with the prefix made parametric only in
   cbuild (category A+B), value `/`.
2. Build 3 sample packages: one autotools (e.g. `gzip`), one Meson
   (e.g. `libinih` or `pkgconf`), one CMake (e.g. `zstd`), inside the
   standard Chimera bldroot.
3. Check the `destdir`: no files under `usr/`, no double slashes.

**Done when:** the three packages produce a compliant `destdir`, or it is
documented why not.

### Step 6 — Development environment (personal machine)

To be done on the personal machine, **not** in this cloud session (here there
is no `/dev/kvm`, there are 4 cores and about 60 GB free; cbuild and the light
spikes, on the other hand, run here too).

1. Requirements: Linux with KVM, QEMU + OVMF, ≥ 100 GB, `bubblewrap` (cbuild
   uses it for the bldroot), Python ≥ 3.12, git, `mandoc`.
2. An `image/check-host.sh` script that checks the requirements and prints
   what is missing.
3. Bootstrap of the cbuild bldroot from Chimera binary packages
   (`./cbuild binary-bootstrap`) and a test build of an unmodified package.

**Done when:** `check-host.sh` passes and a standard Chimera package builds.

### Step 7 — Minimal CI

GitHub Actions:
- Markdown lint / `mandoc -Tlint` on `hier.7`;
- test of the `hier.toml` schema;
- run of `usr-inventory` publishing the report as an artifact (so the number
  of `/usr` occurrences becomes a metric that goes down over time);
- (later) build of the step 5 sample packages.

**Done when:** the CI runs green on the branch.

### Step 8 — Closing the phase

1. Review the schedule estimates (§7) with the data from steps 3 and 5.
2. Go/no-go decision on Chimera, recorded in `docs/decisions.md`.

---

## Dependencies between steps

```
1 ──► 2 ──► 3 ──► 4 ──► 8
            │     ▲
            └──► 5┘
6 (in parallel, on the personal machine) ──► 5 (full builds)
7 after 1-3
```

Steps 1, 2, 3 and 7 can be done entirely in this session; step 5 probably too
(it must be checked that bubblewrap works in the container); step 6 requires
the personal machine.
