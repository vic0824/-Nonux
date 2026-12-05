#!/bin/sh
# Checks that the machine has what is needed to build and try Nonux
# (phase 0, step 6). It changes nothing.
#
# Usage: image/check-host.sh [WORK_DIR]
# The work directory is the one whose free space is checked
# (default: the current directory).

workdir=${1:-.}
fail=0
warn=0

ok()   { printf '  ok      %s\n' "$1"; }
bad()  { printf '  MISSING %s\n' "$1"; fail=$((fail + 1)); }
note() { printf '  warning %s\n' "$1"; warn=$((warn + 1)); }

have() { command -v "$1" >/dev/null 2>&1; }

need() {
    # need COMMAND DESCRIPTION
    if have "$1"; then ok "$2 ($1)"; else bad "$2 ($1)"; fi
}

echo "System"
if [ "$(uname -s)" = Linux ] && [ "$(uname -m)" = x86_64 ]; then
    ok "Linux x86_64"
else
    bad "Linux x86_64 (found: $(uname -s) $(uname -m))"
fi
if [ "$(id -u)" -ne 0 ]; then
    ok "non-root user (cbuild does not run as root)"
else
    bad "non-root user: cbuild does not run as root"
fi

mem_kb=$(awk '/^MemTotal:/ {print $2}' /proc/meminfo 2>/dev/null)
cpus=$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)
if [ -n "$mem_kb" ]; then
    mem_gb=$((mem_kb / 1024 / 1024))
    if [ "$mem_kb" -ge $((cpus * 2 * 1024 * 1024)) ]; then
        ok "memory: ${mem_gb} GB for ${cpus} threads"
    else
        note "memory: ${mem_gb} GB for ${cpus} threads (cbuild recommends 2 GB per thread: reduce the jobs)"
    fi
fi

free_kb=$(df -Pk "$workdir" 2>/dev/null | awk 'NR == 2 {print $4}')
if [ -n "$free_kb" ]; then
    free_gb=$((free_kb / 1024 / 1024))
    if [ "$free_gb" -ge 100 ]; then
        ok "free space in $workdir: ${free_gb} GB"
    else
        bad "free space in $workdir: ${free_gb} GB (at least 100 GB are needed)"
    fi
else
    bad "cannot read the free space in $workdir"
fi
case "$(uname -r)" in
    *[Mm]icrosoft*)
        note "WSL2: the virtual disk grows inside C:, check the free space on C: from Windows"
        case "$(realpath "$workdir")" in
            /mnt/*) bad "WSL2: $workdir is a Windows disk, work in the Linux home" ;;
        esac
        ;;
esac

echo "Building packages (cbuild)"
need git "git"
need bwrap "bubblewrap"
need openssl "openssl (key generation)"
if have python3 && python3 -c 'import sys; sys.exit(sys.version_info < (3, 12))'; then
    ok "Python $(python3 -c 'import platform; print(platform.python_version())')"
else
    bad "Python 3.12 or later"
fi
if have apk && apk --version 2>/dev/null | grep -q 'apk-tools 3'; then
    ok "apk-tools 3 ($(command -v apk))"
else
    bad "apk-tools 3 (static binary: https://repo.chimera-linux.org/apk/latest/)"
fi
if have ruff || { have flake8 && have black; }; then
    ok "Python linter and formatter (ruff, or flake8 and black)"
else
    bad "Python linter and formatter (ruff, or flake8 and black)"
fi
if have bwrap && bwrap --unshare-all --ro-bind / / true 2>/dev/null; then
    ok "user namespaces usable by bubblewrap"
else
    bad "user namespaces: bwrap cannot create a sandbox"
fi

echo "Virtual machine"
if [ -c /dev/kvm ]; then
    if [ -r /dev/kvm ] && [ -w /dev/kvm ]; then
        ok "KVM accessible"
    else
        bad "KVM present but not accessible (add the user to the kvm group)"
    fi
else
    bad "KVM (/dev/kvm does not exist: virtualization disabled or module not loaded)"
fi
need qemu-system-x86_64 "QEMU"
need qemu-img "qemu-img"
# Debian keeps these in /usr/sbin, outside a normal user's PATH
for t in sfdisk:fdisk mkfs.ext4:e2fsprogs; do
    if PATH="$PATH:/sbin:/usr/sbin" command -v "${t%%:*}" >/dev/null 2>&1; then
        ok "${t%%:*}, for image/boot-qemu.sh"
    else
        bad "${t%%:*} (package ${t#*:}), for image/boot-qemu.sh"
    fi
done
ovmf=
for f in \
    /usr/share/OVMF/OVMF_CODE.fd \
    /usr/share/OVMF/OVMF_CODE_4M.fd \
    /usr/share/edk2/ovmf/OVMF_CODE.fd \
    /usr/share/edk2/x64/OVMF_CODE.4m.fd \
    /usr/share/edk2-ovmf/x64/OVMF_CODE.fd \
    /usr/share/qemu/OVMF.fd \
    /usr/share/ovmf/OVMF.fd
do
    [ -r "$f" ] && ovmf=$f && break
done
if [ -n "$ovmf" ]; then
    ok "EFI firmware: $ovmf"
else
    bad "OVMF EFI firmware (package ovmf or edk2-ovmf)"
fi

echo "Documentation and tests"
need mandoc "mandoc"
if have python3 && python3 -c 'import pytest' 2>/dev/null; then
    ok "pytest"
else
    bad "pytest"
fi

echo
if [ "$fail" -eq 0 ]; then
    echo "Everything present (warnings: $warn)."
else
    echo "$fail requirements missing (warnings: $warn)."
fi
[ "$fail" -eq 0 ]
