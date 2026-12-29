"""The scripts that publish the packages and choose published ones (D-41).

They run here in a small git repository, with a fake `gh` that answers from
a directory: one directory per release, with its files, and the name of the
latest one in the file `latest`. Signing needs apk, so that test is skipped
where there is none.
"""

import hashlib
import os
import pathlib
import re
import shutil
import subprocess

import pytest

ROOT = pathlib.Path(__file__).resolve().parents[2]
CI = ROOT / ".github/ci"

FAKE_GH = r"""#!/bin/sh
# usage in the scripts: gh api URL --jq F; gh release VERB TAG -R REPO ...
set -eu
cd "$FAKE_RELEASES"
case "$1 $2" in
"api repos/o/r/releases/latest")
    [ -f latest ] || { echo "HTTP 404" >&2; exit 1; }
    cat latest ;;
"api repos/o/r/releases?per_page=100")
    for d in packages-*/; do
        read -r date pre < "$d/.published"
        printf '%s\t%s\t%s\n' "$date" "${d%/}" "$pre"
    done ;;
"release download")
    tag=$3; pats=; shift 5
    while [ $# -gt 0 ]; do
        case $1 in -p) pats="$pats $2" ;; -D) dir=$2 ;; esac
        shift 2
    done
    cd "$tag"; cp $pats "$dir" ;;
"release delete") rm -r "$3" ;;
"release create")
    tag=$3; mkdir "$tag"; echo draft > "$tag/.state"
    shift 3
    for f; do case $f in *.apk|*Packages.adb|*BUILD-INFO)
        cp "$OLDPWD/$f" "$tag/" ;; esac; done ;;
"release view") ls "$3" ;;
"release edit") echo published > "$3/.state" ;;
*) echo "fake gh: $*" >&2; exit 2 ;;
esac
"""


def _run(*cmd, cwd, env, check=True):
    return subprocess.run(
        [str(c) for c in cmd],
        cwd=cwd,
        env=env,
        check=check,
        capture_output=True,
        text=True,
    )


@pytest.fixture
def repo(tmp_path):
    """A repository with the paths of BUILD-INFO, and its environment."""
    (tmp_path / "bin").mkdir()
    gh = tmp_path / "bin/gh"
    gh.write_text(FAKE_GH)
    gh.chmod(0o755)
    releases = tmp_path / "releases"
    releases.mkdir()
    env = os.environ | {
        "PATH": f"{tmp_path}/bin:{os.environ['PATH']}",
        "FAKE_RELEASES": str(releases),
        "GITHUB_REPOSITORY": "o/r",
        "GITHUB_SHA": "0" * 40,
        "GIT_AUTHOR_NAME": "t",
        "GIT_AUTHOR_EMAIL": "t@t",
        "GIT_COMMITTER_NAME": "t",
        "GIT_COMMITTER_EMAIL": "t@t",
    }
    r = tmp_path / "repo"
    shutil.copytree(CI, r / ".github/ci")
    for f in (
        "cports/x",
        "services/x",
        "services/dinit.d/x",
        "LICENSE",
        ".github/workflows/boot.yml",
    ):
        (r / f).parent.mkdir(parents=True, exist_ok=True)
        (r / f).write_text("1\n")
    _run("git", "init", "-q", cwd=r, env=env)
    _commit(r, env)
    return r, env, releases


def _commit(r, env):
    _run("git", "add", "-A", cwd=r, env=env)
    _run("git", "commit", "-q", "-m", "x", cwd=r, env=env)


def _find(r, env):
    out = _run(".github/ci/find-published.sh", cwd=r, env=env).stdout
    return dict(line.split("=", 1) for line in out.splitlines())


def _release(r, env, releases, tag):
    d = releases / tag
    d.mkdir()
    info = _run(".github/ci/build-info.sh", cwd=r, env=env).stdout
    (d / "BUILD-INFO").write_text(info)
    (releases / "latest").write_text(tag + "\n")


BUILD_ALL = {"release": "", "services": "1", "changed": "1"}


def test_no_release(repo):
    r, env, _ = repo
    assert _find(r, env) == BUILD_ALL


def test_other_release_is_not_packages(repo):
    r, env, releases = repo
    _release(r, env, releases, "v1.0")
    assert _find(r, env) == BUILD_ALL


@pytest.mark.parametrize(
    ("path", "expected"),
    [
        ("image/x", {"release": "packages-1", "services": "0", "changed": "0"}),
        ("services/x", {"release": "packages-1", "services": "1", "changed": "1"}),
        ("services/dinit.d/new", {"release": "", "services": "1", "changed": "1"}),
        ("LICENSE", {"release": "packages-1", "services": "1", "changed": "1"}),
        ("cports/x", {"release": "", "services": "0", "changed": "1"}),
        (".github/ci/x", {"release": "", "services": "0", "changed": "1"}),
        (
            ".github/workflows/boot.yml",
            {"release": "", "services": "0", "changed": "1"},
        ),
    ],
)
def test_what_changed(repo, path, expected):
    r, env, releases = repo
    _release(r, env, releases, "packages-1")
    (r / path).parent.mkdir(exist_ok=True)
    (r / path).write_text("2\n")
    _commit(r, env)
    assert _find(r, env) == expected


def test_incomplete_build_info(repo):
    r, env, releases = repo
    _release(r, env, releases, "packages-1")
    (releases / "packages-1/BUILD-INFO").write_text("")
    assert _find(r, env) == BUILD_ALL


def test_prune(repo):
    r, env, releases = repo
    for n in range(1, 8):
        (releases / f"packages-{n}").mkdir()
        (releases / f"packages-{n}/.published").write_text(
            f"2027-01-0{n} {'true' if n == 6 else 'false'}\n"
        )
    (releases / "latest").write_text("packages-1\n")
    _run(".github/ci/prune-releases.sh", "4", cwd=r, env=env)
    left = sorted(p.name for p in releases.glob("packages-*"))
    # the newest four, without the prerelease 6, and the latest one even if
    # it is older
    assert left == [f"packages-{n}" for n in (1, 3, 4, 5, 7)]


def test_build_info_missing_path(repo):
    r, env, _ = repo
    _run("git", "rm", "-q", "LICENSE", cwd=r, env=env)
    _commit(r, env)
    assert _run(".github/ci/build-info.sh", cwd=r, env=env, check=False).returncode


@pytest.mark.skipif(not shutil.which("apk"), reason="apk is not installed")
def test_sign_and_publish(repo, tmp_path):
    r, env, releases = repo
    keys = r / "cports/main/base-files/files-nonux/keys"
    keys.mkdir(parents=True)
    for k in ("ours", "other"):
        _run("openssl", "genrsa", "-out", tmp_path / k, "2048", cwd=r, env=env)
    pub = keys / "nonux-packages.rsa.pub"
    _run(
        *("openssl", "rsa", "-in", tmp_path / "ours", "-pubout", "-out", pub),
        cwd=r,
        env=env,
    )
    names = ("apk-tools", "linux-nonux", "nonux-services", "base-files")
    (r / "out").mkdir()
    for n in names:
        _run(
            *("apk", "mkpkg", "-I", f"name:{n}", "-I", "version:1-r0"),
            *("-I", "arch:x86_64", "--sign-key", tmp_path / "other"),
            *("-o", f"out/{n}-1-r0.apk"),
            cwd=r,
            env=env,
        )
    publish = (".github/ci/publish-packages.sh", "out", "packages-1")

    # another key, or none: nothing is published
    for key in ((tmp_path / "other").read_text(), "junk", ""):
        p = _run(*publish, cwd=r, env=env | {"PACKAGES_KEY": key}, check=False)
        assert p.returncode != 0
        assert not (releases / "packages-1").exists()

    # as pasted from Windows, with CRLF
    key = (tmp_path / "ours").read_text().replace("\n", "\r\n")
    _run(*publish, cwd=r, env=env | {"PACKAGES_KEY": key})
    assert (releases / "packages-1/.state").read_text() == "published\n"
    get = (".github/ci/get-published.sh", "packages-1")
    _run(*get, r / "got", cwd=r, env=env)
    assert len(list((r / "got").glob("*.apk"))) == len(names)

    # a package signed with another key is refused, and so is a missing one
    bad = releases / "packages-1/base-files-1-r0.apk"
    good = bad.read_bytes()
    _run(
        *("apk", "adbsign", "--allow-untrusted", "--reset-signatures"),
        *("--sign-key", tmp_path / "other", bad),
        cwd=r,
        env=env,
    )
    assert _run(*get, r / "got2", cwd=r, env=env, check=False).returncode != 0
    bad.write_bytes(good)
    _run(*get, r / "got3", cwd=r, env=env)
    bad.unlink()
    assert _run(*get, r / "got4", cwd=r, env=env, check=False).returncode != 0


@pytest.mark.parametrize("pkg", ["apk-tools", "ca-certificates"])
def test_kept_sources(pkg):
    """.github/sources has the version of the templates: Alpine's GitLab
    refuses GitHub's runners (docs/phase-3-repository.md)."""
    template = (ROOT / f"cports/main/{pkg}/template.py").read_text()

    def field(name):
        return re.search(rf'^{name} = "(.*)"$', template, re.MULTILINE).group(1)

    tag = ("v" if pkg == "apk-tools" else "") + field("pkgver")
    names = [p.name for p in (ROOT / ".github/sources").glob(f"{pkg}-*")]
    assert names == [f"{pkg}-{tag}.tar.gz"], "docs/phase-3-repository.md says how"
    data = (ROOT / ".github/sources" / names[0]).read_bytes()
    assert hashlib.sha256(data).hexdigest() == field("sha256")
