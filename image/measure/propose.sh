#!/bin/sh
# Opens a pull request with new measurements, or updates the open one, when a
# number has left its range (D-25, docs/measurements.md); closes the open one
# when the numbers are back in it.
# Usage: image/measure/propose.sh RESULTS.json  (from the root of
# the repository, on main; needs GH_TOKEN and GITHUB_REPOSITORY)
set -eu

branch=measurements
title="Measurements: new numbers"
open="$(gh pr list -R "$GITHUB_REPOSITORY" --head "$branch" --state open --json number --jq '.[0].number')"
status=0
changes="$(image/measure/report.py "$1" --if-changed)" || status=$?
echo "$changes"
case "$status" in
    0) ;;
    3)
        if [ -n "$open" ]; then
            gh pr close "$open" -R "$GITHUB_REPOSITORY" --delete-branch \
                --comment "The latest measurement is back in the range of the published one."
        fi
        exit 0 ;;
    *) exit "$status" ;;
esac

git switch -q -C "$branch"
git add docs/measurements.md docs/measurements.json README.md
git -c user.name='github-actions[bot]' \
    -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
    commit -q -m "$title"
git push -q --force origin "$branch"

body="$(printf '%s\n\n%s\n' "Numbers of \`image/measure.sh\` that left their range:" "$changes")"
if [ -n "$open" ]; then
    gh pr edit "$open" -R "$GITHUB_REPOSITORY" --body "$body"
elif ! gh pr create -R "$GITHUB_REPOSITORY" --base main --head "$branch" --title "$title" --body "$body"; then
    # a setting of the repository, off by default
    echo "::error::the new numbers are on the branch $branch, but GitHub did not let Actions open a pull request: Settings, Actions, General, \"Allow GitHub Actions to create and approve pull requests\""
    exit 1
fi
