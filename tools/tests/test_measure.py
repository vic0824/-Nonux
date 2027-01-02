"""The measurements of image/measure.sh (D-25): reading a boot's trace, the
initramfs, and the tables of the documentation.
"""

import importlib.util
import json
import pathlib
import re
import subprocess

import pytest

REPO = pathlib.Path(__file__).resolve().parents[2]


def load(name):
    spec = importlib.util.spec_from_file_location(name, REPO / f"image/measure/{name}.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


measure, report = load("measure"), load("report")


def event(pid, text, comm="x"):
    return f"{comm:>16}-{pid}       [001] .....     1.234567: {text}"


def execd(pid, path):
    return event(pid, f"sched_process_exec: filename={path} pid={pid} old_pid={pid}")


def opened(pid, path, flags="0x8000"):
    return event(pid, f'opn: (do_filp_open+0x0/0x100) name="{path}" flags={flags}')


def forked(pid, child):
    return event(pid, f"sched_process_fork: comm=x pid={pid} child_comm=x child_pid={child}")


@pytest.fixture
def root(tmp_path):
    root = tmp_path / "root"
    files = {
        "usr/bin/sh": "\x7fELF\0",
        "usr/bin/mount": "\x7fELF\0",
        "usr/bin/login": "\x7fELF\0",
        "usr/bin/init": "\x7fELF\0",
        "usr/lib/early.sh": "#!/bin/sh\n\n# comment\n. /usr/lib/common\necho a # b\n",
        "usr/lib/common.sh": "f() {\n  :\n}\n",
        "etc/fstab": "a b\n",
        "usr/lib/tool.py": "#!/usr/bin/env python3\nx\n",
    }
    for name, text in files.items():
        path = root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
    (root / "bin").symlink_to("usr/bin")
    return root


def scripts_of(root, *lines, initramfs=None):
    trace = "\n".join(["# tracer: nop", *lines, execd(90, "/usr/bin/login")])
    return measure.boot_scripts(trace, root, initramfs)


def test_scripts_executed_and_sourced(root):
    scripts, others = scripts_of(
        root,
        execd(1, "/usr/bin/init"),
        forked(1, 20),
        execd(20, "/usr/lib/early.sh"),
        opened(20, "/usr/lib/common.sh"),
        opened(20, "/etc/fstab"),
        opened(20, "/dev/null"),
    )
    assert scripts == {("root", "/usr/lib/early.sh"): 2, ("root", "/usr/lib/common.sh"): 3}
    assert others == {("root", "/etc/fstab")}


def test_script_given_to_a_shell_by_symlinked_path(root):
    scripts, _ = scripts_of(
        root, forked(1, 20), execd(20, "/bin/sh"), opened(20, "/usr/lib/early.sh"))
    assert scripts == {("root", "/usr/lib/early.sh"): 2}


def test_child_of_a_shell_is_a_shell_until_it_runs_a_program(root):
    lines = [execd(20, "/bin/sh"), forked(20, 21)]
    scripts, _ = scripts_of(root, *lines, opened(21, "/usr/lib/common.sh"))
    assert scripts
    scripts, _ = scripts_of(
        root, *lines, execd(21, "/bin/mount"), opened(21, "/usr/lib/common.sh"))
    assert not scripts


def test_other_interpreters_and_written_files_do_not_count(root):
    scripts, _ = scripts_of(
        root, forked(1, 20), execd(20, "/usr/lib/tool.py"),
        execd(21, "/bin/sh"), opened(21, "/usr/lib/common.sh", "0x8241"))
    assert not scripts


def test_after_the_login_nothing_counts(root):
    trace = "\n".join([forked(1, 2), opened(1, "/x"), execd(9, "/bin/login"),
                       execd(3, "/usr/lib/early.sh")])
    assert measure.boot_scripts(trace, root, None)[0] == {}


def test_what_the_trace_cannot_explain_is_reported(root):
    _, others = scripts_of(
        root, forked(1, 20), execd(20, "/run/made-at-boot"),
        execd(21, "/bin/sh"), opened(21, "/run/also-made"))
    assert others == {("root", "/run/made-at-boot"), ("root", "/run/also-made")}
    assert not any(measure.DATA.fullmatch(p) for _, p in others)
    assert measure.DATA.fullmatch("/etc/fstab")


def test_only_real_measurements_are_published(tmp_path):
    for key, value in (("accel", "tcg"), ("nonux_release", "local")):
        (tmp_path / "r.json").write_text(json.dumps(results() | {key: value}))
        run = subprocess.run([REPO / "image/measure/report.py", tmp_path / "r.json"],
                             capture_output=True, text=True, check=False)
        assert run.returncode == 1 and "only a run with KVM" in run.stderr


def test_initramfs_hands_over_to_the_root(root, tmp_path):
    initramfs = tmp_path / "initramfs"
    initramfs.mkdir()
    (initramfs / "init").write_text("#!/bin/sh\none\n")
    (initramfs / "scripts").mkdir()
    (initramfs / "scripts/functions").write_text("a\nb\nc\n")
    scripts, _ = scripts_of(
        root, execd(1, "/init"), opened(1, "/scripts/functions"), forked(1, 2),
        execd(1, "/sbin/init"), execd(2, "/usr/lib/early.sh"), initramfs=initramfs)
    assert scripts == {("initramfs", "/init"): 1, ("initramfs", "/scripts/functions"): 3,
                       ("root", "/usr/lib/early.sh"): 2}


def test_a_trace_that_proves_nothing_is_an_error(root):
    with pytest.raises(ValueError, match="no login"):
        measure.boot_scripts(execd(1, "/bin/sh"), root, None)
    with pytest.raises(ValueError, match="lacks events"):
        measure.boot_scripts(execd(1, "/bin/login"), root, None)


def test_initramfs_of_several_archives(tmp_path):
    archives = []
    for name in ("first", "init"):
        d = tmp_path / name
        d.mkdir()
        (d / name).write_text(name * 3)
        archives.append(subprocess.run(
            ["cpio", "-o", "-H", "newc", "--quiet"], input=f"{name}\n".encode(),
            cwd=d, stdout=subprocess.PIPE, check=True).stdout)
    packed = subprocess.run(
        ["zstd", "-qc"], input=archives[1], stdout=subprocess.PIPE, check=True).stdout
    (tmp_path / "initrd").write_bytes(archives[0] + bytes(512) + packed)
    measure.unpack(tmp_path / "initrd", tmp_path / "out")
    assert (tmp_path / "out/first").read_text() == "first" * 3
    assert (tmp_path / "out/init").read_text() == "init" * 3


def test_same_packages_as_the_boot_check():
    boot = (REPO / "image/boot-qemu.sh").read_text()
    top = re.search(r"^TOP='(.*)'$", boot, re.MULTILINE)[1]
    pkgs = re.search(r"^ +pkgs='(base-files .*)'$", (REPO / "image/measure.sh").read_text(), re.MULTILINE)
    assert pkgs[1] == f"{top} apk-tools"


def results():
    spread = {"min": 2.0, "median": 3.0, "max": 4.0}
    system = {
        "kernel_version": "6", "packages": 50, "disk_kib": 200 * 1024, "kernel_kib": 1024,
        "initramfs_kib": 0, "firmware_kib": 0, "shell_lines": 46,
        "shell_lines_initramfs": 0, "shell_scripts": 2, "boot_s": spread, "kernel_s": spread,
        "memory_kib": {"min": 90000, "median": 100000, "max": 101000},
    }
    return {"date": "2027-01-01", "accel": "kvm", "cpu": "CPU", "runs": 5, "nonux_release": "packages-1", "idle_s": 30,
            "systems": {s: json.loads(json.dumps(system)) for s in report.NAMES}}


def test_changes():
    old, new = results(), results()
    assert report.changes(old, new) == []
    new["systems"]["nonux"]["shell_lines"] = 47
    new["systems"]["chimera"]["shell_lines"] = 47
    new["systems"]["nonux"]["boot_s"]["median"] = 3.8
    assert report.changes(old, new) == ["Nonux: lines of shell at boot from 46 to 47"]
    new["systems"]["nonux"]["boot_s"]["median"] = 4.0
    assert "Nonux: time to login from 3 s to 4 s" in report.changes(old, new)
    del new["systems"]["chimera"]
    assert "Chimera, default install: no longer measured" in report.changes(old, new)


def test_documentation_matches_the_stored_results(tmp_path):
    """Nobody writes the numbers by hand."""
    (tmp_path / "docs").mkdir()
    for name in ("docs/measurements.md", "README.md"):
        (tmp_path / name).write_text((REPO / name).read_text())
    stored = REPO / "docs/measurements.json"
    subprocess.run(["python3", REPO / "image/measure/report.py", stored, "--repo", tmp_path],
                   check=True)
    for name in ("docs/measurements.md", "README.md"):
        assert (tmp_path / name).read_text() == (REPO / name).read_text()
