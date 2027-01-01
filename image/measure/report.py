#!/usr/bin/env python3
"""Puts the results of image/measure.sh into the documentation (D-25).

Writes docs/measurements.json and the tables between the markers of
docs/measurements.md and README.md. With --if-changed it writes nothing
unless a number left its range: the exit status is 0 if the files were
written, 3 if there was nothing to say.
"""

import argparse
import json
import sys
from pathlib import Path

NAMES = {
    "nonux": "Nonux",
    "chimera-minimal": "Chimera, minimal",
    "chimera": "Chimera, default install",
}
BEGIN, END = "<!-- measurements:begin -->", "<!-- measurements:end -->"
# how far a number may move before it is worth a pull request. Chimera's
# packages change every day, and nobody here decides that: only a large
# change counts. Time depends on the runner's processor. Times and memory are
# compared by their medians
TOLERANCE = {
    "nonux": {"packages": 0, "shell_lines": 0, "disk_kib": 0.02, "memory_kib": 0.1, "boot_s": 0.3},
    "chimera": {
        "packages": 0.1, "shell_lines": 0.1, "disk_kib": 0.1, "memory_kib": 0.2, "boot_s": 0.3
    },
}
WORDS = {
    "packages": ("packages", 1, ""),
    "shell_lines": ("lines of shell at boot", 1, ""),
    "disk_kib": ("disk space", 1024, " MiB"),
    "memory_kib": ("idle memory", 1024, " MiB"),
    "boot_s": ("time to login", 1, " s"),
}


def mib(kib):
    return f"{kib / 1024:,.0f} MiB"


def ranged(value, scale=1, unit="", digits=0):
    low, mid, high = (value[k] / scale for k in ("min", "median", "max"))
    return f"{mid:,.{digits}f}{unit} ({low:,.{digits}f}–{high:,.{digits}f})"


ROWS = [
    ("Packages installed", lambda s: f"{s['packages']}"),
    ("Disk space", lambda s: mib(s["disk_kib"])),
    ("Time from kernel to login", lambda s: ranged(s["boot_s"], 1, " s", 1)),
    ("Memory in use when idle", lambda s: ranged(s["memory_kib"], 1024, " MiB")),
    ("Lines of shell run at boot", lambda s: f"{s['shell_lines']:,}"),
]
DETAILS = [
    ("Kernel and its modules", lambda s: mib(s["kernel_kib"])),
    ("Initramfs", lambda s: mib(s["initramfs_kib"]) if s["initramfs_kib"] else "none"),
    # an empty directory is no firmware
    ("Firmware", lambda s: mib(s["firmware_kib"]) if s["firmware_kib"] > 1024 else "none"),
    ("Everything else on disk", lambda s: mib(
        s["disk_kib"] - s["kernel_kib"] - s["initramfs_kib"] - s["firmware_kib"])),
    ("Kernel, until it starts the first program", lambda s: ranged(s["kernel_s"], 1, " s", 1)),
    ("Shell files read at boot", lambda s: f"{s['shell_scripts']}"),
    ("Lines of shell in the initramfs", lambda s: f"{s['shell_lines_initramfs']:,}"),
    ("Kernel version", lambda s: s["kernel_version"]),
]


def table(results, rows):
    systems = [s for s in NAMES if s in results["systems"]]
    out = ["| | " + " | ".join(NAMES[s] for s in systems) + " |",
           "|---|" + "---:|" * len(systems)]
    for title, cell in rows:
        out.append(f"| {title} | " + " | ".join(cell(results["systems"][s]) for s in systems) + " |")
    return "\n".join(out)


def conditions(results):
    how = "with KVM" if results["accel"] == "kvm" else "WITHOUT KVM: the times mean nothing"
    return (f"Measured on {results['date']} ({results['nonux_release']}) "
            f"in QEMU {how} (2 processors, 1 GiB of memory, "
            f"{results['cpu']}); median of {results['runs']} boots, lowest and highest in brackets.")


def put(path, text):
    old = path.read_text()
    if old.count(BEGIN) != 1 or old.count(END) != 1:
        raise SystemExit(f"ERROR: {path} must have one {BEGIN} and one {END}")
    head, rest = old.split(BEGIN)
    path.write_text(f"{head}{BEGIN}\n{text}\n{END}{rest.split(END)[1]}")


def middle(value):
    return value["median"] if isinstance(value, dict) else value


def changes(old, new):
    """The numbers that left their range, in words."""
    out = []
    for system, name in NAMES.items():
        a, b = old["systems"].get(system), new["systems"].get(system)
        if a is None or b is None:
            if a is not b:
                out.append(f"{name}: {'new' if a is None else 'no longer measured'}")
            continue
        for key, tolerance in TOLERANCE["nonux" if system == "nonux" else "chimera"].items():
            x, y = middle(a[key]), middle(b[key])
            if abs(y - x) > tolerance * x:
                title, scale, unit = WORDS[key]
                out.append(f"{name}: {title} from {x / scale:,.4g}{unit} to {y / scale:,.4g}{unit}")
    return out


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("results", type=Path)
    parser.add_argument("--repo", type=Path, default=Path(__file__).resolve().parents[2])
    parser.add_argument("--if-changed", action="store_true")
    parser.add_argument("--print", action="store_true", help="print the tables, write nothing")
    a = parser.parse_args()
    new = json.loads(a.results.read_text())
    both = (f"{conditions(new)}\n\n{table(new, ROWS)}\n\n"
            f"In more detail:\n\n{table(new, DETAILS)}")
    if a.print:
        print(both)
        return 0
    if (new["accel"] != "kvm" or new["nonux_release"] == "local"
            or set(new["systems"]) != set(NAMES)):
        raise SystemExit("ERROR: only a run with KVM, published packages and all the systems "
                         "can go into the documentation")
    stored = a.repo / "docs/measurements.json"
    if stored.exists() and a.if_changed:
        found = changes(json.loads(stored.read_text()), new)
        if not found:
            print("Every number is in its range.")
            return 3
        print("\n".join(f"- {c}" for c in found))
    put(a.repo / "docs/measurements.md", both)
    put(a.repo / "README.md", f"{table(new, ROWS)}\n\n{conditions(new)}")
    stored.write_text(json.dumps(new, indent=2) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
