import json
from unittest.mock import patch

import pytest

import runtime
from http_helpers import request_body, valid_text
from main import lambda_handler

ID = "01234567-89ab-cdef-0123-456789abcdef"
CTX = runtime.context({"Lambda-Runtime-Aws-Request-Id": "test"})


def event(method="POST", body=None, path="/api/v1/chat/history", auth=True):
    return {
        "httpMethod": method,
        "path": path,
        "headers": {},
        "requestContext": {"authorizer": {"claims": {"sub": "alice"} if auth else {}}},
        "body": json.dumps(body) if body is not None else None,
    }


def call(body=None, method="POST", auth=True):
    return lambda_handler(event(method, body, auth=auth), CTX)


def test_history_route_save_load_rename_delete():
    turn = {
        "id": ID,
        "prompt": "hi",
        "reply": "yes",
        "state": "complete",
        "stage": 3,
        "createdAt": 1,
    }
    conversation = {"id": ID, "title": "title"}
    with (
        patch("history.save_turn") as save,
        patch("history.rename_conversation") as rename,
        patch("history.delete_conversation") as delete,
        patch("history.list_conversations") as conversations,
        patch("history.list_turns") as turns,
    ):
        assert (
            call({"action": "save", "conversation": conversation, "turn": turn})[
                "statusCode"
            ]
            == 200
        )
        save.assert_called_once_with("alice", conversation, turn)
        conversations.return_value = [conversation]
        turns.return_value = [turn]
        assert json.loads(call(method="GET")["body"]) == [
            {**conversation, "turns": [turn]}
        ]
        assert call({"action": "rename", "id": ID, "title": "new"})["statusCode"] == 200
        rename.assert_called_once_with("alice", ID, "new")
        assert call({"action": "delete", "id": ID})["statusCode"] == 200
        delete.assert_called_once_with("alice", ID)
        conversations.side_effect = ValueError("secret")
        assert json.loads(call(method="GET")["body"]) == {
            "error": "History unavailable"
        }
    assert call(auth=False)["statusCode"] == 401


@pytest.mark.parametrize(
    "body",
    [
        None,
        {},
        {"action": "delete", "id": "bad"},
        {"action": "rename", "id": ID, "title": " "},
        {"action": "save", "conversation": {}, "turn": {}},
    ],
)
def test_invalid_history(body):
    assert call(body)["statusCode"] == 400


def test_stream_events():
    assert runtime.stream_response(event(auth=False))[0] == 401
    assert runtime.stream_response(event(body=None))[0] == 400
    assert runtime.stream_response(event(body={"message": " "}))[0] == 400
    with patch("runtime.reply", return_value=iter(["first", "second"])):
        status, headers, chunks = runtime.stream_response(event(body={"message": "hi"}))
        assert status == 200 and headers["Content-Type"].startswith("text/event-stream")
        assert next(chunks) == b'event: delta\ndata: {"text": "first"}\n\n'
        assert len(list(chunks)) == 2
    with patch("runtime.reply", side_effect=ValueError("private")):
        payload = b"".join(runtime.stream_response(event(body={"message": "hi"}))[2])
        assert b"event: error" in payload and b"private" not in payload


def test_runtime_posts_stream_and_buffered(monkeypatch):
    class Connection:
        def __init__(self, api):
            self.api = api

        def request(self, method, path, body, headers, **kwargs):
            self.body = b"".join(body) if kwargs else body
            self.headers = headers
            sent.append(self)

        def getresponse(self):
            return type("Response", (), {"status": 202, "read": lambda self: b""})()

        def close(self):
            pass

    sent = []
    monkeypatch.setattr(runtime.http.client, "HTTPConnection", Connection)
    headers = {
        "Lambda-Runtime-Aws-Request-Id": "abc",
        "Lambda-Runtime-Trace-Id": "trace",
    }
    with patch("runtime.reply", return_value=iter(["hi"])):
        runtime.invoke(
            "localhost",
            event(body={"message": "hey"}, path="/api/v1/chat/messages/stream"),
            headers,
        )
    metadata, data = sent[-1].body.split(b"\0" * 8, 1)
    assert json.loads(metadata)["statusCode"] == 200
    assert b"event: delta" in data and b"event: done" in data
    assert sent[-1].headers["Transfer-Encoding"] == "chunked"
    runtime.invoke(
        "localhost",
        event(method="GET", path="/api/v1/healthz"),
        {"Lambda-Runtime-Aws-Request-Id": "abc"},
    )
    assert json.loads(sent[-1].body)["statusCode"] == 200


def test_body_validation():
    assert request_body({"body": "[]"}) is None
    assert request_body({"body": "{"}) is None
    assert request_body({"body": "{}", "isBase64Encoded": True}) is None
    assert not valid_text("é" * 5, 9)


def test_runtime_http_protocol_streams_incrementally(monkeypatch):
    import http.server
    import threading

    first_chunk = threading.Event()
    release = threading.Event()
    captured = []

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_POST(self):
            while True:
                size = int(self.rfile.readline().strip(), 16)
                if not size:
                    self.rfile.readline()
                    break
                captured.append(self.rfile.read(size))
                self.rfile.read(2)
                if len(captured) == 2:
                    first_chunk.set()
            self.send_response(202)
            self.end_headers()

        def log_message(self, *args):
            pass

    server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
    server_thread = threading.Thread(target=server.handle_request)
    server_thread.start()

    def generate(_message):
        yield "first"
        assert release.wait(5)
        yield "second"

    monkeypatch.setattr(runtime, "reply", generate)
    worker = threading.Thread(
        target=runtime.invoke,
        args=(
            f"127.0.0.1:{server.server_port}",
            event(body={"message": "hi"}, path="/api/v1/chat/messages/stream"),
            {"Lambda-Runtime-Aws-Request-Id": "id"},
        ),
    )
    worker.start()
    try:
        assert first_chunk.wait(5)
        assert b"first" in captured[1]
    finally:
        release.set()
        worker.join(5)
        server_thread.join(5)
        server.server_close()
    assert b"second" in captured[2]
    assert b"event: done" in captured[3]


def test_invalid_unicode_and_state_are_rejected():
    assert request_body({"body": "\ud800"}) is None
    assert not valid_text("\ud800", 10)
    turn = {
        "id": ID,
        "prompt": "hi",
        "reply": "yes",
        "state": [],
        "stage": 3,
        "createdAt": 1,
    }
    assert (
        call(
            {"action": "save", "conversation": {"id": ID, "title": "x"}, "turn": turn}
        )["statusCode"]
        == 400
    )
