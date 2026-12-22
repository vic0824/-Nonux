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
curl -fsSL -o "$tmp/apk-x86_64.static" \
    https://repo.chimera-linux.org/apk/latest/apk-x86_64.static
curl -fsSL -o "$tmp/sums" https://repo.chimera-linux.org/apk/latest/sha256sums.txt
(cd "$tmp" && grep ' apk-x86_64.static$' sums | sha256sum -c -)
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
