"""Public activity boundary checks.

Purpose:
    Verify request-local stage metadata and lifecycle cleanup without model content.

Responsibilities:
    - Reject unknown public enums and bound event counts.
    - Preserve nested IDs and fixed failure outcomes through stage exceptions.
"""

import asyncio
from unittest.mock import Mock

import pytest

import activity
from protected_tools import ToolDeniedError, ToolSafetyError, ToolTimeoutError
from safety import Decision


# Reject metadata that could carry arbitrary model-generated names or values.
@pytest.mark.parametrize(
    "metadata",
    [
        {"kind": "private"},
        {"kind": "model", "agent": "private"},
        {"kind": "tool", "tool": "private"},
    ],
)
def test_metadata_allowlists(metadata):
    sink = Mock()
    with pytest.raises(ValueError):
        activity.Timeline(sink).start(**metadata)
    sink.assert_not_called()


# Correlate nested scopes and finish cancellation without leaking exception messages.
def test_stage_cancellation():
    events = []
    timeline = activity.Timeline(lambda name, value: events.append(value))
    token = activity.current.set(timeline)
    try:
        with (
            pytest.raises(asyncio.CancelledError),
            activity.stage("generation"),
            activity.stage("model", agent="orchestrator"),
        ):
            raise asyncio.CancelledError("Private detail")
    finally:
        activity.current.reset(token)
    assert events[1]["parentId"] == events[0]["id"]
    assert [item["state"] for item in events] == [
        "running",
        "running",
        "cancelled",
        "cancelled",
    ]
    assert "Private" not in str(events)
    assert activity.parent.get() is None


# Retain a blocked safety verdict as a fixed outcome without exposing checked content.
def test_checked_block_and_failure():
    events = []
    timeline = activity.Timeline(lambda name, value: events.append(value))
    token = activity.current.set(timeline)
    try:
        assert (
            activity.checked(
                lambda *_: Decision.BLOCKED, "Private text", "OUTPUT", "safety_output"
            )
            == Decision.BLOCKED
        )
        with pytest.raises(RuntimeError):
            activity.checked(
                Mock(side_effect=RuntimeError("Private")),
                "Private",
                "OUTPUT",
                "safety_output",
            )
    finally:
        activity.current.reset(token)
    assert events[1]["state"] == "blocked"
    assert events[-1]["state"] == "failed"
    assert "Private" not in str(events)


# Bound request-local history and reject invalid terminal states.
def test_activity_limits():
    timeline = activity.Timeline(Mock())
    for _ in range(1000):
        timeline.start("model")
    with pytest.raises(ValueError, match="limit"):
        timeline.start("model")
    with pytest.raises(ValueError, match="state"):
        timeline.finish("a1", "private")


# Translate only exception types into fixed public outcomes.
@pytest.mark.parametrize(
    "error,state",
    [
        (ToolDeniedError(), "denied"),
        (ToolSafetyError(), "blocked"),
        (ToolTimeoutError(), "timed_out"),
        (TimeoutError(), "timed_out"),
        (ValueError(), "failed"),
    ],
)
def test_failure_states(error, state):
    assert activity.outcome(error) == state
