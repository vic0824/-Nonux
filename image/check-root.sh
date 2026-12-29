#!/bin/sh
# Check of the basic root without /usr (Nonux phase 2, docs/phase-2-root.md):
# a shell, the core utilities and apk itself, installed with apk alone into
# an empty root.
#
# Run it as a normal user, after these builds in the cports directory
# (each one as CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/<name>):
#   base-files base-shells musl zlib-ng-compat zstd ncurses libedit xz bzip2 attr acl
#   libxo libcap openssl4 debianutils sd-tools nonux-libcxx
#   chimerautils ca-certificates apk-tools
# (nonux-libcxx is libc++, which a few chimerautils programs use; LLVM
# itself is not needed, D-40)
# Usage: image/check-root.sh [CPORTS_DIR]
# (default: the cports submodule next to this directory).
# sudo is used only to install into the test root with apk, so that the
# package scripts and triggers run as they would on a real system.
#
# The test root is $CHECK_ROOT, by default ~/.cache/nonux/base-root; it is
# deleted and recreated, so it must be empty or an earlier test root.
#
# WITHOUT_APK=1 leaves out apk-tools and ca-certificates, for a machine that
# cannot fetch their sources (the cloud one): the result is then partial,
# and says so.
set -eu

fail() { echo "ERROR: $*"; exit 1; }
for t in readelf strings bwrap realpath sudo; do
    command -v "$t" >/dev/null || fail "$t is needed (binutils, bubblewrap, coreutils, sudo)"
done
realpath -m -s / >/dev/null 2>&1 || fail "realpath must support -m and -s (GNU coreutils)"

CPORTS="$(cd "${1:-$(dirname "$0")/../cports}" && pwd)"
REPO="$CPORTS/packages-nonux/main"
ARCH=x86_64
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/nonux"
mkdir -p "$CACHE"
ROOT="${CHECK_ROOT:-$CACHE/base-root}"
# never delete something that is not an earlier test root
if [ -d "$ROOT" ] && [ -n "$(ls -A "$ROOT")" ] && [ ! -d "$ROOT/lib/apk/db" ]; then
    fail "$ROOT is not empty and is not a test root: choose another CHECK_ROOT"
fi
WORK="$(mktemp -d "${TMPDIR:-$CACHE}/check-root.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
APK="$(command -v "${CBUILD_APK_PATH:-apk}")" ||
    fail "apk not found: install the static apk (docs/build-wsl2.md)"
PKGS="$REPO/$ARCH"
FORBIDDEN='usr sbin lib64 lib32 libexec opt media srv var/run var/lock var/tmp'
WITHOUT_APK="${WITHOUT_APK:-0}"

# what the root is made of: apk pulls in the rest by itself
TOP='base-files base-shells musl chimerautils'
BUILT='base-files base-shells musl zlib-ng-compat zstd ncurses libedit xz bzip2 attr acl
libxo libcap openssl4 debianutils sd-tools nonux-libcxx chimerautils'
if [ "$WITHOUT_APK" = 1 ]; then
    echo "NOTE: WITHOUT_APK=1, apk-tools and ca-certificates are left out."
else
    TOP="$TOP apk-tools"
    BUILT="$BUILT ca-certificates apk-tools"
fi

[ -d "$PKGS" ] || { echo "Missing $PKGS: run the builds first."; exit 1; }
for n in $BUILT; do
    ls "$PKGS/$n"-[0-9]*.apk >/dev/null 2>&1 || {
        echo "Missing $n in $PKGS: build it first (see the top of this script)."; exit 1; }
done

echo "== 1. Contents of the packages (expected: no forbidden directory)"
bad=0
for p in "$PKGS"/*.apk; do
    case "$p" in *-dbg-[0-9]*) continue ;; esac
    d="$WORK/pkg/$(basename "$p" .apk)"
    mkdir -p "$d"
    "$APK" extract --allow-untrusted --destination "$d" "$p" >/dev/null 2>&1 ||
        fail "apk cannot extract $p"
    for f in $FORBIDDEN; do
        if [ -e "$d/$f" ] || [ -L "$d/$f" ]; then
            echo "ERROR: $(basename "$p") has /$f"; bad=1
        fi
    done
    # symlinks pointing into a forbidden directory, absolute or relative
    find "$d" -type l > "$WORK/links"
    while IFS= read -r l; do
        t="$(readlink "$l")"
        rel="${l#"$d"}"
        case "$t" in
            /*) abs="$(realpath -m -s "$t")" ;;
            *) abs="$(realpath -m -s "$(dirname "$rel")/$t")" ;;
        esac
        for f in $FORBIDDEN; do
            case "$abs" in
                "/$f"|"/$f"/*) echo "ERROR: $(basename "$p"): $rel -> $t"; bad=1 ;;
            esac
        done
    done < "$WORK/links"
done
[ "$bad" = 0 ] || exit 1
echo "   top-level directories used:"
for d in "$WORK"/pkg/*; do ls "$d"; done | sort -u | tr '\n' ' '; echo

echo "== 2. Installation into an empty root with apk alone: $ROOT"
sudo rm -rf "$ROOT"
sudo mkdir -p "$ROOT"
# only the local repository: a dependency missing there makes apk fail
# shellcheck disable=SC2086
sudo "$APK" --root "$ROOT" --initdb --allow-untrusted --no-network \
    --repository "$REPO" --arch "$ARCH" add $TOP >"$WORK/apk.txt" 2>&1 || {
    echo "ERROR: apk could not install the packages:"; cat "$WORK/apk.txt"; exit 1; }
grep -o 'Installing [^ ]*' "$WORK/apk.txt" | cut -d' ' -f2 | sort | tr '\n' ' '; echo
if grep -Ei 'error|warning' "$WORK/apk.txt"; then
    fail "apk reported problems (full output above)"
fi
ls "$ROOT" | tr '\n' ' '; echo
no_forbidden() {
    for f in $FORBIDDEN; do
        if [ -e "$ROOT/$f" ] || [ -L "$ROOT/$f" ]; then fail "the root has /$f"; fi
    done
}
no_forbidden
# the C++ runtime comes from nonux-libcxx, and no part of LLVM comes in with
# it (D-40): not even from packages left over from an earlier build
if grep -Eq 'Installing (llvm|clang|lld)' "$WORK/apk.txt"; then
    fail "the root contains LLVM packages: delete the llvm23-runtimes and llvm-runtimes packages of earlier builds from $PKGS and rebuild chimerautils with -f (docs/phase-2-root.md)"
fi
grep -q 'Installing nonux-libcxx ' "$WORK/apk.txt" ||
    fail "nonux-libcxx is not in the root"
# mount point for the work directory: the root belongs to root, so bwrap
# run as a normal user cannot create it
sudo mkdir -p "$ROOT/w"

echo "== 3. Libraries the programs need (expected: all in /lib of the root)"
# every ELF file in /bin and /lib, at any depth (lib/chimerautils/tiny too)
find "$ROOT/bin" "$ROOT/lib" -type f > "$WORK/files"
: > "$WORK/needed"
nelf=0
while IFS= read -r f; do
    readelf -h "$f" >/dev/null 2>&1 || continue
    nelf=$((nelf + 1))
    readelf -d "$f" | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p' >> "$WORK/needed"
done < "$WORK/files"
[ "$nelf" -gt 100 ] || fail "only $nelf ELF files found: is readelf working?"
sort -u "$WORK/needed" -o "$WORK/needed"
[ -s "$WORK/needed" ] || fail "no needed libraries found: is readelf working?"
while IFS= read -r lib; do
    [ -e "$ROOT/lib/$lib" ] || fail "$lib is not in $ROOT/lib"
done < "$WORK/needed"
# the programs are compiled with the libc++ headers of the build root, which
# is Chimera's and can be newer than nonux-libcxx (D-27, D-40): every C++
# symbol they need must be in some library of the root
: > "$WORK/und"
: > "$WORK/def"
while IFS= read -r f; do
    readelf -W --dyn-syms "$f" 2>/dev/null | awk -v u="$WORK/und" -v d="$WORK/def" '
        $5 == "GLOBAL" || $5 == "WEAK" {
            sub(/@.*/, "", $8)
            if ($8 !~ /^(_Z|__cxa_|_Unwind_)/) next
            if ($7 != "UND") print $8 >> d
            else if ($5 == "GLOBAL") print $8 >> u
        }'
done < "$WORK/files"
sort -u "$WORK/und" -o "$WORK/und"
sort -u "$WORK/def" -o "$WORK/def"
[ -s "$WORK/und" ] || fail "no C++ symbols found: is readelf working?"
comm -23 "$WORK/und" "$WORK/def" > "$WORK/missing"
if [ -s "$WORK/missing" ]; then
    cat "$WORK/missing"
    fail "C++ symbols that no library of the root has: is nonux-libcxx older than the build root's libc++?"
fi
echo "   $(wc -l < "$WORK/und") C++ symbols needed, all present"
echo "   $nelf ELF files; libraries: $(tr '\n' ' ' < "$WORK/needed")"

echo "== 4. Built-in paths into forbidden directories (for information: each"
echo "   is explained in docs/phase-2-root.md; Chimera's <paths.h> is an error)"
FPAT='/(usr|sbin|libexec|lib64|var/run|var/lock|var/tmp)(/[A-Za-z0-9_.-]*)*'
while IFS= read -r f; do
    strings "$f" > "$WORK/str" || fail "strings failed on $f"
    # the defaults of Chimera's <paths.h>: the file was compiled against
    # the build root's headers instead of Nonux's (D-28)
    if grep -Eq '(^|=)(/usr/local/bin:/bin:/usr/bin|/bin:/usr/bin:/sbin:/usr/sbin)$' "$WORK/str"; then
        fail "${f#"$ROOT"} has the PATH of Chimera's <paths.h>"
    fi
    if grep -Eq "(^|[^A-Za-z0-9_.-])$FPAT" "$WORK/str"; then
        printf '   %s: ' "${f#"$ROOT"}"
        grep -Eo "(^|[^A-Za-z0-9_.-])$FPAT" "$WORK/str" | sed 's/^[^/]//' |
            sort -u | head -6 | tr '\n' ' '
        echo
    fi
done < "$WORK/files"

run() {
    bwrap --bind "$ROOT" / --bind "$WORK" /w --dev /dev --proc /proc \
        --tmpfs /tmp --chdir /w --unsetenv PATH "$@"
}

echo "== 5. The shell, with no PATH from outside (expected: no /usr in it)"
p="$(run /bin/sh -c 'echo "$PATH"')"
echo "   PATH: $p"
case ":$p:" in *:/usr*) fail "the default PATH has /usr" ;; esac
case ":$p:" in *:/bin:*) ;; *) fail "the default PATH has no /bin" ;; esac
[ "$(readlink "$ROOT/etc/shells.d/sh" 2>/dev/null)" = /bin/sh ] ||
    fail "/etc/shells.d/sh does not point to /bin/sh"
grep -qx /bin/sh "$ROOT/etc/shells" 2>/dev/null ||
    fail "/etc/shells does not list /bin/sh: did the base-shells trigger run?"
[ ! -e "$ROOT/lib/shells.d" ] || fail "/lib/shells.d exists"

echo "== 6. Core utilities, found through the default PATH"
cat > "$WORK/test.sh" <<'SH'
set -e
for c in ls cat cp mv rm mkdir sort uniq wc head tail tr sed awk grep find \
    xargs env id date stat chmod ln readlink realpath gzip xz bzip2 which \
    run-parts sd-tmpfiles sd-sysusers; do
    command -v "$c" >/dev/null || { echo "missing: $c"; exit 1; }
done
mkdir -p d/e
printf 'b\na\nb\n' > d/e/f
[ "$(sort d/e/f | uniq | tr '\n' ' ')" = "a b " ]
[ "$(find d -type f | wc -l | tr -d ' ')" = 1 ]
[ "$(awk 'END { print NR }' d/e/f)" = 3 ]
[ "$(sed -n 2p d/e/f)" = a ]
[ "$(realpath d/e/../e/f)" = /w/d/e/f ]
ln -s e/f d/l && [ "$(readlink d/l)" = e/f ]
for z in gzip xz bzip2; do
    $z -c d/e/f > d/f.z && [ "$($z -dc d/f.z)" = "$(cat d/e/f)" ] ||
        { echo "$z does not round-trip"; exit 1; }
done
echo "   $(command -v ls), $(command -v awk), $(command -v realpath) and the rest work"
SH
run /bin/sh /w/test.sh

echo "== 7. Files that the triggers create (sd-tmpfiles and sd-sysusers)"
# chimerautils ships /etc/phones and /etc/remote as copies in
# /share/chimerautils and lets sd-tmpfiles put them in /etc
for f in etc/phones etc/remote; do
    [ -f "$ROOT/$f" ] || fail "/$f was not created: did the sd-tools trigger run?"
done
ls -d "$ROOT"/etc/tmpfiles.d/* "$ROOT"/etc/sysusers.d/* | sed "s|$ROOT||" | tr '\n' ' '; echo
[ ! -d "$ROOT/lib/tmpfiles.d" ] || fail "/lib/tmpfiles.d exists"

# apk in the image accepts packages signed with Nonux's key and no other
# (D-41), and names no repository until there is a network (phase 4)
cmp "$ROOT/etc/apk/keys/nonux-packages.rsa.pub" \
    "$CPORTS/main/base-files/files-nonux/keys/nonux-packages.rsa.pub" ||
    fail "/etc/apk/keys has not Nonux's public key"
[ "$(ls "$ROOT/etc/apk/keys")" = nonux-packages.rsa.pub ] ||
    fail "other keys in /etc/apk/keys: $(ls "$ROOT/etc/apk/keys" | tr '\n' ' ')"
[ ! -e "$ROOT/lib/apk/keys" ] || fail "/lib/apk/keys exists: the keys belong only in /etc"

no_forbidden

if [ "$WITHOUT_APK" = 1 ]; then
    echo "== Partial result: all good without apk-tools and ca-certificates."
    echo "   The test root stays in $ROOT; remove it with: sudo rm -rf $ROOT"
    exit 0
fi

echo "== 8. apk inside the root"
run /bin/apk --version
run /bin/apk info -e musl chimerautils apk-tools ca-certificates >/dev/null ||
    fail "apk inside the root does not see the installed packages"
run /bin/apk info > "$WORK/info" || fail "apk info failed inside the root"
sort "$WORK/info" | tr '\n' ' '; echo
[ -f "$ROOT/lib/apk/config" ] || fail "/lib/apk/config missing"
[ -s "$ROOT/etc/ssl/certs/ca-certificates.crt" ] ||
    fail "/etc/ssl/certs/ca-certificates.crt missing or empty"
# apk installs a package into the root it runs in, from the local repository
# acl-progs: its only dependencies (acl, musl) are already in the root
[ ! -e "$ROOT/bin/getfacl" ] || fail "acl-progs is already in the root: pick another package"
sudo mkdir -p "$ROOT/repo"
if ! sudo bwrap --bind "$ROOT" / --ro-bind "$CPORTS/packages-nonux" /repo \
    --dev /dev --proc /proc --tmpfs /tmp --unsetenv PATH \
    /bin/apk add --allow-untrusted --no-network --repository /repo/main \
    acl-progs >"$WORK/apk2.txt" 2>&1; then
    cat "$WORK/apk2.txt"; fail "apk could not install a package inside the root"
fi
sudo rmdir "$ROOT/repo"
[ -x "$ROOT/bin/getfacl" ] || fail "acl-progs was not installed by apk inside the root"
run /bin/getfacl /w >/dev/null 2>&1 ||
    fail "getfacl, installed by apk inside the root, does not run"
echo "   apk installed acl-progs inside the root, and getfacl runs"
no_forbidden

echo "== All good. The test root stays in $ROOT; remove it with: sudo rm -rf $ROOT"
