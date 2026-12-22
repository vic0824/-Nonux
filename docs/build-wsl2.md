# Building Nonux on Windows with WSL2

Step-by-step guide, from a Windows machine with nothing installed up to
checking musl with mimalloc. Written for the development laptop (Samsung
Galaxy Book4, x86_64, 16 GB of RAM, 512 GB SSD), it works on any x86_64 PC
with Windows 11. 28 November 2026.

These builds are needed locally because the project's cloud environment
cannot download sources from GitHub outside our repositories: mimalloc (for
musl) and, in the next step, LLVM.

**Time:** about an hour the first time. Most of it is waiting: installing
WSL, updates, downloading Chimera's build environment (about 600 MB).

**How to read the guide.** The grey boxes contain commands to copy and
paste. To paste, both in PowerShell and in the Debian terminal, press
`Ctrl` + `V`; if that does not work, right-click in the window (and, if a
menu appears, choose **Incolla**, i.e. Paste). After each command wait for
the prompt to come back (the line ending in `>` in PowerShell or in `$` in
Debian) before pasting the next one.

Windows menu names are given as they appear on an Italian Windows, with the
English name in brackets where it differs.

## The choices, in short

- **WSL2 with Debian 13.** It already has everything cbuild asks for: Python
  3.13 (3.12 or newer is needed), `bubblewrap`, `git`, `openssl`. Unlike
  Ubuntu, it does not restrict user namespaces with AppArmor, and those are
  exactly what cbuild and `bwrap` use. Only apk-tools 3 is missing, which is
  downloaded as a static binary from Chimera (step 9), and `ruff`, which is
  installed with `pipx` (step 7).
- **12 GB of RAM for WSL.** By default WSL2 takes half, that is 8 GB. With
  12, Windows keeps 4, which is enough if during builds you keep only the
  terminal and the browser open. On top of that, 8 GB of swap, useful for
  LLVM.
- **Work in the Linux home,** never in `C:\` (which WSL sees as `/mnt/c`).
  There files are much slower and Unix permissions do not work: cbuild would
  fail.
- **Free space on `C:`: at least 60 GB, better 100.** The Linux disk is a
  file inside `C:` that grows over time. A few GB are enough for musl; LLVM
  and the later phases will use tens. `image/check-host.sh` asks for 100 GB,
  but inside WSL it sees the maximum size of the virtual disk, not the real
  space on `C:`: that is why the check is done from Windows (step 1).

## Part 1 — Windows

### 1. Check space and virtualisation

**Space.** Open File Explorer (the yellow folder icon in the bottom bar, or
`Windows` + `E`). Click **Questo PC** (This PC) in the left column. Under
**Disco locale (C:)** (Local Disk (C:)) it shows how many GB are free: there
must be at least 60.

**Virtualisation.** Press `Ctrl` + `Maiusc` (Shift) + `Esc` to open Task
Manager. Click the **Prestazioni** (Performance) icon in the left column (the
one that looks like a small chart), then **CPU**. At the bottom right it must
say **Virtualizzazione: Abilitato** (Virtualization: Enabled).

If it says *Disabilitato* (Disabled), it must be turned on in the BIOS:
restart the PC and, as soon as the Samsung logo appears, press `F2` several
times. Look for *Intel Virtualization Technology* (usually under
*Advanced*), set it to *Enabled*, then press `F10` to save and exit. If you
cannot find it, stop and write to me in the thread.

### 2. Install WSL2 and Debian

1. Click the **Start** button (the Windows logo in the bottom bar).
2. Type `powershell`. **Windows PowerShell** appears in the results:
   **right**-click it and choose **Esegui come amministratore** (Run as
   administrator). To the question "Consentire all'app di apportare
   modifiche?" (Allow this app to make changes?) answer **Sì** (Yes).
3. In the blue window, paste:

   ```
   wsl --install -d Debian
   ```

4. When it finishes, if it asks you to restart, restart the PC.

If the command says WSL is already installed, that is fine too: run
`wsl --update` and then `wsl --install -d Debian` again.

### 3. First start of Debian

After the restart a black window with Debian opens by itself (if it does
not: **Start**, type `Debian`, click **Debian**). The first time it asks:

- `Enter new UNIX username:` type a short, all-lowercase name with no
  spaces, for example `vic`, and press Enter.
- `New password:` choose a password and press Enter. While you type it
  **nothing appears**, not even asterisks: that is normal. Then it asks
  again (`Retype new password:`).

This is the password that `sudo` will ask for later: write it down.

When you see a line like `vic@NomePC:~$`, Debian is ready. Close this
window: the memory must be configured first.

### 4. Give WSL 12 GB of RAM

Open a **normal PowerShell**, this time without administrator rights:
**Start**, type `powershell`, click **Windows PowerShell**. Paste the whole
block at once:

```
@"
[wsl2]
memory=12GB
swap=8GB
"@ | Set-Content -Encoding ascii "$env:USERPROFILE\.wslconfig"
wsl --shutdown
```

The first command creates the `.wslconfig` file in your user folder, the
second shuts WSL down so that it reads the file when it starts again. It
prints nothing: that is normal.

Check that Debian runs in WSL **2**:

```
wsl -l -v
```

In the Debian row the `VERSION` column must be `2`. If it is `1`:
`wsl --set-version Debian 2`.

### 5. Keep the PC from sleeping during builds

Long builds (LLVM) are interrupted if the PC goes to sleep. **Start** →
**Impostazioni** (Settings, the gear) → **Sistema** (System) →
**Alimentazione e batteria** (Power & battery) → **Schermo, sospensione e
ibernazione** (Screen, sleep & hibernate; in some versions **Timeout per
schermo e sospensione**, Screen and sleep timeouts). For *Con alimentazione
collegata, metti il dispositivo in sospensione dopo* (When plugged in, put my
device to sleep after) choose **Mai** (Never). During builds keep the PC
plugged in.

## Part 2 — Debian

From here on, all commands go in the Debian window: **Start**, type
`Debian`, click **Debian**.

### 6. Check the memory

```
free -h
```

In the `Mem:` row the `total` column must be about `11Gi` or `12Gi`, in the
`Swap:` row about `8.0Gi`. If you see about `7Gi`, step 4 had no effect:
repeat it and write to me if nothing changes.

### 7. Install the tools

Paste these three commands one at a time. The first asks for the password
from step 3.

```
sudo apt update && sudo apt full-upgrade -y
```

```
sudo apt install -y git bubblewrap openssl python3 python3-pytest pipx curl ca-certificates binutils mandoc
```

```
pipx install ruff && pipx ensurepath
```

Then **close the Debian window and open it again**, so that it finds
`ruff`. Try:

```
ruff --version
```

It must answer with a version number, for example `ruff 0.14.0`.

### 8. Download Nonux

In the Linux home (the folder the terminal opens in, `~`):

```
cd ~
git clone --recurse-submodules https://github.com/vic0824/-Nonux.git
cd ./-Nonux
```

The folder name starts with a dash, which is why `./` is needed to enter
it. `--recurse-submodules` also downloads `cports`.

### 9. Install static apk

cbuild needs apk-tools 3, which Debian does not have. Download Chimera's
static binary and check its fingerprint:

```
cd ~
curl -LO https://repo.chimera-linux.org/apk/latest/apk-x86_64.static
curl -L https://repo.chimera-linux.org/apk/latest/sha256sums.txt | grep x86_64 | sha256sum -c
```

The last line must say `apk-x86_64.static: OK`. If it says `FAILED`, stop and
write to me. Otherwise:

```
sudo install -m 755 apk-x86_64.static /usr/local/bin/apk
rm apk-x86_64.static
apk --version
```

It must answer `apk-tools 3.` followed by the rest of the version.

### 10. Check the requirements

```
cd ~/-Nonux
image/check-host.sh
```

For now the sections **System** and **Building packages (cbuild)** are what
count: every line must start with `ok`. These are normal:

- `warning memory: ... (cbuild recommends 2 GB per thread ...)`: with 12 GB
  we do not reach 2 GB per thread. It does not matter for musl; for LLVM the
  number of jobs will be reduced.
- `warning WSL2: ... check the free space on C: from Windows`: you already
  did that in step 1.
- The `MISSING` lines in the sections **Virtual machine** (KVM, QEMU, EFI
  firmware) and **Documentation and tests**: they are needed from phase 2.

If a line in **Building packages** says `MISSING`, copy it to me in the
thread.

## Part 3 — Building and checking musl

### 11. Prepare cbuild

```
cd ~/-Nonux/cports
./cbuild keygen
./cbuild binary-bootstrap
```

`keygen` creates the key cbuild signs packages with; `binary-bootstrap`
downloads Chimera's build environment (a few minutes). At the end it must
print `cbuild: container set up successfully!`.

### 12. Build base-files and musl

```
CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/base-files
CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/musl
```

While building musl, cbuild downloads musl and mimalloc. In the list of
patches, the last one must be `patching: 0001-paths-without-usr.patch`.

### 13. Check

```
cd ~/-Nonux
image/check-musl.sh
```

The script installs the packages into an empty root (`/tmp/nonux-musl-root`),
checks the directories and the libc, compiles a small program with cbuild's
clang and runs it in that root. It asks for the password for the steps that
use `sudo`.

Expected result:

```
== 2. Directories in the root (expected: bin boot dev etc home include lib mnt proc root run share sys tmp var)
bin boot dev etc home include lib mnt proc root run share sys tmp var
== 3. Forbidden paths in the libc (expected: no lines)
   allocator: mimalloc (musl-mallocng is there too)
== 4. Test program built with cbuild's clang
== 5. Running in the root (expected: three lines, the last 'libhello.so found in /lib')
hello from Nonux
_CS_PATH=/bin _PATH_DEFPATH=/bin
libhello.so found in /lib
	/lib/ld-musl-x86_64.so.1 (0x...)
	libhello.so => /lib/libhello.so (0x...)
	libc.so => /lib/ld-musl-x86_64.so.1 (0x...)
== All good.
```

The line that matters most is `allocator: mimalloc`: it is the one that
could not be obtained in the cloud. If it appears, **tell me in the
thread**: the final musl package is done and we move on to LLVM.

## Part 4 — Building and checking LLVM

This part is optional: the image does not need LLVM (D-40), and the LLVM
workflow does the same on GitHub.

Do this part after part 3. The details of the changes are in
[`phase-1-llvm.md`](phase-1-llvm.md).

### 14. Update the repository

```
cd ~/-Nonux
git pull --recurse-submodules
```

### 15. Build LLVM

This is the long one: a few hours, with flang and MLIR left out (decision
H-9). Keep the PC plugged in
(step 5). `-j 6` runs six jobs at a time, about 2 GB of RAM each; if the
build stops with `Killed`, run it again with `-j 4`.

```
cd ~/-Nonux/cports
CBUILD_TARGET_PREFIX=/ ./cbuild -K -r packages-nonux -j 6 pkg main/llvm23
```

In the list of patches the last two must be
`patching: 0001-clang-headers-and-libraries-without-usr.patch` and
`patching: 0002-scan-build-internal-executables-in-lib-clang-analyzer.patch`.

Only when this command ends without errors, build the metapackage:

```
CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/llvm
```

If `main/llvm23` fails **after** the compilation (the lines with
`[1234/6718]` have reached the end), send me the error and do not run any
other cbuild command: cbuild would start from scratch, and building another
package removes the build dependencies that `-K` kept. Once the template is
fixed, resume with:

```
cd ~/-Nonux/cports
CBUILD_TARGET_PREFIX=/ ./cbuild -D -K -r packages-nonux deps main/llvm23
CBUILD_TARGET_PREFIX=/ ./cbuild -f -D -K -r packages-nonux -j 6 pkg main/llvm23
```

`deps` reinstalls the build dependencies, `-D` keeps what was already
compiled and `-f` builds even if an older package is in the repository. If
the fix changes the configure options, delete the stamps first, so that
cmake runs again (I will say so when it is needed):

```
cd ~/-Nonux/cports/bldroot/builddir/llvm23-23.1.6
rm -f ./*__prepkg_done ./llvm23__install_done ./llvm23__build_done \
    ./llvm23__configure_done ./wrksrc/boot-clang ./wrksrc/boot-clang++
```

Only the parts touched by the new options are compiled again.

### 16. Build LLVM's dependencies

The libraries that LLVM loads at run time, plus `libatomic-chimera` and
`fortify-headers`, which clang uses to build programs, and `nonux-libcxx`,
the C++ runtime. A few minutes in
all ([`phase-1-deps.md`](phase-1-deps.md)):

```
cd ~/-Nonux/cports
for p in fortify-headers libatomic-chimera zlib-ng-compat ncurses libedit \
         libffi8 zstd nonux-libcxx; do
    CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/$p || break
done
```

While building `ncurses`, the last patch in the list must be
`patching: 0001-system-include-directory-is-include.patch`. `llvm23` does
not need to be built again for this: the change to cbuild only affects
which packages go into the build environment.

### 17. Check

```
cd ~/-Nonux
image/check-llvm.sh
```

The script checks that the packages contain no `/usr`, installs LLVM and
its dependencies with apk alone in an empty root
(`~/.cache/nonux/llvm-root`, not in `/tmp`, which WSL keeps in a RAM disk
of a few GB), checks that every library the programs need is there, and
compiles and runs a C and a C++ program with clang, without any option. It
asks for the password for `sudo`. Expected end:

```
== 4. clang search paths, with no options (expected: /include, nothing under /usr)
...
 /include
 /lib/clang/23/include
End of search list.
...
== 5. C and C++ programs built inside the root, with no options
C: hello from Nonux
C++: hello from Nonux
...
== All good.
```

Nothing is copied from Chimera's build environment any more. If you see
`== All good.`, **tell me in the thread**.

## If something goes wrong

Copy the last twenty or so lines of the failed command into the thread. To
copy text from the Debian terminal, select it by dragging with the mouse and
press `Ctrl` + `C`. If the output is too long, run the command again adding
`2>&1 | tail -40` at the end, for example:

```
CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/musl 2>&1 | tail -40
```

To redo a single build from scratch: `./cbuild -r packages-nonux clean`, from
the `cports` folder.

Known WSL problems:

- **`bwrap: No permissions to create new namespace`** or **`setting up
  uid map: Permission denied`**: user namespaces are not available. This
  happens on Ubuntu or if Debian runs in WSL 1 (step 4, `wsl -l -v`).
- **The build stops with `Killed`**: out of memory. Check step 6.
- **Strange permission errors or very slow builds**: you are probably
  working under `/mnt/c`. The `pwd` command must answer `/home/<name>/...`.

## Next times

Each time you reopen Debian, to update the repository:

```
cd ~/-Nonux
git pull --recurse-submodules
```

There is no need to repeat steps 1–11: the build environment stays in
`~/-Nonux/cports/bldroot`.
