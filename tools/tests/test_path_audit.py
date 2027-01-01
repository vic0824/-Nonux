"""The audit of forbidden paths in built packages (docs/phase-3-audit.md),
and the cbuild hook that rewrites the first line of scripts."""

import gzip
import importlib.util
import os
import pathlib
import re
import shutil
import struct
import subprocess
import sys

import pytest

ROOT = pathlib.Path(__file__).resolve().parents[2]
TOOL = ROOT / "tools/path-audit/path_audit.py"
HOOK = ROOT / "cports/src/cbuild/hooks/destdir/101_nonux_shebang.py"

spec = importlib.util.spec_from_file_location("path_audit", TOOL)
pa = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pa)

FORBIDDEN = pa.load_forbidden(ROOT / "docs/hier.toml")
PATTERN = pa.path_pattern(FORBIDDEN)
needs_zstd = pytest.mark.skipif(not shutil.which("zstd"), reason="no zstd")


def _paths(text):
    return [pa.clean(m[0]) for m in PATTERN.finditer(text)]


def _elf(loaded, notes, bits=64):
    """An ELF file with one loaded section and one that is not."""
    head = 64 if bits == 64 else 52
    body = loaded + notes
    shoff = head + len(body)
    sections = [(0, 0, 0, 0), (1, 2, head, len(loaded)), (1, 0, head + len(loaded), len(notes))]
    if bits == 64:
        elf = b"\x7fELF\x02\x01\x01" + bytes(0x28 - 7) + struct.pack("<Q", shoff)
        elf += bytes(0x3A - 0x30) + struct.pack("<HHH", 64, 3, 0)
        fmt, pad = "<IIQQQQ", 24
    else:
        elf = b"\x7fELF\x01\x01\x01" + bytes(0x20 - 7) + struct.pack("<I", shoff)
        elf += bytes(0x2E - 0x24) + struct.pack("<HHH", 40, 3, 0)
        fmt, pad = "<IIIIII", 16
    for kind, flags, off, size in sections:
        body += struct.pack(fmt, 0, kind, flags, 0, off, size) + bytes(pad)
    return elf + body


@pytest.mark.parametrize("path", FORBIDDEN)
def test_every_forbidden_path_is_found(path):
    assert _paths(f"a {path}/x b".encode()) == [f"{path}/x"]
    assert _paths(f"PATH=/bin:{path}:/etc".encode()) == [path]
    assert _paths(f'"{path}"'.encode()) == [path]


@pytest.mark.parametrize(
    "text, path",
    [
        (b"-L/usr/lib -lx", "/usr/lib"),
        (b"-L/lib64", "/lib64"),
        (b"${ROOT}/usr/bin/x", "/usr/bin/x"),
        (b"$DESTDIR/usr/bin/x", "/usr/bin/x"),
        (b"%s/sbin/init", "/sbin/init"),
        (b"#!/usr/bin/env perl", "/usr/bin/env"),
        (b"//usr//bin/x", "/usr/bin/x"),
        (b"../../usr/share/x", "/usr/share/x"),
        (b'openat(root, "usr/lib/x")', "usr/lib/x"),
        (b"%s/lib64/x", "/lib64/x"),
        (b"usr/%s", "usr/%s"),
        (b"/var/lock/LCK..%s", "/var/lock/LCK..%s"),
    ],
)
def test_forms_of_a_path(text, path):
    assert _paths(text) == [path]


@pytest.mark.parametrize(
    "text",
    [
        b"/usrlocal /usr-merge /usr.conf /sbinx /optional /var/running /var/tmpfiles",
        b"kernel/drivers/media/i2c/x.ko /share/media /etc/opt/x /run/lock /run/media",
        b"usr sbin lib64, a usr and a srv",
    ],
)
def test_other_paths_pass(text):
    assert _paths(text) == []


@pytest.mark.parametrize("bits", [32, 64])
def test_elf_sections(bits):
    elf = _elf(b"\0/usr/lib/data\0", b"\0/usr/src/debug\0", bits)
    found = {(c, p) for c, p, _ in pa.find("/bin/x", elf, PATTERN, FORBIDDEN)}
    assert found == {("functional", "/usr/lib/data"), ("debug", "/usr/src/debug")}


def test_static_library():
    member = _elf(b"\0/usr/lib/data\0", b"\0/usr/src/debug\0")
    header = b"x.o/".ljust(48) + str(len(member)).encode().ljust(10) + b"`\n"
    lib = b"!<arch>\n" + header + member
    found = {(c, p) for c, p, _ in pa.find("/lib/x.a", lib, PATTERN, FORBIDDEN)}
    assert found == {("functional", "/usr/lib/data"), ("debug", "/usr/src/debug")}


@pytest.mark.parametrize(
    "name, text, kind",
    [
        ("x", b"  # /usr/bin/x", "documentation"),
        ("x", b"#!/usr/bin/x", "functional"),
        ("x", b"a=/usr/bin/x # note", "functional"),
        ("x.h", b"#define X /usr/bin/x", "functional"),
        ("x.h", b"/* a\n * /usr/bin/x\n */", "documentation"),
        ("x.h", b"// /usr/bin/x", "documentation"),
        ("x.h", b'"file:///usr/bin/x"', "functional"),
        ("x.h", b'"/etc/*" /usr/bin/x /* */', "functional"),
        ("/include/c++/x", b'#define X "/usr/bin/x"', "functional"),
        ("x", b'#include "/usr/bin/x"', "functional"),
    ],
)
def test_comments(name, text, kind):
    assert [c for c, _, _ in pa.find(name, text, PATTERN, FORBIDDEN)] == [kind]


def _pack7(text, shift):
    bits = 0
    for i, c in enumerate(text):
        bits |= c << (7 * i + shift)
    return bits.to_bytes((7 * len(text) + shift) // 8 + 8, "little")


@pytest.mark.parametrize("shift", range(8))
def test_bitcode(shift):
    data = pa.BITCODE + _pack7(b"\1/usr/share/x\1/srv/x1\1/opt\1/sbin/y\1", shift)
    found = {(c, p) for c, p, _ in pa.find("/lib/x.o", data, PATTERN, FORBIDDEN)}
    assert found == {("functional", p) for p in ("/usr", "/srv", "/sbin")}


def test_hostile_files_are_quick_or_errors():
    for data in (b"/" * 200_000, b"/*" * 100_000):
        list(pa.find("x.h", data, PATTERN, FORBIDDEN))
    header = b"x.o/".ljust(48) + b"-60".ljust(10) + b"`\n"
    with pytest.raises(pa.AuditError):
        list(pa.find("x.a", b"!<arch>\n" + header, PATTERN, FORBIDDEN))


@needs_zstd
def test_tree(tmp_path):
    def write(name, data):
        f = tmp_path / name
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_bytes(data)

    write("bin/x", b"#!/sbin/x\n")
    write("share/man/man1/x.1", b"see /usr/bin/x")
    write("share/doc/run", b"#!/usr/bin/run")
    (tmp_path / "share/doc/run").chmod(0o755)
    write("share/x.gz", gzip.compress(b"/opt/x"))
    write("sbin/y", b"")
    write("share/usr/z", b"")
    write("lib/m.ko", b"\0/srv/x\0")
    subprocess.run(["zstd", "-q", "--rm", tmp_path / "lib/m.ko"], check=True)
    for link, target in (
        ("lib/a", "../usr/lib/a"),
        ("lib/b", "/lib64/b"),
        ("lib/c", "../share/usr"),
    ):
        (tmp_path / link).symlink_to(target)
    found = {(c, f, p) for c, f, p, _ in pa.audit_tree(tmp_path, PATTERN, FORBIDDEN)}
    assert found == {
        ("functional", "/bin/x", "/sbin/x"),
        ("documentation", "/share/man/man1/x.1", "/usr/bin/x"),
        ("functional", "/share/doc/run", "/usr/bin/run"),
        ("functional", "/share/x.gz", "/opt/x"),
        ("functional", "/sbin", "/sbin"),
        ("functional", "/sbin/y", "/sbin/y"),
        ("functional", "/lib/m.ko", "/srv/x"),
        ("functional", "/lib/a", "/usr/lib/a"),
        ("functional", "/lib/b", "/lib64/b"),
    }


@needs_zstd
def test_kernel_image():
    payload = subprocess.run(
        ["zstd", "-qc"], input=b"\0/sbin/init\0", capture_output=True, check=True
    ).stdout
    image = bytearray(1024)
    image[0x1F1] = 1
    image[0x202:0x206] = b"HdrS"
    struct.pack_into("<II", image, 0x248, 16, len(payload) + 4)
    image += bytes(16) + payload + b"size" + b"the rest"
    assert pa.kernel_payload(bytes(image)) == b"\0/sbin/init\0"
    image[1040] = 0
    with pytest.raises(pa.AuditError):
        pa.kernel_payload(bytes(image))


@needs_zstd
def test_truncated_file_is_an_error(tmp_path):
    subprocess.run(
        ["zstd", "-qo", tmp_path / "x.zst"], input=b"/usr/bin/x" * 9, check=True
    )
    data = (tmp_path / "x.zst").read_bytes()
    (tmp_path / "x.zst").write_bytes(data[:-5])
    with pytest.raises(pa.AuditError):
        pa.audit_tree(tmp_path, PATTERN, FORBIDDEN)


ALLOW = """[[allow]]
package = "p"
files = ["/bin/x*"]
paths = ["/usr/bin/x"]
reason = "r"
"""


@pytest.mark.skipif(not shutil.which("apk"), reason="no apk")
def test_whole_run(tmp_path):
    root = tmp_path / "root"
    (root / "bin").mkdir(parents=True)
    (root / "bin/x1").write_text("/usr/bin/x\n")
    subprocess.run(
        ["apk", "mkpkg", "-I", "name:p", "-I", "version:1-r0", "-F", root]
        + ["-o", tmp_path / "p-1-r0.apk"],
        check=True,
    )
    exceptions = tmp_path / "exceptions.toml"

    def run(text):
        exceptions.write_text(text)
        return subprocess.run(
            [sys.executable, TOOL, "--exceptions", exceptions, tmp_path]
            + ["--report", tmp_path / "report.md"],
            check=False,
            capture_output=True,
            text=True,
        )

    assert run(ALLOW).returncode == 0
    assert "| p | `/bin/x*` |" in (tmp_path / "report.md").read_text()
    for old, new in (('"p"', '"q"'), ("/bin/x*", "/bin/y"), ("bin/x\"]", "bin\"]")):
        r = run(ALLOW.replace(old, new))
        assert r.returncode == 1 and "p: /bin/x1 has /usr/bin/x" in r.stdout
    r = run(ALLOW.replace('"/usr/bin/x"', '"/usr/bin/x", "/usr/bin/y"'))
    assert r.returncode == 0 and "remove it from the exceptions?: p /usr/bin/y" in r.stdout
    # the scripts that apk runs
    (tmp_path / "trigger").write_text("#!/bin/sh\n# /usr/x\n/usr/bin/y\n")
    subprocess.run(
        ["apk", "mkpkg", "-I", "name:s", "-I", "version:1-r0"]
        + ["-s", f"trigger:{tmp_path / 'trigger'}", "-t", "/etc"]
        + ["-o", tmp_path / "s-1-r0.apk"],
        check=True,
    )
    r = run(ALLOW)
    assert r.returncode == 1 and "s: (trigger script) has /usr/bin/y" in r.stdout
    assert "/usr/x" not in r.stdout
    (tmp_path / "s-1-r0.apk").unlink()
    # a package that cannot be read does not pass
    (tmp_path / "broken-1-r0.apk").write_text("x")
    assert run(ALLOW).returncode == 1


def test_no_packages_is_an_error(tmp_path):
    assert pa.main([str(tmp_path)]) == 1


def test_exceptions():
    entries = pa.load_exceptions(TOOL.with_name("exceptions.toml"))
    assert entries
    for _, files, paths, _ in entries:
        assert all(f.startswith("/") for f in files)
        for p in paths:
            assert _paths(f'"{p}"'.encode()) == [p], f"{p} is not a forbidden path"


def test_exception_needs_a_reason(tmp_path):
    f = tmp_path / "e.toml"
    f.write_text(ALLOW.replace('reason = "r"\n', ""))
    with pytest.raises(ValueError):
        pa.load_exceptions(f)


@pytest.mark.skipif(not HOOK.is_file(), reason="cports without the hook")
@pytest.mark.parametrize("prefix", ["/", "/usr"])
def test_shebang_hook(tmp_path, prefix):
    cases = {
        "#!/usr/bin/env perl": "#!/bin/env perl",
        "#!/usr/bin/perl -w": "#!/bin/perl -w",
        "#! /usr/local/bin/x": "#! /bin/x",
        "#!/usr/sbin/x": "#!/bin/x",
        "#!/sbin/x": "#!/bin/x",
        "#!//usr//bin//x": "#!/bin/x",
        "#!/bin/sh": "#!/bin/sh",
        "#!/usr/lib/x/y": "#!/usr/lib/x/y",
        "# /usr/bin/x": "# /usr/bin/x",
    }
    for i, line in enumerate(cases):
        f = tmp_path / f"s{i}"
        f.write_text(f"{line}\n#!/usr/bin/x\n\udc80", errors="surrogateescape")
        f.chmod(0o555)
    (tmp_path / "hard").hardlink_to(tmp_path / "s0")
    (tmp_path / "link").symlink_to("s0")
    code = (
        "import importlib, pathlib, sys, types\n"
        "h = importlib.import_module('cbuild.hooks.destdir.101_nonux_shebang')\n"
        "h.invoke(types.SimpleNamespace(destdir=pathlib.Path(sys.argv[1])))\n"
    )
    env = {**os.environ, "PYTHONPATH": str(ROOT / "cports/src"), "CBUILD_TARGET_PREFIX": prefix}
    subprocess.run(
        [sys.executable, "-c", code, tmp_path], check=True, env=env, capture_output=True
    )
    for i, (line, new) in enumerate(cases.items()):
        f = tmp_path / f"s{i}"
        first, rest = f.read_bytes().split(b"\n", 1)
        assert first.decode() == (new if prefix == "/" else line)
        assert rest == b"#!/usr/bin/x\n\x80"
        assert f.stat().st_mode & 0o7777 == 0o555
    assert (tmp_path / "hard").samefile(tmp_path / "s0")


def test_boot_workflow_runs_the_audit():
    text = (ROOT / ".github/workflows/boot.yml").read_text()
    assert re.search(r"tools/path-audit/path_audit\.py", text)
