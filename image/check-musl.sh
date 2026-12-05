#!/bin/sh
# Check of musl and base-files without /usr (Nonux phase 1).
# Run it as a normal user, after these builds in the cports directory:
#   CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/base-files
#   CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/musl
# Usage: image/check-musl.sh [CPORTS_DIR]
# (default: the cports submodule next to this directory).
# sudo is used only to install into the test root with apk and for chroot.
# The test root is $CHECK_MUSL_ROOT, by default /tmp/nonux-musl-root.
# Full guide: docs/build-wsl2.md.
set -eu

CPORTS="$(cd "${1:-$(dirname "$0")/../cports}" && pwd)"
REPO="$CPORTS/packages-nonux/main"
BLDROOT="$CPORTS/bldroot"
ROOT="${CHECK_MUSL_ROOT:-/tmp/nonux-musl-root}"
WORK="$(mktemp -d)"
APK="${CBUILD_APK_PATH:-apk}"

[ -d "$REPO" ] || { echo "Missing $REPO: run the two builds first."; exit 1; }
[ -d "$BLDROOT" ] || { echo "Missing $BLDROOT: run ./cbuild binary-bootstrap first."; exit 1; }

echo "== 1. Installing into an empty root: $ROOT"
sudo rm -rf "$ROOT"
sudo mkdir -p "$ROOT"
sudo "$(command -v "$APK")" --root "$ROOT" --initdb --allow-untrusted \
    --no-network --repository "$REPO" --arch x86_64 \
    add base-files musl musl-devel

echo "== 2. Directories in the root (expected: bin boot dev etc home include lib mnt proc root run share sys tmp var)"
ls "$ROOT" | tr '\n' ' '; echo
if find "$ROOT" -maxdepth 1 -type l | grep -q .; then
    echo "ERROR: symlinks in the root:"; find "$ROOT" -maxdepth 1 -type l; exit 1
fi

echo "== 3. Forbidden paths in the libc (expected: no lines)"
if strings "$ROOT/lib/libc.so" | grep -E '/usr|/sbin|/var/run|/var/tmp|/var/lock'; then
    echo "ERROR: the libc contains forbidden paths"; exit 1
fi

# with mimalloc the template also produces the musl-mallocng package
if ls "$REPO"/x86_64/musl-mallocng-[0-9]*.apk >/dev/null 2>&1; then
    echo "   allocator: mimalloc (musl-mallocng is there too)"
else
    echo "   allocator: NOT mimalloc (musl-mallocng is missing: this is not the final build)"
fi

echo "== 4. Test program built with cbuild's clang"
cat > "$WORK/libhello.c" <<'C'
#include <stdio.h>
int hello(void){ puts("libhello.so found in /lib"); return 0; }
C
cat > "$WORK/hello.c" <<'C'
#include <stdio.h>
#include <unistd.h>
#include <paths.h>
int hello(void);
int main(void){
  char buf[64]; confstr(_CS_PATH, buf, sizeof buf);
  printf("hello from Nonux\n_CS_PATH=%s _PATH_DEFPATH=%s\n", buf, _PATH_DEFPATH);
  return hello();
}
C
# -isystem: Chimera's clang looks for headers only in <sysroot>/usr/include
# empty libatomic.a: Chimera's clang always adds -latomic
bwrap --bind "$BLDROOT" / --ro-bind "$ROOT" /root-under-test --bind "$WORK" /w \
    --dev /dev --proc /proc --chdir /w sh -c '
    llvm-ar rc libatomic.a
    F="--sysroot=/root-under-test -isystem /root-under-test/include -fuse-ld=lld --rtlib=compiler-rt --unwindlib=none -L."
    clang $F -fPIC -shared -o libhello.so libhello.c
    clang $F -o hello hello.c -lhello'
sudo cp "$WORK/hello" "$ROOT/bin/"
sudo cp "$WORK/libhello.so" "$ROOT/lib/"

echo "== 5. Running in the root (expected: three lines, the last 'libhello.so found in /lib')"
sudo chroot "$ROOT" /bin/hello
sudo chroot "$ROOT" /bin/ldd /bin/hello

rm -rf "$WORK"
echo "== All good."
