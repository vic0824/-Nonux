#!/bin/sh
# Check of LLVM without /usr (Nonux phase 1, docs/phase-1-llvm.md).
#
# Run it as a normal user, after these builds in the cports directory
# (each one as CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/<name>):
#   base-files musl fortify-headers libatomic-chimera zlib-ng-compat
#   ncurses libedit libffi8 zstd nonux-libcxx llvm23 llvm
# (nonux-libcxx has the C++ runtime libraries, D-40)
# Usage: image/check-llvm.sh [CPORTS_DIR]
# (default: the cports submodule next to this directory).
# sudo is used only to install into the test root with apk.
#
# Everything in the test root comes from packages-nonux, installed with apk:
# nothing is copied from the Chimera build root (docs/phase-1-deps.md).
set -eu

CPORTS="$(cd "${1:-$(dirname "$0")/../cports}" && pwd)"
REPO="$CPORTS/packages-nonux/main"
ARCH=x86_64
# The test root is $CHECK_LLVM_ROOT, by default ~/.cache/nonux/llvm-root.
# Not in /tmp: on WSL it is a small tmpfs, and the root takes a few GB.
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/nonux"
mkdir -p "$CACHE"
ROOT="${CHECK_LLVM_ROOT:-$CACHE/llvm-root}"
WORK="$(mktemp -d "${TMPDIR:-$CACHE}/check-llvm.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
APK="$(command -v "${CBUILD_APK_PATH:-apk}")"
PKGS="$REPO/$ARCH"
FORBIDDEN='usr sbin lib64 lib32 libexec opt media srv'

# LLVM, its run-time dependencies and what clang needs to build programs
DEPS='fortify-headers libatomic-chimera zlib-ng-compat ncurses libedit libffi8 zstd nonux-libcxx'

[ -d "$PKGS" ] || { echo "Missing $PKGS: run the builds first."; exit 1; }
for n in base-files musl llvm23-clang llvm $DEPS; do
    ls "$PKGS/$n"-[0-9]*.apk >/dev/null 2>&1 || {
        echo "Missing $n in $PKGS: build it first (see the top of this script)."; exit 1; }
done

echo "== 1. Contents of the packages (expected: no forbidden directory)"
fail=0
for p in "$PKGS"/*.apk; do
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

echo "== 2. Installation into an empty root with apk alone: $ROOT"
sudo rm -rf "$ROOT"
sudo mkdir -p "$ROOT"
# only the local repository: a dependency missing there makes apk fail
sudo "$APK" --root "$ROOT" --initdb --allow-untrusted --no-network \
    --repository "$REPO" --arch "$ARCH" add base-files musl musl-devel \
    llvm23 llvm23-binutils llvm23-clang llvm23-clang-rt-devel llvm23-lld \
    llvm llvm23-runtimes-devel libatomic-chimera-devel >"$WORK/apk.txt" 2>&1 || {
    echo "ERROR: apk could not install the packages:"; cat "$WORK/apk.txt"; exit 1; }
grep -o 'Installing [^ ]*' "$WORK/apk.txt" | cut -d' ' -f2 | sort | tr '\n' ' '; echo
ls "$ROOT" | tr '\n' ' '; echo
# the C++ runtime must be the one of nonux-libcxx, not one left over from an
# earlier build of llvm23 (D-40)
if grep -Eq 'Installing llvm(23)?-runtimes ' "$WORK/apk.txt"; then
    echo "ERROR: the root has the runtimes of an earlier llvm23: delete the llvm23-runtimes and llvm-runtimes packages of earlier builds from $PKGS, then rebuild chimerautils, llvm23 and llvm with -f (docs/phase-2-root.md)"; exit 1
fi
grep -q 'Installing nonux-libcxx ' "$WORK/apk.txt" || {
    echo "ERROR: nonux-libcxx is not in the root"; exit 1; }
# mount point for the work directory: the root belongs to root, so bwrap
# run as a normal user cannot create it
sudo mkdir -p "$ROOT/w"

echo "== 3. Libraries the programs need (expected: all in /lib of the root)"
needed() {
    for f in "$ROOT"/bin/* "$ROOT"/lib/*.so*; do
        [ -f "$f" ] || continue
        readelf -d "$f" 2>/dev/null | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p'
    done | sort -u
}
for lib in $(needed); do
    [ -e "$ROOT/lib/$lib" ] || { echo "ERROR: $lib is not in $ROOT/lib"; exit 1; }
done
needed | tr '\n' ' '; echo
# clang always adds -latomic (Chimera patch 0019)
[ -e "$ROOT/lib/libatomic.so" ] || { echo "ERROR: libatomic.so missing"; exit 1; }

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
cat > "$WORK/hello.c" <<'C'
#include <stdio.h>
int main(void) { puts("C: hello from Nonux"); return 0; }
C
cat > "$WORK/hello.cpp" <<'CPP'
#include <iostream>
#include <string>
int main() { std::string s = "C++: hello from Nonux"; std::cout << s << '\n'; }
CPP
run /bin/clang -O2 -o hello hello.c
run /bin/clang++ -O2 -o helloxx hello.cpp
run /w/hello
run /w/helloxx
run /lib/ld-musl-x86_64.so.1 --list /w/helloxx

echo "== All good. The test root stays in $ROOT; remove it with: sudo rm -rf $ROOT"
