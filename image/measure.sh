#!/bin/sh
# Measures Nonux and plain Chimera the same way (D-25, point 5 of
# docs/phase-3-plan.md): packages, disk space, time from the kernel's start to
# the login prompt, memory in use when idle, lines of shell run at boot. What
# each number means, and the last results: docs/measurements.md.
#
# Each system is installed with apk from its published packages, put on a
# disk image with one ext4 partition and booted in QEMU:
#   nonux            the image of boot-qemu.sh, from our latest release
#   chimera          what Chimera's installation guide installs: base-full
#                    and linux-lts, with its initramfs
#   chimera-minimal  what Chimera's own minimal live image contains:
#                    base-minimal, base-full-kernel and the kernel
#
# Usage: image/measure.sh [-n RUNS] [-o RESULTS.json] [SYSTEM...]
#   (default: 5 runs, $CACHE/measure/results.json, all three systems)
#
# Environment:
#   PUBLISHED  the Nonux release to measure (default latest), as in boot-qemu.sh
#   LOCAL=1    measure the packages in cports/packages-nonux instead
#   IDLE       seconds between the login and the reading of memory (default 30)
#
# sudo is used to install into the roots and to read them, in a mount
# namespace of its own: nothing stays mounted.
set -eu

fail() { echo "ERROR: $*" >&2; exit 1; }

PATH="$PATH:/sbin:/usr/sbin"
HERE="$(cd "$(dirname "$0")" && pwd)"
CPORTS="$HERE/../cports"
WORK="${XDG_CACHE_HOME:-$HOME/.cache}/nonux/measure"
RUNS=5
OUT="$WORK/results.json"
while getopts n:o: opt; do
    case "$opt" in
        n) RUNS="$OPTARG" ;;
        o) OUT="$OPTARG" ;;
        *) exit 2 ;;
    esac
done
shift $((OPTIND - 1))
[ $# -gt 0 ] || set -- nonux chimera chimera-minimal
for s; do
    case "$s" in nonux|chimera|chimera-minimal) ;; *) fail "unknown system: $s" ;; esac
done
for t in qemu-system-x86_64 curl sfdisk mkfs.ext4 truncate dd sudo unshare cpio zstd python3; do
    command -v "$t" >/dev/null || fail "$t is needed"
done
APK="$(command -v "${CBUILD_APK_PATH:-apk}")" || fail "apk not found (docs/build-wsl2.md)"
case "$WORK" in *[,\ ]*) fail "the cache path must have no spaces or commas: $WORK" ;; esac
mkdir -p "$WORK"

NONUX_KEYS="$CPORTS/main/base-files/files-nonux/keys"
CHIMERA_KEYS="$CPORTS/etc/apk/keys"
CHIMERA_REPO=https://repo.chimera-linux.org/current/main
RELEASES=https://github.com/vic0824/-Nonux/releases

# the release by name: the results say which one was measured
RELEASE="${PUBLISHED:-latest}"
[ "${LOCAL:-0}" != 1 ] || RELEASE=local
if [ "$RELEASE" = latest ]; then
    RELEASE="$(curl -fsS -o /dev/null -w '%{redirect_url}' "$RELEASES/latest")"
    RELEASE="${RELEASE##*/}"
fi
case "$RELEASE" in local|packages-*) ;; *)
    fail "PUBLISHED: latest, or the tag of a release (packages-...), not $RELEASE" ;; esac

# Installs system $1 into $WORK/$1/root and makes its image
build() {
    dir="$WORK/$1"
    root="$dir/root"
    sudo rm -rf "$dir"
    mkdir -p "$dir"
    sudo mkdir -p "$root"
    case "$1" in
        nonux)
            # the packages of boot-qemu.sh
            pkgs='base-files base-shells musl chimerautils linux-nonux nonux-services apk-tools'
            keys="$NONUX_KEYS"
            repo="$RELEASES/download/$RELEASE/Packages.adb"
            trust=
            if [ "$RELEASE" = local ]; then
                repo="$CPORTS/packages-nonux/main"
                trust=--allow-untrusted
            fi ;;
        # in the steps of chimera-bootstrap and the installation guide: the
        # kernel last, when the system is there to make its initramfs
        chimera) pkgs='chimerautils + base-full + linux-lts' ;;
        chimera-minimal) pkgs='chimerautils + base-minimal base-full-kernel + linux-lts' ;;
    esac
    case "$1" in chimera*) keys="$CHIMERA_KEYS"; repo="$CHIMERA_REPO"; trust= ;; esac

    # /dev, /proc and /sys in the root, as chimera-bootstrap does: the
    # packages' scripts make the initramfs there
    # shellcheck disable=SC2016,SC2086
    sudo unshare -m sh -euc '
        root=$1 apk=$2 cache=$3; shift 3
        for d in dev proc sys; do
            mkdir -p "$root/$d"
            mount --rbind "/$d" "$root/$d"
        done
        mkdir -p "$cache"
        opts=; step=; init=--initdb
        while [ "$1" != add ]; do opts="$opts $1"; shift; done
        shift
        for p in "$@" +; do
            [ "$p" = + ] || { step="$step $p"; continue; }
            "$apk" --root "$root" $init --arch x86_64 --cache-dir "$cache" \
                --cache-packages --cache-max-age 0 $opts add $step
            step=; init=
        done
    ' sh "$root" "$APK" "$WORK/apk-cache/$1" $trust --keys-dir "$keys" --repository "$repo" add $pkgs \
        >"$dir/apk.txt" 2>&1 || { cat "$dir/apk.txt" >&2; fail "apk could not install $1"; }
    if grep -E '^(ERROR|WARNING)|FAILED' "$dir/apk.txt" >&2; then fail "$1: apk reported problems (above)"; fi

    set -- "$1" "$root"/boot/vmlinu[xz]-*
    [ $# = 2 ] && [ -f "$2" ] || fail "$1: expected one kernel, found: $*"
    cp "$2" "$dir/vmlinuz"
    kver="${2##*/vmlinu?-}"
    rm -f "$dir/initrd"
    initrd=
    for f in "$root"/boot/initrd.img-"$kver"; do
        [ ! -e "$f" ] || { sudo cat "$f" >"$dir/initrd"; initrd=1; }
    done
    case "$1" in
        nonux) [ -z "$initrd" ] || fail "nonux has an initramfs" ;;
        *) [ -n "$initrd" ] || { cat "$dir/apk.txt" >&2; fail "$1: no initramfs was made"; } ;;
    esac
    # measured before anything of ours is added
    packages="$("$APK" --root "$root" info 2>/dev/null | wc -l)"
    [ "$packages" -gt 0 ] || fail "$1: apk lists no packages"
    sudo python3 -I "$HERE/measure/measure.py" sizes --root "$root" --kver "$kver" \
        --packages "$packages" >"$dir/sizes.json"

    # what an installer would do, the same for all: root's password, a login
    # prompt on the serial console (QEMU's; Chimera makes it by itself), /etc/fstab
    # -c: without it Chimera's chpasswd says nothing and sets no password
    printf 'root:nonux\n' | sudo chroot "$root" /bin/chpasswd -c SHA512 ||
        fail "$1: chpasswd failed"
    sudo grep -q '^root:\$6\$' "$root/etc/shadow" || fail "$1: root has no password"
    if [ "$1" = nonux ]; then
        sudo ln -sfn ../getty-ttyS0 "$root/etc/dinit.d/boot.d/getty-ttyS0"
    fi
    rm -f "$dir/disk.img" "$dir/part.img"
    size=$(( $(sudo du -sm "$root" | cut -f1) * 5 / 4 + 256 ))
    truncate -s "$((size + 2))M" "$dir/disk.img"
    printf 'label: gpt\nsize=%s, type=linux\n' "$((size * 2048))" | sfdisk --quiet "$dir/disk.img"
    uuid="$(sfdisk --part-uuid "$dir/disk.img" 1)"
    printf '%s' "$uuid" >"$dir/partuuid"
    printf 'PARTUUID=%s / ext4 defaults 0 1\n' "$(printf %s "$uuid" | tr A-F a-f)" |
        sudo tee "$root/etc/fstab" >/dev/null
    truncate -s "${size}M" "$dir/part.img"
    sudo mkfs.ext4 -q -F -d "$root" "$dir/part.img" || fail "$1: mkfs.ext4 failed"
    dd if="$dir/part.img" of="$dir/disk.img" bs=1M seek=1 conv=notrunc,sparse status=none
    rm -f "$dir/part.img"

    # the files of the initramfs, to read its scripts
    if [ -n "$initrd" ]; then
        python3 -I "$HERE/measure/measure.py" unpack "$dir/initrd" "$dir/initramfs"
    fi
    echo "   $1: $(cat "$dir/sizes.json")"
}

echo "== 1. Roots and disk images: $*"
pids=
for s; do
    build "$s" & pids="$pids $!"
done
failed=0
for p in $pids; do wait "$p" || failed=1; done
[ "$failed" = 0 ] || fail "not every system could be installed (above)"

echo "== 2. Boots: one to settle in, one traced, $RUNS measured, in turn"
python3 "$HERE/measure/measure.py" boots --work "$WORK" --runs "$RUNS" \
    --idle "${IDLE:-30}" --release "$RELEASE" --out "$OUT" "$@"
echo "== All good: $OUT"
