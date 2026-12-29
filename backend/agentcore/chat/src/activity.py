"""Public request activity.

Purpose:
    Publish bounded lifecycle metadata without exposing model or tool content.

Responsibilities:
    - Correlate nested stages and real Strands calls within one request.
    - Limit public metadata to fixed kinds, roles, tools and outcomes.
    - Measure elapsed time and finish abandoned activities on termination.
"""

import asyncio
import contextvars
import time
from contextlib import contextmanager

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
current = contextvars.ContextVar("activity", default=None)
parent = contextvars.ContextVar("activity_parent", default=None)


def outcome(error):
    name = type(error).__name__
    if isinstance(error, asyncio.CancelledError):
        return "cancelled"
    if isinstance(error, TimeoutError) or name in {
        "ToolTimeoutError",
        "ReadTimeoutError",
        "ConnectTimeoutError",
    }:
        return "timed_out"
    if name in {"ToolDeniedError", "ConversationUnavailable"}:
        return "denied"
    if name in {"HandoffBlocked", "ToolSafetyError"}:
        return "blocked"
    return "failed"


class Timeline:
    """Keep only public metadata; the sink controls transport backpressure."""

    def __init__(self, emit):
        self.emit = emit
        self.entries = {}

    def start(self, kind, agent=None, tool=None, parent_id=None):
        if (
            kind not in KINDS
            or agent is not None
            and agent not in ROLES
            or tool is not None
            and tool not in TOOLS
        ):
            raise ValueError("Invalid activity")
        if len(self.entries) >= 1000:
            raise ValueError("Activity limit exceeded")
        identifier = f"a{len(self.entries) + 1}"
        data = {"id": identifier, "kind": kind, "state": "running", "elapsedMs": 0}
        for key, value in (
            ("agent", agent),
            ("tool", tool),
            ("parentId", parent_id or parent.get()),
        ):
            if value is not None:
                data[key] = value
        self.entries[identifier] = (time.monotonic(), data)
        self.emit("status", data.copy())
        return identifier

    def finish(self, identifier, state="succeeded"):
        if state not in STATES - {"running"}:
            raise ValueError("Invalid activity state")
        started, data = self.entries[identifier]
        if data["state"] != "running":
            return
        data.update(
            state=state,
            elapsedMs=min(3600000, max(0, int((time.monotonic() - started) * 1000))),
        )
        self.emit("status", data.copy())

    def close(self, state):
        for identifier in reversed(self.entries):
            self.finish(identifier, state)


def start(kind, **metadata):
    timeline = current.get()
    return timeline.start(kind, **metadata) if timeline is not None else None


def finish(identifier, state="succeeded"):
    if identifier is not None:
        current.get().finish(identifier, state)


@contextmanager
def stage(kind, **metadata):
    identifier = start(kind, **metadata)
    token = parent.set(identifier or parent.get())
    try:
        yield identifier
    except BaseException as error:
        finish(identifier, outcome(error))
        raise
    else:
        finish(identifier)
    finally:
        parent.reset(token)


def checked(check, text, source, kind):
    identifier = start(kind)
    try:
        decision = check(text, source)
    except BaseException as error:
        finish(identifier, outcome(error))
        raise
    finish(
        identifier,
        {"allowed": "succeeded", "blocked": "blocked"}.get(decision.value, "failed"),
    )
    return decision
