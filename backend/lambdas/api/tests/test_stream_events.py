"""Upstream stream contract regressions.

Purpose:
    Verify bounded parsing and lifecycle validation independently of HTTP buffering.

Responsibilities:
    - Reject malformed frames, invalid activity transitions and terminal omissions.
    - Preserve Unicode, comments, sanitized failures and explicit completion.
"""

import io
import json
import socket
from unittest.mock import Mock

import pytest

from stream_events import events, status


def frame(name, data):
    return f"event: {name}\r\ndata: {json.dumps(data)}\r\n\r\n".encode()


BASE = {
    "id": "a1",
    "kind": "model",
    "state": "running",
    "elapsedMs": 0,
    "agent": "research",
}


###############################
# Metadata boundaries
###############################


# Reject non-contract values and private metadata rather than forwarding them.
@pytest.mark.parametrize(
    "value",
    [
        None,
        [],
        {},
        {**BASE, "text": "private"},
        {**BASE, "id": "private"},
        {**BASE, "kind": "unknown"},
        {**BASE, "state": "unknown"},
        {**BASE, "agent": "unknown"},
        {**BASE, "tool": "unknown"},
        {**BASE, "elapsedMs": True},
        {**BASE, "elapsedMs": -1},
        {**BASE, "elapsedMs": 3600001},
        {**BASE, "parentId": "a1"},
        {**BASE, "state": "succeeded"},
    ],
)
def test_invalid_metadata(value):
    with pytest.raises(ValueError):
        status(value, {})


# Require matching lifecycle metadata, monotonic durations and existing parent IDs.
def test_lifecycle_and_parent_validation():
    entries = {}
    assert status(BASE, entries) == BASE
    child = {
        **BASE,
        "id": "a2",
        "parentId": "a1",
        "kind": "tool",
        "tool": "read_document",
    }
    assert status(child, entries) == child
    for value in (
        BASE,
        {**BASE, "state": "succeeded", "agent": "analysis"},
        {**BASE, "parentId": "a9", "state": "succeeded"},
    ):
        with pytest.raises(ValueError):
            status(value, entries)
    status({**BASE, "state": "succeeded", "elapsedMs": 10}, entries)
    with pytest.raises(ValueError):
        status({**BASE, "state": "succeeded", "elapsedMs": 20}, entries)
    with pytest.raises(ValueError):
        status({**BASE, "id": "a1001"}, {f"a{i}": BASE for i in range(1, 1001)})


###############################
# Incremental transport
###############################


# Read no further than each completed frame and preserve multibyte content and keepalives.
def test_incremental_frames():
    parts = [
        b": keepalive\r\n\r\n",
        frame("status", BASE),
        frame("delta", {"text": "😀é"}),
        frame("done", {}),
    ]
    stream = io.BytesIO(b"".join(parts))
    result = events(stream)
    assert next(result) is None
    assert stream.tell() == len(parts[0])
    assert next(result) == ("status", BASE)
    assert next(result) == "😀é"
    assert list(result) == []


# Every public upstream error terminates parsing without passing its supplied message.
def test_sanitized_error():
    stream = io.BytesIO(
        frame("error", {"code": "output_blocked", "message": "private"})
        + frame("done", {})
    )
    assert list(events(stream)) == [("error", "output_blocked")]
    assert stream.tell() < len(stream.getvalue())


# Fail closed on bad JSON, invalid deltas, unknown events and frame or answer limits.
@pytest.mark.parametrize(
    "payload",
    [
        b"data: not-json\n\n",
        frame("delta", {}),
        frame("delta", {"text": 1}),
        frame("delta", {"text": ""}),
        frame("delta", {"text": "a", "private": "x"}),
        frame("unknown", {}),
        frame("error", {"code": "private"}),
        frame("error", []),
        frame("done", {}),
        frame("delta", {"text": " "}) + frame("done", {}),
        b"x" * 16385 + b"\n\n",
        b"data: \xff\n\n",
        frame("delta", {"text": "x" * 1024}) * 201,
    ],
)
def test_invalid_stream(payload):
    with pytest.raises((ValueError, UnicodeError)):
        list(events(io.BytesIO(payload)))


# Bound streams made entirely of comments as well as payload-bearing frames.
def test_event_count_limit():
    with pytest.raises(ValueError, match="event limit"):
        list(events(io.BytesIO(b": heartbeat\n\n" * 10001)))


# Explicit cancellation interrupts a blocking upstream socket and closes its connection.
def test_adapter_cancellation(monkeypatch):
    import reply

    monkeypatch.setenv("AGENTCORE_RUNTIME_HOST", "synthetic.invalid")
    monkeypatch.setenv("AGENTCORE_RUNTIME_ARN", "synthetic")
    monkeypatch.setenv("AGENTCORE_RUNTIME_ENDPOINT", "live")
    connection = Mock()
    connection.getresponse.return_value.status = 200
    connection.getresponse.return_value.getheader.return_value = "text/event-stream"
    connection.getresponse.return_value.readline.side_effect = io.BytesIO(
        frame("delta", {"text": "approved"})
    ).readline
    monkeypatch.setattr(
        reply.http.client, "HTTPSConnection", Mock(return_value=connection)
    )
    source = reply.reply("Synthetic", "token", "session")
    assert next(source) == "approved"
    source.cancel()
    connection.sock.shutdown.assert_called_once_with(socket.SHUT_RDWR)
    source.close()
    assert connection.close.call_count >= 1
