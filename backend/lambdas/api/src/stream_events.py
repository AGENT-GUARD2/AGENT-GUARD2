"""Bounded upstream event validation.

Purpose:
    Parse incremental AgentCore SSE without trusting upstream metadata or errors.

Responsibilities:
    - Enforce frame, activity and accumulated UTF-8 answer limits.
    - Validate public lifecycle metadata and require explicit terminal events.
    - Expose only approved deltas, fixed activity values and sanitized error codes.
"""

import json
import re

KINDS = {
    "configuration",
    "safety_input",
    "memory_restore",
    "memory_recall",
    "memory_check",
    "generation",
    "delegation",
    "model",
    "tool",
    "safety_handoff",
    "safety_tool",
    "safety_output",
    "memory_save",
    "delivery",
}
STATES = {
    "running",
    "succeeded",
    "denied",
    "blocked",
    "failed",
    "cancelled",
    "timed_out",
}
ROLES = {"orchestrator", "research", "analysis"}
TOOLS = {
    "delegate_research",
    "delegate_analysis",
    "read_document",
    "list_demo_catalog",
    "browse_page",
    "search_reports",
    "execute_python",
    "query_employees",
    "trace_relationships",
}
CODES = {
    "configuration_unavailable",
    "input_blocked",
    "output_blocked",
    "safety_unavailable",
    "conversation_unavailable",
    "memory_unavailable",
    "generation_unavailable",
    "rate_limited",
    "tool_denied",
    "authentication_required",
}


def status(value, entries):
    if (
        not isinstance(value, dict)
        or not {"id", "kind", "state", "elapsedMs"} <= value.keys()
        or value.keys()
        - {"id", "parentId", "kind", "state", "agent", "tool", "elapsedMs"}
    ):
        raise ValueError("Invalid activity")
    if (
        not isinstance(value["id"], str)
        or not re.fullmatch(r"a[1-9][0-9]{0,3}", value["id"])
        or not isinstance(value["kind"], str)
        or value["kind"] not in KINDS
        or not isinstance(value["state"], str)
        or value["state"] not in STATES
        or type(value["elapsedMs"]) is not int
        or not 0 <= value["elapsedMs"] <= 3600000
    ):
        raise ValueError("Invalid activity")
    for key, allowed in (("agent", ROLES), ("tool", TOOLS)):
        if key in value and (
            not isinstance(value[key], str) or value[key] not in allowed
        ):
            raise ValueError("Invalid activity")
    if "parentId" in value and (
        not isinstance(value["parentId"], str)
        or value["parentId"] not in entries
        or value["parentId"] == value["id"]
    ):
        raise ValueError("Invalid activity parent")
    previous = entries.get(value["id"])
    if previous is None:
        if len(entries) >= 1000 or value["state"] != "running":
            raise ValueError("Invalid activity start")
    elif (
        previous["state"] != "running"
        or value["state"] == "running"
        or value["elapsedMs"] < previous["elapsedMs"]
        or {k: v for k, v in previous.items() if k not in {"state", "elapsedMs"}}
        != {k: v for k, v in value.items() if k not in {"state", "elapsedMs"}}
    ):
        raise ValueError("Invalid activity completion")
    entries[value["id"]] = value
    return value


def events(stream):
    entries = {}
    answer_bytes = 0
    nonempty = False
    lines = []
    size = 0
    frames = 0
    while True:
        line = stream.readline(16385)
        if not line:
            raise ValueError("Interrupted Runtime stream")
        size += len(line)
        if size > 16384:
            raise ValueError("Runtime frame too large")
        if line not in (b"\n", b"\r\n"):
            lines.append(line.decode("utf-8").rstrip("\r\n"))
            continue
        frames += 1
        if frames > 10000:
            raise ValueError("Runtime event limit exceeded")
        name = None
        data = []
        for item in lines:
            if item.startswith("event:"):
                name = item[6:].strip()
            elif item.startswith("data:"):
                data.append(item[5:].lstrip())
        lines, size = [], 0
        if not data:
            yield None
            continue
        value = json.loads("\n".join(data))
        if name == "error":
            code = value.get("code") if isinstance(value, dict) else None
            if not isinstance(code, str) or code not in CODES:
                raise ValueError("Invalid Runtime error")
            yield ("error", code)
            return
        if name == "status":
            yield ("status", status(value, entries))
        elif name == "delta":
            if (
                not isinstance(value, dict)
                or set(value) != {"text"}
                or not isinstance(value["text"], str)
                or not value["text"]
            ):
                raise ValueError("Invalid Runtime delta")
            answer_bytes += len(value["text"].encode())
            nonempty |= bool(value["text"].strip())
            if answer_bytes > 200 * 1024:
                raise ValueError("Runtime answer too large")
            yield value["text"]
        elif name == "done" and value == {} and nonempty:
            return
        else:
            raise ValueError("Invalid Runtime event")
