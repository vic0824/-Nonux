"""The Nonux kernel (main/linux-nonux in cports) follows D-22 and hier.md.

linux-nonux builds Chimera's linux-lts sources with Chimera's x86_64
configuration plus the changes in files/nonux.config. The template checks
at build time that Kconfig keeps every change; this test catches, without
a build, a fragment that drops a D-22 requirement or a template that falls
behind linux-lts. It is skipped while the cports submodule points to a
commit without linux-nonux.
"""

import pathlib
import re

import pytest

CPORTS = pathlib.Path(__file__).resolve().parents[2] / "cports"
NONUX = CPORTS / "main/linux-nonux"
LTS = CPORTS / "main/linux-lts"
FRAGMENT = NONUX / "files/nonux.config"

pytestmark = pytest.mark.skipif(
    not (NONUX / "template.py").is_file(), reason="cports without linux-nonux"
)

# D-22: everything between the firmware and an ext4 root on a common disk
# is built in; hier.md: the kernel runs /bin/modprobe
# and /bin/init
REQUIRED = {
    "CONFIG_BLK_DEV_INITRD": "y",  # microcode option (a) of D-16
    "CONFIG_EXT4_FS": "y",
    "CONFIG_BLK_DEV_NVME": "y",
    "CONFIG_ATA": "y",
    "CONFIG_SATA_AHCI": "y",
    "CONFIG_SCSI": "y",
    "CONFIG_BLK_DEV_SD": "y",
    "CONFIG_VIRTIO_PCI": "y",
    "CONFIG_VIRTIO_BLK": "y",
    "CONFIG_USB_STORAGE": "y",
    "CONFIG_USB_XHCI_HCD": "y",
    "CONFIG_USB_XHCI_PCI": "y",
    "CONFIG_MMC_BLOCK": "y",
    "CONFIG_MMC_SDHCI_PCI": "y",
    "CONFIG_MODPROBE_PATH": '"/bin/modprobe"',
    "CONFIG_DEFAULT_INIT": '"/bin/init"',
}


def _config(path):
    opts = {}
    for ln in path.read_text().splitlines():
        m = re.fullmatch(r"(CONFIG_\w+)=(.*)", ln)
        if m:
            assert m[1] not in opts, f"{path.name}: {m[1]} set twice"
            opts[m[1]] = m[2]
            continue
        m = re.fullmatch(r"# (CONFIG_\w+) is not set", ln)
        if m:
            assert m[1] not in opts, f"{path.name}: {m[1]} set twice"
            opts[m[1]] = "n"
            continue
        # "#CONFIG_X is not set" and the like would be ignored as comments
        assert not ln or (ln.startswith("#") and "CONFIG_" not in ln), (
            f"{path.name}: bad line {ln!r}"
        )
    return opts


def _field(path, name):
    m = re.search(rf'^{name} = "([^"]*)"', path.read_text(), re.MULTILINE)
    assert m, f"{name} not found in {path}"
    return m[1]


def test_fragment_meets_d22():
    frag = _config(FRAGMENT)
    for name, val in REQUIRED.items():
        assert frag.get(name) == val, f"{name} must be {val} in nonux.config"


def test_fragment_names_exist_in_chimera_config():
    # a misspelt option would be appended and then dropped by Kconfig; the
    # template stops the build for it, this catches it earlier. An option
    # that only a change here makes visible (DM_INIT with BLK_DEV_DM=y) is
    # not in Chimera's config: the fragment may only turn such an option
    # off (a misspelt one then changes nothing), and the template stops the
    # build when Kconfig would ask about one the fragment does not answer.
    base = _config(LTS / "files/config-x86_64.generic")
    for name, val in _config(FRAGMENT).items():
        assert name in base or val == "n", (
            f"{name} is not in Chimera's x86_64 config"
        )


def test_no_uevent_helper_and_no_sbin():
    frag = _config(FRAGMENT)
    assert frag.get("CONFIG_UEVENT_HELPER") == "n"
    for name, val in frag.items():
        assert "/sbin" not in val and "/usr" not in val, f"{name}={val}"


def test_same_sources_as_linux_lts():
    for f in ("pkgver", "sha256"):
        assert _field(NONUX / "template.py", f) == _field(LTS / "template.py", f), (
            f"linux-nonux {f} differs from linux-lts: update both together"
        )


def test_follows_linux_lts_pkgrel():
    # Chimera bumps linux-lts's pkgrel when it changes the patches, which
    # linux-nonux shares: its pkgrel must be bumped as well
    m = re.search(
        r"^_lts_pkgrel = (\d+)$", (NONUX / "template.py").read_text(), re.MULTILINE
    )
    assert m, "_lts_pkgrel not found in linux-nonux"
    lts = re.search(
        r"^pkgrel = (\d+)$", (LTS / "template.py").read_text(), re.MULTILINE
    )
    assert m[1] == lts[1], (
        "linux-lts was rebuilt: bump pkgrel and _lts_pkgrel in linux-nonux"
    )


def test_patches_are_linux_lts_ones():
    patches = NONUX / "patches"
    assert patches.is_symlink() and patches.resolve() == (LTS / "patches").resolve()
