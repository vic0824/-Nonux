"""Checks of Nonux's boot services (services/, D-18b and D-26).

The services are booted for real by image/boot-qemu.sh --check (on GitHub
and on Vic's laptop); these checks catch the simple mistakes without a
boot: a forbidden path, a dependency on a service that does not exist, a
shell script that is not a listed exception, and the host name script on
the contents /etc/hostname can have.
"""

import pathlib
import re
import shutil
import subprocess

import pytest

SERVICES = pathlib.Path(__file__).resolve().parents[2] / "services"
DINIT_D = SERVICES / "dinit.d"
DEP_DIRS = {"/etc/dinit.d/boot.d", "/etc/dinit.d/storage.d"}
FORBIDDEN = re.compile(
    r"(?<![\w.-])/(usr|sbin|libexec|lib32|lib64|opt|media|srv|var/run|var/lock|var/tmp)\b"
)
# settings that name other services
DEP_KEYS = {
    "depends-on",
    "depends-ms",
    "waits-for",
    "before",
    "after",
    "chain-to",
}


def _service_files():
    return sorted(p for p in DINIT_D.iterdir() if p.is_file())


def _settings(path):
    """(key, separator, value) of each setting, in order."""
    out = []
    for ln in path.read_text().splitlines():
        ln = ln.strip()
        if not ln or ln.startswith("#"):
            continue
        m = re.match(r"([a-z0-9.-]+)\s*([=:])\s*(.*)$", ln)
        assert m, f"{path.name}: unreadable line {ln!r}"
        out.append(m.groups())
    return out


def _all_files():
    return sorted(p for p in SERVICES.rglob("*") if p.is_file())


def test_no_forbidden_paths():
    for p in _all_files():
        if p.suffix == ".md":
            continue
        for n, ln in enumerate(p.read_text().splitlines(), 1):
            if ln.lstrip().startswith("#"):
                continue
            m = FORBIDDEN.search(ln)
            assert not m, f"{p.relative_to(SERVICES)}:{n} names {m.group(0)}"


def test_every_service_has_a_type():
    for p in _service_files():
        types = [v for k, _, v in _settings(p) if k == "type"]
        assert types, f"{p.name} has no type"
        assert types[0] in {"process", "bgprocess", "scripted", "internal", "triggered"}


def test_dependencies_exist():
    names = {p.name for p in _service_files()}
    for p in _service_files():
        for k, _, v in _settings(p):
            if k in DEP_KEYS:
                assert v in names, f"{p.name}: {k} {v}, no such service"
            elif k.endswith(".d") or k == "waits-for.d":
                # boot.d: enabled services; storage.d: optional storage
                # layers such as lvm2's lvm (D-36)
                assert v in DEP_DIRS, f"{p.name}: {k} {v}"
                assert (SERVICES / pathlib.Path(v).name).is_dir() or (
                    v == "/etc/dinit.d/boot.d"
                ), f"{p.name}: {v} is not shipped by nonux-services"


def test_colon_settings_come_last():
    # cbuild's dinit lint wants the dependency lines (key: value) at the end
    for p in _service_files():
        seps = [sep for _, sep, _ in _settings(p)]
        if ":" in seps:
            assert "=" not in seps[seps.index(":"):], f"{p.name}: '=' after ':'"


def test_commands_are_absolute_and_in_the_layout():
    for p in _service_files():
        for k, _, v in _settings(p):
            if k == "command":
                prog = v.split()[0]
                assert prog.startswith(("/bin/", "/lib/")), f"{p.name}: {prog}"


def test_login_is_reachable_without_optional_services():
    # a bad line in /etc/sysctl.d, a tmpfiles error or a bad host name must
    # not take the login prompt away: system only waits for them
    deps = {(k, v) for k, _, v in _settings(DINIT_D / "system")}
    for svc in ("swap", "tmpfiles", "sysctl", "hostname"):
        assert ("waits-for", svc) in deps
        assert ("depends-on", svc) not in deps


def test_filesystems_are_checked_before_the_root_is_writable():
    rw = {(k, v) for k, _, v in _settings(DINIT_D / "root-rw")}
    assert ("depends-on", "fsck") in rw
    system = {(k, v) for k, _, v in _settings(DINIT_D / "system")}
    assert ("depends-on", "fstab") in system
    fsck = {k: v for k, _, v in _settings(DINIT_D / "fsck")}
    # a check can take long; the reboot needs the passed control socket
    assert fsck["start-timeout"] == "0"
    assert "pass-cs-fd" in fsck["options"].split()
    # RAID arrays and optional storage layers (lvm2, D-36) exist before the
    # check, but a failure there must not stop the boot by itself (only a
    # missing filesystem does)
    deps = {(k, v) for k, _, v in _settings(DINIT_D / "fsck")}
    for svc in ("udev-settle", "mdraid"):
        assert ("waits-for", svc) in deps
        assert ("depends-on", svc) not in deps
    assert ("waits-for.d", "/etc/dinit.d/storage.d") in deps
    assert not (DINIT_D / "lvm").exists(), "lvm belongs to the lvm2 package (D-36)"
    # the directory exists even when empty, so dinit does not warn; a name
    # starting with a dot is not a service for dinit
    assert [p.name for p in (SERVICES / "storage.d").iterdir()] == [".keep"]


def test_modules_load_before_udevd_without_blocking_it():
    # modules named at boot (modules.devname, /etc/modules-load.d) are
    # loaded before udevd starts, but a module that fails to load must not
    # take the device manager, and so the boot, away
    udevd = {(k, v) for k, _, v in _settings(DINIT_D / "udevd")}
    for svc in ("modules-early", "modules"):
        assert ("waits-for", svc) in udevd
        assert ("depends-on", svc) not in udevd
    modules = {(k, v) for k, _, v in _settings(DINIT_D / "modules")}
    # /run/modules-load.d is read too
    assert ("depends-on", "run") in modules
    # settings of a module named at boot exist only once it is loaded
    sysctl = {(k, v) for k, _, v in _settings(DINIT_D / "sysctl")}
    assert ("waits-for", "modules") in sysctl
    cmds = {
        svc: {k: v for k, _, v in _settings(DINIT_D / svc)}["command"]
        for svc in ("modules-early", "modules")
    }
    assert cmds == {
        "modules-early": "/lib/dinit-chimera/kmod static-modules",
        "modules": "/lib/dinit-chimera/kmod modules",
    }


def test_random_seed_after_the_filesystems_without_blocking_the_boot():
    # the seed lives in /var/lib/seedrng: /var may be its own filesystem,
    # and it is saved again at shutdown, before the unmounts
    rng = {(k, v) for k, _, v in _settings(DINIT_D / "rng")}
    assert ("depends-on", "fstab") in rng
    # /var/lib on a new, empty /var comes from tmpfiles
    assert ("waits-for", "tmpfiles") in rng
    assert ("command", "/lib/dinit-chimera/seedrng") in rng
    assert ("stop-command", "/lib/dinit-chimera/seedrng") in rng
    # the boot check reads its messages with dinitctl catlog
    assert ("log-type", "buffer") in rng
    system = {(k, v) for k, _, v in _settings(DINIT_D / "system")}
    assert ("waits-for", "rng") in system
    assert ("depends-on", "rng") not in system


def test_clock_services_without_blocking_the_boot():
    # hwclock writes the RTC at shutdown; swclock keeps its timestamp in
    # /var/lib/swclock (a separate /var, /var/lib from tmpfiles) and saves
    # it only after hwclock has written the RTC: an RTC offset saved
    # before the write would be added again at every boot
    hw = {(k, v) for k, _, v in _settings(DINIT_D / "hwclock")}
    assert ("command", "/lib/dinit-chimera/hwclock start") in hw
    assert ("stop-command", "/lib/dinit-chimera/hwclock stop") in hw
    sw = {(k, v) for k, _, v in _settings(DINIT_D / "swclock")}
    assert ("command", "/lib/dinit-chimera/swclock start") in sw
    assert ("stop-command", "/lib/dinit-chimera/swclock stop") in sw
    assert ("depends-on", "fstab") in sw
    assert ("waits-for", "tmpfiles") in sw
    # a dependent stops before what it waits for
    assert ("waits-for", "swclock") in hw
    assert ("waits-for", "hwclock") not in sw
    system = {(k, v) for k, _, v in _settings(DINIT_D / "system")}
    for svc in ("hwclock", "swclock"):
        assert ("waits-for", svc) in system
        assert ("depends-on", svc) not in system


def test_loopback_without_blocking_the_boot():
    lo = {(k, v) for k, _, v in _settings(DINIT_D / "loopback")}
    assert ("command", "/lib/dinit-chimera/lo") in lo
    system = {(k, v) for k, _, v in _settings(DINIT_D / "system")}
    assert ("waits-for", "loopback") in system
    assert ("depends-on", "loopback") not in system


def test_shell_scripts_are_listed_exceptions():
    listed = (SERVICES / "EXCEPTIONS.md").read_text()
    for p in _all_files():
        if p.read_bytes()[:2] == b"#!":
            rel = str(p.relative_to(SERVICES))
            assert f"`{rel}`" in listed, f"{rel} is a script not in EXCEPTIONS.md"


@pytest.mark.parametrize("shell", ["sh", "dash", "bash"])
@pytest.mark.parametrize(
    "content,expected",
    [
        ("nonux\n", "nonux"),
        ("box", "box"),
        ("", "nonux"),
        ("\n\n", "nonux"),
        ("box\r\n", "box"),
        ("# a comment\nbox\n", "box"),
        ("  box  \n", "box"),
        (None, "nonux"),
    ],
)
def test_hostname_script(tmp_path, shell, content, expected):
    if not shutil.which(shell):
        pytest.skip(f"{shell} not installed")
    src = (SERVICES / "lib/hostname").read_text()
    hostfile = tmp_path / "hostname"
    script = src.replace("/etc/hostname", str(hostfile)).replace(
        "exec /bin/hostname", "exec echo"
    )
    assert script != src
    (tmp_path / "s").write_text(script)
    if content is not None:
        hostfile.write_text(content)
    r = subprocess.run(
        [shell, str(tmp_path / "s")], capture_output=True, text=True, check=False
    )
    assert r.returncode == 0
    assert r.stdout == expected + "\n"


@pytest.mark.parametrize("shell", ["sh", "dash", "bash"])
@pytest.mark.parametrize(
    "status,code,out",
    [
        (0, 0, ""),
        (1, 0, "errors corrected"),
        (2, "reboot", "rebooting"),  # the mounted root was changed
        (3, "reboot", "rebooting"),
        (4, 1, "errors left"),  # errors left: the boot must fail
        (5, 1, "errors left"),
        (6, "reboot", "rebooting"),  # a changed root reboots first
        (8, 0, "could not be checked"),  # operational error
        (12, 1, "errors left"),
        (16, 0, "could not be checked"),  # usage error
        (32, 0, ""),  # canceled by the user (^C)
    ],
)
def test_fsck_script(tmp_path, shell, status, code, out):
    if not shutil.which(shell):
        pytest.skip(f"{shell} not installed")
    src = (SERVICES / "lib/fsck").read_text()
    script = src.replace(
        "/bin/fsck -A -C -a -t noopts=_netdev", f"(exit {status})"
    ).replace("exec /bin/reboot --use-passed-cfd -r", "echo REBOOT; exit 0")
    assert script.count(f"(exit {status})") == 1
    assert "REBOOT" in script
    (tmp_path / "s").write_text(script)
    r = subprocess.run(
        [shell, str(tmp_path / "s")], capture_output=True, text=True, check=False
    )
    if code == "reboot":
        assert r.returncode == 0
        assert "REBOOT" in r.stdout
    else:
        assert r.returncode == code
        assert "REBOOT" not in r.stdout
    assert out in r.stdout
