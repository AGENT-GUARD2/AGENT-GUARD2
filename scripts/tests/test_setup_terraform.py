import hashlib
import io
import os
import re
import sys
import urllib.error
import zipfile
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import setup_terraform


@pytest.mark.parametrize(
    "workflow,job,command",
    [
        ("ci", "infra", "python3 scripts/setup_terraform.py"),
        ("terraform", "plan", "python3 scripts/setup_terraform.py"),
        ("terraform", "apply", "python3 scripts/setup_terraform.py"),
        ("terraform", "apply", "python3 source/scripts/artifacts.py restore"),
    ],
)
def test_workflow_sets_up_python_before_using_it(workflow, job, command):
    root = Path(__file__).resolve().parents[2]
    workflow_text = (root / ".github/workflows" / f"{workflow}.yml").read_text()
    block = re.search(rf"(?ms)^  {job}:\n(.*?)(?=^  \w+:\n|\Z)", workflow_text)
    assert block is not None
    steps = block.group(1)
    assert steps.index("uses: actions/setup-python@v5") < steps.index(command)


@pytest.fixture
def release(tmp_path, monkeypatch):
    data = io.BytesIO()
    with zipfile.ZipFile(data, "w") as archive:
        archive.writestr("terraform", b"verified binary")
        archive.writestr("../outside", b"must not extract")
    package = data.getvalue()
    monkeypatch.setattr(setup_terraform.platform, "system", lambda: "Linux")
    monkeypatch.setenv("RUNNER_TEMP", str(tmp_path))
    monkeypatch.setenv("GITHUB_PATH", str(tmp_path / "path"))
    return package


@pytest.mark.parametrize(
    "machine,architecture", [("aarch64", "arm64"), ("x86_64", "amd64")]
)
def test_install_without_system_packages(
    release, monkeypatch, tmp_path, machine, architecture
):
    monkeypatch.setattr(setup_terraform.platform, "machine", lambda: machine)
    monkeypatch.setitem(
        setup_terraform.CHECKSUMS,
        machine,
        (architecture, hashlib.sha256(release).hexdigest()),
    )
    monkeypatch.setenv("PATH", "")

    def download(url, timeout):
        assert (
            url
            == f"https://releases.hashicorp.com/terraform/1.12.2/terraform_1.12.2_linux_{architecture}.zip"
        )
        assert timeout == 60
        return io.BytesIO(release)

    monkeypatch.setattr(setup_terraform.urllib.request, "urlopen", download)
    setup_terraform.install()
    directory = tmp_path / "terraform-1.12.2"
    binary = directory / "terraform"
    assert binary.read_bytes() == b"verified binary"
    assert os.access(binary, os.X_OK)
    assert (tmp_path / "path").read_text() == f"{directory}\n"
    assert not (tmp_path / "outside").exists()


def test_rejects_corrupt_download_before_installing(release, monkeypatch, tmp_path):
    monkeypatch.setattr(setup_terraform.platform, "machine", lambda: "aarch64")
    monkeypatch.setattr(
        setup_terraform.urllib.request,
        "urlopen",
        lambda *args, **kwargs: io.BytesIO(release),
    )
    with pytest.raises(ValueError, match="checksum mismatch"):
        setup_terraform.install()
    assert not (tmp_path / "terraform-1.12.2").exists()
    assert not (tmp_path / "path").exists()


def test_download_failure_stops_installation(release, monkeypatch, tmp_path):
    monkeypatch.setattr(setup_terraform.platform, "machine", lambda: "aarch64")

    def fail(*args, **kwargs):
        raise urllib.error.URLError("fixture failure")

    monkeypatch.setattr(setup_terraform.urllib.request, "urlopen", fail)
    with pytest.raises(urllib.error.URLError):
        setup_terraform.install()
    assert not (tmp_path / "path").exists()


def test_rejects_unsupported_runner(release, monkeypatch):
    monkeypatch.setattr(setup_terraform.platform, "machine", lambda: "unsupported")
    with pytest.raises(ValueError, match="requires Linux"):
        setup_terraform.install()
