import re
from pathlib import Path

import pytest


@pytest.mark.parametrize(
    "workflow,job,python_command",
    [
        ("ci", "infra", "bash .github/ci/build.sh"),
        ("terraform", "plan", "bash .github/ci/build.sh"),
        ("terraform", "apply", "python3 source/scripts/artifacts.py restore"),
    ],
)
def test_terraform_jobs_use_preinstalled_runner_tools(workflow, job, python_command):
    root = Path(__file__).resolve().parents[2]
    workflow_text = (root / ".github/workflows" / f"{workflow}.yml").read_text()
    block = re.search(rf"(?ms)^  {job}:\n(.*?)(?=^  \w+:\n|\Z)", workflow_text)
    assert block is not None
    steps = block.group(1)
    assert "runs-on: terraform-arm64" in steps
    assert "docker run" not in steps
    assert "terraform version -json" in steps
    assert "setup_terraform" not in steps
    assert "hashicorp/setup-terraform" not in steps
    assert steps.index("uses: actions/setup-python@v5") < steps.index(python_command)
