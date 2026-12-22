#!/bin/sh
# Put musl's source into cports/sources/ before cbuild runs, made from a
# GitHub mirror of musl's repository. git.musl-libc.org is slow and at times
# cuts the download short (22 December 2026: three tries, "incomplete file").
# cgit makes its snapshots with git archive and gzip -n, so the same command
# gives the same bytes: the file is kept only if it has the sha256 of the
# template, and cbuild checks it again. If anything goes wrong here, nothing
# is left behind and cbuild downloads from git.musl-libc.org as usual.
set -eu

cd "$(dirname "$0")/../../cports"

mirror=https://github.com/ifduyue/musl
ver=$(sed -n 's/^pkgver = "\(.*\)"$/\1/p' main/musl/template.py)
commit=$(sed -n 's/^_commit = "\(.*\)"$/\1/p' main/musl/template.py)
file="sources/musl-$ver/musl-$commit.tar.gz"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

if git init -q --bare "$tmp/repo" &&
    git -C "$tmp/repo" fetch -q --depth 1 "$mirror" "$commit" &&
    git -C "$tmp/repo" archive --format=tar --prefix="musl-$commit/" \
        -o "$tmp/musl.tar" "$commit" &&
    gzip -n "$tmp/musl.tar"; then
    sha=$(sha256sum < "$tmp/musl.tar.gz" | cut -d' ' -f1)
    if grep -q "^    \"$sha\",\$" main/musl/template.py; then
        mkdir -p "$(dirname "$file")"
        mv "$tmp/musl.tar.gz" "$file"
        echo "$file: made from $mirror, sha256 $sha"
        exit 0
    fi
    echo "sha256 $sha is not in main/musl/template.py"
fi
echo "::warning::musl's source not made from the mirror: cbuild downloads it from git.musl-libc.org"
