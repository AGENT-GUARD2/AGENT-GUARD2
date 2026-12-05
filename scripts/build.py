"""Build immutable deployment inputs from the checked-out commit."""

import ast
import re
import shutil
import subprocess  # nosec B404
import sys
import tarfile
import tempfile
import zipfile
from pathlib import Path

from services import discover, run

ROOT = Path(__file__).resolve().parents[1]


def zip_tree(source: Path, target: Path):
    with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED) as archive:
        for path in sorted(source.rglob("*")):
            if path.is_symlink():
                raise ValueError(f"Symlink in Lambda package: {path}")
            if (
                path.is_file()
                and "__pycache__" not in path.parts
                and path.suffix != ".pyc"
            ):
                info = zipfile.ZipInfo(
                    path.relative_to(source).as_posix(), (2026, 1, 1, 0, 0, 0)
                )
                info.compress_type = zipfile.ZIP_DEFLATED
                info.external_attr = (
                    0o755 if path.name in {"bootstrap", "python3.14"} else 0o644
                ) << 16
                archive.writestr(info, path.read_bytes())


def python_package(service, stage, temporary):
    requirements = temporary / "requirements.txt"
    run(
        "uv",
        "export",
        "--project",
        str(service.path),
        "--locked",
        "--no-dev",
        "--no-emit-project",
        "--format",
        "requirements-txt",
        "--output-file",
        str(requirements),
    )
    run(
        "uv",
        "pip",
        "install",
        "--python-version",
        "3.14",
        "--python-platform",
        "aarch64-manylinux2014",
        "--only-binary",
        ":all:",
        "--target",
        str(stage),
        "--requirements",
        str(requirements),
    )
    shutil.rmtree(stage / "bin", ignore_errors=True)
    for record in stage.glob("*.dist-info/RECORD"):
        lines = record.read_text().splitlines(keepends=True)
        record.write_text(
            "".join(line for line in lines if not line.startswith("bin/"))
        )
    source = service.path / "src"
    handler = source / "main.py"
    if not handler.is_file():
        raise ValueError(f"Lambda handler main.py is missing: {service.path}")
    if not any(
        isinstance(node, ast.FunctionDef) and node.name == "lambda_handler"
        for node in ast.parse(handler.read_text()).body
    ):
        raise ValueError(f"Lambda handler lambda_handler is missing: {handler}")
    for path in source.rglob("*"):
        if path.is_symlink():
            raise ValueError(f"Symlink in Lambda source: {path}")
        if path.is_file() and "__pycache__" not in path.parts and path.suffix != ".pyc":
            target = stage / path.relative_to(source)
            if target.exists():
                raise ValueError(f"Lambda source conflicts with dependency: {target}")
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(path, target)


def add_custom_runtime(stage, temporary):
    image = "public.ecr.aws/lambda/python@sha256:84e57f890ffe7404c3d8f82a62a8ae612e798a279b081d9e4d9d83d00324dd40"
    archive_path = temporary / "python-runtime.tar"
    with archive_path.open("wb") as output:
        subprocess.run(  # nosec B603 B607 - fixed image and argument vector
            [
                "docker",
                "run",
                "--rm",
                "--platform",
                "linux/arm64",
                "--entrypoint",
                "/var/lang/bin/python3.14",
                image,
                "-c",
                (
                    "import tarfile,sys; "
                    "excluded=('test', 'site-packages', '__pycache__'); "
                    "keep=lambda m: None if any(p in excluded or p.startswith('config-') for p in m.name.split('/')) else m; "
                    "t=tarfile.open(fileobj=sys.stdout.buffer, mode='w|'); "
                    "t.add('/var/lang/bin/python3.14', arcname='bin/python3.14'); "
                    "t.add('/var/lang/lib', arcname='lib', filter=keep); t.close()"
                ),
            ],
            stdout=output,
            check=True,
        )
    extracted = temporary / "python-runtime"
    extracted.mkdir()
    with tarfile.open(archive_path) as archive:
        archive.extractall(extracted, filter="data")
    shutil.copytree(extracted, stage / "python-runtime", symlinks=False)


def validate_npm_files(source, stage):
    for path in source.rglob("*"):
        relative = path.relative_to(source)
        if any(
            part in {"node_modules", "tests", "test", "__tests__", ".git"}
            for part in relative.parts
        ):
            continue
        if (
            path.is_file()
            and path.suffix in {".js", ".mjs", ".cjs"}
            and not re.search(r"\.(?:test|spec)\.(?:js|mjs|cjs)$", path.name)
            and not (stage / relative).is_file()
        ):
            raise ValueError(f"JavaScript source missing from npm package: {relative}")


def npm_package(service, stage, temporary):
    run("npm", "ci", "--prefer-offline", "--no-audit", cwd=service.path)
    run("npm", "run", "build", cwd=service.path)
    # npm receives an argument vector and runs without a shell.
    result = subprocess.run(  # nosec B603 B607
        ["npm", "pack", "--json", "--pack-destination", str(temporary)],
        cwd=service.path,
        check=True,
        capture_output=True,
        text=True,
    )
    import json

    package = temporary / json.loads(result.stdout)[0]["filename"]
    with tarfile.open(package, "r:gz") as archive:
        archive.extractall(temporary / "extracted", filter="data")
    shutil.copytree(temporary / "extracted/package", stage, dirs_exist_ok=True)
    validate_npm_files(service.path, stage)
    if not any((stage / f"handler.{suffix}").is_file() for suffix in ("mjs", "js")):
        raise ValueError(
            f"Lambda handler handler.mjs or handler.js missing from npm pack: {service.path}"
        )
    shutil.copy2(service.path / "package-lock.json", stage / "package-lock.json")
    run("npm", "ci", "--omit=dev", "--prefer-offline", "--no-audit", cwd=stage)
    (stage / "package-lock.json").unlink()
    shutil.rmtree(stage / "node_modules/.bin", ignore_errors=True)


def main():
    output = ROOT / "artifacts"
    frontend = output / "frontend"
    if frontend.exists():
        shutil.rmtree(frontend)
    shutil.copytree(ROOT / "frontend/dist", frontend)
    for service in discover(ROOT):
        if service.kind != "lambdas":
            continue
        with tempfile.TemporaryDirectory(dir=output) as temp:
            temporary = Path(temp)
            stage = temporary / "stage"
            stage.mkdir()
            (python_package if service.language == "python" else npm_package)(
                service, stage, temporary
            )
            if service.path.name == "api":
                add_custom_runtime(stage, temporary)
            zip_tree(stage, output / f"{service.path.name}.zip")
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
    elif not sys.argv[1:]:
        main()
    else:
        raise SystemExit("Usage: build.py [--prepare]")
