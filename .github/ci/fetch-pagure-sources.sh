#!/bin/sh
# Fetch the sources hosted on pagure.io into cports/sources/ before cbuild
# runs. Since 9 December 2026 pagure answers the archive links that the
# templates name (and Chimera's too) with HTTP 404. The tarball is then
# rebuilt from a git clone of the tag: pagure makes its archives with
# git archive, so git archive | gzip -n should give the same bytes. Last,
# Fedora's lookaside cache, which keeps the tarball that Fedora fetched
# from the same pagure link. The sha256 from the template is checked
# here, and by cbuild again; if no way gives the right bytes the step
# fails and says so.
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
    if [ -f "$dir/$file" ] && echo "$sha  $dir/$file" | sha256sum -c - >/dev/null 2>&1; then
        echo "$dir/$file: already present"
        return 0
    fi
    url="https://pagure.io/$repo/archive/$tag/$file"
    echo "fetching $url"
    if curl -fsSL --retry 3 -o "$dir/$file" "$url" &&
        echo "$sha  $dir/$file" | sha256sum -c -; then
        return 0
    fi
    echo "cloning https://pagure.io/$repo.git at $tag"
    tmp=$(mktemp -d)
    # pagure serves git over the dumb http transport, which cannot do a
    # shallow clone: the whole (small) history is fetched
    if git clone --bare --branch "$tag" \
        "https://pagure.io/$repo.git" "$tmp/repo"; then
        for prefix in "$repo-$tag" "$tag"; do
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
    # Fedora's "sources" file names the tarball and its sha512, which is
    # its path in the lookaside cache
    fed=https://src.fedoraproject.org
    echo "looking in Fedora's lookaside cache for $pkg $ver"
    list=$(curl -fsSL --retry 3 "$fed/rpms/$pkg/raw/rawhide/f/sources" || :)
    echo "Fedora's sources file: $list"
    line=$(printf '%s\n' "$list" | grep "^SHA512 ($pkg-$ver\.tar\.gz)" || :)
    if [ -n "$line" ]; then
        name="$pkg-$ver.tar.gz"
        sum=${line##* = }
        if curl -fsSL --retry 3 -o "$dir/$file" \
            "$fed/repo/pkgs/rpms/$pkg/$name/sha512/$sum/$name" &&
            echo "$sha  $dir/$file" | sha256sum -c -; then
            return 0
        fi
        echo "Fedora's $name: got $(sha256sum < "$dir/$file")" >&2
    else
        echo "Fedora rawhide does not list $pkg-$ver.tar.gz" >&2
    fi
    rm -f "$dir/$file"
    echo "could not fetch $file for $pkg" >&2
    return 1
}

fetch libaio libaio libaio-@VER@
