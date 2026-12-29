#!/bin/sh
# Deletes the releases of packages (packages-*, tags included) that are no
# longer wanted: those that did not boot (still prereleases) and, of the
# others, all but the newest $1 (D-41). Never the latest one. A draft left
# by a run that failed while uploading is deleted by hand.
# Needs GH_TOKEN and GITHUB_REPOSITORY.
set -eu

keep=$1
[ "$keep" -ge 1 ]
latest=$(gh api "repos/$GITHUB_REPOSITORY/releases/latest" --jq .tag_name)
# newest first, by published_at: created_at is the date of the commit
list=$(gh api "repos/$GITHUB_REPOSITORY/releases?per_page=100" \
    --jq '.[] | select((.tag_name | startswith("packages-")) and (.draft | not)) | [.published_at, .tag_name, .prerelease] | @tsv')
printf '%s\n' "$list" | sort -r | {
    n=0
    while read -r _ tag pre; do
        if [ "$pre" = false ]; then
            n=$((n + 1))
            [ "$n" -gt "$keep" ] || continue
        fi
        [ -n "$tag" ] && [ "$tag" != "$latest" ] || continue
        gh release delete "$tag" -R "$GITHUB_REPOSITORY" --cleanup-tag --yes </dev/null
        echo "deleted $tag"
    done
}
