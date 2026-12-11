import os
import subprocess
from pathlib import Path

import pytest

SCRIPT = Path(__file__).resolve().parents[1] / "coherence-bedrock.sh"


@pytest.fixture
def launcher(tmp_path):
    executable = tmp_path / "coherence"
    executable.write_text(
        "#!/usr/bin/env python3\n"
        "import json, os, sys\n"
        "print(json.dumps({\n"
        "  'url': os.environ.get('OPENAI_BASE_URL'),\n"
        "  'model': os.environ.get('OPENAI_MODEL'),\n"
        "  'key_matches': os.environ.get('OPENAI_API_KEY') == 'test-bedrock-key',\n"
        "  'org': os.environ.get('OPENAI_ORG_ID'),\n"
        "  'project': os.environ.get('OPENAI_PROJECT_ID'),\n"
        "  'args': sys.argv[1:],\n"
        "}))\n"
    )
    executable.chmod(0o755)
    env = os.environ.copy()
    env.update(
        PATH=f"{tmp_path}:{env['PATH']}",
        AWS_REGION="eu-west-3",
        AWS_BEARER_TOKEN_BEDROCK="test-bedrock-key",
        OPENAI_BASE_URL="https://example.invalid",
        OPENAI_API_KEY="wrong-key",
        OPENAI_MODEL="wrong-model",
        OPENAI_ORG_ID="wrong-org",
        OPENAI_PROJECT_ID="wrong-project",
    )
    return env


def test_routes_commands_to_bedrock(launcher):
    import json

    result = subprocess.run(
        [str(SCRIPT), "ask", "question"],
        env=launcher,
        text=True,
        capture_output=True,
        check=True,
    )
    assert json.loads(result.stdout) == {
        "url": "https://bedrock-runtime.eu-west-3.amazonaws.com/openai/v1",
        "model": "global.amazon.ergo-1.0",
        "key_matches": True,
        "org": None,
        "project": None,
        "args": ["ask", "question"],
    }


@pytest.mark.parametrize(
    "name", ["AWS_REGION", "AWS_BEARER_TOKEN_BEDROCK"]
)
def test_missing_configuration_fails_closed(launcher, name):
    del launcher[name]
    result = subprocess.run(
        [str(SCRIPT), "ask", "question"], env=launcher, capture_output=True, check=False
    )
    assert result.returncode != 0
    assert not result.stdout


def test_invalid_region_fails_closed(launcher):
    launcher["AWS_REGION"] = "eu-west-3.example.com"
    result = subprocess.run(
        [str(SCRIPT), "ask", "question"], env=launcher, capture_output=True, check=False
    )
    assert result.returncode != 0
    assert not result.stdout


@pytest.mark.parametrize("option", ["--model", "--model=other.model"])
def test_model_override_is_rejected(launcher, option):
    result = subprocess.run(
        [str(SCRIPT), "ask", "question", option],
        env=launcher,
        capture_output=True,
        check=False,
    )
    assert result.returncode != 0
    assert not result.stdout
