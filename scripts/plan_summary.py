"""Public Terraform plan summary.

Purpose:
    Summarize infrastructure actions without publishing plan values.

Responsibilities:
    - Report action counts for configured resource types.
    - Reject invalid plans without echoing their contents.
"""

import collections
import json
import re
import sys
from pathlib import Path

INFRA = Path(__file__).resolve().parents[1] / "infra"
RESOURCE = re.compile(r'^\s*resource\s+"([a-z][a-z0-9_]*)"\s+"', re.MULTILINE)
ACTIONS = {
    ("no-op",): "unchanged",
    ("create",): "create",
    ("update",): "update",
    ("delete",): "delete",
    ("read",): "read",
    ("delete", "create"): "replace",
    ("create", "delete"): "replace",
}


def summarize(plan):
    if not isinstance(plan, dict) or not str(plan.get("format_version", "")).startswith(
        "1."
    ):
        raise ValueError
    allowed = {
        resource
        for path in INFRA.glob("*.tf")
        for resource in RESOURCE.findall(path.read_text(encoding="utf-8"))
    }
    if not allowed:
        raise ValueError
    groups = []
    for key, title in (
        ("resource_changes", "Planned changes"),
        ("resource_drift", "Drift"),
    ):
        changes = plan.get(key, [])
        if not isinstance(changes, list):
            raise ValueError
        counts = collections.Counter()
        for item in changes:
            kind = item["type"]
            if not isinstance(kind, str):
                raise ValueError
            action = ACTIONS[tuple(item["change"]["actions"])]
            if action != "unchanged":
                counts[(kind if kind in allowed else "other", action)] += 1
        groups.append((title, counts))
    lines = []
    for title, counts in groups:
        lines.extend(
            (
                f"#### {title}",
                "",
                "| Resource type | Action | Count |",
                "| --- | --- | ---: |",
            )
        )
        lines.extend(
            f"| {kind} | {action} | {count} |"
            for (kind, action), count in sorted(counts.items())
        )
        if not counts:
            lines.append("| None | — | 0 |")
        lines.append("")
    output_changes = plan.get("output_changes", {})
    if not isinstance(output_changes, dict):
        raise ValueError
    lines.append(f"Output entries in plan: {len(output_changes)}")
    return "\n".join(lines)


def main():
    try:
        summary = summarize(json.load(sys.stdin))
    except (OSError, ValueError, TypeError, KeyError, RecursionError, OverflowError):
        print("Unable to summarize Terraform plan safely.", file=sys.stderr)
        return 1
    print(summary)
    return 0


if __name__ == "__main__":
    sys.exit(main())
