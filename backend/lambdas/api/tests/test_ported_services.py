from unittest.mock import MagicMock, patch

import pytest

import history
import reply

ID = "01234567-89ab-cdef-0123-456789abcdef"


def test_history_operations_preserve_keys_and_partition():
    db = MagicMock()
    db.name = "table"
    db.meta.client.get_paginator.return_value.paginate.return_value = [
        {"Items": [{"record_sort_key": "one"}]},
        {"Items": [{"record_sort_key": "two"}]},
    ]
    with patch("history.table", return_value=db):
        assert len(history.list_conversations("alice")) == 2
        assert len(history.list_turns("alice", ID)) == 2
        history.save_turn(
            "alice", {"id": ID, "title": "Title"}, {"id": ID, "createdAt": 42}
        )
        items = db.meta.client.transact_write_items.call_args.kwargs["TransactItems"]
        assert items[0]["Update"]["Key"] == {
            "user_partition_key": "USER#alice",
            "record_sort_key": f"CONV#{ID}",
        }
        assert (
            items[1]["Put"]["Item"]["record_sort_key"]
            == f"TURN#{ID}#0000000000000042#{ID}"
        )
        history.rename_conversation("alice", ID, "New")
        assert (
            db.update_item.call_args.kwargs["Key"]["user_partition_key"] == "USER#alice"
        )
        history.delete_conversation("alice", ID)
        assert (
            db.batch_writer.return_value.__enter__.return_value.delete_item.call_count
            == 2
        )
        db.delete_item.assert_called_once_with(
            Key={"user_partition_key": "USER#alice", "record_sort_key": f"CONV#{ID}"}
        )


def test_database_factory(monkeypatch):
    monkeypatch.setenv("CHAT_MEMORY_TABLE", "table")
    history.database.cache_clear()
    with patch("history.boto3.resource") as resource:
        assert history.table() == resource.return_value.Table.return_value
        resource.assert_called_once_with("dynamodb")
    history.database.cache_clear()


def test_invalid_history_identifiers():
    assert history.valid_id(ID)
    assert not history.valid_id("bad")
    with pytest.raises(ValueError):
        history.list_turns("alice", "bad")
    with pytest.raises(ValueError):
        history.query("", "CONV#")


class Stream(list):
    def close(self):
        self.closed = True


def test_reply_streams_and_closes(monkeypatch):
    monkeypatch.setenv("BEDROCK_INFERENCE_PROFILE_ARN", "profile")
    stream = Stream(
        [
            {"contentBlockDelta": {"delta": {"text": "hi"}}},
            {"messageStop": {"stopReason": "end_turn"}},
        ]
    )
    with patch("reply.client") as client:
        client.return_value.converse_stream.return_value = {"stream": stream}
        assert list(reply.reply("hello")) == ["hi"]
        assert stream.closed
        assert (
            client.return_value.converse_stream.call_args.kwargs["messages"][0][
                "content"
            ][0]["text"]
            == "hello"
        )


def test_reply_client():
    reply.client.cache_clear()
    with patch("reply.boto3.client") as client:
        assert reply.client() == client.return_value
        client.assert_called_once_with("bedrock-runtime")
    reply.client.cache_clear()


@pytest.mark.parametrize(
    "events",
    [
        [],
        [{"messageStop": {"stopReason": "guardrail_intervened"}}],
        [{"internalServerException": {}}],
    ],
)
def test_reply_rejects_incomplete_or_failed_streams(monkeypatch, events):
    monkeypatch.setenv("BEDROCK_INFERENCE_PROFILE_ARN", "profile")
    stream = Stream(events)
    with patch("reply.client") as client:
        client.return_value.converse_stream.return_value = {"stream": stream}
        with pytest.raises(ValueError):
            list(reply.reply("hello"))
    assert stream.closed
