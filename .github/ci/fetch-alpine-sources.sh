#!/bin/sh
# Fetch the sources hosted on gitlab.alpinelinux.org into cports/sources/
# before cbuild runs. The GitLab instance answers cbuild's fetcher (Python
# urllib) with "HTTP 418 I'm a teapot" from GitHub runners, so the tarballs
# are fetched with curl, or rebuilt from a git clone when GitLab refuses
# curl too. The sha256 is read from the template and checked here; cbuild
# checks it again.
set -eu

cd "$(dirname "$0")/../../cports"

fetch() { # <pkgname> <repo> <tag> (@VER@ is replaced by pkgver)
    pkg=$1 repo=$2
    ver=$(sed -n 's/^pkgver = "\(.*\)"$/\1/p' "main/$pkg/template.py")
    sha=$(sed -n 's/^sha256 = "\(.*\)"$/\1/p' "main/$pkg/template.py")
    tag=$(printf '%s' "$3" | sed "s/@VER@/$ver/g")
    file="$repo-$tag.tar.gz"
    dir="sources/$pkg-$ver"
    mkdir -p "$dir"
    url="https://gitlab.alpinelinux.org/alpine/$repo/-/archive/$tag/$file"
    echo "fetching $url"
    if curl -fsSL --retry 3 -A "curl/nonux-ci" -o "$dir/$file" "$url" &&
        echo "$sha  $dir/$file" | sha256sum -c -; then
        return 0
    fi
    # GitLab's web front answers GitHub's runners with HTTP 418; git over
    # https is let through. GitLab makes its archives with git archive and
    # gzip -n, so the same command gives the same bytes (sha256 checked).
    echo "cloning https://gitlab.alpinelinux.org/alpine/$repo.git at $tag"
    tmp=$(mktemp -d)
    if git clone -q --bare --depth 1 --branch "$tag" \
        "https://gitlab.alpinelinux.org/alpine/$repo.git" "$tmp/repo"; then
        # GitLab names the top directory <repo>-<ref>, or <repo>-<ref>-<commit>
        # in some versions: both are tried
        commit=$(git -C "$tmp/repo" rev-parse "$tag^{commit}")
        for prefix in "$repo-$tag" "$repo-$tag-$commit"; do
            git -C "$tmp/repo" archive --format=tar --prefix="$prefix/" "$tag" |
                gzip -n > "$dir/$file"
            if echo "$sha  $dir/$file" | sha256sum -c -; then
                rm -rf "$tmp"
                return 0
            fi
            echo "prefix $prefix: got $(sha256sum < "$dir/$file")" >&2
        done
    fi
    rm -rf "$tmp"
    rm -f "$dir/$file"
    echo "could not fetch $file for $pkg" >&2
    return 1
}

fetch ca-certificates ca-certificates @VER@
fetch apk-tools apk-tools v@VER@
