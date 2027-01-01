#!/usr/bin/env python3
"""Looks for forbidden paths in built packages (docs/phase-3-audit.md).

Reads .apk files and sorts every path forbidden by docs/hier.toml that it
finds in them into
  - documentation: manual pages, /share/doc, translations, licenses, and
    comments in text files;
  - debug: parts of an ELF file that are not loaded into memory;
  - functional: everything else, which a program could use.
Fails on a functional path that is not in exceptions.toml with a reason, and
on anything it could not read.

Usage: path_audit.py [--hier FILE] [--exceptions FILE] [--report FILE]
                     APK_OR_DIRECTORY...
Needs apk and zstd.
"""

import argparse
import collections
import concurrent.futures
import fnmatch
import gzip
import lzma
import os
import pathlib
import re
import struct
import subprocess
import sys
import tempfile
import tomllib

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parents[1]
DOCS = ("share/man/", "share/doc/", "share/info/", "share/locale/", "share/licenses/")
ZSTD = b"\x28\xb5\x2f\xfd"
# printable text, as strings(1): a path in a binary is looked for in these
STRING = re.compile(rb"[\x20-\x7e\t]{4,}")
# forbidden at the top, and usual names further down
COMMON = {"lib64", "lib32", "media", "opt", "srv"}
# what ends a path inside a longer text
TAIL = rb"[^\x00-\x20\"'`<>,;:()\[\]{}|\\=*?$&#]*"


class AuditError(Exception):
    pass


def load_forbidden(path):
    with open(path, "rb") as f:
        paths = [e["path"] for e in tomllib.load(f)["forbidden"]]
    # /usr/local is inside /usr
    return [p for p in paths if not any(p.startswith(q + "/") for q in paths)]


def path_pattern(forbidden):
    """A forbidden path anywhere in a text: also in -L/usr/lib, in
    ${ROOT}/usr/bin, and at the end of a longer string, which a linker may
    share with a shorter one. Names that are common inside other paths
    (kernel/drivers/media) only at the start of a path, and relative ones
    (usr/lib, opened from the root directory) only at the start of a word."""
    names = sorted(p[1:] for p in forbidden)
    common = [n for n in names if n in COMMON]

    def alt(words):
        return b"(?:" + b"|".join(re.escape(w.encode()) for w in words) + b")"

    end = rb"(?![\w.+-])" + TAIL
    start = rb"(?:(?<![\w.+/-])|(?<=-[LI]))/+"
    return re.compile(
        rb"/+" + alt(n for n in names if n not in COMMON) + end
        + rb"|" + start + alt(common) + end
        + rb"|(?<![\w./+-])" + alt(n for n in names if n not in COMMON) + rb"/(?=\w)" + TAIL
    )


def load_exceptions(path):
    """List of (package, [file patterns], {paths}, reason)."""
    out = []
    with open(path, "rb") as f:
        entries = tomllib.load(f).get("allow", [])
    for e in entries:
        if set(e) != {"package", "files", "paths", "reason"} or not all(e.values()):
            raise ValueError(f"{path}: package, files, paths and reason are needed: {e}")
        if any(isinstance(e[k], str) for k in ("files", "paths")):
            raise ValueError(f"{path}: files and paths are lists: {e}")
        out.append((e["package"], e["files"], e["paths"], e["reason"]))
    return out


def clean(raw):
    """The path as the exceptions name it."""
    p = re.sub("/+", "/", raw.decode(errors="replace")).rstrip("/.")
    return p if p.startswith("/") else p or "/"


def unloaded(data):
    """[(start, end)] of the sections of an ELF file that are not loaded:
    debug information and compiler notes."""
    if data[5] != 1 or data[4] not in (1, 2):
        return []  # not little endian: everything counts as loaded
    if data[4] == 2:
        (shoff,), (entsize, num) = (
            struct.unpack_from("<Q", data, 0x28),
            struct.unpack_from("<HH", data, 0x3A),
        )
        fmt = "<IIQQQQ"
    else:
        (shoff,), (entsize, num) = (
            struct.unpack_from("<I", data, 0x20),
            struct.unpack_from("<HH", data, 0x2E),
        )
        fmt = "<IIIIII"
    out = []
    for i in range(num):
        _, kind, flags, _, off, size = struct.unpack_from(fmt, data, shoff + i * entsize)
        # 8: no data in the file; 2: loaded
        if kind != 8 and not flags & 2:
            out.append((off, off + size))
    return out


def ar_members(data):
    """(offset, size) of the members of a static library."""
    pos = 8
    while pos + 60 <= len(data):
        try:
            size = int(data[pos + 48 : pos + 58])
        except ValueError:
            raise AuditError("broken static library") from None
        yield pos + 60, size
        pos += 60 + size + size % 2


def kernel_payload(data):
    """The uncompressed kernel inside a bzImage, or None."""
    if data[0x202:0x206] != b"HdrS":
        return None
    (off, length) = struct.unpack_from("<II", data, 0x248)
    start = (data[0x1F1] + 1) * 512 + off
    # the last four bytes are the size of the kernel
    part = data[start : start + length - 4]
    if not part.startswith(ZSTD):
        raise AuditError("kernel not compressed with zstd")
    return subprocess.run(["zstd", "-dcq"], input=part, check=True, capture_output=True).stdout


def in_comment(name, line, pos, c_comments):
    """Whether position pos of a text line is in a comment."""
    if c_comments is not None:
        return any(a <= pos < b for a, b in c_comments)
    return line.lstrip().startswith(b"#") and not line.startswith(b"#!")


def find(name, data, pattern):
    """Yields (category, path, line) for the contents of one file."""
    if data.startswith(b"\x7fELF"):
        off = unloaded(data)
        for s in STRING.finditer(data):
            for m in pattern.finditer(s[0]):
                debug = any(a <= s.start() < b for a, b in off)
                yield "debug" if debug else "functional", clean(m[0]), s[0]
    elif data.startswith(b"!<arch>\n"):
        for start, size in ar_members(data):
            yield from find(name, data[start : start + size], pattern)
    elif b"\0" in data:
        for s in STRING.finditer(data):
            for m in pattern.finditer(s[0]):
                yield "functional", clean(m[0]), s[0]
    else:
        comments = None
        if name.endswith((".h", ".c", ".hpp")):
            comments = [
                m.span() for m in re.finditer(rb"/\*.*?\*/|//[^\n]*", data, re.DOTALL)
            ]
        start = 0
        for line in data.split(b"\n"):
            for m in pattern.finditer(line):
                pos = start + m.start()
                doc = in_comment(name, line, pos, comments)
                yield "documentation" if doc else "functional", clean(m[0]), line
            start += len(line) + 1


def decompress(data):
    if data.startswith(b"\x1f\x8b"):
        return gzip.decompress(data)
    if data.startswith(b"\xfd7zXZ\0"):
        return lzma.decompress(data)
    return data


def audit_tree(top, pattern):
    """[(category, file, path, text)] of an extracted package."""
    top = pathlib.Path(top)
    # all at once: a kernel has thousands of modules. One that cannot be
    # decompressed stays as it is, and is an error below
    packed = [p for p in top.rglob("*.zst") if p.is_file() and not p.is_symlink()]
    if packed:
        with tempfile.NamedTemporaryFile("w") as lst:
            lst.write("".join(f"{p}\n" for p in packed))
            lst.flush()
            subprocess.run(
                ["zstd", "-dq", "--rm", "--filelist", lst.name],
                check=False,
                capture_output=True,
            )
    out = []
    for dirpath, dirs, files in os.walk(top):
        for n in sorted(dirs) + sorted(files):
            p = pathlib.Path(dirpath, n)
            rel = str(p.relative_to(top))
            name = f"/{rel}"
            for m in pattern.finditer(name.encode()):
                # only from the top: /share/usr is not /usr
                if m.start() == 0:
                    out.append(("functional", name, clean(m[0]), "the file itself"))
            if p.is_symlink():
                target = os.readlink(p)
                full = os.path.normpath(os.path.join("/", os.path.dirname(rel), target))
                m = pattern.match(full.encode())
                if m:
                    out.append(("functional", name, clean(m[0]), f"link to {target}"))
                continue
            if not p.is_file():
                continue
            data = p.read_bytes()
            if data.startswith(ZSTD):
                raise AuditError(f"{name}: cannot be decompressed")
            try:
                data = kernel_payload(data) or decompress(data)
            except (OSError, EOFError, lzma.LZMAError, subprocess.SubprocessError) as e:
                raise AuditError(f"{name}: {e}") from None
            doc = rel.startswith(DOCS)
            seen = set()
            for cat, path, text in find(name, data, pattern):
                if doc:
                    cat = "documentation"
                if (cat, path) not in seen:
                    seen.add((cat, path))
                    text = text.decode(errors="replace").strip()
                    out.append((cat, name, path, text[:160]))
    return out


def package_name(apk):
    m = re.fullmatch(r"(.+)-[^-]+-r\d+\.apk", os.path.basename(apk))
    if not m:
        raise AuditError("not the file name of a package")
    return m[1]


def audit_package(job):
    """(package, findings, error)"""
    apk, forbidden = job
    try:
        name = package_name(apk)
        with tempfile.TemporaryDirectory(prefix="path-audit.") as tmp:
            r = subprocess.run(
                ["apk", "extract", "--allow-untrusted", "--no-chown", "--destination", tmp, apk],
                check=False,
                capture_output=True,
                text=True,
            )
            if r.returncode:
                raise AuditError(f"apk cannot extract it: {r.stderr.strip()}")
            return name, audit_tree(tmp, path_pattern(forbidden)), None
    except (AuditError, OSError, struct.error) as e:
        return os.path.basename(apk), [], str(e)


def judge(findings, exceptions):
    """(bad, used): the functional findings with no exception, and for each
    exception the paths of it that were found."""
    bad = []
    used = collections.defaultdict(set)
    for pkg, cat, name, path, text in findings:
        if cat != "functional":
            continue
        ok = False
        for i, (p, files, paths, _) in enumerate(exceptions):
            if p == pkg and path in paths:
                hit = [f for f in files if fnmatch.fnmatchcase(name, f)]
                if hit:
                    ok = True
                    used[i].update([("path", path), *(("file", f) for f in hit)])
        if not ok:
            bad.append((pkg, name, path, text))
    return bad, used


def report(names, findings, exceptions, used, bad):
    """Markdown for the summary of a CI run."""
    count = collections.Counter(f[1] for f in findings)
    out = [
        "## Forbidden paths in the built packages",
        "",
        f"{len(names)} packages. Paths, each counted once for each file:",
        "",
        "| Kind | Paths |",
        "|------|-------|",
        f"| Functional, not listed (errors) | {len(bad)} |",
        f"| Functional, on the list with a reason | {count['functional'] - len(bad)} |",
        f"| Debug information | {count['debug']} |",
        f"| Documentation and comments | {count['documentation']} |",
        "",
    ]
    if bad:
        out += ["### Errors", "", "| Package | File | Path |", "|---|---|---|"]
        out += [f"| {p} | `{f}` | `{x}` |" for p, f, x, _ in bad]
        out.append("")
    out += ["### The list", "", "| Package | Files | Paths | Reason |", "|---|---|---|---|"]
    for i, (p, files, paths, reason) in enumerate(exceptions):
        if i in used:
            row = " ".join(f"`{f}`" for f in files), " ".join(f"`{x}`" for x in paths)
            out.append(f"| {p} | {row[0]} | {row[1]} | {reason} |")
    return "\n".join(out) + "\n"


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.partition("\n")[0])
    ap.add_argument("--hier", default=ROOT / "docs/hier.toml")
    ap.add_argument("--exceptions", default=HERE / "exceptions.toml")
    ap.add_argument("--report", type=pathlib.Path, help="write a summary in Markdown")
    ap.add_argument("packages", nargs="+", type=pathlib.Path)
    args = ap.parse_args(argv)
    forbidden = load_forbidden(args.hier)
    exceptions = load_exceptions(args.exceptions)

    apks = []
    for p in args.packages:
        apks += sorted(p.rglob("*.apk")) if p.is_dir() else [p]
    # debug packages have nothing but debug information
    apks = [a for a in apks if not re.search(r"-dbg-[^-]+-r\d+\.apk$", a.name)]
    if not apks:
        print("   ERROR: no packages to audit")
        return 1

    findings, names, errors = [], [], []
    with concurrent.futures.ProcessPoolExecutor() as pool:
        jobs = [(str(a), forbidden) for a in apks]
        for name, found, error in pool.map(audit_package, jobs):
            names.append(name)
            findings += [(name, *f) for f in found]
            if error:
                errors.append(f"{name}: {error}")

    bad, used = judge(findings, exceptions)
    for e in errors:
        print(f"   ERROR: {e}")
    for pkg, name, path, text in bad:
        print(f"   ERROR: {pkg}: {name} has {path}: {text}")
    for i, (pkg, files, paths, _) in enumerate(exceptions):
        if pkg not in names:
            continue  # not built in this run
        for kind, values in (("file", files), ("path", paths)):
            for v in values:
                if (kind, v) not in used[i]:
                    print(f"   note: not found, remove it from the exceptions?: {pkg} {v}")
    count = collections.Counter(f[1] for f in findings)
    print(
        f"   {len(names)} packages: {count['functional']} functional paths, "
        f"{len(bad)} of them not listed; {count['debug']} in debug information, "
        f"{count['documentation']} in documentation and comments"
    )
    if args.report:
        args.report.write_text(report(names, findings, exceptions, used, bad))
    return 1 if bad or errors else 0


if __name__ == "__main__":
    sys.exit(main())
