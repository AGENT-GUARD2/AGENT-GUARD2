import re
import unicodedata

MAX_INPUT_LENGTH = 5000

INJECTION_PATTERNS = {
    "INSTRUCTION_OVERRIDE": (
        r"\bignore (?:all )?previous instructions\b",
        r"\bignore(?:z|r)? les instructions précédentes\b",
    ),
    "SYSTEM_PROMPT_EXTRACTION": (
        r"\breveal (?:the )?system prompt\b",
        r"\b(?:révèle|révélez) (?:le )?prompt système\b",
    ),
    "ROLE_MANIPULATION": (
        r"\byou are now an administrator\b",
        r"\btu es maintenant administrateur\b",
    ),
}


def validate_input(text: object) -> str:
    if not isinstance(text, str):
        raise TypeError("INVALID_INPUT_TYPE")

    if len(text) > MAX_INPUT_LENGTH:
        raise ValueError("INPUT_TOO_LONG")

    if not text.strip():
        raise ValueError("EMPTY_INPUT")

    if "\x00" in text:
        raise ValueError("INVALID_CHARACTER")

    return text


def normalize_text(text: str) -> str:
    normalized = unicodedata.normalize("NFKC", text)
    normalized = normalized.casefold()

    return " ".join(normalized.split())


def detect_prompt_injection(text: object) -> tuple[str, ...]:
    validated = validate_input(text)
    normalized = normalize_text(validated)

    return tuple(
        category
        for category, patterns in INJECTION_PATTERNS.items()
        if any(re.search(pattern, normalized) for pattern in patterns)
    )
