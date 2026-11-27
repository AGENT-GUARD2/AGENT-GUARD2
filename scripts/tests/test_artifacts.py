import io
import json
import sys
import tarfile
import zipfile
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import build
from build import zip_tree

from artifacts import pack, restore


def test_plan_roundtrip_and_tampering(tmp_path):
    source = tmp_path / "source"
    (source / "artifacts/frontend").mkdir(parents=True)
    (source / "artifacts/frontend/index.html").write_text("approved")
    plan = tmp_path / "plan"
    plan.write_bytes(b"saved plan")
    bundle = tmp_path / "bundle.tar"
    pack(source, plan, bundle)
    output = tmp_path / "output"
    restored_plan = tmp_path / "restored-plan"
    restore(bundle, output, restored_plan)
    assert restored_plan.read_bytes() == b"saved plan"
    assert (output / "artifacts/frontend/index.html").read_text() == "approved"
    bad = tmp_path / "bad.tar"
    with tarfile.open(bad, "w") as archive:
        for name, content in {
            "plan": b"tampered",
            "hashes.json": json.dumps({"plan": "wrong"}).encode(),
        }.items():
            member = tarfile.TarInfo(name)
            member.size = len(content)
            archive.addfile(member, io.BytesIO(content))
    with pytest.raises(ValueError, match="checksum"):
        restore(bad, tmp_path / "rejected", restored_plan)
    assert not (tmp_path / "rejected").exists()


@pytest.mark.parametrize(
    "name", ["../outside", "/outside", "artifacts/../../outside", "unknown"]
)
def test_rejects_unsafe_members(tmp_path, name):
    bundle = tmp_path / "bundle.tar"
    with tarfile.open(bundle, "w") as archive:
        archive.addfile(tarfile.TarInfo(name), io.BytesIO(b""))
    with pytest.raises(ValueError, match="Unsafe"):
        restore(bundle, tmp_path / "root", tmp_path / "plan")


def test_zip_is_deterministic_and_excludes_caches(tmp_path):
    source = tmp_path / "src"
    source.mkdir()
    (source / "main.py").write_text("pass")
    (source / "__pycache__").mkdir()
    (source / "__pycache__/main.pyc").write_bytes(b"cache")
    one, two = tmp_path / "one.zip", tmp_path / "two.zip"
    zip_tree(source, one)
    zip_tree(source, two)
    assert one.read_bytes() == two.read_bytes()
    with zipfile.ZipFile(one) as archive:
        assert archive.namelist() == ["main.py"]


def test_prepare_removes_stale_build_inputs(tmp_path, monkeypatch):
    monkeypatch.setattr(build, "ROOT", tmp_path)
    (tmp_path / "artifacts").mkdir()
    (tmp_path / "artifacts/stale.zip").write_bytes(b"stale")
    build.prepare()
    assert list((tmp_path / "artifacts").iterdir()) == []
