import os
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]


@pytest.mark.parametrize(
    "tool,diagnostic",
    [
        ("bandit", "B101:assert_used"),
        ("mutation", "diagnostic.x_greeting__mutmut_1: survived"),
    ],
)
def test_known_issue_prints_real_diagnostics_and_fails(
    tmp_path, monkeypatch, tool, diagnostic
):
    monkeypatch.setenv("TMPDIR", str(tmp_path))
    result = subprocess.run(
        ["bash", str(ROOT / ".github/ci/known-issues.sh"), tool],
        check=False,
        capture_output=True,
        text=True,
    )
    assert result.returncode == 1
    assert diagnostic in result.stdout + result.stderr
    assert "::error::Known issue:" in result.stderr
    assert "| failure | 1 |" in (tmp_path / "summary.md").read_text()
    assert not list(tmp_path.glob("tmp.*"))


def test_terraform_fixture_is_isolated_and_returns_native_code(tmp_path, monkeypatch):
    tool = tmp_path / "terraform"
    tool.write_text("""#!/usr/bin/env bash
set -euo pipefail
directory=${1#-chdir=}
test "$2" = validate
test "$3" = -no-color
test -f "$directory/main.tf"
grep -q ci_diagnostic_demo_undeclared "$directory/main.tf"
echo 'Error: Reference to undeclared input variable' >&2
exit 42
""")
    tool.chmod(0o755)
    monkeypatch.setenv("PATH", f"{tmp_path}:{os.environ['PATH']}")
    monkeypatch.setenv("TMPDIR", str(tmp_path))
    result = subprocess.run(
        ["bash", str(ROOT / ".github/ci/known-issues.sh"), "terraform"],
        check=False,
        capture_output=True,
        text=True,
    )
    assert result.returncode == 42
    assert "Error: Reference to undeclared input variable" in result.stderr
    assert "exit 42" in result.stderr
    assert not list(tmp_path.glob("tmp.*"))


def test_unknown_demo_is_rejected(tmp_path, monkeypatch):
    monkeypatch.setenv("TMPDIR", str(tmp_path))
    result = subprocess.run(
        ["bash", str(ROOT / ".github/ci/known-issues.sh"), "unknown"],
        check=False,
        capture_output=True,
        text=True,
    )
    assert result.returncode == 2
    assert "Usage:" in result.stderr
    assert not list(tmp_path.glob("tmp.*"))


def test_demos_are_gated_to_the_requested_branch():
    workflow = (ROOT / ".github/workflows/ci.yml").read_text()
    for mode in ("bandit", "terraform", "mutation"):
        assert (
            f"""if [[ ${{GITHUB_HEAD_REF:-}} == fix/ci-output ]]; then
            bash {('"$GITHUB_WORKSPACE/.github/ci/known-issues.sh"' if mode != "mutation" else ".github/ci/known-issues.sh")} {mode}
          fi"""
            in workflow
        )
