"""The copy of <paths.h> in cbuild matches the musl patch (decision D-28).

cbuild compiles packages against src/cbuild/misc/nonux-include/paths.h;
musl installs the header from main/musl/patches-nonux. The musl build
compares the two, but only when musl is built: this test catches an edit
to one of them alone. It is skipped while the cports submodule points to a
commit without the copy.
"""

import pathlib
import re

import pytest

CPORTS = pathlib.Path(__file__).resolve().parents[2] / "cports"
COPY = CPORTS / "src/cbuild/misc/nonux-include/paths.h"
PATCHES = CPORTS / "main/musl/patches-nonux"


def _paths_h_hunks():
    lines = []
    for patch in sorted(PATCHES.glob("*.patch")):
        section = None
        for ln in patch.read_text().splitlines():
            if ln.startswith("diff --git"):
                section = ln.endswith("include/paths.h")
            elif section and ln[:1] in "+-" and not ln.startswith(("+++", "---")):
                lines.append(ln)
    return lines


@pytest.mark.skipif(not COPY.is_file(), reason="cports without the copy")
def test_copy_has_the_patched_macros():
    copy = COPY.read_text().splitlines()
    hunks = _paths_h_hunks()
    assert hunks, "no hunk for include/paths.h in the musl patches"
    for ln in hunks:
        if ln.startswith("+"):
            assert ln[1:] in copy, f"missing in the copy: {ln[1:]}"
        else:
            assert ln[1:] not in copy, f"still in the copy: {ln[1:]}"


@pytest.mark.skipif(not COPY.is_file(), reason="cports without the copy")
def test_copy_names_no_forbidden_directory():
    text = COPY.read_text()
    assert not re.search(r'"/(usr|sbin)/|"/var/(run|tmp|lock)/', text)
