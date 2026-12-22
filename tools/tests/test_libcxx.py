"""The C++ runtime of the image (main/nonux-libcxx in cports, D-40).

nonux-libcxx builds libc++, libc++abi and libunwind on their own, while the
headers that programs are compiled with come from main/llvm23: the two must
have the same sources, patches and options. These tests catch, without a
build, a sync that updates only llvm23, and an image that goes back to
depending on LLVM. They are skipped while the cports submodule points to a
commit without nonux-libcxx.
"""

import pathlib
import re

import pytest

ROOT = pathlib.Path(__file__).resolve().parents[2]
MAIN = ROOT / "cports/main"
LIBCXX = MAIN / "nonux-libcxx"
LLVM = MAIN / "llvm23"

pytestmark = pytest.mark.skipif(
    not (LIBCXX / "template.py").is_file(), reason="cports without nonux-libcxx"
)

# options that only choose what to build and install, not how
ONLY_LIBCXX = re.compile(
    r"-D(LIBCXX|LIBCXXABI|LIBUNWIND)_"
    r"(ENABLE_STATIC|INSTALL_\w+|INCLUDE_(TESTS|BENCHMARKS))="
)


def _field(pkg, name):
    text = (pkg / "template.py").read_text()
    m = re.search(rf'^{name} = "([^"]+)"$', text, re.MULTILINE)
    assert m, f"{name} not found in {pkg.name}"
    return m[1]


def _runtime_options(pkg):
    text = (pkg / "template.py").read_text()
    return {
        o
        for o in re.findall(r'"(-D(?:LIBCXX|LIBCXXABI|LIBUNWIND)_[^"]+)"', text)
        if not ONLY_LIBCXX.match(o)
    }


@pytest.mark.parametrize("name", ["pkgver", "sha256"])
def test_same_source_as_llvm(name):
    assert _field(LIBCXX, name) == _field(LLVM, name)


def test_same_options_as_llvm():
    options = _runtime_options(LLVM)
    assert options, "no libc++ options found in llvm23"
    assert _runtime_options(LIBCXX) == options


def test_same_patches_as_llvm():
    patches = LIBCXX / "patches"
    assert patches.is_symlink()
    assert patches.resolve() == (LLVM / "patches").resolve()


def test_image_is_built_without_llvm():
    boot = (ROOT / ".github/workflows/boot.yml").read_text()
    m = re.search(r"for p in (.*?); do", boot, re.DOTALL)
    assert m, "list of packages not found in boot.yml"
    built = m[1].replace("\\\n", " ").split()
    assert "nonux-libcxx" in built
    assert not [p for p in built if re.match(r"llvm|clang", p)]
