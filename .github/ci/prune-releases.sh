#!/bin/sh
# Deletes the oldest releases of packages, tags included, and keeps the
# newest $1 (D-41). Only releases named packages-*, never the latest one.
# A draft left by a run that failed while uploading is deleted by hand.
# Needs GH_TOKEN and GITHUB_REPOSITORY.
set -eu

keep=$1
[ "$keep" -ge 1 ]
latest=$(gh api "repos/$GITHUB_REPOSITORY/releases/latest" --jq .tag_name)
# published_at, not created_at, which is the date of the commit
gh api "repos/$GITHUB_REPOSITORY/releases?per_page=100" \
    --jq '.[] | select((.tag_name | startswith("packages-")) and (.draft | not)) | [.published_at, .tag_name] | @tsv' |
    sort -r | cut -f2 | tail -n "+$((keep + 1))" |
    while IFS= read -r tag; do
        [ "$tag" != "$latest" ] || continue
        gh release delete "$tag" -R "$GITHUB_REPOSITORY" --cleanup-tag --yes </dev/null
        echo "deleted $tag"
    done
