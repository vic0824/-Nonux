#!/bin/sh
# Prepares a GitHub Actions runner (Ubuntu) for cbuild with the Nonux
# layout, as docs/build-wsl2.md does for Vic's laptop: bubblewrap, the
# static apk of Chimera, user namespaces, a signing key and a build root on
# the runner's larger disk. Run from the root of the repository.
set -eu

sudo apt-get update -qq
sudo apt-get install -y -qq bubblewrap qemu-system-x86 fdisk e2fsprogs \
    binutils >/dev/null
pip install -q ruff
# Ubuntu forbids unprivileged user namespaces through AppArmor; bwrap
# (and so cbuild) needs them
sudo sysctl -q -w kernel.apparmor_restrict_unprivileged_userns=0

curl -fsSLO https://repo.chimera-linux.org/apk/latest/apk-x86_64.static
curl -fsSL https://repo.chimera-linux.org/apk/latest/sha256sums.txt |
    grep ' apk-x86_64.static$' | sha256sum -c -
sudo install -m 755 apk-x86_64.static /usr/local/bin/apk
rm apk-x86_64.static

# the build root and the build directories on /mnt, which has more space
# than / on the standard runners; no -dbg packages, nothing uses them here
sudo mkdir -p /mnt/nonux
sudo chown "$(id -u):$(id -g)" /mnt/nonux
cd cports
# keygen writes the [signing] section of etc/config.ini
./cbuild keygen
cat >> etc/config.ini <<'INI'
[build]
build_root = /mnt/nonux/bldroot
build_dbg = no
INI
./cbuild binary-bootstrap
df -h / /mnt
