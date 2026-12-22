"""The C++ runtime of the image (main/nonux-libcxx in cports, D-40).

nonux-libcxx builds libc++, libc++abi and libunwind on their own, and
main/llvm23 leaves them out but still packages their headers and static
libraries: the two must have the same sources, patches and options. These
tests catch, without a build, a sync that updates only llvm23, and an image
that goes back to depending on LLVM. They are skipped while the cports
submodule points to a commit without nonux-libcxx.
"""

import ast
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

RUNTIMES = ("libunwind", "libcxxabi", "libcxx")
# options that only choose what to build and install, or where
NOT_COMPARED = re.compile(
    r"(LIBCXX|LIBCXXABI|LIBUNWIND)_"
    r"(ENABLE_STATIC|INSTALL_\w+|INCLUDE_(TESTS|BENCHMARKS))"
)
# passed by llvm23 to every runtime; it changes only where headers go
RUNTIMES_CMAKE_ARGS = "-DCMAKE_INSTALL_INCLUDEDIR=/include"


def _tree(pkg):
    return ast.parse((pkg / "template.py").read_text())


def _field(pkg, name):
    """Value of a top-level assignment (comments are not seen)."""
    for node in _tree(pkg).body:
        if isinstance(node, ast.Assign) and ast.unparse(node.targets[0]) == name:
            return ast.literal_eval(node.value)
    raise AssertionError(f"{name} not found in {pkg.name}")


def _options(pkg):
    """Every constant -DNAME=VALUE of the template, in any branch."""
    opts = {}
    for node in ast.walk(_tree(pkg)):
        if isinstance(node, ast.Constant) and isinstance(node.value, str):
            m = re.fullmatch(r"-D(\w+)=(.*)", node.value, re.DOTALL)
            if m:
                opts[m[1]] = m[2]
    return opts


def _runtime_options(pkg):
    return {
        k: v
        for k, v in _options(pkg).items()
        if re.match(r"(LIBCXX|LIBCXXABI|LIBUNWIND)_|CMAKE_BUILD_TYPE$", k)
        and not NOT_COMPARED.fullmatch(k)
    }


@pytest.mark.parametrize("name", ["pkgver", "sha256", "hardening"])
def test_same_field_as_llvm(name):
    assert _field(LIBCXX, name) == _field(LLVM, name)


def test_same_compiler_flags_as_llvm():
    ours, theirs = (
        {k: v for k, v in _field(p, "tool_flags").items() if v} for p in (LIBCXX, LLVM)
    )
    assert ours == theirs


def test_same_options_as_llvm():
    options = _runtime_options(LLVM)
    assert len(options) > 5, "libc++ options not found in llvm23"
    assert _runtime_options(LIBCXX) == options
    assert _options(LLVM)["RUNTIMES_CMAKE_ARGS"] == RUNTIMES_CMAKE_ARGS, (
        "llvm23 passes something new to the runtimes: does nonux-libcxx need it?"
    )


def test_only_the_three_libraries():
    options = _options(LIBCXX)
    assert sorted(options["LLVM_ENABLE_RUNTIMES"].split(";")) == sorted(RUNTIMES)
    for lib in ("LIBCXX", "LIBCXXABI", "LIBUNWIND"):
        assert options[f"{lib}_ENABLE_STATIC"] == "OFF"
        assert options[f"{lib}_INSTALL_HEADERS"] == "OFF"


def test_llvm_leaves_the_libraries_out():
    """In post_install of llvm23, under `if _merged:`."""
    removed = {
        ast.unparse(call.args[0]).strip("'")
        for func in _tree(LLVM).body
        if isinstance(func, ast.FunctionDef) and func.name == "post_install"
        for branch in ast.walk(func)
        if isinstance(branch, ast.If) and ast.unparse(branch.test) == "_merged"
        for stmt in branch.body
        for call in ast.walk(stmt)
        if isinstance(call, ast.Call) and ast.unparse(call.func) == "self.uninstall"
    }
    assert {"usr/lib/libc++*.so.*", "usr/lib/libunwind.so.*"} <= removed


def test_same_patches_as_llvm():
    patches = LIBCXX / "patches"
    assert patches.is_symlink()
    assert patches.resolve() == (LLVM / "patches").resolve()
    # ours for llvm23 are not applied to nonux-libcxx
    for patch in (LLVM / "patches-nonux").glob("*.patch"):
        assert not re.search(
            r"^\+\+\+ b/(libcxx|libcxxabi|libunwind|runtimes)/",
            patch.read_text(),
            re.MULTILINE,
        ), f"{patch.name} changes a library that nonux-libcxx builds"


def test_image_is_built_without_llvm():
    boot = (ROOT / ".github/workflows/boot.yml").read_text()
    m = re.search(r"for p in (.*?); do", boot, re.DOTALL)
    assert m, "list of packages not found in boot.yml"
    built = m[1].replace("\\\n", " ").split()
    assert "nonux-libcxx" in built
    assert not [p for p in built if re.match(r"llvm|clang", p)]
