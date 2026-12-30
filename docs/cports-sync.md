# Syncing the cports fork with Chimera

How `vic0824/cports` (branch `nonux`) takes in the changes of
`chimera-linux/cports` (branch `master`), and what each sync cost (risk
R-8). First written for the sync of 21 December 2026 (phase 3, point 1).

## Rules

- **Merge, do not rebase** (D-39). `nonux` is published and this repository
  points at its commits; a rebase would rewrite them.
- The pull request on `cports` is merged with a **merge commit, never
  squashed**: a squash loses the merge base, and the next sync would meet
  every upstream change again.
- A sync goes in its own pull requests, one per repository, with no other
  work in them.
- Nothing is proposed upstream to Chimera from a sync. Fixes stay in the
  fork, as small commits or as patches in `patches-nonux`.

## Procedure

Run from `cports/`, with a full enough history (`git fetch
--shallow-since=<date before the last sync>` is sufficient).

1. **Measure.** Fetch both sides and list what both changed:

   ```
   git remote add upstream https://github.com/chimera-linux/cports.git
   git fetch upstream master && git fetch origin nonux
   base=$(git merge-base origin/nonux upstream/master)
   git rev-list --count --no-merges $base..upstream/master
   git rev-list --count --no-merges $base..origin/nonux
   comm -12 <(git diff --name-only --no-renames $base origin/nonux | sort) \
            <(git diff --name-only --no-renames $base upstream/master | sort)
   ```

   Read the upstream log of `src/`, and of every package the image builds
   (the list is in `.github/workflows/boot.yml`).

2. **Merge** on a new branch from `origin/nonux`, with
   `git merge upstream/master`. Resolve only the conflicts in the merge
   commit. Take upstream's version and `pkgrel`, then add our changes back;
   `git diff upstream/master -- <file>` must show only our changes.

3. **Adapt what merged without a conflict**, one commit each. This is where
   the work is: git sees no conflict, and the build breaks. Check:

   - `main/linux-nonux`: version, `sha256` and `_lts_pkgrel` equal to
     `main/linux-lts`; `pkgrel` back to 0 when the version changes.
     `tools/tests/test_kernel_config.py` checks it.
   - `main/nonux-libcxx`: version, `sha256` and the options of the C++
     runtime equal to `main/llvm23`; `pkgrel` back to 0 when the version
     changes. `tools/tests/test_libcxx.py` checks it. When Chimera moves to
     a new `llvmNN`, its template needs the changes that `llvm23` has.
   - **Fixes we backported** that upstream now has too: drop ours.
   - `patches-nonux` of every package with a new version. Try them on the
     new sources with `git apply --check`, as cbuild does. GNU `patch` is
     not enough: it accepts context that no longer matches (fuzz).
   - Templates with a branch for `_layout.merged()` (`base-files`, `musl`,
     `llvm23`, `util-linux`, ...): a change upstream made in the other
     branch may be needed in ours.
   - `src/cbuild`: new checks and refactorings, against `core/layout.py`,
     `core/dependencies.py` (D-27) and `hooks/pkg/098_lint.py`.
     `./cbuild lint` does not run the packaging checks; only a build does.

4. **Quick checks**: `./cbuild lint main/<package>` for the packages of the
   image, with `CBUILD_TARGET_PREFIX=/`; in this repository, with the
   submodule on the new commit, `python3 -m pytest -q tools`.
   If `apk-tools` or `ca-certificates` has a new version, its source goes
   into `.github/sources` ([`phase-3-repository.md`](phase-3-repository.md)).

5. **Build and boot on GitHub.** Commit the submodule and push the branch:
   the Boot workflow rebuilds everything. A sync always changes
   `cports/src`, so the kernel cache is rebuilt too (some hours).
   If `main/llvm23` changed, start the LLVM workflow by hand on the branch:
   nothing else builds it (D-40). The packages job goes on after a failure and lists at the end
   every package that did not build.

6. **Adversarial review** (D-26) of the merge, aimed at step 3.

7. **Merge**: first the `cports` pull request (merge commit), then the one
   here, whose submodule commit is then on `nonux`. Add a row below.

## Syncs so far

| Date | Upstream | Upstream commits | Our commits | Files changed by both | Files in conflict | Our commits in conflict |
|------|----------|-----------------:|------------:|----------------------:|------------------:|------------------------:|
| 21 Dec 2026 | `f4aac13` → `a51e870a` | 669 | 50 (69 with merges) | 31 | 5 | 6 |

### 21 December 2026

Conflicts, all short: `pkgver`/`pkgrel` lines of `apk-tools` and
`chimerautils`; `openssl4`, added on both sides; the runuser package of
`util-linux`; one import in `001_runtime_deps.py`.

Merged without a conflict, but wrong or failing to build:

| What | Found by |
|------|----------|
| `dinit-chimera`: the same llvm23 patch, ours and upstream's | reading |
| `linux-nonux` behind `linux-lts` (6.18.62, now 6.18.68) | reading |
| `base-files`: licenses moved to their own directory | reading |
| `util-linux` 2.42.4: a hunk of our paths patch no longer applies | review |
| `zlib-ng-compat`, `nyagetty`, `fortify-headers`: the reworked license check stops them, in Chimera too | review, build |

So the conflicts git reports are the smaller part of the cost: 5 files in
conflict, 7 packages to adapt with no conflict to point at them.

`fortify-headers` is not built by the Boot workflow, only by the LLVM one.
