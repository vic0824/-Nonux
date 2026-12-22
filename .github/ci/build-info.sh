#!/bin/sh
# What the packages of this commit are made from (D-41): git's ids of the
# cports commit, of the directories that nonux-services packages, and of
# the files that build the packages. Published as BUILD-INFO in every
# release; two commits with the same lines build the same packages, apart
# from what Chimera changed in the build root in the meantime.
# Run from the root of the repository.
set -eu

for p in cports services LICENSE .github/ci .github/workflows/boot.yml; do
    printf '%s %s\n' "$p" "$(git rev-parse --verify "HEAD:$p")"
done
