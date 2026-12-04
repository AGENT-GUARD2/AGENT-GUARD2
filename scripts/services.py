"""Discover and validate backend services for CI and deployment packaging."""

import json
import re
import subprocess  # nosec B404
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCANNER = "aquasec/trivy:0.76.2"


@dataclass(frozen=True)
class Service:
    path: Path
    kind: str
    language: str | None
    container: bool


def discover(root=ROOT):
    services = []
    names = set()
    for kind in ("lambdas", "agentcore"):
        directory = root / "backend" / kind
        if not directory.is_dir():
            raise ValueError(f"Missing service directory: {directory}")
        for path in sorted(directory.iterdir()):
            if path.name == ".gitkeep":
                continue
            if path.is_symlink() or not path.is_dir():
                raise ValueError(f"Expected a service directory: {path}")
            if not re.fullmatch(r"[a-z0-9]+(?:-[a-z0-9]+)*", path.name):
                raise ValueError(f"Invalid service name: {path}")
            if kind == "lambdas" and path.name in names:
                raise ValueError(f"Duplicate Lambda artifact name: {path.name}")
            if kind == "lambdas":
                names.add(path.name)
            npm = (path / "package.json").is_file()
            python = (path / "pyproject.toml").is_file()
            if npm != (path / "package-lock.json").is_file():
                raise ValueError(f"npm manifest and lockfile required: {path}")
            if python != (path / "uv.lock").is_file():
                raise ValueError(f"Python manifest and lockfile required: {path}")
            if npm and python:
                raise ValueError(f"Multiple language manifests: {path}")
            for source in path.rglob("*.py"):
                relative = source.relative_to(path)
                if any(
                    part in {".venv", "node_modules", "mutants", "__pycache__"}
                    for part in relative.parts
                ):
                    continue
                if not python:
                    raise ValueError(
                        f"Python source requires a Python service: {source}"
                    )
                if relative.parts[0] not in {"src", "tests"}:
                    raise ValueError(f"Python source must be in src or tests: {source}")
            container = (path / "Dockerfile").is_file()
            if kind == "agentcore" and not container:
                raise ValueError(f"AgentCore Dockerfile required: {path}")
            if kind == "lambdas" and not (npm or python):
                raise ValueError(f"Unsupported Lambda package: {path}")
            if npm:
                manifest = json.loads((path / "package.json").read_text())
                scripts = manifest.get("scripts", {})
                if not all(scripts.get(name) for name in ("lint", "test", "build")):
                    raise ValueError(
                        f"npm lint, test and build scripts required: {path}"
                    )
                files = manifest.get("files")
                if kind == "lambdas" and (
                    not isinstance(files, list)
                    or not files
                    or not all(isinstance(item, str) and item for item in files)
                ):
                    raise ValueError(f"npm Lambda requires a files list: {path}")
            if python and not all((path / name).is_dir() for name in ("src", "tests")):
                raise ValueError(f"Python src and tests directories required: {path}")
            language = "npm" if npm else "python" if python else None
            services.append(Service(path, kind, language, container))
    return services


def run(*command, cwd=None):
    print("+", *map(str, command), flush=True)
    # Tool arguments are passed without shell interpolation.
    subprocess.run(command, cwd=cwd, check=True)  # nosec B603


def validate(service):
    path = service.path
    print(f"Checking {path}", flush=True)
    if service.language == "npm":
        run("npm", "ci", "--prefer-offline", "--no-audit", cwd=path)
        for task in ("lint", "test", "build"):
            run("npm", "run", task, cwd=path)
    if service.language == "python":
        run("uv", "sync", "--locked", cwd=path)
        for command in (
            ("bandit", "-r", "src"),
            ("ruff", "check", "."),
            ("ruff", "format", "--check", "."),
            ("pytest", "--cov=src", "--cov-fail-under=85"),
            ("python", "-m", "compileall", "-q", "src"),
        ):
            run("uv", "run", "--locked", *command, cwd=path)
    run(
        "docker",
        "run",
        "--rm",
        "-v",
        f"{path.resolve()}:/scan:ro",
        SCANNER,
        "fs",
        "--scanners",
        "vuln",
        "--include-dev-deps",
        "--exit-code",
        "1",
        "/scan",
    )
    if service.container:
        with tempfile.TemporaryDirectory() as temp:
            image = f"agent-guard-ci-{Path(temp).name}"
            run("docker", "build", "--platform", "linux/arm64", "-t", image, str(path))
            run("docker", "save", image, "-o", f"{temp}/image.tar")
            run(
                "docker",
                "run",
                "--rm",
                "-v",
                f"{temp}:/scan:ro",
                SCANNER,
                "image",
                "--scanners",
                "vuln",
                "--exit-code",
                "1",
                "--input",
                "/scan/image.tar",
            )


def mutation(service):
    if service.language != "python":
        return
    path = service.path
    run("uv", "sync", "--locked", cwd=path)
    run("uv", "run", "--locked", "mutmut", "run", cwd=path)
    # The mutation reporting command is fixed and runs without a shell.
    result = subprocess.run(  # nosec B603
        ("uv", "run", "--locked", "mutmut", "results"),
        cwd=path,
        check=True,
        capture_output=True,
        text=True,
    )
    for line in result.stdout.splitlines():
        print(line, flush=True)
        run(
            "uv",
            "run",
            "--locked",
            "mutmut",
            "show",
            line.split()[0].rstrip(":"),
            cwd=path,
        )
    if result.stdout.strip():
        raise RuntimeError(f"Mutation survivors in {path}")


def mutation_report(services):
    failed = False
    for service in services:
        try:
            mutation(service)
        except (RuntimeError, subprocess.CalledProcessError) as error:
            print(error, file=sys.stderr, flush=True)
            failed = True
    if failed:
        raise SystemExit(1)


if __name__ == "__main__":
    operation = sys.argv[1]
    if operation not in {"check", "mutation"}:
        raise SystemExit("Usage: services.py {check|mutation}")
    items = discover()
    if operation == "mutation":
        mutation_report(items)
    else:
        for item in items:
            validate(item)
