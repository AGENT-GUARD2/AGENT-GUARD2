"""AgentCore API adapter tests.

Purpose:
    Verify chat reaches the approved Runtime without disclosing unchecked responses.

Responsibilities:
    - Check the endpoint, session isolation and bounded SDK configuration.
    - Reject failed, oversized and malformed responses and close every stream.
"""

import hashlib
import io
import json
from unittest.mock import Mock
from urllib.parse import quote

import pytest

import reply


@pytest.fixture
def runtime(monkeypatch):
    monkeypatch.setenv("AGENTCORE_RUNTIME_HOST", "runtime.example.invalid")
    monkeypatch.setenv(
        "AGENTCORE_RUNTIME_ARN",
        "arn:aws:bedrock-agentcore:eu-west-3:000000000000:runtime/test",
    )
    monkeypatch.setenv("AGENTCORE_RUNTIME_ENDPOINT", "live")
    conn = Mock()
    factory = Mock(return_value=conn)
    monkeypatch.setattr(reply.http.client, "HTTPSConnection", factory)
    return conn


SESSION = "a" * 64


def response(body=b'{"reply":"Checked answer"}', **overrides):
    stream = overrides.get(
        "response", Mock(read=Mock(side_effect=io.BytesIO(body).read))
    )
    stream.readline.side_effect = io.BytesIO(body).readline
    stream.status = overrides.get("statusCode", 200)
    stream.getheader.return_value = overrides.get(
        "contentType", "application/json; charset=utf-8"
    )
    return stream


# Verify sessions are stable per owner and conversation and never shared across them.
def test_session_id_is_scoped_to_user_and_conversation():
    conversation = "22222222-2222-4222-8222-222222222222"
    session = reply.session_id("alice", conversation)
    assert session == hashlib.sha256(f"alice\n{conversation}".encode()).hexdigest()
    assert reply.session_id("alice") == hashlib.sha256(b"alice\n").hexdigest()
    assert len(session) == 64
    assert session.isalnum()
    assert (
        len(
            {
                session,
                reply.session_id("bob", conversation),
                reply.session_id("alice"),
                reply.session_id("bob"),
                reply.session_id("alice", "33333333-3333-4333-8333-333333333333"),
            }
        )
        == 5
    )


# Verify only the server-selected endpoint receives prompts in the caller's session.
def test_runtime_invocations_use_the_given_session(runtime):
    responses = [response(), response()]
    runtime.getresponse.side_effect = responses
    for _ in range(2):
        assert list(
            reply.reply("Synthetic question", "synthetic.jwt.token", SESSION)
        ) == ["Checked answer"]
    calls = runtime.request.call_args_list
    sessions = []
    for call in calls:
        assert call.args == (
            "POST",
            "/runtimes/"
            + quote(
                "arn:aws:bedrock-agentcore:eu-west-3:000000000000:runtime/test", safe=""
            )
            + "/invocations?qualifier=live",
        )
        assert call.kwargs["body"] == b'{"prompt": "Synthetic question"}'
        headers = call.kwargs["headers"].copy()
        sessions.append(headers.pop("X-Amzn-Bedrock-AgentCore-Runtime-Session-Id"))
        assert headers == {
            "Authorization": "Bearer synthetic.jwt.token",
            "Content-Type": "application/json",
            "Accept": "text/event-stream",
        }
    assert sessions == [SESSION, SESSION]
    for stream in responses:
        stream.getheader.assert_called_once_with("Content-Type", "")
        stream.close.assert_called_once_with()
    assert runtime.close.call_count == 2


# Verify failures disclose no partial text and always close the response body.
@pytest.mark.parametrize(
    ("body", "overrides", "error"),
    [
        (b'{"reply":"ok"}', {"statusCode": 403}, "^Runtime response failed$"),
        (b'{"reply":"ok"}', {"statusCode": 503}, "^Runtime response failed$"),
        (
            b'{"reply":"ok"}',
            {"contentType": "text/event-stream"},
            "^Interrupted Runtime stream$",
        ),
        (b'{"error":"unknown"}', {}, "^Invalid Runtime response$"),
        (b'{"error":null}', {}, "^Invalid Runtime response$"),
        (b'{"error":[]}', {}, "^Invalid Runtime response$"),
        (
            b'{"error":"tool_denied","reply":"private"}',
            {},
            "^Invalid Runtime response$",
        ),
        (b"not JSON", {}, None),
        (b"null", {}, "^Invalid Runtime response$"),
        (b"[]", {}, "^Invalid Runtime response$"),
        (b'"text"', {}, "^Invalid Runtime response$"),
        (b'{"reply":null}', {}, "^Invalid Runtime response$"),
        (b'{"reply":42}', {}, "^Invalid Runtime response$"),
        (b'{"reply":" "}', {}, "^Invalid Runtime response$"),
        (b'{"reply":"\\ud800"}', {}, None),
        (b'{"reply":"ok","actor":"admin"}', {}, "^Invalid Runtime response$"),
        (
            json.dumps({"reply": "a" * 204801}).encode(),
            {},
            "^Invalid Runtime response$",
        ),
        (b" " * 1300001, {}, "^Runtime response too large$"),
    ],
)
def test_invalid_responses_are_withheld(runtime, body, overrides, error):
    value = response(body, **overrides)
    runtime.getresponse.return_value = value
    with pytest.raises((ValueError, UnicodeError), match=error):
        next(reply.reply("question", "synthetic.jwt.token", SESSION))
    value.close.assert_called_once_with()
    runtime.close.assert_called_once_with()


# Verify all Content-Type parameters are ignored after its media type.
def test_content_type_parameters(runtime):
    value = response(contentType=" application/json ; charset=utf-8; version=1")
    runtime.getresponse.return_value = value
    assert list(reply.reply("question", "synthetic.jwt.token", SESSION)) == [
        "Checked answer"
    ]
    value.close.assert_called_once_with()
    runtime.close.assert_called_once_with()


# Verify the exact JSON envelope size limit remains accepted.
def test_exact_envelope_limit(runtime):
    body = b'{"reply":"ok"}'
    value = response(b" " * (1300000 - len(body)) + body)
    runtime.getresponse.return_value = value
    assert list(reply.reply("question", "synthetic.jwt.token", SESSION)) == ["ok"]
    value.close.assert_called_once_with()
    runtime.close.assert_called_once_with()


# Verify the largest valid UTF-8 reply can be decoded from escaped JSON.
def test_utf8_response_limit(runtime):
    value = response(json.dumps({"reply": "é" * 102400}).encode())
    runtime.getresponse.return_value = value
    assert (
        "".join(reply.reply("question", "synthetic.jwt.token", SESSION)) == "é" * 102400
    )
    value.close.assert_called_once_with()
    runtime.close.assert_called_once_with()


# Verify the adapter bounds reading before parsing even if the body keeps growing.
def test_body_read_is_bounded(runtime):
    stream = Mock()
    stream.read.return_value = b" " * 1300001
    runtime.getresponse.return_value = response(response=stream)
    with pytest.raises(ValueError, match="too large"):
        next(reply.reply("question", "synthetic.jwt.token", SESSION))
    stream.read.assert_called_once_with(1300001)
    stream.close.assert_called_once_with()


# Verify TLS uses bounded connection/read timeouts and exactly one request.
def test_connection_configuration(runtime):
    runtime.getresponse.return_value = response()
    assert list(reply.reply("question", "synthetic.jwt.token", SESSION)) == [
        "Checked answer"
    ]
    reply.http.client.HTTPSConnection.assert_called_once_with(
        "runtime.example.invalid", timeout=3
    )
    runtime.connect.assert_called_once_with()
    runtime.sock.settimeout.assert_called_once_with(100)
    runtime.request.assert_called_once()
    runtime.close.assert_called_once_with()


# Verify redirects cannot forward the user's credential to a different host.
@pytest.mark.parametrize("status", [301, 302, 307, 308, 401, 403])
def test_redirects_and_auth_failures_are_not_retried(runtime, status):
    value = response(statusCode=status)
    runtime.getresponse.return_value = value
    with pytest.raises(ValueError, match="^Runtime response failed$"):
        next(reply.reply("question", "synthetic.jwt.token", SESSION))
    runtime.request.assert_called_once()
    value.close.assert_called_once_with()
    runtime.close.assert_called_once_with()


# Verify transport failures close the connection without repeating a non-idempotent invocation.
@pytest.mark.parametrize("method", ["connect", "request", "getresponse"])
def test_transport_failure_cleanup(runtime, method):
    getattr(runtime, method).side_effect = OSError("private provider detail")
    with pytest.raises(OSError):
        next(reply.reply("question", "synthetic.jwt.token", SESSION))
    runtime.close.assert_called_once_with()
    assert runtime.request.call_count <= 1


# Verify the adapter consumes and closes the standard library's actual HTTP response parser.
def test_real_http_response_parser(runtime):
    from types import SimpleNamespace

    body = b'{"reply":"Checked answer"}'
    wire = (
        b"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: "
        + str(len(body)).encode()
        + b"\r\n\r\n"
        + body
    )
    stream = reply.http.client.HTTPResponse(
        SimpleNamespace(makefile=lambda mode: io.BytesIO(wire))
    )
    stream.begin()
    runtime.getresponse.return_value = stream
    assert list(reply.reply("question", "synthetic.jwt.token", SESSION)) == [
        "Checked answer"
    ]
    assert stream.closed
    runtime.close.assert_called_once_with()


# Verify the exact Runtime policy denial becomes a distinct sanitized exception.
def test_tool_denial(runtime):
    stream = response(b'{"error":"tool_denied"}', statusCode=403)
    runtime.getresponse.return_value = stream
    with pytest.raises(reply.ToolDeniedError, match="^Tool access denied$"):
        next(reply.reply("question", "synthetic.jwt.token", SESSION))
    stream.read.assert_called_once_with(1025)
    stream.close.assert_called_once_with()
    runtime.close.assert_called_once_with()


# Verify a denial must have a valid bounded error envelope.
@pytest.mark.parametrize("size", [1024, 1025])
def test_denial_body_limit(runtime, size):
    body = b'{"error":"tool_denied"}'
    stream = response(body + b" " * (size - len(body)), statusCode=403)
    runtime.getresponse.return_value = stream
    expected = reply.ToolDeniedError if size == 1024 else ValueError
    message = "Tool access denied" if size == 1024 else "Runtime response failed"
    with pytest.raises(expected, match=f"^{message}$"):
        next(reply.reply("question", "synthetic.jwt.token", SESSION))
    stream.read.assert_called_once_with(1025)


# Verify non-JSON errors do not become policy denials.
def test_invalid_denial_body(runtime):
    runtime.getresponse.return_value = response(b"invalid", statusCode=403)
    with pytest.raises(ValueError, match="^Runtime response failed$"):
        next(reply.reply("question", "synthetic.jwt.token", SESSION))


# Carry conversation scope outside the prompt while retaining fresh Runtime sandbox sessions.
def test_conversation_payload(runtime):
    runtime.getresponse.return_value = response()
    conversation = "22222222-2222-4222-8222-222222222222"
    assert list(
        reply.reply("Recall", "synthetic.jwt.token", SESSION, conversation)
    ) == ["Checked answer"]
    assert json.loads(runtime.request.call_args.kwargs["body"]) == {
        "prompt": "Recall",
        "conversation_id": conversation,
    }
    assert (
        runtime.request.call_args.kwargs["headers"][
            "X-Amzn-Bedrock-AgentCore-Runtime-Session-Id"
        ]
        == SESSION
    )


# Verify authenticated application failures survive AgentCore's native HTTP envelope.
@pytest.mark.parametrize(
    "code",
    [
        "tool_denied",
        "configuration_unavailable",
        "input_blocked",
        "output_blocked",
        "safety_unavailable",
        "conversation_unavailable",
        "memory_unavailable",
        "generation_unavailable",
        "rate_limited",
    ],
)
def test_application_error(runtime, code):
    stream = response(json.dumps({"error": code}).encode())
    runtime.getresponse.return_value = stream
    expected = (
        reply.ToolDeniedError if code == "tool_denied" else reply.RuntimeReplyError
    )
    message = "Tool access denied" if code == "tool_denied" else code
    with pytest.raises(expected, match=f"^{message}$"):
        next(reply.reply("question", "synthetic.jwt.token", SESSION))
    stream.close.assert_called_once_with()
    runtime.close.assert_called_once_with()


# Forward validated activity and Unicode deltas incrementally, closing on completion.
def test_runtime_sse(runtime):
    body = (
        b'event: status\ndata: {"id":"a1","kind":"model","state":"running","agent":"research","elapsedMs":0}\n\n'
        + 'event: delta\ndata: {"text":"😀"}\n\nevent: done\ndata: {}\n\n'.encode()
    )
    stream = response(contentType="text/event-stream")
    stream.readline.side_effect = io.BytesIO(body).readline
    runtime.getresponse.return_value = stream
    values = list(reply.reply("question", "token", SESSION))
    assert values[0] == (
        "status",
        {
            "id": "a1",
            "kind": "model",
            "state": "running",
            "agent": "research",
            "elapsedMs": 0,
        },
    )
    assert values[1] == "😀"
    stream.close.assert_called_once()


# An interrupted or malformed upstream stream cannot become successful completion.
@pytest.mark.parametrize(
    "body",
    [
        b'event: delta\ndata: {"text":"partial"}\n\n',
        b'event: status\ndata: {"prompt":"private"}\n\n',
        b"x" * 17000,
        b"event: done\ndata: {}\n\n",
        b'event: delta\ndata: {"text":"\\ud800"}\n\n',
    ],
)
def test_runtime_sse_invalid(runtime, body):
    stream = response(contentType="text/event-stream")
    stream.readline.side_effect = io.BytesIO(body).readline
    runtime.getresponse.return_value = stream
    with pytest.raises(ValueError):
        list(reply.reply("question", "token", SESSION))
    stream.close.assert_called_once()


# The real HTTP chunk parser preserves SSE frames and multibyte text split at every byte.
def test_fragmented_http_sse(runtime):
    from types import SimpleNamespace

    payload = 'event: delta\ndata: {"text":"Approved 😀"}\n\nevent: done\ndata: {}\n\n'.encode()
    wire = b"HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nTransfer-Encoding: chunked\r\n\r\n"
    wire += (
        b"".join(b"1\r\n" + bytes([byte]) + b"\r\n" for byte in payload) + b"0\r\n\r\n"
    )
    stream = reply.http.client.HTTPResponse(
        SimpleNamespace(makefile=lambda _: io.BufferedReader(io.BytesIO(wire)))
    )
    stream.begin()
    runtime.getresponse.return_value = stream
    assert list(reply.reply("Synthetic", "token", SESSION)) == ["Approved 😀"]
    assert stream.closed


# SSE failures preserve the same public exception contract as legacy JSON envelopes.
@pytest.mark.parametrize(
    "code",
    [
        "tool_denied",
        "input_blocked",
        "output_blocked",
        "configuration_unavailable",
        "safety_unavailable",
        "conversation_unavailable",
        "memory_unavailable",
        "generation_unavailable",
        "rate_limited",
        "authentication_required",
    ],
)
def test_sse_application_error(runtime, code):
    value = response(contentType="text/event-stream")
    value.readline.side_effect = io.BytesIO(
        f"event: error\ndata: {json.dumps({'code': code})}\n\n".encode()
    ).readline
    runtime.getresponse.return_value = value
    expected = (
        reply.ToolDeniedError if code == "tool_denied" else reply.RuntimeReplyError
    )
    with pytest.raises(expected) as raised:
        list(reply.reply("Synthetic", "token", SESSION))
    assert str(raised.value) == (
        "Tool access denied" if code == "tool_denied" else code
    )
    value.close.assert_called_once()


# Cancellation before iteration prevents connection establishment without touching an absent socket.
def test_cancel_before_connect(runtime):
    source = reply.reply("Synthetic", "token", SESSION)
    source.cancel()
    with pytest.raises(StopIteration):
        next(source)
    runtime.connect.assert_not_called()
    pending = reply.reply("Synthetic", "token", SESSION)
    pending.connection = runtime
    pending.cancel()
    runtime.sock.shutdown.assert_not_called()
    pending.close()
