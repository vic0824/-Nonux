#!/bin/sh
# Boot of a Nonux root in QEMU, with no initramfs, to a login prompt (Nonux
# phase 2 steps 2 and 3, docs/phase-2-boot.md and docs/phase-2-services.md):
# the basic root of docs/phase-2-root.md, the linux-nonux kernel and Nonux's
# boot services (nonux-services, with dinit), installed with apk alone into
# an empty root, put on a disk image with one plain ext4 partition, and
# booted with the kernel starting dinit by itself.
#
# Run it as a normal user, after the builds listed at the top of
# image/check-root.sh and, in the cports directory, of the packages listed
# in docs/phase-2-services.md (linux-nonux and nonux-services among them):
#   CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/<name>
#
# Usage: image/boot-qemu.sh [--check] [CPORTS_DIR]
#   (default CPORTS_DIR: the cports submodule next to this directory)
#   Without --check you get the login prompt on the serial console, in this
#   terminal: log in as root with the password $ROOT_PASSWORD (default
#   "nonux"); `poweroff` (or Ctrl-a x) leaves QEMU.
#   With --check the script logs in by itself, checks the running system
#   and powers it off, once for each disk type in $DISKS; after each boot
#   it checks that the root filesystem was left clean.
#
# Environment:
#   DISKS          disk types to try: virtio sata ide nvme usb scsi (default
#                  with --check: all of them; without --check only the first
#                  one is booted, by default virtio)
#   BOOT_ROOT      the root to build, by default ~/.cache/nonux/boot-root;
#                  deleted and recreated, so it must be empty or an earlier one
#   BOOT_TIMEOUT   seconds to wait for each step of a boot (default 300)
#   ROOT_PASSWORD  root's password in the image (default nonux)
#   INIT=/bin/sh   boot with init=/bin/sh, as in step 2, without --check
#   WITHOUT_APK=1  leave out apk-tools, as in check-root.sh
# sudo is used to install into the root with apk, to set root's password
# with chpasswd inside the root, and to read the root (it belongs to root)
# when the disk image is made.
set -eu

fail() { echo "ERROR: $*"; exit 1; }

# sfdisk and mkfs.ext4 are in /usr/sbin on Debian, outside a user's PATH
PATH="$PATH:/sbin:/usr/sbin"
CHECK=0
if [ "${1:-}" = --check ]; then CHECK=1; shift; fi
for t in qemu-system-x86_64 sfdisk mkfs.ext4 dumpe2fs truncate dd sudo chroot; do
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
ROOT_PASSWORD="${ROOT_PASSWORD:-nonux}"
INIT="${INIT:-}"
case "$ROOT_PASSWORD" in ''|*[!A-Za-z0-9._-]*)
    fail "ROOT_PASSWORD: letters, digits, '.', '_' and '-' only" ;; esac
case "$INIT" in ''|/bin/sh) ;; *) fail "INIT: only /bin/sh is supported" ;; esac
[ -z "$INIT" ] || [ "$CHECK" = 0 ] || fail "INIT=/bin/sh is for boots by hand, without --check"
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
TOP='base-files base-shells musl chimerautils linux-nonux nonux-services'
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
# the kernel runs /bin/init by itself: dinit (D-31)
[ "$(readlink "$ROOT/bin/init")" = dinit ] && [ -x "$ROOT/bin/dinit" ] ||
    fail "/bin/init is not a link to dinit"
for f in etc/dinit.d/boot etc/dinit.d/boot.d/getty-tty1 etc/dinit/environment \
    lib/dinit-chimera/mnt bin/agetty bin/login bin/umount; do
    [ -e "$ROOT/$f" ] || fail "/$f missing"
done
# no PAM (D-30): no PAM package, files, modules or helpers
for p in linux-pam linux-pam-libs linux-pam-base; do
    if sudo "$APK" --root "$ROOT" info -e "$p" >/dev/null 2>&1; then
        fail "$p is installed, but Nonux has no PAM"
    fi
done
for f in etc/pam.d etc/security lib/security share/pam bin/unix_chkpwd; do
    if [ -e "$ROOT/$f" ] || [ -L "$ROOT/$f" ]; then
        fail "the root has /$f, but Nonux has no PAM"
    fi
done
for f in "$ROOT"/lib/libpam*; do
    if [ -e "$f" ] || [ -L "$f" ]; then fail "the root has $f, but Nonux has no PAM"; fi
done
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

# What the installer or the administrator would do, written down here: a
# login prompt on the serial console too (QEMU's console), and a password
# for root, set by the root's own chpasswd (shadow without PAM, D-30).
echo "== 1b. Configuration: getty on ttyS0, root's password"
sudo ln -sfn ../getty-ttyS0 "$ROOT/etc/dinit.d/boot.d/getty-ttyS0"
# no -c: chpasswd must take the method from ENCRYPT_METHOD in
# /etc/login.defs; without it shadow falls back to DES ('$6$' is SHA-512)
printf 'root:%s\n' "$ROOT_PASSWORD" | sudo chroot "$ROOT" /bin/chpasswd ||
    fail "chpasswd in the root failed"
sudo grep -q '^root:\$6\$' "$ROOT/etc/shadow" ||
    fail "root's password is not hashed with SHA-512 (ENCRYPT_METHOD in /etc/login.defs)"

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
# ro: the root is made writable by the root-rw service, as on a real boot;
# no init=, the kernel finds /bin/init (dinit) by itself
CMDLINE="root=PARTUUID=$PARTUUID rootfstype=ext4 rootwait ro console=ttyS0 panic=-1"
# with --check, only warnings and worse on the console: later kernel
# messages would otherwise land in the middle of the shell's answers
CHECK_CMDLINE="$CMDLINE loglevel=4"
if [ -n "$INIT" ]; then CMDLINE="$CMDLINE rw init=$INIT"; fi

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
    if [ -n "$INIT" ]; then
        echo "== 3. Boot ($DISKS disk, root $DEV): you get $INIT as init."
        echo "   Leave with 'exit' (the kernel then stops and QEMU quits) or Ctrl-a x."
    else
        echo "== 3. Boot ($DISKS disk, root $DEV) to the login prompt."
        echo "   Log in as root, password $ROOT_PASSWORD; leave with 'poweroff' or Ctrl-a x."
    fi
    # shellcheck disable=SC2086
    qemu-system-x86_64 $ACCEL -m 1024 -smp 2 -nographic -no-reboot \
        -kernel "$WORK/vmlinuz" -append "$CMDLINE" $DISK_OPTS
    exit 0
fi

# Types $1 into the console; a QEMU that stopped would otherwise kill the
# script silently with SIGPIPE
send() {
    kill -0 "$QPID" 2>/dev/null || { cat "$WORK/out"; fail "QEMU stopped before: $1"; }
    printf '%s\n' "$1" >&3
}

# Whether the root filesystem of the image was unmounted: with a journal,
# ext4 says "clean" even while mounted; needs_recovery is the real sign
root_unmounted() {
    # a copy of the partition: dumpe2fs's "image?offset=" syntax worked
    # with e2fsprogs 1.47.0 but not on GitHub's runners
    dd if="$IMG" of="$WORK/part.img" bs=1M skip=1 conv=sparse status=none ||
        fail "could not copy the root partition out of $IMG"
    fs="$(dumpe2fs -h "$WORK/part.img" 2>"$WORK/dumpe2fs.err")" || {
        cat "$WORK/dumpe2fs.err" >&2
        fail "dumpe2fs could not read the root partition of $IMG"
    }
    rm -f "$WORK/part.img"
    printf '%s\n' "$fs" | grep -q '^Filesystem state: *clean$' || return 1
    ! printf '%s\n' "$fs" | grep '^Filesystem features:' | grep -qw needs_recovery
}

# Starts QEMU in the background on the disk of disk(), its console in
# $WORK/out, its input from file descriptor 3
start_qemu() {
    rm -f "$WORK/in"; mkfifo "$WORK/in"
    : > "$WORK/out"
    # shellcheck disable=SC2086
    qemu-system-x86_64 $ACCEL -m 1024 -smp 2 -display none -monitor none \
        -serial stdio -no-reboot -kernel "$WORK/vmlinuz" -append "$CHECK_CMDLINE" \
        $DISK_OPTS < "$WORK/in" > "$WORK/out" 2>&1 &
    QPID=$!
    exec 3> "$WORK/in"
}

# Logs in as root on the serial console and waits for the shell
login_root() {
    wait_for "login:"
    send root
    wait_for "Password:"
    send "$ROOT_PASSWORD"
    # shellcheck disable=SC2016
    wait_for "NONUX-SHELL-42" 'echo NONUX-SHELL-$((6 * 7))'
}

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
first=1
for d in $DISKS; do
    disk "$d"
    echo "== $step. Boot from a $d disk (root $DEV, $ACCEL)"
    step=$((step + 1))
    start_qemu
    # The console echoes what is typed, so the texts waited for are
    # computed by the shell (42, END2): the echo of the command has
    # $((6 * 7)) and $((1 + 1)) instead. Typed-ahead input can put the
    # answer after a prompt, so it is looked for anywhere in a line.
    login_root
    # one line: the shell may read it before all of it has arrived
    # PID 1's program: its comm is "init", the name the kernel ran
    send "echo R:init=\$(readlink /proc/1/exe) kver=\$(uname -r) usr=\$(test -e /usr && echo yes || echo no) root=\$(test -b $DEV && echo $DEV || echo none) mods=\$(test -f /lib/modules/\$(uname -r)/modules.dep && echo yes || echo no) rw=\$(echo w > /nonux-rw-test && cat /nonux-rw-test && rm /nonux-rw-test) run=\$(grep -c '^tmpfs /run tmpfs' /proc/mounts) host=\$(hostname) poweroff=\$(cat /proc/sys/kernel/poweroff_cmd) wtmp=\$(test -f /var/log/wtmp && echo yes || echo no) system=\$(dinitctl is-started system >/dev/null && echo started || echo no) user=\$(id -un) END\$((1 + 1))"
    wait_for "END2"
    res="$(tr -d '\r' < "$WORK/out" | sed -n 's/.*R:\(init=.*END2\).*/\1/p' | tail -1)"
    echo "   $res"
    send poweroff
    n=0
    while kill -0 "$QPID" 2>/dev/null; do
        [ "$n" -lt "$TIMEOUT" ] || { cat "$WORK/out"; fail "QEMU did not quit after poweroff"; }
        sleep 1; n=$((n + 1))
    done
    exec 3>&-
    wait "$QPID" || :
    QPID=
    want="init=/bin/dinit kver=$KVER usr=no root=$DEV mods=yes rw=w run=1 host=nonux"
    want="$want poweroff=/bin/poweroff wtmp=yes system=started user=root END2"
    [ "$res" = "$want" ] ||
        { cat "$WORK/out"; fail "unexpected answer from the shell: $res (expected: $want)"; }
    # dinit stops the services and runs umount -a -r: the root must have
    # been left clean, with no journal to replay at the next boot
    if grep -q "Kernel panic" "$WORK/out"; then
        cat "$WORK/out"; fail "kernel panic during the boot or the power off"
    fi
    root_unmounted || { cat "$WORK/out"; fail "the root was not unmounted cleanly: its journal needs recovery"; }
    echo "   powered off; root filesystem clean"
    if [ "$first" = 1 ]; then
        # the check above must be able to fail: once, stop QEMU without a
        # power off while root is logged in, and expect a dirty root
        first=0
        echo "   control: QEMU stopped while the system runs"
        start_qemu
        login_root
        kill "$QPID" 2>/dev/null || :; wait "$QPID" || :
        exec 3>&-
        QPID=
        if root_unmounted; then
            fail "the root looks unmounted after QEMU was killed: the clean check proves nothing"
        fi
        echo "   the root needs recovery, as it should (replayed at the next boot)"
    fi
done

echo "== All good: the kernel mounted the root and started dinit by itself, our"
echo "   services brought the system up to a login prompt, root logged in and the"
echo "   power off left the root clean, from: $DISKS. The disk image stays in"
echo "   $IMG; boot it by hand with image/boot-qemu.sh (without --check)."
