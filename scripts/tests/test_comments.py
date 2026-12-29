"""Terraform comment lint tests.

Purpose:
    Keep infrastructure comment placement checks deterministic.

Responsibilities:
    - Reject malformed section titles and detached comments.
    - Accept the documented Terraform comment layout.
"""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from check_comments import check_file


# Reject a section title with whitespace before its colon.
def test_rejects_malformed_banner_title(tmp_path):
    source = tmp_path / "example.tf"
    source.write_text(
        "###############################\n"
        "# Service trust :\n"
        "###############################\n"
    )

    assert check_file(source) == [f"{source}:2: remove space before banner colon"]


# Reject a comment that is detached from the Terraform line it explains.
def test_rejects_detached_comment(tmp_path):
    source = tmp_path / "example.tf"
    source.write_text('resource "example" "item" {\n  # Explain resource.\n\n}\n')

    assert check_file(source) == [f"{source}:2: attach comment to the next line"]


# Accept a banner and a comment directly against its declaration.
def test_accepts_documented_comment_layout(tmp_path):
    source = tmp_path / "example.tf"
    source.write_text(
        "###############################\n"
        "# Service trust:\n"
        "# Allow a service to assume its role.\n"
        "###############################\n\n"
        "# Explain resource.\n"
        'resource "example" "item" {}\n'
    )

    assert check_file(source) == []
