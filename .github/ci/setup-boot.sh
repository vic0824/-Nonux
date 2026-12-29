#!/bin/sh
# Prepares a GitHub Actions runner (Ubuntu) for image/check-root.sh and
# image/boot-qemu.sh: QEMU with KVM when the runner has it, the static apk
# of Chimera, user namespaces.
set -eu

sudo apt-get update -qq
sudo apt-get install -y -qq bubblewrap qemu-system-x86 fdisk \
    e2fsprogs binutils >/dev/null
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# a fixed version and hash, not "latest" with the hash that the same server
# gives: this program reads the signing key in the publish job
ver=3.0.8-r0
sha=c6e14014ec208417892b17a3418ef540fb1a977a23f74edcceda338a1c9fd882
curl -fsSL -o "$tmp/apk-x86_64.static" \
    "https://repo.chimera-linux.org/apk/$ver/apk-x86_64.static"
echo "$sha  $tmp/apk-x86_64.static" | sha256sum -c -
sudo install -m 755 "$tmp/apk-x86_64.static" /usr/local/bin/apk
# see .github/ci/setup-cbuild.sh
sudo sysctl -q -w kernel.apparmor_restrict_unprivileged_userns=0
sudo aa-teardown >/dev/null 2>&1 || :
# KVM for the boots, when the runner has it
echo 'KERNEL=="kvm", GROUP="kvm", MODE="0666", OPTIONS+="static_node=kvm"' |
    sudo tee /etc/udev/rules.d/99-kvm4all.rules >/dev/null
sudo udevadm control --reload-rules
sudo udevadm trigger --name-match=kvm || :
ls -l /dev/kvm || :
