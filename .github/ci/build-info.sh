#!/bin/sh
# What the packages of a commit are made from (D-41): git's ids of the
# cports commit, of the directories that nonux-services packages, and of
# the files that build the packages. Published as BUILD-INFO in every
# release; two commits with the same lines build the same packages, apart
# from what Chimera changed in the build root in the meantime.
# Usage: .github/ci/build-info.sh [COMMIT]  (default HEAD; from the root of
# the repository)
set -eu

rev=${1:-HEAD}
# in assignments, so that a missing path stops the script
for p in cports services LICENSE .github/ci .github/workflows/boot.yml; do
    id=$(git rev-parse --verify "$rev:$p")
    printf '%s %s\n' "$p" "$id"
done
# the names of the services alone: cbuild stops the build of any package
# (lvm2, mdadm) with a service that depends on one that is not there
names=$(git ls-tree --name-only "$rev:services/dinit.d")
id=$(printf '%s\n' "$names" | git hash-object --stdin)
printf 'service-names %s\n' "$id"
