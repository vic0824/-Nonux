#!/usr/bin/env python3
"""Inventory of the references to /usr in a cports checkout.

Usage:
    usr_inventory.py CPORTS_DIR [--csv FILE] [--md FILE]
                     [--core-md FILE] [--packages FILE]

Scans cbuild, the templates and the files that come with them (patches,
files/), classifies every line that mentions `usr` and produces a full CSV,
a Markdown summary and the file:line list of the places in cbuild.

Categories:
    A   cbuild: build styles, utils, hooks, profiles (to be parametrized)
    B   cbuild: template helpers in core/template.py
    C   template: literal path relative to the destdir ("usr/bin/foo")
    D1  template: configure argument (--foo=/usr..., -DFOO=/usr...)
    D2  template: absolute path in other logic (env, sed, symlink, ...)
    E   patch: added lines that contain /usr
    G   auxiliary package files (files/, scripts, services)
"""

import argparse
import collections
import csv
import pathlib
import re
import sys

# `usr` as a path component: "/usr", "usr/...", or the string "usr"
USR = re.compile(r"""(?<![\w.-])/?usr/|(?<![\w.-])/usr\b|["']usr["']""")
REL_LITERAL = re.compile(r"""["']usr(/|["'])""")
CFG_ARG = re.compile(r"""=\s*/?usr\b|=\{?[\w.]*\}?/usr\b""")

REPOS = ("main", "user")

DESCR = {
    "A": "cbuild: build styles, utils, hooks, profiles",
    "B": "cbuild: template helpers (core/template.py)",
    "C": "template: literal path relative to the destdir",
    "D1": "template: configure argument",
    "D2": "template: absolute path in other logic",
    "E": "patch: added lines with /usr",
    "G": "auxiliary package files",
}

Hit = collections.namedtuple("Hit", "cat pkg path line text")


def read_lines(path):
    try:
        return path.read_text(encoding="utf-8").splitlines()
    except (UnicodeDecodeError, OSError):
        return []


def classify_template_line(text):
    if REL_LITERAL.search(text):
        return "C"
    if CFG_ARG.search(text):
        return "D1"
    return "D2"


def scan_python(path, rel, pkg, catfn):
    for n, text in enumerate(read_lines(path), 1):
        s = text.strip()
        if not s or s.startswith("#") or not USR.search(s):
            continue
        yield Hit(catfn(s), pkg, rel, n, s)


def scan_plain(path, rel, pkg, cat, added_only=False):
    for n, text in enumerate(read_lines(path), 1):
        if added_only and (not text.startswith("+") or text.startswith("+++")):
            continue
        if USR.search(text):
            yield Hit(cat, pkg, rel, n, text.strip())


def scan(root):
    cb = root / "src" / "cbuild"
    for p in sorted(cb.rglob("*.py")):
        rel = p.relative_to(root).as_posix()
        cat = "B" if rel.endswith("core/template.py") else "A"
        yield from scan_python(p, rel, "", lambda _s, c=cat: c)

    for repo in REPOS:
        base = root / repo
        if not base.is_dir():
            continue
        for d in sorted(base.iterdir()):
            # subpackages are symlinks to the main package's directory
            if d.is_symlink() or not d.is_dir():
                continue
            pkg = f"{repo}/{d.name}"
            for p in sorted(d.rglob("*")):
                if not p.is_file() or p.is_symlink():
                    continue
                rel = p.relative_to(root).as_posix()
                if p.name == "template.py" and p.parent == d:
                    yield from scan_python(p, rel, pkg, classify_template_line)
                elif "patches" in p.relative_to(d).parts:
                    yield from scan_plain(p, rel, pkg, "E", added_only=True)
                elif p.name != "update.py":
                    yield from scan_plain(p, rel, pkg, "G")


def count_packages(root):
    n = {}
    for repo in REPOS:
        base = root / repo
        if base.is_dir():
            n[repo] = sum(
                1 for d in base.iterdir() if d.is_dir() and not d.is_symlink()
            )
    return n


def summary_md(hits, totals, wanted):
    out = ["## Summary by category", ""]
    out += ["| Cat. | Description | Lines | Files | Packages |", "|---|---|---:|---:|---:|"]
    for cat, descr in DESCR.items():
        hs = [h for h in hits if h.cat == cat]
        out.append(
            f"| {cat} | {descr} | {len(hs)} | {len({h.path for h in hs})} "
            f"| {len({h.pkg for h in hs if h.pkg}) or '—'} |"
        )
    out += ["", "## Packages affected", ""]
    out += ["| Repo | Templates | With at least one reference | Category C only |", "|---|---:|---:|---:|"]
    bypkg = collections.defaultdict(collections.Counter)
    for h in hits:
        if h.pkg:
            bypkg[h.pkg][h.cat] += 1
    for repo, tot in totals.items():
        mine = {p: c for p, c in bypkg.items() if p.startswith(repo + "/")}
        only_c = sum(1 for c in mine.values() if set(c) == {"C"})
        out.append(f"| {repo} | {tot} | {len(mine)} | {only_c} |")

    if wanted:
        out += ["", "## Packages of the minimal system", ""]
        out += ["| Package | C | D1 | D2 | E | G | Total |", "|---|---:|---:|---:|---:|---:|---:|"]
        tot = collections.Counter()
        for name in wanted:
            c = bypkg.get(name)
            if c is None:
                state = "missing" if name not in ALL_PKGS else "0"
                out.append(f"| {name} | | | | | | {state} |")
                continue
            tot.update(c)
            out.append(
                f"| {name} | {c['C']} | {c['D1']} | {c['D2']} | {c['E']} "
                f"| {c['G']} | {sum(c.values())} |"
            )
        out.append(
            f"| **Total** | {tot['C']} | {tot['D1']} | {tot['D2']} | {tot['E']} "
            f"| {tot['G']} | {sum(tot.values())} |"
        )

    out += ["", "## The 20 packages with the most references", ""]
    out += ["| Package | Lines |", "|---|---:|"]
    top = sorted(bypkg.items(), key=lambda kv: -sum(kv[1].values()))[:20]
    out += [f"| {p} | {sum(c.values())} |" for p, c in top]
    return "\n".join(out) + "\n"


def core_md(hits):
    out = ["| Cat. | File:line | Text |", "|---|---|---|"]
    for h in hits:
        if h.cat in ("A", "B"):
            text = h.text.replace("|", "\\|")
            out.append(f"| {h.cat} | `{h.path}:{h.line}` | `{text}` |")
    return "\n".join(out) + "\n"


ALL_PKGS = set()


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("cports", type=pathlib.Path)
    ap.add_argument("--csv", type=pathlib.Path)
    ap.add_argument("--md", type=pathlib.Path)
    ap.add_argument("--core-md", type=pathlib.Path)
    ap.add_argument("--packages", type=pathlib.Path, help="list of packages, one per line")
    args = ap.parse_args(argv)

    root = args.cports.resolve()
    if not (root / "src" / "cbuild").is_dir():
        ap.error(f"{root} does not look like a cports checkout")

    hits = list(scan(root))
    totals = count_packages(root)
    for repo in totals:
        ALL_PKGS.update(
            f"{repo}/{d.name}"
            for d in (root / repo).iterdir()
            if d.is_dir() and not d.is_symlink()
        )

    wanted = []
    if args.packages:
        wanted = [
            ln.strip()
            for ln in args.packages.read_text().splitlines()
            if ln.strip() and not ln.startswith("#")
        ]

    if args.csv:
        with args.csv.open("w", newline="") as f:
            w = csv.writer(f)
            w.writerow(Hit._fields)
            w.writerows(hits)
    md = summary_md(hits, totals, wanted)
    if args.md:
        args.md.write_text(md)
    else:
        sys.stdout.write(md)
    if args.core_md:
        args.core_md.write_text(core_md(hits))
    return 0


if __name__ == "__main__":
    sys.exit(main())
