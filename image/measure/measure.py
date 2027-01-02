#!/usr/bin/env python3
"""The parts of image/measure.sh that are not shell (D-25).

sizes   disk space of an installed root, as JSON
unpack  the files of an initramfs, which may be several cpio archives in a row
boots   boots the images in QEMU and writes the results
report  puts the results into docs/measurements.md, its JSON and the README
"""

import argparse
import json
import os
import re
import subprocess
import sys
import threading
import time
from pathlib import Path
from statistics import median

MEM_MIB = 1024
TIMEOUT = 300
SHELLS = {"sh", "ash", "dash", "bash", "ksh"}
# sourced files with neither a first line nor a name that says shell: those of
# initramfs-tools, and the settings of Debian's style
SOURCED = ("/scripts/", "/conf/", "/etc/default/", "/etc/initramfs-tools/")
# data that the shells of a boot read. A file that is neither this nor shell
# stops the run: a person must say which it is, or the count would be short
DATA = re.compile(r"(/root)?/etc/(fstab|hostname|machine-id|ld-musl-x86_64\.path)")
# the programs that end the boot: what comes after is the login's
LOGIN = {"login"}


# --- sizes -----------------------------------------------------------------


def disk_kib(path):
    """Space taken on disk, each hard-linked file once."""
    seen, blocks = set(), 0
    for top, dirs, files in os.walk(path):
        for name in [".", *files, *(d for d in dirs if os.path.islink(f"{top}/{d}"))]:
            st = os.lstat(os.path.join(top, name))
            if (st.st_dev, st.st_ino) not in seen:
                seen.add((st.st_dev, st.st_ino))
                blocks += st.st_blocks
    return blocks // 2


def sizes(root, kver, packages):
    modules = next(
        (p for p in (root / "lib/modules", root / "usr/lib/modules") if p.is_dir()), None
    )
    firmware = next(
        (p for p in (root / "lib/firmware", root / "usr/lib/firmware") if p.is_dir()), None
    )
    initrd = root / f"boot/initrd.img-{kver}"
    total = disk_kib(root)
    initramfs = initrd.stat().st_blocks // 2 if initrd.exists() else 0
    kernel = disk_kib(root / "boot") - initramfs + (disk_kib(modules) if modules else 0)
    return {
        "kernel_version": kver,
        "packages": packages,
        "disk_kib": total,
        "kernel_kib": kernel,
        "initramfs_kib": initramfs,
        "firmware_kib": disk_kib(firmware) if firmware else 0,
    }


# --- initramfs -------------------------------------------------------------


def split_initramfs(data):
    """The uncompressed cpio archives in an initramfs."""
    out = []
    while data := data.lstrip(b"\0"):
        if data[:6] in (b"070701", b"070702"):
            pos = 0
            while True:
                if data[pos : pos + 6] not in (b"070701", b"070702"):
                    raise ValueError("broken cpio archive")
                size = int(data[pos + 54 : pos + 62], 16)
                namesize = int(data[pos + 94 : pos + 102], 16)
                name = data[pos + 110 : pos + 110 + namesize - 1]
                pos = (pos + 110 + namesize + 3) & ~3
                pos = (pos + size + 3) & ~3
                if name == b"TRAILER!!!":
                    break
            out.append(data[:pos])
            data = data[pos:]
        elif data[:4] == b"\x28\xb5\x2f\xfd":
            plain = subprocess.run(
                ["zstd", "-dcq"], input=data, stdout=subprocess.PIPE, check=True
            ).stdout
            return out + split_initramfs(plain)
        else:
            raise ValueError(f"unknown initramfs format: {data[:6]!r}")
    return out


def unpack(initrd, dest):
    dest.mkdir(parents=True)
    for archive in split_initramfs(initrd.read_bytes()):
        # device nodes cannot be made by a user, and are not needed
        subprocess.run(
            ["cpio", "-idmu", "--quiet", "--no-absolute-filenames"],
            input=archive, cwd=dest, stderr=subprocess.DEVNULL, check=False,
        )
    if not (dest / "init").exists():
        raise SystemExit(f"ERROR: no /init in {initrd}")


# --- shell run at boot -----------------------------------------------------


def resolve(root, path):
    """The file PATH of the system in ROOT, symlinks followed inside ROOT."""
    parts = [p for p in path.split("/") if p not in ("", ".")]
    cur, links = [], 0
    while parts:
        part = parts.pop(0)
        if part == "..":
            cur = cur[:-1]
            continue
        here = root.joinpath(*cur, part)
        if here.is_symlink():
            links += 1
            if links > 40:
                return None
            target = os.readlink(here)
            if target.startswith("/"):
                cur = []
            parts = [p for p in target.split("/") if p not in ("", ".")] + parts
        else:
            cur.append(part)
    real = root.joinpath(*cur)
    return real if real.is_file() else None


def shebang(data):
    """The program of the first line of a script, without its directory."""
    if not data.startswith(b"#!"):
        return None
    words = data[2:].split(b"\n", 1)[0].decode(errors="replace").split()
    if words and words[0].endswith("/env"):
        words = [w for w in words[1:] if not w.startswith("-")]
    return words[0].rsplit("/", 1)[-1] if words else None


def code_lines(data):
    """Lines that are neither empty nor only a comment."""
    lines = (line.strip() for line in data.split(b"\n"))
    return sum(1 for line in lines if line and not line.startswith(b"#"))


EVENT = re.compile(r"^.{16,}?-(\d+) +\[\d+\] \S+ +([\d.]+): (\w+): (.*)$")


def boot_scripts(trace, root, initramfs):
    """What the shell read during a boot, from the kernel's trace.

    Returns {(where, path): lines} of the scripts, and the other files that a
    shell opened for reading (data, or something this function should know).
    """
    shells = set()
    scripts, others = {}, set()
    where = "initramfs" if initramfs else "root"
    roots = {"root": root, "initramfs": initramfs}
    seen = {"exec": 0, "open": 0, "fork": 0}
    ended = False

    def read(path):
        real = resolve(roots[where], path)
        if real is None:
            return None, None
        return "/" + str(real.relative_to(roots[where])), real.read_bytes()

    for line in trace.splitlines():
        if not (m := EVENT.match(line)):
            continue
        pid, event, rest = int(m[1]), m[3], m[4]
        if event == "sched_process_fork":
            seen["fork"] += 1
            f = re.search(r" pid=(\d+) child_comm=.* child_pid=(\d+)$", " " + rest)
            shells.discard(int(f[2]))
            if int(f[1]) in shells:
                shells.add(int(f[2]))
        elif event == "sched_process_exec":
            seen["exec"] += 1
            path = re.match(r"filename=(.*) pid=\d+ old_pid=\d+$", rest)[1]
            base = path.rsplit("/", 1)[-1]
            if base in LOGIN:
                ended = True
                break
            # the initramfs hands over to the init of the root
            if where == "initramfs" and pid == 1 and path != "/init" and base == "init":
                where = "root"
            shells.discard(pid)
            name, data = read(path)
            if data is None:
                # made during the boot, or a relative path
                others.add((where, path))
                continue
            if (interpreter := shebang(data)) in SHELLS:
                scripts[where, name] = code_lines(data)
                shells.add(pid)
            elif interpreter is None and (base in SHELLS or Path(name).name in SHELLS):
                shells.add(pid)
        elif event == "opn":
            seen["open"] += 1
            f = re.search(r'name="(.*)" flags=(0x[0-9a-f]+)', rest)
            # only files opened for reading: not for writing, not directories
            if pid not in shells or f is None or int(f[2], 16) & 0o200003:
                continue
            name, data = read(f[1]) if f[1].startswith("/") else (f[1], None)
            if data is None:
                if not re.match(r"(/root)?/(proc|sys|dev)/", f[1]):
                    others.add((where, f[1]))
            elif b"\0" in data:
                continue
            elif is_sourced(name, data):
                scripts[where, name] = code_lines(data)
            else:
                others.add((where, name))
    if not ended:
        raise ValueError("the trace has no login: it does not reach the end of the boot")
    if not all(seen.values()):
        raise ValueError(f"the trace lacks events: {seen}")
    return scripts, others


def is_sourced(name, data):
    """Whether a file that a shell read is shell, and not data like /etc/fstab.

    The trace cannot tell "." from "<".
    """
    return shebang(data) in SHELLS or name.endswith(".sh") or name.startswith(SOURCED)


# --- boots -----------------------------------------------------------------


class Vm:
    def __init__(self, work, system, accel, extra_cmdline="", extra_disk=None):
        d = work / system
        # lower case: an initramfs looks for udev's link of that name
        uuid = (d / "partuuid").read_text().lower()
        cmdline = (
            f"root=PARTUUID={uuid} rootfstype=ext4 rootwait ro console=ttyS0 "
            f"panic=-1 loglevel=4 {extra_cmdline}"
        )
        cmd = ["qemu-system-x86_64", "-machine", "q35", *accel, "-m", str(MEM_MIB), "-smp", "2",
               "-display", "none", "-monitor", "none", "-serial", "stdio", "-no-reboot",
               "-kernel", str(d / "vmlinuz"), "-append", cmdline.strip(),
               "-drive", f"file={d}/disk.img,format=raw,if=virtio"]
        if (d / "initrd").exists():
            cmd += ["-initrd", str(d / "initrd")]
        if extra_disk:
            cmd += ["-drive", f"file={extra_disk},format=raw,if=virtio"]
        self.out, self.stamps = bytearray(), []
        self.log = d / "console.txt"
        self.cond = threading.Condition()
        self.eof = False
        self.proc = subprocess.Popen(
            cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT
        )
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        with self.log.open("wb", buffering=0) as log:
            while chunk := os.read(self.proc.stdout.fileno(), 65536):
                now = time.monotonic()
                with self.cond:
                    self.out += chunk
                    self.stamps.append((len(self.out), now))
                    self.cond.notify_all()
                log.write(chunk)
        with self.cond:
            self.eof = True
            self.cond.notify_all()

    def fail(self, why):
        self.proc.kill()
        text = self.out.decode(errors="replace")[-6000:]
        raise SystemExit(f"{text}\nERROR: {why}")

    def wait(self, pattern, start=0, timeout=TIMEOUT):
        """Waits for PATTERN after START; returns the match and its time."""
        regex, end = re.compile(pattern), time.monotonic() + timeout
        with self.cond:
            while not (m := regex.search(self.out, start)):
                left = end - time.monotonic()
                if self.eof or left <= 0:
                    self.fail(f"{'QEMU stopped' if self.eof else 'timed out'} before {pattern!r}")
                self.cond.wait(left)
            return m, next(t for pos, t in self.stamps if pos >= m.end())

    def send(self, line):
        self.proc.stdin.write(line.encode() + b"\n")
        self.proc.stdin.flush()

    def ask(self, command, timeout=TIMEOUT):
        """The output of a shell command, when it was sent and answered."""
        start, sent = len(self.out), time.monotonic()
        # the echo of the command has $((6 * 7)), not 42
        self.send(f"echo A-$((6 * 7)); {command}; echo Z-$((6 * 7))")
        m, got = self.wait(rb"A-42\r?\n((?s:.*?))Z-42", start, timeout)
        return m[1].decode(errors="replace").replace("\r", ""), sent, got

    def login(self):
        _, prompt = self.wait(rb"[\w.-]+ login: ")
        return prompt

    def login_root(self):
        self.send("root")
        self.wait(rb"Password: ?")
        # login throws away what was typed before it turned the echo off
        time.sleep(1)
        self.send("nonux")
        # the shell may not be reading yet: lines typed early can be lost
        for _ in range(TIMEOUT // 5):
            self.send("echo SHELL-$((6 * 7))")
            end = time.monotonic() + 5
            with self.cond:
                while b"SHELL-42" not in self.out and time.monotonic() < end:
                    self.cond.wait(end - time.monotonic())
                if b"SHELL-42" in self.out:
                    return
                if b"Login incorrect" in self.out:
                    break
        self.fail("no shell after the login")

    def power_off(self):
        self.send("poweroff")
        try:
            self.proc.wait(TIMEOUT)
        except subprocess.TimeoutExpired:
            self.fail("QEMU did not quit after poweroff")
        if b"Kernel panic" in self.out:
            self.fail("kernel panic")


def start_time(vm):
    """When the kernel's clock was 0, on this machine's clock.

    The guest's uptime is read between the question and the answer; the
    quickest of five answers bounds the error best.
    """
    best = None
    for _ in range(5):
        text, sent, got = vm.ask("cat /proc/uptime")
        up = float(text.split()[0])
        if best is None or got - sent < best[1]:
            best = ((sent + got) / 2 - up, got - sent)
    return best


def memory_kib(meminfo):
    """Memory that programs cannot have: the machine's less MemAvailable.

    Not MemTotal less MemAvailable: MemTotal leaves out what the kernel took
    for itself before it started to count.
    """
    available = int(re.search(r"^MemAvailable: +(\d+) kB$", meminfo, re.MULTILINE)[1])
    return MEM_MIB * 1024 - available


def measured_boot(work, system, accel, idle):
    vm = Vm(work, system, accel)
    prompt = vm.login()
    vm.login_root()
    zero, error = start_time(vm)
    time.sleep(idle)
    meminfo, _, _ = vm.ask("cat /proc/meminfo")
    # not dmesg, which Nonux has not; grep stops at the first message found
    log, _, _ = vm.ask("grep -m1 'Run .* as init process' /dev/kmsg")
    vm.power_off()
    first = re.search(r"^\d+,\d+,(\d+),[^;]*;Run \S+ as init process", log, re.MULTILINE)
    if first is None:
        raise SystemExit(f"ERROR: {system}: no start of init in the kernel's log: {log!r}")
    return {
        "boot_s": round(prompt - zero, 2),
        "kernel_s": round(int(first[1]) / 1e6, 2),
        "clock_error_s": round(error / 2, 3),
        "memory_kib": memory_kib(meminfo),
    }


TRACE_CMDLINE = (
    "trace_buf_size=32M trace_event=sched:sched_process_exec,sched:sched_process_fork,kprobes: "
    "kprobe_event=p:opn,do_filp_open,name=pathname->name:string,flags=op->open_flag:x32"
)


def traced_boot(work, system, accel):
    size = 96 << 20
    disk = work / system / "trace.img"
    with open(disk, "wb") as f:
        f.truncate(size)
    vm = Vm(work, system, accel, TRACE_CMDLINE, disk)
    vm.login()
    # services that are still starting belong to the boot too
    time.sleep(10)
    vm.login_root()
    text, _, _ = vm.ask(
        "T=/sys/kernel/tracing; grep -q \" $T tracefs \" /proc/mounts || "
        "mount -t tracefs tracefs $T; echo 0 > $T/tracing_on; "
        "cat $T/per_cpu/cpu*/stats | grep -E '^(overrun|dropped events):'; "
        "cat $T/trace > /dev/vdb; sync"
    )
    if set(re.findall(r": (\d+)", text)) != {"0"}:
        vm.fail(f"{system}: events lost, or no trace: {text!r}")
    vm.power_off()
    trace = disk.read_bytes()
    disk.unlink()
    if trace[-1]:
        raise SystemExit(f"ERROR: {system}: the trace does not fit in {size} bytes")
    text = trace.rstrip(b"\0").decode(errors="replace")
    (work / system / "trace.txt").write_text(text)
    return text


def spread(values):
    return {"min": min(values), "median": median(values), "max": max(values)}


def boots(work, systems, runs, idle, out, release):
    kvm = os.access("/dev/kvm", os.W_OK)
    accel = ["-accel", "kvm", "-cpu", "host"] if kvm else ["-accel", "tcg"]
    cpu = re.search(r"^model name\s*: (.*)$", Path("/proc/cpuinfo").read_text(), re.MULTILINE)
    results = {
        "date": time.strftime("%Y-%m-%d", time.gmtime()),
        "accel": "kvm" if kvm else "tcg",
        "cpu": cpu[1] if cpu else "unknown",
        "nonux_release": release,
        "runs": runs,
        "idle_s": idle,
        "systems": {},
    }
    samples = {s: [] for s in systems}
    for s in systems:
        # the first boot makes what later ones find (seeds, caches)
        vm = Vm(work, s, accel)
        vm.login()
        vm.login_root()
        vm.power_off()
        initramfs = work / s / "initramfs"
        scripts, others = boot_scripts(
            traced_boot(work, s, accel), work / s / "root",
            initramfs if initramfs.is_dir() else None,
        )
        unknown = sorted(f"{w}:{p}" for w, p in others if not DATA.fullmatch(p))
        if unknown:
            raise SystemExit(
                f"ERROR: {s}: shell or data? See SOURCED and DATA in measure.py: {unknown}")
        results["systems"][s] = json.loads((work / s / "sizes.json").read_text()) | {
            "shell_lines": sum(scripts.values()),
            "shell_lines_initramfs": sum(n for (w, _), n in scripts.items() if w == "initramfs"),
            "shell_scripts": len(scripts),
            "scripts": {f"{w}:{p}": n for (w, p), n in sorted(scripts.items())},
        }
        print(f"   {s}: {sum(scripts.values())} lines of shell in {len(scripts)} files")
    # in turn, so that a slow moment of this machine does not fall on one system
    for n in range(runs):
        for s in systems:
            samples[s].append(measured_boot(work, s, accel, idle))
            print(f"   run {n + 1}, {s}: {samples[s][-1]}", flush=True)
    for s in systems:
        for key in ("boot_s", "kernel_s", "memory_kib"):
            results["systems"][s][key] = spread([x[key] for x in samples[s]])
        results["systems"][s]["clock_error_s"] = max(x["clock_error_s"] for x in samples[s])
    out.write_text(json.dumps(results, indent=2) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = parser.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("sizes")
    p.add_argument("--root", type=Path, required=True)
    p.add_argument("--kver", required=True)
    p.add_argument("--packages", type=int, required=True)
    p = sub.add_parser("unpack")
    p.add_argument("initrd", type=Path)
    p.add_argument("dest", type=Path)
    p = sub.add_parser("boots")
    p.add_argument("--work", type=Path, required=True)
    p.add_argument("--runs", type=int, default=5)
    p.add_argument("--idle", type=int, default=30)
    p.add_argument("--release", default="local")
    p.add_argument("--out", type=Path, required=True)
    p.add_argument("systems", nargs="+")
    a = parser.parse_args()
    if a.cmd == "sizes":
        print(json.dumps(sizes(a.root, a.kver, a.packages)))
    elif a.cmd == "unpack":
        unpack(a.initrd, a.dest)
    elif a.cmd == "boots":
        boots(a.work, a.systems, a.runs, a.idle, a.out, a.release)


if __name__ == "__main__":
    sys.exit(main())
