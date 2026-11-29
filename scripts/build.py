"""Build immutable deployment inputs from the checked-out commit."""

import shutil
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def zip_tree(source: Path, target: Path):
    with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED) as archive:
        for path in sorted(source.rglob("*")):
            if (
                path.is_file()
                and "__pycache__" not in path.parts
                and path.suffix != ".pyc"
            ):
                info = zipfile.ZipInfo(
                    path.relative_to(source).as_posix(), (2026, 1, 1, 0, 0, 0)
                )
                info.compress_type = zipfile.ZIP_DEFLATED
                info.external_attr = 0o644 << 16
                archive.writestr(info, path.read_bytes())


def main():
    output = ROOT / "artifacts"
    frontend = output / "frontend"
    if frontend.exists():
        shutil.rmtree(frontend)
    shutil.copytree(ROOT / "frontend/dist", frontend)
    staging = output / "python"
    shutil.rmtree(staging / "bin", ignore_errors=True)
    for record in staging.glob("*.dist-info/RECORD"):
        lines = record.read_text().splitlines(keepends=True)
        record.write_text(
            "".join(line for line in lines if not line.startswith("bin/"))
        )
    for path in (ROOT / "backend/src").glob("*.py"):
        shutil.copy2(path, staging / path.name)
    zip_tree(staging, output / "api.zip")
    shutil.rmtree(staging)
    (output / "requirements.txt").unlink()
    stream = output / "stream"
    stream.mkdir()
    for name in ["handler.mjs", "reply.mjs", "service.mjs", "package.json"]:
        shutil.copy2(ROOT / "backend/streaming" / name, stream / name)
    zip_tree(stream, output / "stream.zip")
    shutil.rmtree(stream)
    shutil.copy2(
        ROOT / "infra/openapi/openapi.json.tftpl", output / "openapi.json.tftpl"
    )


def prepare():
    output = ROOT / "artifacts"
    if output.exists():
        shutil.rmtree(output)
    output.mkdir()


if __name__ == "__main__":
    if sys.argv[1:] == ["--prepare"]:
        prepare()
    else:
        main()
