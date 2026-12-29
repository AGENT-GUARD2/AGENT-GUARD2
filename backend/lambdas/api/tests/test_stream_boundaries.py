"""Streaming boundary and worker regressions.

Purpose:
    Verify exact wire limits, terminal failures and bounded transport cleanup.

Responsibilities:
    - Exercise accepted limits and failures before transport exhaustion.
    - Validate minimal metadata and completion transitions.
    - Keep backpressure retries and consumer cleanup observable.
"""

import io
import json
from unittest.mock import Mock

import pytest

import runtime
from stream_events import events, status


def frame(name, value):
    return f"event:{name}\ndata:{json.dumps(value)}\n\n".encode()


# Accept the minimal metadata schema, inclusive duration cap and zero-duration completion.
def test_minimal_activity_and_completion():
    entries = {}
    value = {"id": "a1", "kind": "configuration", "state": "running", "elapsedMs": 0}
    assert status(value, entries) == value
    assert status({**value, "state": "succeeded"}, entries)["elapsedMs"] == 0
    assert (
        status({**value, "id": "a2", "elapsedMs": 3600000}, entries)["elapsedMs"]
        == 3600000
    )


# Unknown completion states and nonexistent parents cannot pass a valid lifecycle.
@pytest.mark.parametrize(
    "change",
    [{"state": "unknown"}, {"parentId": "a9"}, {"parentId": 1}, {"parentId": []}],
)
def test_invalid_activity_completion(change):
    value = {"id": "a1", "kind": "model", "state": "running", "elapsedMs": 10}
    entries = {"a1": value}
    candidate = {**value, "id": "a2", "parentId": "a1", **change}
    with pytest.raises(ValueError):
        status(candidate, entries)
    assert entries == {"a1": value}
    if "state" in change:
        with pytest.raises(ValueError):
            status({**value, **change}, entries)


# The parser accepts an exact-size frame and rejects a single additional byte before yielding.
def test_exact_frame_limit():
    stream = events(io.BytesIO((b":" + b"x" * 16381 + b"\n\n") * 2))
    assert next(stream) is None
    assert next(stream) is None
    for payload in (
        b":" + b"x" * 16382 + b"\n\n",
        b":" + b"x" * 9000 + b"\n:" + b"y" * 9000 + b"\n\n",
    ):
        with pytest.raises(ValueError):
            next(events(io.BytesIO(payload)))


# No upstream read may allocate more than the maximum frame plus one overflow byte.
def test_bounded_wire_read():
    class Stream(io.BytesIO):
        def readline(self, limit=-1):
            assert limit == 16385
            return super().readline(limit)

    assert list(
        events(Stream(frame("delta", {"text": "approved"}) + frame("done", {})))
    ) == ["approved"]


# Exactly 200 KiB is deliverable; an overflow byte fails before it can reach the consumer.
def test_exact_answer_limit():
    block = frame("delta", {"text": "x" * 1024})
    assert len(list(events(io.BytesIO(block * 200 + frame("done", {}))))) == 200
    stream = events(
        io.BytesIO(block * 200 + frame("delta", {"text": "x"}) + frame("done", {}))
    )
    for _ in range(200):
        assert next(stream) == "x" * 1024
    with pytest.raises(ValueError):
        next(stream)


# The event budget includes comments and accepts its exact boundary including done.
def test_exact_event_limit():
    payload = (
        b": heartbeat\n\n" * 9998
        + frame("delta", {"text": "approved"})
        + frame("done", {})
    )
    assert len(list(events(io.BytesIO(payload)))) == 9999
    stream = events(io.BytesIO(b": heartbeat\n\n" * 10001))
    for _ in range(10000):
        assert next(stream) is None
    with pytest.raises(ValueError):
        next(stream)


# Compact fields, multiline JSON and trailing whitespace preserve an already nonempty answer.
def test_sse_field_forms():
    payload = (
        b'event:delta\ndata:{"text":\ndata:"approved"}\n\n'
        + frame("delta", {"text": " "})
        + frame("done", {})
    )
    assert list(events(io.BytesIO(payload))) == ["approved", " "]
    with pytest.raises(ValueError):
        next(events(io.BytesIO(b'event:deltaX\ndata:{"text":"bad"}\n\n')))


# A temporary full queue retries every item with a bounded wait and bounded worker join.
def test_heartbeat_backpressure(monkeypatch):
    queue_type = runtime.queue.Queue
    thread_type = runtime.threading.Thread
    created, waits, joins = [], [], []

    class Queue(queue_type):
        def __init__(self, *args, **kwargs):
            super().__init__(*args, **kwargs)
            self.full_once = True
            created.append(self)

        def put(self, value, timeout=None):
            waits.append(timeout)
            if self.full_once:
                self.full_once = False
                raise runtime.queue.Full
            return super().put(value, timeout=timeout)

    class Thread(thread_type):
        def join(self, timeout=None):
            joins.append(timeout)
            super().join(timeout=0.5)

    monkeypatch.setattr(runtime.queue, "Queue", Queue)
    monkeypatch.setattr(runtime.threading, "Thread", Thread)
    assert [
        item
        for item in runtime.heartbeats(lambda: iter(["approved"]))
        if item is not None
    ] == ["approved"]
    assert all(0 < item.maxsize <= 128 for item in created)
    assert all(value is not None and 0 < value <= 0.2 for value in waits)
    assert all(value is not None and 0 < value <= 0.2 for value in joins)


# A producer exception is raised on the consumer instead of becoming a delta or an unpacking error.
def test_heartbeat_producer_error():
    def source():
        yield "approved"
        raise ValueError("synthetic failure")

    stream = runtime.heartbeats(source)
    assert next(stream) == "approved"
    with pytest.raises(ValueError, match="synthetic failure"):
        next(stream)


# A worker that already completed does not receive a late cancellation request.
def test_completed_worker_is_not_cancelled(monkeypatch):
    class Thread:
        def __init__(self, target, daemon):
            self.target = target

        def start(self):
            self.target()

        def is_alive(self):
            return False

        def join(self, timeout=None):
            pass

    source = Mock(__iter__=lambda _: iter(["approved"]))
    monkeypatch.setattr(runtime.threading, "Thread", Thread)
    assert list(runtime.heartbeats(lambda: source)) == ["approved"]
    source.cancel.assert_not_called()
    source.close.assert_called_once()
