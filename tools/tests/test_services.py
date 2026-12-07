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
                assert v == "/etc/dinit.d/boot.d", f"{p.name}: {k} {v}"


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
    for svc in ("tmpfiles", "sysctl", "hostname"):
        assert ("waits-for", svc) in deps
        assert ("depends-on", svc) not in deps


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
