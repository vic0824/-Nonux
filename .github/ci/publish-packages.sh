#!/bin/sh
# Signs the packages in a directory with Nonux's key, makes a signed index
# and uploads everything as a new GitHub Release (D-41). The release is a
# prerelease, which GitHub never takes as the latest: the workflow makes it
# a full one after booting from it.
#
# Usage: .github/ci/publish-packages.sh DIR TAG  (from the root of the
# repository). Needs apk, GH_TOKEN, GITHUB_REPOSITORY, GITHUB_SHA and
# PACKAGES_KEY, the private key (secret of the environment "packages").
set -eu

fail() { echo "::error::$*"; exit 1; }
root=$PWD
dir=$1
tag=$2
pub="$root/cports/main/base-files/files-nonux/keys/nonux-packages.rsa.pub"

[ -n "${PACKAGES_KEY:-}" ] ||
    fail "the secret PACKAGES_KEY is missing (docs/phase-3-repository.md)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
(umask 077; printf '%s\n' "$PACKAGES_KEY" | tr -d '\r' > "$tmp/key.rsa")
unset PACKAGES_KEY
# a key that does not match the public one in base-files would give packages
# that no Nonux system accepts
openssl pkey -in "$tmp/key.rsa" -pubout -out "$tmp/key.pub" 2>/dev/null ||
    fail "PACKAGES_KEY is not a private key"
openssl pkey -pubin -in "$pub" -pubout -out "$tmp/base-files.pub"
cmp -s "$tmp/key.pub" "$tmp/base-files.pub" ||
    fail "PACKAGES_KEY is not the private half of $pub"

cd "$dir"
ls apk-tools-[0-9]*.apk linux-nonux-[0-9]*.apk nonux-services-[0-9]*.apk \
    base-files-[0-9]*.apk >/dev/null || fail "the set of packages is not complete"
rm -f Packages.adb APKINDEX.tar.gz
# one file at a time: with more, adbsign (apk 3.0.8) signs only the first.
# apk wants every package signed, not only the index
for f in *.apk; do
    apk adbsign --allow-untrusted --reset-signatures \
        --sign-key "$tmp/key.rsa" "$f"
done
apk mkndx --keys-dir "$(dirname "$pub")" --hash sha256-160 \
    --description "Nonux $tag" --sign-key "$tmp/key.rsa" -o Packages.adb ./*.apk
rm -f "$tmp/key.rsa"
apk verify --keys-dir "$(dirname "$pub")" Packages.adb ./*.apk
(cd "$root" && .github/ci/build-info.sh) > BUILD-INFO

cat > "$tmp/notes" <<EOF
Packages of Nonux built from $GITHUB_SHA and signed with the key in
\`/etc/apk/keys/nonux-packages.rsa.pub\` (docs/phase-3-repository.md).
Nonux is under development: this is not a release of the system.
EOF
# a draft until every file is there
gh release create "$tag" -R "$GITHUB_REPOSITORY" --target "$GITHUB_SHA" \
    --title "$tag" --notes-file "$tmp/notes" --draft --prerelease \
    ./*.apk Packages.adb BUILD-INFO
# GitHub changes some characters in the names of the files, and apk would
# then not find them
find . -maxdepth 1 -type f -printf '%f\n' | sort > "$tmp/ours"
gh release view "$tag" -R "$GITHUB_REPOSITORY" --json assets \
    --jq '.assets[].name' | sort > "$tmp/theirs"
diff "$tmp/ours" "$tmp/theirs" || fail "the files of the release are not those uploaded"
gh release edit "$tag" -R "$GITHUB_REPOSITORY" --draft=false
echo "published $tag: $(ls ./*.apk | wc -l) packages"
