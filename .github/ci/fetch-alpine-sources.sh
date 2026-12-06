#!/bin/sh
# Fetch the sources hosted on gitlab.alpinelinux.org into cports/sources/
# before cbuild runs. The GitLab instance answers cbuild's fetcher (Python
# urllib) with "HTTP 418 I'm a teapot" from GitHub runners, so the tarballs
# are fetched with curl, from GitLab first and Alpine's distfiles mirror
# second. The sha256 is read from the template and checked here; cbuild
# checks it again.
set -eu

cd "$(dirname "$0")/../../cports"

fetch() { # <pkgname> <file name> <gitlab url>
    pkg=$1 file=$2 url=$3
    ver=$(sed -n 's/^pkgver = "\(.*\)"$/\1/p' "main/$pkg/template.py")
    sha=$(sed -n 's/^sha256 = "\(.*\)"$/\1/p' "main/$pkg/template.py")
    file=$(printf '%s' "$file" | sed "s/@VER@/$ver/g")
    url=$(printf '%s' "$url" | sed "s/@VER@/$ver/g")
    dir="sources/$pkg-$ver"
    mkdir -p "$dir"
    for u in "$url" "https://distfiles.alpinelinux.org/distfiles/edge/$file"; do
        echo "fetching $u"
        if curl -fsSL --retry 3 -A "curl/nonux-ci" -o "$dir/$file" "$u" &&
            echo "$sha  $dir/$file" | sha256sum -c -; then
            return 0
        fi
    done
    rm -f "$dir/$file"
    echo "could not fetch $file for $pkg" >&2
    return 1
}

fetch ca-certificates ca-certificates-@VER@.tar.gz \
    https://gitlab.alpinelinux.org/alpine/ca-certificates/-/archive/@VER@/ca-certificates-@VER@.tar.gz
fetch apk-tools apk-tools-v@VER@.tar.gz \
    https://gitlab.alpinelinux.org/alpine/apk-tools/-/archive/v@VER@/apk-tools-v@VER@.tar.gz
