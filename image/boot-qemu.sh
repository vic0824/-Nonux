#!/bin/sh
# Boot of a Nonux root in QEMU, with no initramfs, to a login prompt (Nonux
# phase 2 steps 2 and 3, docs/phase-2-boot.md and docs/phase-2-services.md):
# the basic root of docs/phase-2-root.md, the linux-nonux kernel and Nonux's
# boot services (nonux-services, with dinit), installed with apk alone into
# an empty root, put on a disk image with a plain ext4 root partition, an
# ext4 partition for /home and a swap partition, all three in /etc/fstab,
# and two partitions for a RAID 1 array, and booted with the kernel starting
# dinit by itself; udev runs at boot.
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
#   it checks that the root and /home filesystems were left clean. On the
#   first disk type it also checks that fsck repairs /home at boot, and
#   that the boot stops at the recovery prompt when fsck cannot; it makes a
#   RAID 1 array with ext4 on it, mounted on /mnt, from the running system
#   (no LVM: an optional package, D-36), and checks that later boots
#   assemble, check and mount it, also with one of the two RAID disks wiped
#   (the array runs degraded).
#   Every boot that --check powers off is traced from before init to the
#   end, and so is one more with a list of everyday commands: a lookup of
#   /usr or another forbidden path that is not in image/trace/allow.toml
#   is an error (D-23, docs/phase-3-tracer.md).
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
#   TRACE=1        trace a boot without --check too; in it,
#                  `sh /root/nonux-trace usr sbin ...` prints the lookups
#   WITHOUT_APK=1  leave out apk-tools, as in check-root.sh
#   PUBLISHED      install the published packages (D-41,
#                  docs/phase-3-repository.md) instead of those built in
#                  cports, which then need not exist: "latest", or the tag of
#                  a release (packages-...). apk downloads them and checks
#                  their signatures with the public key in base-files
# sudo is used to install into the root with apk, to set root's password
# with chpasswd inside the root, and to read the root (it belongs to root)
# when the disk image is made.
set -eu

fail() { echo "ERROR: $*"; exit 1; }

# sfdisk and mkfs.ext4 are in /usr/sbin on Debian, outside a user's PATH
PATH="$PATH:/sbin:/usr/sbin"
CHECK=0
if [ "${1:-}" = --check ]; then CHECK=1; shift; fi
for t in qemu-system-x86_64 sfdisk mkfs.ext4 dumpe2fs tune2fs debugfs mkswap \
    truncate dd sudo chroot python3; do
    command -v "$t" >/dev/null ||
        fail "$t is needed (qemu-system-x86, fdisk, e2fsprogs, util-linux, coreutils, sudo, python3)"
done

TRACE_DIR="$(cd "$(dirname "$0")/trace" && pwd)"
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

KEYS="$CPORTS/main/base-files/files-nonux/keys"
RELEASES=https://github.com/vic0824/-Nonux/releases
case "${PUBLISHED:-}" in
    '')
        ls "$REPO/$ARCH"/linux-nonux-[0-9]*.apk >/dev/null 2>&1 ||
            fail "linux-nonux is not in $REPO/$ARCH: build it first (see the top of this script)"
        set -- --allow-untrusted --no-network --repository "$REPO" ;;
    latest|packages-*)
        [ -f "$KEYS/nonux-packages.rsa.pub" ] || fail "no public key in $KEYS"
        url="$RELEASES/download/$PUBLISHED"
        [ "$PUBLISHED" != latest ] || url="$RELEASES/latest/download"
        # no --allow-untrusted: a package not signed with our key is an error
        set -- --keys-dir "$KEYS" --no-cache --repository "$url/Packages.adb" ;;
    *) fail "PUBLISHED: latest, or the tag of a release (packages-...)" ;;
esac

echo "== 1. Root with apk alone: $ROOT"
TOP='base-files base-shells musl chimerautils linux-nonux nonux-services'
[ "$WITHOUT_APK" = 1 ] || TOP="$TOP apk-tools"
sudo rm -rf "$ROOT"
sudo mkdir -p "$ROOT"
# shellcheck disable=SC2086
sudo "$APK" --root "$ROOT" --initdb "$@" --arch "$ARCH" add $TOP >"$WORK/apk.txt" 2>&1 || {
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
# modules-early loads this list (/dev/fuse, /dev/net/tun, /dev/loop-control);
# without it the helper does nothing and says nothing
for m in fuse tun loop; do
    grep -q "^$m " "$ROOT/lib/modules/$KVER/modules.devname" 2>/dev/null ||
        fail "$m is not in /lib/modules/$KVER/modules.devname"
done
[ -d "$ROOT/dev" ] || fail "/dev missing: the kernel mounts devtmpfs there"
[ -x "$ROOT/bin/sh" ] || fail "/bin/sh missing"
# the kernel runs /bin/init by itself: dinit (D-31)
[ "$(readlink "$ROOT/bin/init")" = dinit ] && [ -x "$ROOT/bin/dinit" ] ||
    fail "/bin/init is not a link to dinit"
for f in etc/dinit.d/boot etc/dinit.d/boot.d/getty-tty1 etc/dinit/environment \
    lib/dinit-chimera/mnt lib/dinit-chimera/swap lib/dinit-chimera/kmod \
    lib/dinit-chimera/seedrng lib/dinit-chimera/hwclock lib/dinit-chimera/swclock \
    lib/dinit-chimera/lo \
    lib/nonux-services/fsck \
    bin/agetty bin/login bin/umount bin/fsck bin/fsck.ext4 bin/e2fsck \
    bin/modprobe \
    lib/udev/udevd bin/udevadm etc/udev/rules.d/60-persistent-storage.rules \
    etc/udev/hwdb.bin bin/mdadm etc/udev/rules.d/64-md-raid-assembly.rules \
    etc/dinit.d/storage.d/.keep; do
    [ -e "$ROOT/$f" ] || fail "/$f missing"
    # an absolute link would be followed on this machine, not in the root
    t=$(readlink "$ROOT/$f" || :)
    case $t in /*) [ -e "$ROOT$t" ] || fail "/$f points to $t, missing in the root" ;; esac
done
# The system names itself Nonux, in one real file only in /etc (no /lib
# copy behind a link, as for D-18 and H-8)
[ -f "$ROOT/etc/os-release" ] && [ ! -L "$ROOT/etc/os-release" ] ||
    fail "/etc/os-release missing or a link"
grep -qx 'ID="nonux"' "$ROOT/etc/os-release" ||
    fail "/etc/os-release does not say ID=\"nonux\""
for f in lib/os-release lib/chimera-release; do
    [ ! -e "$ROOT/$f" ] && [ ! -L "$ROOT/$f" ] || fail "/$f exists: os-release belongs only in /etc"
done
# LVM is an optional package, not part of the base image (D-36): neither
# its packages nor its files
for p in lvm2 lvm2-dm lvm2-dinit libaio; do
    if sudo "$APK" --root "$ROOT" info -e "$p" >/dev/null 2>&1; then
        fail "$p is installed, but LVM is not in the base image (D-36)"
    fi
done
for f in bin/lvm bin/vgchange bin/dmsetup etc/dinit.d/lvm etc/lvm; do
    if [ -e "$ROOT/$f" ] || [ -L "$ROOT/$f" ]; then fail "the root has /$f: LVM is not in the base image (D-36)"; fi
done
# udev's rules and hwdb sources are package defaults in /etc/udev (D-35)
for f in lib/udev/rules.d lib/udev/hwdb.d; do
    if [ -e "$ROOT/$f" ] || [ -L "$ROOT/$f" ]; then fail "the root has /$f (D-35)"; fi
done
# of LLVM only the C++ runtime, from nonux-libcxx (D-40)
if grep -Eq 'Installing (llvm|clang|lld)' "$WORK/apk.txt"; then
    fail "the root contains LLVM packages (see image/check-root.sh)"
fi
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
    USB_XHCI_PCI SCSI_VIRTIO BLK_DEV_SD BLK_DEV_DM; do
    grep -qx "CONFIG_$o=y" "$ROOT/boot/config-$KVER" ||
        fail "CONFIG_$o is not built in (/boot/config-$KVER)"
done
grep -qx 'CONFIG_MODPROBE_PATH="/bin/modprobe"' "$ROOT/boot/config-$KVER" ||
    fail "CONFIG_MODPROBE_PATH is not /bin/modprobe"
cp "$KERNEL" "$WORK/vmlinuz"

# What the installer or the administrator would do, written down here: a
# login prompt on the serial console too (QEMU's console), and a password
# for root, set by the root's own chpasswd (shadow without PAM, D-30).
echo "== 1b. Configuration: getty on ttyS0, root's password, a module to load"
sudo ln -sfn ../getty-ttyS0 "$ROOT/etc/dinit.d/boot.d/getty-ttyS0"
# no -c: chpasswd must take the method from ENCRYPT_METHOD in
# /etc/login.defs; without it shadow falls back to DES ('$6$' is SHA-512)
printf 'root:%s\n' "$ROOT_PASSWORD" | sudo chroot "$ROOT" /bin/chpasswd ||
    fail "chpasswd in the root failed"
sudo grep -q '^root:\$6\$' "$ROOT/etc/shadow" ||
    fail "root's password is not hashed with SHA-512 (ENCRYPT_METHOD in /etc/login.defs)"
# no account without a password: an empty field in /etc/shadow, or in
# /etc/passwd in place of the x, lets anyone log in with no password
empty=$(sudo awk -F: '$2 == "" { printf "%s ", $1 }' "$ROOT/etc/passwd" "$ROOT/etc/shadow")
[ -z "$empty" ] || fail "accounts with an empty password in the root: $empty"
# a module named in /etc/modules-load.d, which nothing else loads (nlmon,
# the netlink monitor): the modules service must load it at boot
sudo mkdir -p "$ROOT/etc/modules-load.d"
# no image ships a machine-id, nor a link for one: copies of it would
# share one (D-37)
! { [ -e "$ROOT/etc/machine-id" ] || [ -L "$ROOT/etc/machine-id" ]; } || fail "the root has /etc/machine-id: no package may ship it (D-37)"
echo nlmon | sudo tee "$ROOT/etc/modules-load.d/nonux-check.conf" >/dev/null
# a seed saved by an earlier boot: the rng service must feed it to the
# kernel at the first boot. The checked boots and the RAID setup boot then
# remove the seed saved at start-up, so the boot after one of them is fed
# only by the save at shutdown: the first storage boot proves it on every
# run, also with DISKS=virtio alone
sudo install -d -m 700 "$ROOT/var/lib/seedrng"
sudo dd if=/dev/urandom of="$ROOT/var/lib/seedrng/seed.no-credit" bs=32 count=1 status=none
sudo chmod 400 "$ROOT/var/lib/seedrng/seed.no-credit"
# the two scripts of the forbidden-path tracer
for f in trace smoke; do
    sudo install -m 600 "$TRACE_DIR/guest-$f.sh" "$ROOT/root/nonux-$f"
done

echo "== 2. Disk image: GPT with the root, /home and swap: $IMG"
# 1 MiB of GPT and alignment before the partitions, 33 sectors after them
SIZE_MB=$(( $(sudo du -sm "$ROOT" | cut -f1) * 2 + 256 ))
HOME_MB=64
SWAP_MB=64
RAID_MB=32
rm -f "$IMG" "$WORK/part.img"
truncate -s "$(( SIZE_MB + HOME_MB + SWAP_MB + 2 * RAID_MB + 2 ))M" "$IMG"
# two empty partitions for the RAID 1 array (Linux RAID type)
RAID_TYPE=A19D880F-05FC-4D3B-A006-743F0F84911E
{
    printf 'label: gpt\n'
    printf 'size=%s, type=linux, name=nonux-root\n' "$(( SIZE_MB * 2048 ))"
    printf 'size=%s, type=linux, name=nonux-home\n' "$(( HOME_MB * 2048 ))"
    printf 'size=%s, type=swap, name=nonux-swap\n' "$(( SWAP_MB * 2048 ))"
    printf 'size=%s, type=%s, name=nonux-raid-a\n' "$(( RAID_MB * 2048 ))" "$RAID_TYPE"
    printf 'size=%s, type=%s, name=nonux-raid-b\n' "$(( RAID_MB * 2048 ))" "$RAID_TYPE"
} | sfdisk --quiet "$IMG"
PARTUUID="$(sfdisk --part-uuid "$IMG" 1)"
HOME_PARTUUID="$(sfdisk --part-uuid "$IMG" 2)"
SWAP_PARTUUID="$(sfdisk --part-uuid "$IMG" 3)"
[ -n "$PARTUUID" ] && [ -n "$HOME_PARTUUID" ] && [ -n "$SWAP_PARTUUID" ] ||
    fail "no PARTUUID for the partitions"
# sfdisk prints them in upper case; blkid (fsck, mount) and udev's links
# in /dev/disk/by-partuuid have them in lower case, and libblkid compares
# them as they are
lc() { printf '%s' "$1" | tr 'A-F' 'a-f'; }
PARTUUID_LC="$(lc "$PARTUUID")"
# What the installer would write: the root checked first (pass 1), /home
# after it (pass 2), and the swap partition
printf '%s\n' "# written by image/boot-qemu.sh" \
    "PARTUUID=$PARTUUID_LC / ext4 defaults 0 1" \
    "PARTUUID=$(lc "$HOME_PARTUUID") /home ext4 defaults 0 2" \
    "PARTUUID=$(lc "$SWAP_PARTUUID") none swap sw 0 0" |
    sudo tee "$ROOT/etc/fstab" >/dev/null
[ -d "$ROOT/home" ] || fail "/home missing (base-files)"
truncate -s "${SIZE_MB}M" "$WORK/part.img"
# -d copies the root with its owners and modes; sudo because it belongs to
# root and some files are not readable by others
sudo mkfs.ext4 -q -F -L nonux-root -d "$ROOT" "$WORK/part.img" ||
    fail "mkfs.ext4 -d failed (e2fsprogs 1.43 or newer is needed)"
dd if="$WORK/part.img" of="$IMG" bs=1M seek=1 conv=notrunc,sparse status=none
rm -f "$WORK/part.img"
truncate -s "${HOME_MB}M" "$WORK/part.img"
mkfs.ext4 -q -F -L nonux-home "$WORK/part.img" || fail "mkfs.ext4 for /home failed"
dd if="$WORK/part.img" of="$IMG" bs=1M seek=$(( 1 + SIZE_MB )) conv=notrunc,sparse status=none
rm -f "$WORK/part.img"
# written out, not sparse, and private: mkswap warns about holes and
# about a mode readable by others
dd if=/dev/zero of="$WORK/part.img" bs=1M count="$SWAP_MB" status=none
chmod 600 "$WORK/part.img"
mkswap -L nonux-swap "$WORK/part.img" >/dev/null || fail "mkswap failed"
dd if="$WORK/part.img" of="$IMG" bs=1M seek=$(( 1 + SIZE_MB + HOME_MB )) conv=notrunc status=none
rm -f "$WORK/part.img"
echo "   root ${SIZE_MB} MiB, PARTUUID=$PARTUUID; /home ${HOME_MB} MiB; swap ${SWAP_MB} MiB;"
echo "   two ${RAID_MB} MiB partitions for RAID 1"

ACCEL="-accel tcg"
if [ -w /dev/kvm ]; then ACCEL="-accel kvm -cpu host"; fi
# ro: the root is made writable by the root-rw service, as on a real boot;
# no init=, the kernel finds /bin/init (dinit) by itself
CMDLINE="root=PARTUUID=$PARTUUID rootfstype=ext4 rootwait ro console=ttyS0 panic=-1"
# with --check, only warnings and worse on the console: later kernel
# messages would otherwise land in the middle of the shell's answers
CHECK_CMDLINE="$CMDLINE loglevel=4"
# The forbidden-path tracer (docs/phase-3-tracer.md): a probe on each of the
# kernel's two functions that look a name up in a directory, set before init
# starts. "name" is the rest of the path from that name on. trace_event=
# names no event: it makes the kernel give the buffer its full size. tp_printk
# lets guest-trace.sh send the events to the console later. In these options
# commas stand for spaces, and $comm is the kernel's.
# shellcheck disable=SC2016
ARGS='name=name->name:string,parent=parent->d_name.name:string,up=parent->d_parent->d_name.name:string,dev=parent->d_sb->s_id:string,comm=$comm:string'
TRACE_CMDLINE="trace_buf_size=32M trace_event=kprobes: tp_printk tp_printk_stop_on_boot kprobe_event=p:lk_rcu,__d_lookup_rcu,$ARGS;p:lk,__d_lookup,$ARGS"
CHECK_CMDLINE="$CHECK_CMDLINE $TRACE_CMDLINE"
[ "${TRACE:-0}" != 1 ] || CMDLINE="$CMDLINE $TRACE_CMDLINE"
mkdir "$WORK/traces"
# the RTC of the next start_qemu (empty: the host's time); and the time
# before any boot of this run, which the clock check compares with
QEMU_RTC=
RUN_START=$(date +%s)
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

# Copies partition $1 of the image (1 root, 2 /home) to $WORK/part.img
# and back: dumpe2fs's "image?offset=" syntax worked with e2fsprogs 1.47.0
# but not on GitHub's runners
part_offset() {
    case "$1" in
        1) OFF=1; LEN=$SIZE_MB ;;
        2) OFF=$(( 1 + SIZE_MB )); LEN=$HOME_MB ;;
        5) OFF=$(( 1 + SIZE_MB + HOME_MB + SWAP_MB + RAID_MB )); LEN=$RAID_MB ;;
        *) fail "no partition $1" ;;
    esac
}
part_out() {
    part_offset "$1"
    dd if="$IMG" of="$WORK/part.img" bs=1M skip="$OFF" count="$LEN" conv=sparse status=none ||
        fail "could not copy partition $1 out of $IMG"
}
part_in() {
    part_offset "$1"
    # not sparse: zeros in the copy must overwrite what the image had
    dd if="$WORK/part.img" of="$IMG" bs=1M seek="$OFF" conv=notrunc status=none ||
        fail "could not copy partition $1 back into $IMG"
    rm -f "$WORK/part.img"
}

# Whether filesystem $1 (1 root, 2 /home) of the image was unmounted
# cleanly and has no errors recorded: with a journal, ext4 says "clean"
# even while mounted; needs_recovery is the real sign
fs_unmounted() {
    part_out "$1"
    fs="$(dumpe2fs -h "$WORK/part.img" 2>"$WORK/dumpe2fs.err")" || {
        cat "$WORK/dumpe2fs.err" >&2
        fail "dumpe2fs could not read partition $1 of $IMG"
    }
    rm -f "$WORK/part.img"
    printf '%s\n' "$fs" | grep -q '^Filesystem state: *clean$' || return 1
    ! printf '%s\n' "$fs" | grep '^Filesystem features:' | grep -qw needs_recovery
}

# Damages the /home filesystem of the image so that the next fsck at boot
# finds it: "repairable", a wrong free inode count that fsck -a corrects
# (exit status 1); "fatal", a root directory that is not a directory, which
# fsck -a must not touch (exit status 4). The error flag forces the check.
damage_home() {
    part_out 2
    # the error flag first: tune2fs replays a journal left by a killed
    # boot, which could otherwise undo the damage
    tune2fs -E force_fsck "$WORK/part.img" >/dev/null || fail "tune2fs -E force_fsck failed"
    case "$1" in
        repairable) debugfs -w -R "ssv free_inodes_count 5" "$WORK/part.img" ;;
        fatal) debugfs -w -R "clri <2>" "$WORK/part.img" ;;
    esac >/dev/null 2>&1 || fail "debugfs could not damage /home"
    part_in 2
}

# Starts QEMU in the background on the disk of disk(), its console in
# $WORK/out, its input from file descriptor 3
start_qemu() {
    rm -f "$WORK/in"; mkfifo "$WORK/in"
    : > "$WORK/out"
    # shellcheck disable=SC2086
    qemu-system-x86_64 $ACCEL -m 1024 -smp 2 -display none -monitor none \
        -serial stdio -no-reboot -kernel "$WORK/vmlinuz" -append "$CHECK_CMDLINE" \
        $DISK_OPTS $QEMU_RTC < "$WORK/in" > "$WORK/out" 2>&1 &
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

# Powers the system off from the shell and waits for QEMU to quit; the
# tracer reports first, and goes on to the console. The log is kept for
# path_trace.py
boots=0
power_off() {
    send "sh /root/nonux-trace $FORBIDDEN"
    wait_for "TRACE-END-42"
    send poweroff
    n=0
    while kill -0 "$QPID" 2>/dev/null; do
        [ "$n" -lt "$TIMEOUT" ] || { cat "$WORK/out"; fail "QEMU did not quit after poweroff"; }
        sleep 1; n=$((n + 1))
    done
    exec 3>&-
    wait "$QPID" || :
    QPID=
    if grep -q "Kernel panic" "$WORK/out"; then
        cat "$WORK/out"; fail "kernel panic during the boot or the power off"
    fi
    boots=$((boots + 1))
    cp "$WORK/out" "$WORK/traces/boot-$boots-$d"
}

# The RAID array and the filesystem on it, as the running system sees them
STORAGE_CMD="echo S:md=\$(grep -Ec '^md[0-9]* : active (\\(auto-read-only\\) )?raid1' /proc/mdstat) disks=\$(grep -o '\[[U_]*\]' /proc/mdstat | head -1) mnt=\$(grep -c ' /mnt ext4 rw' /proc/mounts) data=\$(cat /mnt/witness) mdraid=\$(dinitctl is-started mdraid >/dev/null && echo started || echo no) seeded=\$(dinitctl catlog rng | grep -c '^Seeding ') END\$((1 + 1)); rm -f /var/lib/seedrng/seed.credit /var/lib/seedrng/seed.no-credit"

# Boots, logs in, prints the state of the storage and powers off
storage_boot() {
    start_qemu
    login_root
    send "$STORAGE_CMD"
    wait_for "END2"
    res="$(tr -d '\r' < "$WORK/out" | sed -n 's/.*S:\(md=.*END2\).*/\1/p' | tail -1)"
    echo "   $res"
    power_off
    grep -qF "nonux-data: clean," "$WORK/out" ||
        { cat "$WORK/out"; fail "no sign of fsck checking the RAID filesystem at boot"; }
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
    # the first boot finds /home damaged and must repair it and go on; the
    # RAID array and its volume are made after it, on the first disk type
    fsck_home="nonux-home: clean,"
    want_data=nonux-data
    [ "$first" = 0 ] || want_data=none
    if [ "$first" = 1 ]; then
        damage_home repairable
        # the line of services/lib/fsck for exit status 1
        fsck_home="fsck: errors corrected"
        echo "   /home damaged: fsck must repair it"
    fi
    start_qemu
    # The console echoes what is typed, so the texts waited for are
    # computed by the shell (42, END2): the echo of the command has
    # $((6 * 7)) and $((1 + 1)) instead. Typed-ahead input can put the
    # answer after a prompt, so it is looked for anywhere in a line.
    login_root
    # one line: the shell may read it before all of it has arrived
    # PID 1's program: its comm is "init", the name the kernel ran
    send "echo R:init=\$(readlink /proc/1/exe) kver=\$(uname -r) usr=\$(ls / | grep -qx usr && echo yes || echo no) root=\$(test -b $DEV && echo $DEV || echo none) mods=\$(test -f /lib/modules/\$(uname -r)/modules.dep && echo yes || echo no) devnodes=\$(test -c /dev/fuse && test -c /dev/net/tun && test -c /dev/loop-control && echo yes || echo no) nlmon=\$(grep -c '^nlmon ' /proc/modules) rw=\$(echo w > /nonux-rw-test && cat /nonux-rw-test && rm /nonux-rw-test) run=\$(grep -c '^tmpfs /run tmpfs' /proc/mounts) host=\$(hostname) poweroff=\$(cat /proc/sys/kernel/poweroff_cmd) wtmp=\$(test -f /var/log/wtmp && echo yes || echo no) home=\$(grep -c '^/dev/[^ ]* /home ext4 rw' /proc/mounts) swap=\$(grep -c '^/dev/[^ ]* *partition' /proc/swaps) data=\$(cat /mnt/witness 2>/dev/null || echo none) modsvc=\$(dinitctl is-started modules-early >/dev/null && dinitctl is-started modules >/dev/null && echo started || echo no) udevd=\$(dinitctl is-started udevd >/dev/null && echo started || echo no) bypartuuid=\$(readlink -f /dev/disk/by-partuuid/$PARTUUID_LC) system=\$(dinitctl is-started system >/dev/null && echo started || echo no) rng=\$(dinitctl is-started rng >/dev/null && echo started || echo no) seeded=\$(dinitctl catlog rng | grep -c '^Seeding ') seed=\$(test -s /var/lib/seedrng/seed.credit -o -s /var/lib/seedrng/seed.no-credit && echo saved || echo none) lo=\$(test \$((\$(cat /sys/class/net/lo/flags) & 1)) = 1 && echo up || echo down) lo4=\$(grep -q '^ *|-- 127.0.0.1\$' /proc/net/fib_trie && echo yes || echo no) lo6=\$(grep -q '^0*1 .* lo\$' /proc/net/if_inet6 && echo yes || echo no) machineid=\$(test -e /etc/machine-id -o -L /etc/machine-id && echo yes || echo no) os=\$(. /etc/os-release && echo \$ID) user=\$(id -un) END\$((1 + 1)); rm -f /var/lib/seedrng/seed.credit /var/lib/seedrng/seed.no-credit"
    wait_for "END2"
    res="$(tr -d '\r' < "$WORK/out" | sed -n 's/.*R:\(init=.*END2\).*/\1/p' | tail -1)"
    echo "   $res"
    power_off
    want="init=/bin/dinit kver=$KVER usr=no root=$DEV mods=yes devnodes=yes nlmon=1 rw=w run=1 host=nonux"
    want="$want poweroff=/bin/poweroff wtmp=yes home=1 swap=1 data=$want_data modsvc=started udevd=started"
    want="$want bypartuuid=$DEV system=started rng=started seeded=1 seed=saved lo=up lo4=yes lo6=yes machineid=no os=nonux user=root END2"
    [ "$res" = "$want" ] ||
        { cat "$WORK/out"; fail "unexpected answer from the shell: $res (expected: $want)"; }
    # agetty showed the login banner, /etc/issue from base-files
    grep -qF "Nonux $KVER (nonux)" "$WORK/out" ||
        { cat "$WORK/out"; fail "no Nonux login banner before the login prompt"; }
    # dinit stops the services and runs umount -a -r: the root must have
    # been left clean, with no journal to replay at the next boot
    # fsck checked the root (read-only, pass 1) and /home at boot
    grep -qF "nonux-root: clean," "$WORK/out" ||
        { cat "$WORK/out"; fail "no sign of fsck checking the root at boot"; }
    grep -qF "$fsck_home" "$WORK/out" ||
        { cat "$WORK/out"; fail "no sign of fsck checking /home at boot ($fsck_home)"; }
    fs_unmounted 1 || { cat "$WORK/out"; fail "the root was not unmounted cleanly: its journal needs recovery"; }
    fs_unmounted 2 || { cat "$WORK/out"; fail "/home was not unmounted cleanly, or still has errors"; }
    echo "   fsck checked the root and /home; powered off; both filesystems clean"
    if [ "$first" = 0 ]; then
        grep -qF "nonux-data: clean," "$WORK/out" ||
            { cat "$WORK/out"; fail "no sign of fsck checking the RAID filesystem at boot"; }
    fi
    if [ "$first" = 1 ]; then
        # RAID 1 on the two empty partitions, found through udev's links,
        # ext4 on it, in /etc/fstab on /mnt by label (the array comes back
        # as md127 at the next boot): what an administrator would do, with
        # Nonux's own tools
        echo "   RAID 1 made from the running system"
        start_qemu
        login_root
        send "yes | mdadm --create /dev/md0 --run --level=1 --raid-devices=2 --metadata=1.2 /dev/disk/by-partlabel/nonux-raid-a /dev/disk/by-partlabel/nonux-raid-b && mkfs.ext4 -q -F -L nonux-data /dev/md0 && echo 'LABEL=nonux-data /mnt ext4 defaults 0 2' >> /etc/fstab && mount /mnt && echo nonux-data > /mnt/witness && rm -f /var/lib/seedrng/seed.credit /var/lib/seedrng/seed.no-credit && echo SETUP-\$((2 + 3))"
        wait_for "SETUP-5"
        power_off
        echo "   boot: udev assembles the array, fsck checks it"
        storage_boot
        want="md=1 disks=[UU] mnt=1 data=nonux-data mdraid=started seeded=1 END2"
        [ "$res" = "$want" ] ||
            { cat "$WORK/out"; fail "unexpected state of the RAID array: $res (expected: $want)"; }
        # one disk of the array wiped: udev alone does not start an array
        # with a disk missing, mdraid does, degraded
        echo "   boot with the second RAID disk wiped: the array must run degraded"
        part_offset 5
        dd if=/dev/zero of="$IMG" bs=1M seek="$OFF" count=1 conv=notrunc status=none ||
            fail "could not wipe the second RAID partition"
        storage_boot
        want="md=1 disks=[U_] mnt=1 data=nonux-data mdraid=started seeded=1 END2"
        [ "$res" = "$want" ] ||
            { cat "$WORK/out"; fail "unexpected state of the RAID array: $res (expected: $want)"; }
        fs_unmounted 1 || { cat "$WORK/out"; fail "the root was not unmounted cleanly"; }
        # a flat clock battery: the RTC starts in 2005, and the kernel sets
        # the time from it. swclock must move the time forward to the
        # timestamp saved at the last shutdown (after this run started),
        # also with an RTC offset saved by an earlier shutdown, which
        # upstream swclock preferred (patch 0003 of dinit-chimera);
        # hwclock, stopped, must write the system time back to the RTC.
        # e2fsck takes a time before 2010 as a broken clock and checks no
        # time stamps, so fsck is not upset by 2005
        echo "   boot with the hardware clock in 2005: swclock must bring the time forward"
        part_out 1
        printf 3600 > "$WORK/offset"
        printf 'rm /var/lib/swclock/offset\nwrite %s /var/lib/swclock/offset\n' "$WORK/offset" |
            debugfs -w -f - "$WORK/part.img" >/dev/null 2>&1
        [ "$(debugfs -R 'cat /var/lib/swclock/offset' "$WORK/part.img" 2>/dev/null)" = 3600 ] ||
            fail "could not put an RTC offset in /var/lib/swclock (no timestamp saved there?)"
        part_in 1
        QEMU_RTC="-rtc base=2005-01-01T00:00:00"
        start_qemu
        QEMU_RTC=
        login_root
        send "echo C:rtc=\$(test \$(cat /sys/class/rtc/rtc0/since_epoch) -lt 1200000000 && echo 2005 || echo other) now=\$(test \$(date +%s) -ge $RUN_START && echo forward || echo behind) clocks=\$(dinitctl is-started hwclock >/dev/null && dinitctl is-started swclock >/dev/null && echo started || echo no) rtcwrite=\$(dinitctl stop hwclock >/dev/null && d=\$((\$(date +%s) - \$(cat /sys/class/rtc/rtc0/since_epoch))) && test \$d -ge -5 -a \$d -le 5 && echo yes || echo no) END\$((1 + 1))"
        wait_for "END2"
        res="$(tr -d '\r' < "$WORK/out" | sed -n 's/.*C:\(rtc=.*END2\).*/\1/p' | tail -1)"
        echo "   $res"
        power_off
        want="rtc=2005 now=forward clocks=started rtcwrite=yes END2"
        [ "$res" = "$want" ] ||
            { cat "$WORK/out"; fail "unexpected state of the clock: $res (expected: $want)"; }
        # the kernel did set 2005 from the RTC (KVM's own clock would give
        # the host's time): root-rw, before swclock, stamped the root's
        # last mount time with it
        part_out 1
        lm="$(dumpe2fs -h "$WORK/part.img" 2>/dev/null | sed -n 's/^Last mount time: *//p')"
        rm -f "$WORK/part.img"
        case "$lm" in
            *" 2005") echo "   the root was mounted in 2005 ($lm), the clock moved forward after" ;;
            *) fail "the root's last mount time is $lm, not in 2005: the kernel did not take the time from the RTC" ;;
        esac
        # the check above must be able to fail: once, stop QEMU without a
        # power off while root is logged in, and expect a dirty root
        first=0
        echo "   control: QEMU stopped while the system runs"
        start_qemu
        login_root
        kill "$QPID" 2>/dev/null || :; wait "$QPID" || :
        exec 3>&-
        QPID=
        if fs_unmounted 1; then
            fail "the root looks unmounted after QEMU was killed: the clean check proves nothing"
        fi
        echo "   the root needs recovery, as it should (replayed at the next boot)"
        # errors that fsck -a must not repair stop the boot at the
        # recovery prompt (sulogin), before the root is made writable
        echo "   control: /home damaged beyond what fsck -a may repair"
        damage_home fatal
        start_qemu
        wait_for "UNEXPECTED INCONSISTENCY"
        # dinit asks what to do when the boot fails: (e) for recovery. It
        # reads one key, as a person presses it: a newline after it would
        # reach sulogin as an empty answer and end it. dinit flushes the
        # input after "boot failure?" and before "Choose:", so the key is
        # sent only once "Choose:" is out
        wait_for "boot failure?"
        wait_for "Choose: (r)eboot"
        kill -0 "$QPID" 2>/dev/null || { cat "$WORK/out"; fail "QEMU stopped before the recovery key"; }
        printf e >&3
        # util-linux sulogin: "(or give root password for system maintenance)"
        wait_for "give root password for system maintenance"
        # sulogin must stay up, waiting for the password
        sleep 5
        if grep -qF "[STOPPD] recovery" "$WORK/out"; then
            cat "$WORK/out"; fail "sulogin did not wait for the root password"
        fi
        kill "$QPID" 2>/dev/null || :; wait "$QPID" || :
        exec 3>&-
        QPID=
        if grep -q "login:" "$WORK/out"; then
            cat "$WORK/out"; fail "the boot went on to a login prompt despite fsck's errors"
        fi
        echo "   the boot stopped at the recovery prompt, as it should"
        truncate -s "${HOME_MB}M" "$WORK/part.img"
        mkfs.ext4 -q -F -L nonux-home "$WORK/part.img" || fail "mkfs.ext4 for /home failed"
        part_in 2
    fi
done

# Root with an empty password in /etc/shadow (passwd -d root) must not
# log in: PREVENT_NO_AUTH superuser in /etc/login.defs, which shadow's
# login checks only with patch 0004 (before it, the check saw the x of
# /etc/passwd). login then shows a decoy password prompt, so that a
# missing password does not show, and refuses whatever is typed; with
# the bug there is no prompt, root gets a shell at once. A second uid 0
# account, toor, with root's password, logs in after the refusal and puts
# root's password back, so the image stays usable by hand.
# Counts the lines of the console with $1
count_out() { grep -cF -- "$1" "$WORK/out" || :; }
# Waits until more than $2 lines of the console have $1
wait_more() {
    n=0
    while [ "$(count_out "$1")" -le "$2" ]; do
        kill -0 "$QPID" 2>/dev/null || { cat "$WORK/out"; fail "QEMU stopped before: $1"; }
        [ "$n" -lt "$TIMEOUT" ] || { cat "$WORK/out"; fail "timed out waiting for: $1"; }
        sleep 1; n=$((n + 1))
    done
}
echo "== $step. Root with an empty password must not log in (PREVENT_NO_AUTH)"
start_qemu
login_root
send "grep '^root:' /etc/passwd | sed 's/^root:/toor:/' >> /etc/passwd; grep '^root:' /etc/shadow | sed 's/^root:/toor:/' >> /etc/shadow; passwd -d root >/dev/null; echo EMPTY-\$(grep -c '^root::' /etc/shadow)-\$(grep -c '^toor:[\$]6[\$]' /etc/shadow)-\$((3 + 4))"
wait_for "EMPTY-1-1-7"
logins=$(count_out "login:")
send exit
wait_more "login:" "$logins"
sleep 1
prompts=$(count_out "Password:")
send root
# the decoy prompt; with the bug a shell starts instead, and this times out
wait_more "Password:" "$prompts"
logins=$(count_out "login:")
send ""
wait_for "Login incorrect"
echo "   login refused root with an empty password"
# login asks again by itself: toor logs in, with root's old password
wait_more "login:" "$logins"
prompts=$(count_out "Password:")
send toor
wait_more "Password:" "$prompts"
send "$ROOT_PASSWORD"
# shellcheck disable=SC2016
wait_for "NONUX-AGAIN-56" 'echo NONUX-AGAIN-$((7 * 8))'
send "printf 'root:%s\\n' $ROOT_PASSWORD | chpasswd; for f in /etc/passwd /etc/shadow; do grep -v '^toor:' \$f > \$f.new && cat \$f.new > \$f && rm \$f.new; done; echo RESTORED-\$(grep -c '^root:[\$]6[\$]' /etc/shadow)-\$(cat /etc/passwd /etc/shadow | grep -c '^toor:')-\$((4 + 5))"
wait_for "RESTORED-1-0-9"
power_off
echo "   root's password is back, toor is gone; powered off"

step=$((step + 1))
echo "== $step. Everyday commands, traced (image/trace/guest-smoke.sh)"
start_qemu
login_root
send "sh /root/nonux-smoke"
wait_for "SMOKE-END-42"
if ! grep -q "SMOKE-END-42 failed=0\." "$WORK/out"; then
    grep SMOKE- "$WORK/out"; fail "everyday commands failed (above)"
fi
power_off
mv "$WORK/traces/boot-$boots-$d" "$WORK/traces/everyday-commands"

step=$((step + 1))
echo "== $step. Lookups of /usr and the other forbidden paths in all these boots"
python3 "$TRACE_DIR/path_trace.py" "$WORK"/traces/* ||
    fail "forbidden paths looked up, or a trace that proves nothing (above): fix the program, or list it with a reason in image/trace/allow.toml"

echo "== All good: the kernel mounted the root and started dinit by itself, our"
echo "   services checked the filesystems, assembled the RAID array (also"
echo "   degraded), mounted /home and /mnt, turned on swap and brought the"
echo "   system up to a login prompt, root logged in (not with an empty password)"
echo "   and the power off left the filesystems clean, from: $DISKS; nothing"
echo "   looked up a forbidden path that is not in the allow-list. The disk image stays in"
echo "   $IMG; boot it by hand with image/boot-qemu.sh (without --check)."
