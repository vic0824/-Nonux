#!/bin/sh
# Prepares a GitHub Actions runner (Ubuntu) for cbuild with the Nonux
# layout, as docs/build-wsl2.md does for Vic's laptop: bubblewrap, the
# static apk of Chimera, user namespaces, a signing key and the build root.
# Run from the root of the repository.
set -eu

sudo apt-get update -qq
sudo apt-get install -y -qq bubblewrap qemu-system-x86 fdisk e2fsprogs \
    binutils >/dev/null
pip install -q ruff
# Ubuntu restricts unprivileged user namespaces through AppArmor, and
# from 25.04 confines bwrap with a profile of its own (bwrap-userns-
# restrict) under which apk cannot run package scripts in the build root
# ("execve: Permission denied"): unload AppArmor on this throwaway runner
sudo sysctl -q -w kernel.apparmor_restrict_unprivileged_userns=0
sudo aa-teardown >/dev/null 2>&1 || :

curl -fsSLO https://repo.chimera-linux.org/apk/latest/apk-x86_64.static
curl -fsSL https://repo.chimera-linux.org/apk/latest/sha256sums.txt |
    grep ' apk-x86_64.static$' | sha256sum -c -
sudo install -m 755 apk-x86_64.static /usr/local/bin/apk
rm apk-x86_64.static

cd cports
# keygen writes the [signing] section of etc/config.ini; no -dbg
# packages, nothing uses them here
./cbuild keygen
printf '[build]\nbuild_dbg = no\n' >> etc/config.ini
./cbuild binary-bootstrap
df -h /
