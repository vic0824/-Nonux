#!/bin/sh
# Boot of a Nonux root in QEMU, with no initramfs (Nonux phase 2 step 2,
# docs/phase-2-boot.md): the basic root of docs/phase-2-root.md plus the
# linux-nonux kernel, installed with apk alone into an empty root, put on a
# disk image with one plain ext4 partition, and booted with init=/bin/sh.
#
# Run it as a normal user, after the builds listed at the top of
# image/check-root.sh and, in the cports directory:
#   CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/linux-nonux
#
# Usage: image/boot-qemu.sh [--check] [CPORTS_DIR]
#   (default CPORTS_DIR: the cports submodule next to this directory)
#   Without --check you get the shell on the serial console, in this
#   terminal: type `exit` (or Ctrl-a x) to leave QEMU.
#   With --check the script types into the shell itself and checks that the
#   root is the one it built; it boots once for each disk type in $DISKS.
#
# Environment:
#   DISKS         disk types to try: virtio sata ide nvme usb scsi (default
#                 with --check: all of them; without --check only the first
#                 one is booted, by default virtio)
#   BOOT_ROOT     the root to build, by default ~/.cache/nonux/boot-root;
#                 deleted and recreated, so it must be empty or an earlier one
#   BOOT_TIMEOUT  seconds to wait for each step of a boot (default 300)
#   WITHOUT_APK=1 leave out apk-tools, as in check-root.sh
# sudo is used to install into the root with apk and to read the root
# (it belongs to root) when the disk image is made.
set -eu

fail() { echo "ERROR: $*"; exit 1; }

# sfdisk and mkfs.ext4 are in /usr/sbin on Debian, outside a user's PATH
PATH="$PATH:/sbin:/usr/sbin"
CHECK=0
if [ "${1:-}" = --check ]; then CHECK=1; shift; fi
for t in qemu-system-x86_64 sfdisk mkfs.ext4 truncate dd sudo; do
    command -v "$t" >/dev/null ||
        fail "$t is needed (qemu-system-x86, fdisk, e2fsprogs, coreutils, sudo)"
done

CPORTS="$(cd "${1:-$(dirname "$0")/../cports}" && pwd)"
REPO="$CPORTS/packages-nonux/main"
ARCH=x86_64
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/nonux"
mkdir -p "$CACHE"
ROOT="${BOOT_ROOT:-$CACHE/boot-root}"
IMG="$CACHE/boot.img"
TIMEOUT="${BOOT_TIMEOUT:-300}"
WITHOUT_APK="${WITHOUT_APK:-0}"
if [ "$CHECK" = 1 ]; then
    DISKS="${DISKS:-virtio sata ide nvme usb scsi}"
else
    DISKS="${DISKS:-virtio}"
fi
FORBIDDEN='usr sbin lib64 lib32 libexec opt media srv var/run var/lock var/tmp'
APK="$(command -v "${CBUILD_APK_PATH:-apk}")" ||
    fail "apk not found: install the static apk (docs/build-wsl2.md)"
if [ -d "$ROOT" ] && [ -n "$(ls -A "$ROOT")" ] && [ ! -d "$ROOT/lib/apk/db" ]; then
    fail "$ROOT is not empty and is not a test root: choose another BOOT_ROOT"
fi
for d in $DISKS; do
    case "$d" in virtio|sata|ide|nvme|usb|scsi) ;; *)
        fail "unknown disk type $d (virtio sata ide nvme usb scsi)" ;; esac
done
# QEMU's -drive takes a comma-separated list, and $DISK_OPTS is split on
# spaces
case "$IMG" in *[,\ ]*) fail "the cache path must have no spaces or commas: $IMG" ;; esac
WORK="$(mktemp -d "${TMPDIR:-$CACHE}/boot-qemu.XXXXXX")"
QPID=
cleanup() {
    [ -z "$QPID" ] || kill "$QPID" 2>/dev/null || :
    rm -rf "$WORK"
}
trap cleanup EXIT
trap 'exit 1' INT TERM

ls "$REPO/$ARCH"/linux-nonux-[0-9]*.apk >/dev/null 2>&1 ||
    fail "linux-nonux is not in $REPO/$ARCH: build it first (see the top of this script)"

echo "== 1. Root with apk alone: $ROOT"
TOP='base-files base-shells musl chimerautils linux-nonux'
[ "$WITHOUT_APK" = 1 ] || TOP="$TOP apk-tools"
sudo rm -rf "$ROOT"
sudo mkdir -p "$ROOT"
# shellcheck disable=SC2086
sudo "$APK" --root "$ROOT" --initdb --allow-untrusted --no-network \
    --repository "$REPO" --arch "$ARCH" add $TOP >"$WORK/apk.txt" 2>&1 || {
    echo "ERROR: apk could not install the packages:"; cat "$WORK/apk.txt"; exit 1; }
if grep -Ei 'error|warning' "$WORK/apk.txt"; then
    fail "apk reported problems (above)"
fi
for f in $FORBIDDEN; do
    if [ -e "$ROOT/$f" ] || [ -L "$ROOT/$f" ]; then fail "the root has /$f"; fi
done
set -- "$ROOT"/boot/vmlinuz-*
if [ $# != 1 ] || [ ! -f "$1" ]; then
    fail "expected one /boot/vmlinuz-* in the root, found: $*"
fi
KERNEL="$1"
KVER="${KERNEL##*/vmlinuz-}"
[ -f "$ROOT/lib/modules/$KVER/modules.dep" ] ||
    fail "/lib/modules/$KVER/modules.dep missing"
[ -d "$ROOT/dev" ] || fail "/dev missing: the kernel mounts devtmpfs there"
[ -x "$ROOT/bin/sh" ] || fail "/bin/sh missing"
echo "   kernel $KVER; $(ls "$ROOT" | tr '\n' ' ')"
# the kernel must have no module in the way of the root (D-22)
for o in BLK_DEV_INITRD EXT4_FS VIRTIO_BLK SATA_AHCI BLK_DEV_NVME USB_STORAGE \
    USB_XHCI_PCI SCSI_VIRTIO BLK_DEV_SD; do
    grep -qx "CONFIG_$o=y" "$ROOT/boot/config-$KVER" ||
        fail "CONFIG_$o is not built in (/boot/config-$KVER)"
done
grep -qx 'CONFIG_MODPROBE_PATH="/bin/modprobe"' "$ROOT/boot/config-$KVER" ||
    fail "CONFIG_MODPROBE_PATH is not /bin/modprobe"
cp "$KERNEL" "$WORK/vmlinuz"

echo "== 2. Disk image: GPT, one ext4 partition with the root: $IMG"
# 1 MiB of GPT and alignment before the partition, 33 sectors after it
SIZE_MB=$(( $(sudo du -sm "$ROOT" | cut -f1) * 2 + 256 ))
rm -f "$IMG" "$WORK/part.img"
truncate -s "$(( SIZE_MB + 2 ))M" "$IMG"
printf 'label: gpt\nstart=2048, size=%s, type=linux, name=nonux-root\n' \
    "$(( SIZE_MB * 2048 ))" | sfdisk --quiet "$IMG"
PARTUUID="$(sfdisk --part-uuid "$IMG" 1)"
[ -n "$PARTUUID" ] || fail "no PARTUUID for the partition"
truncate -s "${SIZE_MB}M" "$WORK/part.img"
# -d copies the root with its owners and modes; sudo because it belongs to
# root and some files are not readable by others
sudo mkfs.ext4 -q -F -L nonux-root -d "$ROOT" "$WORK/part.img" ||
    fail "mkfs.ext4 -d failed (e2fsprogs 1.43 or newer is needed)"
dd if="$WORK/part.img" of="$IMG" bs=1M seek=1 conv=notrunc,sparse status=none
rm -f "$WORK/part.img"
echo "   ${SIZE_MB} MiB, PARTUUID=$PARTUUID"

ACCEL="-accel tcg"
if [ -w /dev/kvm ]; then ACCEL="-accel kvm -cpu host"; fi
CMDLINE="root=PARTUUID=$PARTUUID rootfstype=ext4 rootwait rw console=ttyS0 init=/bin/sh panic=-1"
# with --check, only warnings and worse on the console: later kernel
# messages would otherwise land in the middle of the shell's answers
# (the root cannot change the log level: dmesg is not in it)
CHECK_CMDLINE="$CMDLINE loglevel=4"

# disk options for QEMU, and the device the root partition gets
disk() {
    f="file=$IMG,format=raw,if=none,id=d0"
    case "$1" in
        virtio) DEV=/dev/vda1; set -- -drive "$f" -device virtio-blk-pci,drive=d0 ;;
        sata) DEV=/dev/sda1; set -- -drive "$f" -device ahci,id=ahci \
            -device ide-hd,drive=d0,bus=ahci.0 ;;
        ide) DEV=/dev/sda1; set -- -drive "$f" -device ide-hd,drive=d0,bus=ide.0 ;;
        nvme) DEV=/dev/nvme0n1p1; set -- -drive "$f" -device nvme,drive=d0,serial=nonux ;;
        usb) DEV=/dev/sda1; set -- -drive "$f" -device qemu-xhci \
            -device usb-storage,drive=d0 ;;
        scsi) DEV=/dev/sda1; set -- -drive "$f" -device virtio-scsi-pci \
            -device scsi-hd,drive=d0 ;;
        *) fail "unknown disk type $1" ;;
    esac
    DISK_OPTS="$*"
}

if [ "$CHECK" = 0 ]; then
    disk "${DISKS%% *}"
    echo "== 3. Boot ($DISKS disk, root $DEV): you get /bin/sh as init."
    echo "   Leave with 'exit' (the kernel then stops and QEMU quits) or Ctrl-a x."
    # shellcheck disable=SC2086
    qemu-system-x86_64 $ACCEL -m 1024 -smp 2 -nographic -no-reboot \
        -kernel "$WORK/vmlinuz" -append "$CMDLINE" $DISK_OPTS
fi

# Waits until the boot log has the text $1; with $2, types it into the
# shell every 5 seconds meanwhile (the first lines can be lost while the
# console starts up).
wait_for() {
    n=0
    while ! grep -qF -- "$1" "$WORK/out"; do
        kill -0 "$QPID" 2>/dev/null || { cat "$WORK/out"; fail "QEMU stopped before: $1"; }
        [ "$n" -lt "$TIMEOUT" ] || { cat "$WORK/out"; fail "timed out waiting for: $1"; }
        if [ -n "${2:-}" ] && [ $((n % 5)) = 0 ]; then printf '%s\n' "$2" >&3; fi
        sleep 1; n=$((n + 1))
    done
}

step=3
for d in $DISKS; do
    disk "$d"
    echo "== $step. Boot from a $d disk (root $DEV, $ACCEL)"
    step=$((step + 1))
    rm -f "$WORK/in"; mkfifo "$WORK/in"
    : > "$WORK/out"
    # shellcheck disable=SC2086
    qemu-system-x86_64 $ACCEL -m 1024 -smp 2 -display none -monitor none \
        -serial stdio -no-reboot -kernel "$WORK/vmlinuz" -append "$CHECK_CMDLINE" \
        $DISK_OPTS < "$WORK/in" > "$WORK/out" 2>&1 &
    QPID=$!
    exec 3> "$WORK/in"
    # The console echoes what is typed, so the texts waited for are
    # computed by the shell (42, END2): the echo of the command has
    # $((6 * 7)) and $((1 + 1)) instead. Typed-ahead input can put the
    # answer after a prompt, so it is looked for anywhere in a line.
    # shellcheck disable=SC2016
    wait_for "NONUX-SHELL-42" 'echo NONUX-SHELL-$((6 * 7))'
    # one line: the shell may read it before all of it has arrived; sync,
    # because the kernel stops without unmounting after exit
    printf '%s\n' "echo R:pid=\$\$ kver=\$(uname -r) usr=\$(test -e /usr && echo yes || echo no) root=\$(test -b $DEV && echo $DEV || echo none) mods=\$(test -f /lib/modules/\$(uname -r)/modules.dep && echo yes || echo no) rw=\$(echo w > /nonux-rw-test && cat /nonux-rw-test && rm /nonux-rw-test && sync) END\$((1 + 1))" >&3
    wait_for "END2"
    res="$(tr -d '\r' < "$WORK/out" | sed -n 's/.*R:\(pid=.*END2\).*/\1/p' | tail -1)"
    echo "   $res"
    printf 'exit\n' >&3
    exec 3>&-
    n=0
    while kill -0 "$QPID" 2>/dev/null; do
        [ "$n" -lt "$TIMEOUT" ] || fail "QEMU did not quit after exit"
        sleep 1; n=$((n + 1))
    done
    wait "$QPID" || :
    QPID=
    [ "$res" = "pid=1 kver=$KVER usr=no root=$DEV mods=yes rw=w END2" ] ||
        { cat "$WORK/out"; fail "unexpected answer from the shell: $res"; }
    grep -q "Kernel panic - not syncing: Attempted to kill init" "$WORK/out" ||
        echo "   NOTE: QEMU quit without the expected panic after exit"
done

echo "== All good: the kernel mounted the root by itself and /bin/sh ran as init"
echo "   from: $DISKS. The disk image stays in $IMG; boot it by hand with"
echo "   image/boot-qemu.sh (without --check)."
