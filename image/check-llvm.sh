#!/bin/sh
# Check of LLVM without /usr (Nonux phase 1, docs/fase-1-llvm.md).
#
# Run it as a normal user, after these builds in the cports directory:
#   CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/base-files
#   CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/musl
#   CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/llvm23
# Usage: image/check-llvm.sh [CPORTS_DIR]
# (default: the cports submodule next to this directory).
# sudo is used only to install into the test root with apk.
#
# Limit: the libraries that the LLVM tools load at run time and that are not
# built without /usr yet (zlib, zstd, libffi, libedit, ncurses, libatomic)
# are copied from the Chimera build root. Step 3 lists them.
set -eu

CPORTS="$(cd "${1:-$(dirname "$0")/../cports}" && pwd)"
REPO="$CPORTS/packages-nonux/main"
ARCH=x86_64
BLDROOT="$CPORTS/bldroot"
# Not in /tmp: on WSL it is a small tmpfs, and the root takes a few GB.
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/nonux"
mkdir -p "$CACHE"
ROOT="${RADICE:-$CACHE/radice-llvm}"
WORK="$(mktemp -d "${TMPDIR:-$CACHE}/check-llvm.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
APK="$(command -v "${CBUILD_APK_PATH:-apk}")"
PKGS="$REPO/$ARCH"
FORBIDDEN='usr sbin lib64 lib32 libexec opt media srv'

[ -d "$PKGS" ] || { echo "Missing $PKGS: run the three builds first."; exit 1; }
[ -d "$BLDROOT/usr/lib" ] || { echo "Missing $BLDROOT: run ./cbuild binary-bootstrap first."; exit 1; }
ls "$PKGS"/llvm23-clang-[0-9]*.apk >/dev/null 2>&1 || { echo "Missing llvm23 packages in $PKGS."; exit 1; }

echo "== 1. Contents of the llvm23 packages (expected: no forbidden directory)"
fail=0
for p in "$PKGS"/llvm*.apk; do
    case "$p" in *-dbg-[0-9]*) continue ;; esac
    d="$WORK/pkg/$(basename "$p" .apk)"
    mkdir -p "$d"
    "$APK" extract --allow-untrusted --destination "$d" "$p" >/dev/null
    for f in $FORBIDDEN; do
        if [ -e "$d/$f" ] || [ -L "$d/$f" ]; then
            echo "ERROR: $(basename "$p") has /$f"; fail=1
        fi
    done
    # symlinks pointing into a forbidden directory
    find "$d" -type l | while read -r l; do
        case "$(readlink "$l")" in
            /usr/*|*/usr/*) echo "ERROR: $(basename "$p"): ${l#"$d"} -> $(readlink "$l")" ;;
        esac
    done
done
[ "$fail" = 0 ] || exit 1
echo "   top-level directories used:"
for d in "$WORK"/pkg/*; do ls "$d"; done | sort -u | tr '\n' ' '; echo

echo "== 2. Installation into an empty root: $ROOT"
sudo rm -rf "$ROOT"
sudo mkdir -p "$ROOT"
sudo "$APK" --root "$ROOT" --initdb --allow-untrusted --no-network \
    --repository "$REPO" --arch "$ARCH" add base-files musl musl-devel >/dev/null
# the LLVM packages are extracted without their dependencies (step 3)
for n in llvm23 llvm23-libs llvm23-binutils llvm23-clang llvm23-clang-libs \
         llvm23-clang-cpp-libs llvm23-clang-rt-devel llvm23-lld \
         llvm23-runtimes llvm23-runtimes-base-devel llvm23-runtimes-devel; do
    sudo "$APK" extract --allow-untrusted --destination "$ROOT" \
        "$PKGS/$n"-[0-9]*.apk >/dev/null
done
ls "$ROOT" | tr '\n' ' '; echo
# mount point for the work directory: the root belongs to root, so bwrap
# run as a normal user cannot create it
sudo mkdir -p "$ROOT/w"

echo "== 3. Libraries copied from the Chimera build root (not built without /usr yet)"
needed() {
    for f in "$ROOT"/bin/* "$ROOT"/lib/*.so*; do
        [ -f "$f" ] || continue
        readelf -d "$f" 2>/dev/null | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p'
    done | sort -u
}
changed=1
while [ "$changed" = 1 ]; do
    changed=0
    for lib in $(needed); do
        [ -e "$ROOT/lib/$lib" ] && continue
        if [ -e "$BLDROOT/usr/lib/$lib" ]; then
            sudo cp -L "$BLDROOT/usr/lib/$lib" "$ROOT/lib/$lib"
            echo "   $lib"; changed=1
        else
            echo "ERROR: $lib not found anywhere"; exit 1
        fi
    done
done
# clang always adds -latomic (Chimera patch 0019)
for f in "$BLDROOT"/usr/lib/libatomic.*; do
    sudo cp -P "$f" "$ROOT/lib/"; echo "   $(basename "$f")"
done

run() {
    bwrap --bind "$ROOT" / --bind "$WORK" /w --dev /dev --proc /proc \
        --tmpfs /tmp --chdir /w --setenv PATH /bin "$@"
}

echo "== 4. clang search paths, with no options (expected: /include, nothing under /usr)"
if ! run /bin/clang -v -E -x c /dev/null -o /dev/null >"$WORK/clang-v.txt" 2>&1; then
    echo "ERROR: clang does not run in the root:"; cat "$WORK/clang-v.txt"; exit 1
fi
sed -n '/search starts here:/,/End of search list/p' "$WORK/clang-v.txt" | tee "$WORK/inc.txt"
grep -q '^ /include$' "$WORK/inc.txt" || {
    echo "ERROR: /include missing. Full output of clang -v:"; cat "$WORK/clang-v.txt"; exit 1; }
if grep -q '/usr' "$WORK/inc.txt"; then echo "ERROR: /usr in the search list"; exit 1; fi
run /bin/clang++ -v -E -x c++ /dev/null -o /dev/null 2>&1 |
    sed -n '/search starts here:/,/End of search list/p' | tee "$WORK/incxx.txt"
# libc++ headers are found next to the compiler: /bin/../include/c++/v1
grep -Eq '^ (/bin/\.\.)?/include/c\+\+/v1$' "$WORK/incxx.txt" || { echo "ERROR: /include/c++/v1 missing"; exit 1; }
run /bin/clang -print-search-dirs | tee "$WORK/dirs.txt"
if grep -q '/usr' "$WORK/dirs.txt"; then echo "ERROR: /usr in the search dirs"; exit 1; fi

echo "== 5. C and C++ programs built inside the root, with no options"
cat > "$WORK/ciao.c" <<'C'
#include <stdio.h>
int main(void) { puts("C: ciao da Nonux"); return 0; }
C
cat > "$WORK/ciao.cpp" <<'CPP'
#include <iostream>
#include <string>
int main() { std::string s = "C++: ciao da Nonux"; std::cout << s << '\n'; }
CPP
run /bin/clang -O2 -o ciao ciao.c
run /bin/clang++ -O2 -o ciaoxx ciao.cpp
run /w/ciao
run /w/ciaoxx
run /lib/ld-musl-x86_64.so.1 --list /w/ciaoxx

echo "== All good. The test root stays in $ROOT; remove it with: sudo rm -rf $ROOT"
