"""Terraform comment layout check.

Purpose:
    Catch comment formatting defects that Terraform's formatter cannot detect.

Responsibilities:
    - Validate section title punctuation.
    - Reject comments left detached above a closing block.
"""

import argparse
import re
from pathlib import Path

BORDER = "###############################"


def check_file(source: Path) -> list[str]:
    lines = source.read_text().splitlines()
    errors = []
    for index, line in enumerate(lines):
        if (
            line == BORDER
            and index + 2 < len(lines)
            and lines[index + 1].startswith("# ")
            and re.search(r" +:", lines[index + 1])
        ):
            errors.append(f"{source}:{index + 2}: remove space before banner colon")
        if line.lstrip().startswith("# ") and line != BORDER:
            following = index + 1
            while following < len(lines) and not lines[following].strip():
                following += 1
            if (
                following > index + 1
                and following < len(lines)
                and lines[following].strip() == "}"
            ):
                errors.append(f"{source}:{index + 1}: attach comment to the next line")
    return errors


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("root", type=Path)
    root = parser.parse_args().root
    errors = [
        error for source in sorted(root.glob("*.tf")) for error in check_file(source)
    ]
    for error in errors:
        print(error)
    return bool(errors)


if __name__ == "__main__":
    raise SystemExit(main())
