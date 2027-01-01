"""The forbidden-path tracer's analyser (image/trace/path_trace.py).

image/boot-qemu.sh --check runs it on real boots; these tests check, on
logs written here, that it fails when it must: a new lookup, a trace with
lost events, a control that was not seen.
"""

import importlib.util
import pathlib
import re

import pytest

REPO = pathlib.Path(__file__).resolve().parents[2]
TRACE = REPO / "image/trace"
spec = importlib.util.spec_from_file_location("path_trace", TRACE / "path_trace.py")
pt = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pt)
FORBIDDEN = pt.load_forbidden(REPO / "docs/hier.toml")


def _ev(path, comm="sh", dev="vda1", probe="lk_rcu", live=False):
    top, _, rest = path[1:].partition("/")
    name, parent = (rest, "var") if top == "var" else (path[1:], "/")
    head = (
        f"[   12.834997] {probe}: (__d_lookup_rcu+0x4/0x120)"
        if live
        else f"TRACE {probe}:"
    )
    return f'{head} name="{name}" parent="{parent}" up="/" dev="{dev}" comm="{comm}"'


def _log(*extra, drop=None, **stats):
    buf = [_ev(f + "/nonux-control") for f in FORBIDDEN]
    buf += [_ev(f"/usr/nonux-control-{k}") for k in ("relative", "dots", "link")]
    buf.append(_ev("/media", comm="nonux-control", probe="lk"))
    live = [_ev(f"/usr/nonux-control-{k}", live=True) for k in ("console", "shutdown")]
    buf += [e for e in extra if e.startswith("TRACE")]
    live += [e for e in extra if not e.startswith("TRACE")]
    st = {
        "lines": len(buf),
        "events": 50000,
        "broken": 0,
        "overrun": 0,
        "dropped": 0,
        "misses": 0,
        "faults": 0,
        "root": "vda1",
    } | stats
    if drop:
        n = len(buf)
        buf = [e for e in buf if drop not in e]
        live = [e for e in live if drop not in e]
        st["lines"] -= n - len(buf)
    report = "TRACE-STATS " + " ".join(f"{k}={v}" for k, v in st.items()) + "."
    return "\r\n".join(["login: root", *buf, report, "TRACE-END-42", *live, ""])


def _run(tmp_path, text, allow=""):
    (tmp_path / "log").write_text(text)
    (tmp_path / "allow.toml").write_text(allow)
    return pt.main(["--allow", str(tmp_path / "allow.toml"), str(tmp_path / "log")])


def test_clean_boot_passes(tmp_path):
    assert pt.read_log(_log(), FORBIDDEN) == (set(), [])
    assert _run(tmp_path, _log()) == 0


@pytest.mark.parametrize("live", [False, True])
@pytest.mark.parametrize("path", [*FORBIDDEN, "/usr/bin/env", "/var/run/utmp"])
def test_lookup_fails(tmp_path, path, live):
    assert _run(tmp_path, _log(_ev(path, "prog", live=live))) == 1


def test_allowed_only_for_that_program_and_path(tmp_path):
    allow = '[[allow]]\nprogram = "a"\npath = "/usr/x"\nreason = "test"\n'
    assert _run(tmp_path, _log(_ev("/usr/x", "a")), allow) == 0
    assert _run(tmp_path, _log(_ev("/usr/x", "b")), allow) == 1
    assert _run(tmp_path, _log(_ev("/usr/x/y", "a")), allow) == 1


def test_other_filesystems_and_similar_names_pass(tmp_path):
    # /run/usr is "usr" at the top of a tmpfs; /usrx is not /usr
    log = _log(_ev("/usr/x", dev="tmpfs"), _ev("/usrx"), _ev("/var/running"))
    assert _run(tmp_path, log) == 0


@pytest.mark.parametrize("live", [False, True])
@pytest.mark.parametrize(
    "event",
    [
        {"path": "/usr/hidden", "comm": "nonux-control"},
        {"path": "/usr/nonux-control-other"},
        {"path": "/opt/x/nonux-control"},
        {"path": '/usr/q" parent="foo" up="bar" dev="tmpfs" comm="z'},
        {"path": "/usr/caf\ufffd"},
    ],
)
def test_names_cannot_hide_a_lookup(event, live):
    hits, problems = pt.read_log(_log(_ev(**event, live=live)), FORBIDDEN)
    assert len(hits) == 1 and not problems


@pytest.mark.parametrize("cut", ["\n[   24.43] ", "", "\r\n"])
def test_unreadable_console_event_fails(tmp_path, cut):
    # a newline in the name, or a message cut for its length
    head, tail = _ev("/usr/a", live=True).split("/a")
    event = head + "/a" + (cut + tail if cut else "")
    assert _run(tmp_path, _log(event)) == 1


@pytest.mark.parametrize("key", ["broken", "overrun", "dropped", "misses", "faults"])
def test_lost_events_fail(tmp_path, key):
    assert _run(tmp_path, _log(**{key: 1})) == 1


@pytest.mark.parametrize(
    "drop",
    [f'"{f.removeprefix("/var").strip("/")}/nonux-control"' for f in FORBIDDEN]
    + [f"control-{k}" for k in ("relative", "dots", "link", "console", "shutdown")]
    + ['name="media"'],
)
def test_missing_control_fails(tmp_path, drop):
    assert _run(tmp_path, _log(drop=drop)) == 1


def test_control_on_the_console_is_not_taken_from_the_buffer():
    log = _log(_ev("/usr/nonux-control-shutdown"), drop="nothing")
    log = "\n".join(
        ln for ln in log.splitlines() if not ("[" in ln and "shutdown" in ln)
    )
    assert pt.read_log(log, FORBIDDEN)[1] == [
        "control not seen: /usr/nonux-control-shutdown"
    ]


def test_incomplete_reports_fail(tmp_path):
    assert _run(tmp_path, "login: root\n") == 1
    assert _run(tmp_path, _log().replace("TRACE-END-42", "")) == 1
    assert _run(tmp_path, _log(root="")) == 1
    assert _run(tmp_path, _log(lines=99)) == 1


def test_allow_list():
    allowed = pt.load_allowed(TRACE / "allow.toml")
    for program, path in allowed:
        assert pt.inside(path, FORBIDDEN), f"{program} {path}: not forbidden"


def test_allow_entry_needs_a_reason(tmp_path):
    f = tmp_path / "a.toml"
    f.write_text('[[allow]]\nprogram = "a"\npath = "/usr/x"\n')
    with pytest.raises(ValueError, match="reason"):
        pt.load_allowed(f)


@pytest.mark.parametrize("script", ["boot-qemu.sh", "check-root.sh"])
def test_scripts_look_for_what_hier_forbids(script):
    m = re.search(
        r"^FORBIDDEN='(.*)'$", (REPO / "image" / script).read_text(), re.MULTILINE
    )
    assert {"/" + p for p in m[1].split()} == set(FORBIDDEN)
