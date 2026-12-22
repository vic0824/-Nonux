#!/bin/sh
# Decides what the Boot workflow has to build (D-41), by comparing this
# commit (build-info.sh) with the BUILD-INFO of the latest release.
# Prints, for $GITHUB_OUTPUT:
#   release=TAG   the packages of that release can be used; empty: build all.
#                 They can when cports, the files that build the packages
#                 and the names of the services are the same; nonux-services
#                 alone may differ
#   services=1    services/ or LICENSE differ: rebuild nonux-services
#   changed=1     anything differs, so main has a new release to publish
# If there is no release, or GitHub does not answer, everything is built.
# Run from the root of the repository; needs GH_TOKEN and GITHUB_REPOSITORY.
set -eu

ours=$(.github/ci/build-info.sh)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

release='' services=1 changed=1
if tag=$(gh api "repos/$GITHUB_REPOSITORY/releases/latest" --jq .tag_name \
        2>"$tmp/err") &&
    case $tag in packages-*) ;; *) false ;; esac &&
    gh release download "$tag" -R "$GITHUB_REPOSITORY" -p BUILD-INFO \
        -D "$tmp" 2>"$tmp/err"; then
    printf '%s\n' "$ours" > "$tmp/ours"
    line() { grep "^$2 " "$1" || echo "none in $1"; }
    same() { [ "$(line "$tmp/ours" "$1")" = "$(line "$tmp/BUILD-INFO" "$1")" ]; }
    if cmp -s "$tmp/ours" "$tmp/BUILD-INFO"; then changed=0; fi
    if same services && same LICENSE; then services=0; fi
    if same cports && same .github/ci && same .github/workflows/boot.yml &&
        same service-names; then
        release=$tag
    fi
    echo "latest release: $tag" >&2
    diff "$tmp/BUILD-INFO" "$tmp/ours" >&2 || :
else
    echo "no published packages to use:" >&2
    cat "$tmp/err" >&2 2>/dev/null || :
fi
printf 'release=%s\nservices=%s\nchanged=%s\n' "$release" "$services" "$changed"
