"""History operation concurrency controls.

Purpose:
    Verify that one caller cannot occupy all history request capacity.

Responsibilities:
    - Enforce owner-scoped leases and preserve request results on release failures.
    - Keep expired leases reclaimable without affecting another caller.
"""

from unittest.mock import Mock

import pytest
from botocore.exceptions import ClientError

import history_capacity


def conditional_failure():
    return ClientError(
        {"Error": {"Code": "ConditionalCheckFailedException", "Message": "busy"}},
        "PutItem",
    )


# Limit simultaneous requests for the same caller and reclaim expired slots.
def test_history_slots_limit_and_expire(monkeypatch):
    stored = {}
    now = [1000]
    api = Mock()

    def put_item(*, Item, ExpressionAttributeValues, **_):
        key = Item["id"]["S"]
        if key in stored and int(stored[key]["expires_at"]["N"]) >= int(
            ExpressionAttributeValues[":now"]["N"]
        ):
            raise conditional_failure()
        stored[key] = Item

    def delete_item(*, Key, ExpressionAttributeValues, **_):
        key = Key["id"]["S"]
        if stored[key]["owner"] != ExpressionAttributeValues[":owner"]:
            raise conditional_failure()
        del stored[key]

    api.put_item.side_effect = put_item
    api.delete_item.side_effect = delete_item
    monkeypatch.setattr(history_capacity, "client", lambda: api)
    monkeypatch.setenv("COORDINATION_TABLE", "coordination")
    monkeypatch.setattr(history_capacity.time, "time", lambda: now[0])
    with history_capacity.slot("alice"), history_capacity.slot("alice"):
        with (
            pytest.raises(history_capacity.CapacityExceeded),
            history_capacity.slot("alice"),
        ):
            pass
        with history_capacity.slot("bob"):
            assert len(stored) == 3
    assert stored == {}
    stale = history_capacity.slot("alice")
    stale.__enter__()
    now[0] += history_capacity.LEASE_SECONDS + 1
    with history_capacity.slot("alice"):
        stale.__exit__(None, None, None)
        assert len(stored) == 1


# Preserve a completed operation when releasing its lease fails.
def test_release_failure_does_not_replace_result(monkeypatch):
    api = Mock()
    api.delete_item.side_effect = RuntimeError("private detail")
    monkeypatch.setattr(history_capacity, "client", lambda: api)
    monkeypatch.setenv("COORDINATION_TABLE", "coordination")
    with history_capacity.slot("alice"):
        completed = True
    assert completed


# Propagate a storage failure before entering the protected operation.
def test_storage_failure_prevents_operation(monkeypatch):
    api = Mock()
    api.put_item.side_effect = RuntimeError("storage unavailable")
    monkeypatch.setattr(history_capacity, "client", lambda: api)
    monkeypatch.setenv("COORDINATION_TABLE", "coordination")
    with (
        pytest.raises(
            history_capacity.CapacityUnavailable, match="History capacity unavailable"
        ),
        history_capacity.slot("alice"),
    ):
        pytest.fail("must not run")
