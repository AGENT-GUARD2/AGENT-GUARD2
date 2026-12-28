"""Terraform review summary tests.

Purpose:
    Protect secrets while reporting planned infrastructure actions.

Responsibilities:
    - Check that summaries contain only approved resource metadata.
    - Reject malformed plan data without displaying its contents.
"""

import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts/plan_summary.py"


# Verify values, dynamic instance keys, and diagnostics never enter summaries.
def test_summary_omits_secret_values_and_instance_keys():
    secret = "fixture-origin-secret"
    plan = {
        "format_version": "1.2",
        "resource_changes": [
            {
                "address": f'aws_cloudfront_distribution.web["{secret}"]',
                "type": "aws_cloudfront_distribution",
                "change": {
                    "actions": ["update"],
                    "before": {"custom_header": [{"value": secret}]},
                    "after": {"custom_header": [{"value": secret[::-1]}]},
                },
            },
            {
                "address": "random_password.api_origin",
                "type": "random_password",
                "change": {"actions": ["delete", "create"]},
            },
        ],
        "output_changes": {"fixture": {"before": secret}},
    }
    result = subprocess.run(
        [sys.executable, str(SCRIPT)],
        input=json.dumps(plan),
        capture_output=True,
        text=True,
        check=True,
    )
    assert secret not in result.stdout + result.stderr
    assert secret[::-1] not in result.stdout + result.stderr
    assert "aws_cloudfront_distribution" in result.stdout
    assert "random_password" in result.stdout
    assert "replace" in result.stdout


# Verify invalid plans fail without echoing untrusted input or tracebacks.
def test_invalid_plan_does_not_echo_input():
    for data in (
        '{"secret": "fixture-origin-secret"',
        json.dumps({"format_version": "1.2", "resource_changes": [None]}),
        "[" * 2000 + '"fixture-origin-secret"' + "]" * 2000,
    ):
        result = subprocess.run(
            [sys.executable, str(SCRIPT)],
            input=data,
            capture_output=True,
            text=True,
            check=False,
        )
        assert result.returncode != 0
        assert "fixture-origin-secret" not in result.stdout + result.stderr
        assert "Traceback" not in result.stderr
