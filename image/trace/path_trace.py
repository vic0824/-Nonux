#!/usr/bin/env python3
"""Checks what the forbidden-path tracer saw (docs/phase-3-tracer.md).

Reads the console logs of boots in which guest-trace.sh ran and fails on
  - a lookup of a path forbidden by docs/hier.toml that is not in
    allow.toml, with the same program and path;
  - a boot whose trace proves nothing: no report, events lost, or one of
    the lookups made on purpose ("nonux-control") not seen.

Usage: path_trace.py [--hier FILE] [--allow FILE] LOG...
"""

import argparse
import pathlib
import re
import sys
import tomllib

HERE = pathlib.Path(__file__).resolve().parent
# from the buffer, printed by guest-trace.sh ("TRACE lk: ..."), or straight
# from the kernel to the console ("[   12.3] lk: (address) ...")
EVENT = re.compile(
    r"(?:(?P<buffer>TRACE )|\[ *\d+\.\d+\] )(?P<probe>lk|lk_rcu): (?:\([^)]*\) )?"
    # greedy: a name may contain something that looks like the next fields
    r'name="(?P<name>.*)" parent="(?P<parent>[^"]*)" up="(?P<up>[^"]*)" '
    r'dev="(?P<dev>[^"]*)" comm="(?P<comm>.*?)"'
)
# every event on the console, also one that EVENT cannot read: cut by a
# newline in a name, or by the kernel's limit on the length of a message
LIVE = re.compile(r"\] lk(?:_rcu)?: \(")
STATS = re.compile(
    r"TRACE-STATS lines=(?P<lines>\d+) events=(?P<events>\d+) "
    r"broken=(?P<broken>\d+) "
    r"overrun=(?P<overrun>\d+) dropped=(?P<dropped>\d+) "
    r"misses=(?P<misses>\d+) faults=(?P<faults>\d+) root=(?P<root>[\w-]*)\."
)
CONTROL = "nonux-control"


def load_forbidden(path):
    with open(path, "rb") as f:
        paths = [e["path"] for e in tomllib.load(f)["forbidden"]]
    # /usr/local is inside /usr
    return [p for p in paths if not any(p.startswith(q + "/") for q in paths)]


def load_allowed(path):
    """{(program, path): reason}"""
    out = {}
    with open(path, "rb") as f:
        entries = tomllib.load(f).get("allow", [])
    for e in entries:
        if set(e) != {"program", "path", "reason"} or not all(e.values()):
            raise ValueError(f"{path}: program, path and reason are needed: {e}")
        key = (e["program"], e["path"])
        if key in out:
            raise ValueError(f"{path}: listed twice: {key}")
        out[key] = e["reason"]
    return out


def inside(path, forbidden):
    return any(path == f or path.startswith(f + "/") for f in forbidden)


def read_log(text, forbidden):
    """(hits, problems) of one boot; hits is a set of (program, path)."""
    text = text.replace("\r", "")
    stats = STATS.findall(text)
    if len(stats) != 1 or "TRACE-END-42" not in text:
        return set(), ["no complete report of the tracer"]
    stats = STATS.search(text).groupdict()
    problems = [
        f"{k}={stats[k]}: events were lost or cannot be read"
        for k in ("broken", "overrun", "dropped", "misses", "faults")
        if stats[k] != "0"
    ]
    if not stats["root"]:
        problems.append("the kernel's lookup of /bin/init is not in the trace")

    wanted = {f"{f}/{CONTROL}" for f in forbidden} | {
        f"/usr/{CONTROL}-{k}"
        for k in ("relative", "dots", "link", "console", "shutdown")
    }
    wanted.add("lk /media")
    hits, controls, lines, live = set(), set(), 0, 0
    for m in EVENT.finditer(text):
        lines += bool(m["buffer"])
        live += not m["buffer"]
        if m["dev"] != stats["root"]:
            continue  # the top of another filesystem, such as /run/usr
        if m["parent"] == "/":
            path = "/" + m["name"]
        elif m["up"] == "/":
            path = f"/{m['parent']}/{m['name']}"
        else:
            continue
        path = re.sub("/+", "/", path).rstrip("/")
        if not inside(path, forbidden):
            continue
        # only the exact lookups of guest-trace.sh: a program or a file with
        # a similar name must not hide a lookup
        if m["comm"] == CONTROL and path == "/media":
            controls.add(f"{m['probe']} {path}")
        elif path in wanted:
            # these two from the kernel's messages only: the buffer may have
            # them too
            if not (path.endswith(("-console", "-shutdown")) and m["buffer"]):
                controls.add(path)
        else:
            hits.add((m["comm"], path))
    if lines != int(stats["lines"]):
        problems.append(f"{lines} lines read of the {stats['lines']} printed")
    n = len(LIVE.findall(text))
    if live != n:
        problems.append(f"{live} of the {n} events on the console can be read")
    problems += [f"control not seen: {c}" for c in sorted(wanted - controls)]
    return hits, problems


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.partition("\n")[0])
    ap.add_argument("--hier", default=HERE.parents[1] / "docs/hier.toml")
    ap.add_argument("--allow", default=HERE / "allow.toml")
    ap.add_argument("logs", nargs="+", type=pathlib.Path)
    args = ap.parse_args(argv)
    forbidden = load_forbidden(args.hier)
    allowed = load_allowed(args.allow)

    bad = False
    seen = {}
    for log in args.logs:
        hits, problems = read_log(log.read_text(errors="replace"), forbidden)
        for p in problems:
            bad = True
            print(f"   ERROR: {log.name}: {p}")
        for h in hits:
            seen.setdefault(h, []).append(log.name)
    for hit in sorted(seen):
        if hit not in allowed:
            bad = True
            where = seen[hit][0]
            if len(seen[hit]) > 1:
                where += f" and {len(seen[hit]) - 1} more"
            print(f"   ERROR: {hit[0]} looked up {hit[1]} ({where})")
    for prog, path in sorted(set(allowed) - set(seen)):
        print(f"   note: not seen, remove it from allow.toml?: {prog} {path}")
    print(
        f"   {len(args.logs)} boots traced, {len(seen)} different lookups of "
        f"forbidden paths, {len(set(seen) & set(allowed))} of them allowed"
    )
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
