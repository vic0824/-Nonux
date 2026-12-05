# Phase 0 — Closure

26 November 2026.

**Outcome: go on Chimera** (decision D-10, risk R-2 of the plan).

## Acceptance criteria

| Criterion | Status | Where |
|----------|-------|------|
| D-10, D-11, D-12 recorded with rationale | Met | [`decisions.md`](decisions.md) |
| The exact place (file and lines) where cports defines the prefix is known | Met | [`cports-notes.md`](cports-notes.md) §2, [`cports-cbuild-notes.md`](cports-cbuild-notes.md) |

## Deliverables

| Deliverable | Status |
|-------------|-------|
| `docs/hier.md`, `hier.toml`, `man/hier.7` | Done |
| Decision log | Done: 13 entries taken, one deferred (H-7) |
| Repository with `CLAUDE.md`, structure, minimal CI | Done |
| Technical note on cports | Done |
| Feasibility test (not foreseen by the plan) | Done, positive outcome: [`feasibility-test.md`](feasibility-test.md) |
| Development environment on the personal machine | **To do**: run `image/check-host.sh` |

## Why go

- The `/usr` prefix in cbuild is concentrated in 268 lines; after the first
  change 258 remain and three packages build with the new layout.
- The templates do not need rewriting: cbuild translates the paths relative
  to the destdir.
- apk and the clang driver require much less than expected.
- The conflict with `dinit-chimera` is solved outside Chimera, with our own
  services package (D-18b).

## What remains open

- **H-7**: single-version LLVM, to be decided in phase 1.
- **Deferred checks**: apk-tools and the clang driver on the exact packaged
  versions; removal of the `init` script; list of the boot scripts that
  remain as exceptions.
- **Staged transition of the build environment** (technical note, §7): it is
  the main risk of phase 1 and has not been tested.
- **Limits of the cloud environment**: no KVM, and downloading sources from
  GitHub is blocked. Full builds and every boot test must be done on the
  personal machine.

## What changes in the later phases

Compared with the original plan, as a result of the decisions taken:

| Phase | Change |
|------|-------------|
| 1 — Toolchain | The staged transition of the build environment is added. H-7 is decided. Work on cbuild has already started. |
| 2 — Minimal system | No initramfs (D-22): our own kernel configuration, with the common storage drivers and ext4 built in; initrd support left enabled; the choice on microcode is deferred to D-16. Our own boot services are written here (D-18b), with LVM and RAID (D-20). |
| 3 — Path audit | The literal paths in the templates do not need fixing. The audit must distinguish three cases that came out of the test: functional `/usr` in the sources, build environment leftovers in debug symbols, mentions in documentation and comments. Normalisation of `//` in `.pc` and CMake files must be added. |
| 4 — Administration stack | Smaller: the boot services are already done. Network, firewall, logs, scheduler, devices, and UKI generation without initramfs remain. |
| 5 — Configuration conventions | Two rules are added: what to do with `.apk-new` files and how to disable a service enabled by a package (D-18). The package list is `/etc/apk/world` under git (D-12). |
| 7 — Real use | Recovery stays as in the plan: git on `/etc` and a previous UKI (D-21). |

## Revised schedule

Proposal, in weeks of spare time (8–10 hours a week). The estimates are as
rough as the original ones.

| Phase | Original plan | Revised | Reason |
|------|-----------------|---------|--------|
| 1 — Toolchain | 3–6 | 4–7 | Staged transition |
| 2 — Minimal system | 3–4 | 4–6 | Boot services, our own kernel configuration |
| 3 — Path audit | 3–5 | 2–4 | No template fixes |
| 4 — Administration stack | 4–6 | 3–4 | Boot services already done |
| 5 — Configuration conventions | 1–2 | 1–2 | — |
| 7 — Real use | 4+ | 4+ | — |

The total up to phase 5 stays in the same range (14–23 weeks): the work moves
from phases 3 and 4 to phases 1 and 2.

## Next steps

1. On the personal machine: `image/check-host.sh`, then
   `./cbuild binary-bootstrap` and a test build (`feasibility-test.md`).
2. Phase 1, first goal: `base-files` and `musl` with the new layout, and a
   "hello world" compiled and run in a root without `/usr`.
3. In parallel: first draft of the boot services in `services/`, tested on a
   normal Chimera.
