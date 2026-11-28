#!/bin/sh
# Verifica di musl e base-files senza /usr (fase 1 di Nonux).
# Da eseguire da utente normale, dopo le build nella cartella cports:
#   CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/base-files
#   CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/musl
# Uso: image/verifica-musl.sh [CARTELLA_CPORTS]
# (predefinita: il submodule cports accanto a questa cartella).
# Usa sudo solo per installare con apk nella radice di prova e per chroot.
# Guida completa: docs/build-wsl2.md.
set -eu

CPORTS="$(cd "${1:-$(dirname "$0")/../cports}" && pwd)"
REPO="$CPORTS/packages-nonux/main"
BLDROOT="$CPORTS/bldroot"
RADICE="${RADICE:-/tmp/radice-nonux}"
LAVORO="$(mktemp -d)"
APK="${CBUILD_APK_PATH:-apk}"

[ -d "$REPO" ] || { echo "Manca $REPO: lancia prima le due build."; exit 1; }
[ -d "$BLDROOT" ] || { echo "Manca $BLDROOT: lancia prima ./cbuild binary-bootstrap."; exit 1; }

echo "== 1. Installazione in una radice vuota: $RADICE"
sudo rm -rf "$RADICE"
sudo mkdir -p "$RADICE"
sudo "$(command -v "$APK")" --root "$RADICE" --initdb --allow-untrusted \
    --no-network --repository "$REPO" --arch x86_64 \
    add base-files musl musl-devel

echo "== 2. Cartelle nella radice (attese: bin boot dev etc home include lib mnt proc root run share sys tmp var)"
ls "$RADICE" | tr '\n' ' '; echo
if find "$RADICE" -maxdepth 1 -type l | grep -q .; then
    echo "ERRORE: symlink nella radice:"; find "$RADICE" -maxdepth 1 -type l; exit 1
fi

echo "== 3. Percorsi vietati nella libc (atteso: nessuna riga)"
if strings "$RADICE/lib/libc.so" | grep -E '/usr|/sbin|/var/run|/var/tmp|/var/lock'; then
    echo "ERRORE: la libc contiene percorsi vietati"; exit 1
fi

# con mimalloc il template produce anche il pacchetto musl-mallocng
if ls "$REPO"/x86_64/musl-mallocng-[0-9]*.apk >/dev/null 2>&1; then
    echo "   allocatore: mimalloc (c'è anche musl-mallocng)"
else
    echo "   allocatore: NON mimalloc (manca musl-mallocng: la build non è quella definitiva)"
fi

echo "== 4. Programma di prova compilato con il clang di cbuild"
cat > "$LAVORO/libsaluto.c" <<'C'
#include <stdio.h>
int saluta(void){ puts("libsaluto.so trovata in /lib"); return 0; }
C
cat > "$LAVORO/saluto.c" <<'C'
#include <stdio.h>
#include <unistd.h>
#include <paths.h>
int saluta(void);
int main(void){
  char buf[64]; confstr(_CS_PATH, buf, sizeof buf);
  printf("ciao da Nonux\n_CS_PATH=%s _PATH_DEFPATH=%s\n", buf, _PATH_DEFPATH);
  return saluta();
}
C
# -isystem: clang di Chimera cerca gli header solo in <sysroot>/usr/include
# libatomic.a vuota: clang di Chimera aggiunge sempre -latomic
bwrap --bind "$BLDROOT" / --ro-bind "$RADICE" /radice --bind "$LAVORO" /w \
    --dev /dev --proc /proc --chdir /w sh -c '
    llvm-ar rc libatomic.a
    F="--sysroot=/radice -isystem /radice/include -fuse-ld=lld --rtlib=compiler-rt --unwindlib=none -L."
    clang $F -fPIC -shared -o libsaluto.so libsaluto.c
    clang $F -o saluto saluto.c -lsaluto'
sudo cp "$LAVORO/saluto" "$RADICE/bin/"
sudo cp "$LAVORO/libsaluto.so" "$RADICE/lib/"

echo "== 5. Esecuzione nella radice (attese tre righe, l'ultima 'libsaluto.so trovata in /lib')"
sudo chroot "$RADICE" /bin/saluto
sudo chroot "$RADICE" /bin/ldd /bin/saluto

rm -rf "$LAVORO"
echo "== Tutto a posto."
