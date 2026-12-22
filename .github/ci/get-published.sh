#!/bin/sh
# Downloads the packages of a release into a directory and checks that each
# one is signed with Nonux's key (D-41).
# Usage: .github/ci/get-published.sh TAG DIR  (from the root of the
# repository; needs GH_TOKEN, GITHUB_REPOSITORY and apk)
set -eu

keys="$PWD/cports/main/base-files/files-nonux/keys"
mkdir -p "$2"
gh release download "$1" -R "$GITHUB_REPOSITORY" -p '*.apk' -p Packages.adb -D "$2"
cd "$2"
apk verify --keys-dir "$keys" Packages.adb ./*.apk
# the release is complete: every package of the signed index is there
apk adbdump --format json Packages.adb |
    python3 -I -c '
import json, sys
for p in json.load(sys.stdin)["packages"]:
    print(p["name"] + "-" + p["version"] + ".apk")' | sort > ../index.txt
find . -name '*.apk' -printf '%f\n' | sort | diff ../index.txt -
rm ../index.txt
