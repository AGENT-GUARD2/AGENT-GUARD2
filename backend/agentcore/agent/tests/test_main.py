"""Agent entry point tests.

Purpose:
    Verify the runtime HTTP contract with simulated Bedrock and AgentCore Memory.

Responsibilities:
    - Verify streamed replies, input validation, and sanitized failures.
    - Verify conversations continue within a session and stay private to their user.
    - Verify prompts and replies stay out of logs and traces.
"""

import base64
import json
import logging
import uuid
from concurrent.futures import ThreadPoolExecutor
from unittest.mock import AsyncMock, MagicMock

import boto3
import pytest
from botocore.exceptions import EventStreamError
from opentelemetry.sdk.trace import TracerProvider
from opentelemetry.sdk.trace.export import SimpleSpanProcessor
from opentelemetry.sdk.trace.export.in_memory_span_exporter import InMemorySpanExporter
from starlette.testclient import TestClient
from strands.retry import model_retry_strategy
from strands.telemetry import tracer
from strands.types.exceptions import ModelThrottledException

import main

PROFILE = "arn:aws:bedrock:eu-west-3:000000000000:application-inference-profile/test"
SESSION_HEADER = "X-Amzn-Bedrock-AgentCore-Runtime-Session-Id"
ERROR = {"type": "error", "message": "Response interrupted. Please try again."}


def model_stream(*texts, stop="end_turn"):
    return {
        "stream": [
            {"messageStart": {"role": "assistant"}},
            {
                "contentBlockDelta": {
                    "delta": {"reasoningContent": {"text": "reasoning-marker"}}
                }
            },
            {"contentBlockStop": {}},
            *({"contentBlockDelta": {"delta": {"text": text}}} for text in texts),
            {"contentBlockStop": {}},
            {"messageStop": {"stopReason": stop}},
            {
                "metadata": {
                    "usage": {"inputTokens": 1, "outputTokens": 1, "totalTokens": 2},
                    "metrics": {"latencyMs": 1},
                }
            },
        ]
    }


# Store events in memory and return the newest first, like the AgentCore Memory API.
class FakeMemory:
    # The SDK logs the client's region when it starts.
    meta = MagicMock()

    def __init__(self):
        self.events = []

    def create_event(self, **event):
        self.events.append({**event, "eventId": str(uuid.uuid4())})
        return {"event": self.events[-1]}

    def delete_event(self, *, eventId, **_):
        self.events = [event for event in self.events if event["eventId"] != eventId]

    def list_events(self, *, actorId, sessionId, filter=None, **_):
        wanted = {
            condition["left"]["metadataKey"]: condition["right"]["metadataValue"]
            for condition in (filter or {}).get("eventMetadata", [])
        }
        return {
            "events": [
                event
                for event in reversed(self.events)
                if (event["actorId"], event["sessionId"]) == (actorId, sessionId)
                and wanted.items() <= event.get("metadata", {}).items()
            ]
        }


@pytest.fixture
def memory():
    return FakeMemory()


@pytest.fixture(autouse=True)
def bedrock(monkeypatch, memory):
    monkeypatch.setenv("BEDROCK_INFERENCE_PROFILE_ARN", PROFILE)
    monkeypatch.setenv("AGENT_MEMORY_ID", "test-memory")
    client = MagicMock()
    client.converse_stream.side_effect = lambda **_: model_stream("Hello", " there")
    monkeypatch.setattr(
        boto3.Session,
        "client",
        lambda _, name=None, **kwargs: (
            client if (name or kwargs["service_name"]) == "bedrock-runtime" else memory
        ),
    )
    # mutmut forks this process and threads do not survive a fork, so start a new worker.
    monkeypatch.setattr(main.app, "_worker_loop", None)
    for cached in (main.aws, main.model, main.session_agent):
        cached.cache_clear()
    yield client
    for cached in (main.aws, main.model, main.session_agent):
        cached.cache_clear()


def token(claims):
    body = base64.urlsafe_b64encode(json.dumps(claims).encode()).decode().rstrip("=")
    return {"Authorization": f"Bearer header.{body}.signature"}


def call(payload, user="user-1", session="session-1", headers=None):
    if headers is None:
        headers = {**token({"sub": user}), SESSION_HEADER: session}
    return TestClient(main.app).post(
        "/invocations", content=json.dumps(payload), headers=headers
    )


def sent(bedrock):
    messages = bedrock.converse_stream.call_args.kwargs["messages"]
    return [
        (message["role"], block["text"])
        for message in messages
        for block in message["content"]
        if "text" in block
    ]


def events(response):
    return [
        json.loads(frame.removeprefix("data: "))
        for frame in response.text.split("\n\n")
        if frame
    ]


# Verify a valid message reaches the configured profile and streams only its reply text.
def test_valid_message_streams_reply(bedrock):
    response = call({"message": "Hi"})
    assert response.status_code == 200
    assert response.headers["content-type"].startswith("text/event-stream")
    assert events(response) == [
        {"type": "delta", "text": "Hello"},
        {"type": "delta", "text": " there"},
        {"type": "done"},
    ]
    request = bedrock.converse_stream.call_args.kwargs
    assert request["modelId"] == PROFILE
    assert request["inferenceConfig"]["maxTokens"] == 8192
    assert request["messages"] == [{"role": "user", "content": [{"text": "Hi"}]}]


CONVERSATION = [("user", "First"), ("assistant", "Hello there"), ("user", "Second")]


# Verify the AWS connections use the model's region.
def test_aws_uses_model_region():
    assert main.aws().region_name == "eu-west-3"


# Verify a session keeps its conversation without rebuilding its agent.
def test_session_remembers_earlier_messages(bedrock):
    call({"message": "First"})
    call({"message": "Second"})
    assert sent(bedrock) == CONVERSATION
    assert main.session_agent.cache_info().misses == 1


# Verify a conversation continues from AgentCore Memory after a runtime restart.
def test_conversation_survives_restart(bedrock):
    call({"message": "First"})
    main.session_agent.cache_clear()
    call({"message": "Second"})
    assert sent(bedrock) == CONVERSATION


# Verify a restored long conversation keeps its newest messages after the oldest expire.
@pytest.mark.parametrize("expired", [0, 10])
def test_long_conversation_keeps_newest_messages(bedrock, memory, expired):
    for i in range(25):
        call({"message": f"Question {i}"})
    stored = [event for event in memory.events if "conversational" in str(event)]
    for event in stored[:expired]:
        memory.events.remove(event)
    main.session_agent.cache_clear()
    call({"message": "Last"})
    messages = sent(bedrock)
    assert len(messages) == 41
    assert messages[0] == ("user", "Question 5")
    assert messages[-1] == ("user", "Last")


# Verify a failed restore reports an error instead of answering without the conversation.
@pytest.mark.parametrize("failed_read", [1, 2, 3])
def test_failed_restore_keeps_conversation(bedrock, memory, monkeypatch, failed_read):
    call({"message": "First"})
    main.session_agent.cache_clear()
    replies = [memory.list_events] * 3
    replies[failed_read - 1] = MagicMock(side_effect=RuntimeError)
    with monkeypatch.context() as outage:
        outage.setattr(memory, "list_events", lambda **query: replies.pop(0)(**query))
        assert events(call({"message": "Lost"})) == [ERROR]
    call({"message": "Second"})
    assert sent(bedrock) == CONVERSATION


# Verify another session or another user never sees the conversation.
@pytest.mark.parametrize("restart", [False, True])
@pytest.mark.parametrize(
    "other", [{"session": "session-2"}, {"user": "user-2"}], ids=["session", "user"]
)
def test_conversations_are_isolated(bedrock, other, restart):
    call({"message": "First"})
    if restart:
        main.session_agent.cache_clear()
    call({"message": "Second"}, **other)
    assert sent(bedrock) == [("user", "Second")]


# Verify a failed turn does not block or pollute the rest of the session.
@pytest.mark.parametrize("restart", [False, True])
def test_session_continues_after_failure(bedrock, restart):
    reply = bedrock.converse_stream.side_effect
    call({"message": "First"})
    bedrock.converse_stream.side_effect = RuntimeError
    assert events(call({"message": "Lost"})) == [ERROR]
    bedrock.converse_stream.side_effect = reply
    longer = [*CONVERSATION, ("assistant", "Hello there"), ("user", "Third")]
    for conversation in (CONVERSATION, longer):
        if restart:
            main.session_agent.cache_clear()
        message = conversation[-1][1]
        assert events(call({"message": message}))[-1] == {"type": "done"}
        assert sent(bedrock) == conversation


# Verify a message blocked by a guardrail does not stay in the stored conversation.
def test_blocked_message_is_removed_from_memory(bedrock, memory):
    bedrock.converse_stream.side_effect = lambda **_: model_stream(
        "Blocked", stop="guardrail_intervened"
    )
    assert events(call({"message": "prompt-marker"}))[-1] == ERROR
    assert memory.events
    assert "prompt-marker" not in str(memory.events)


# Verify a conversation whose first question expired restarts on a question, as Bedrock requires.
def test_expired_question_takes_its_reply(bedrock, memory):
    call({"message": "Expired"})
    call({"message": "First"})
    stored = [event for event in memory.events if "conversational" in str(event)]
    memory.events.remove(stored[0])
    main.session_agent.cache_clear()
    call({"message": "Second"})
    assert sent(bedrock) == CONVERSATION


# Verify simultaneous messages in one session wait their turn instead of failing.
def test_simultaneous_messages_are_queued(bedrock):
    with ThreadPoolExecutor() as pool:
        replies = list(pool.map(lambda i: call({"message": f"Message {i}"}), range(5)))
    assert all(events(reply)[-1] == {"type": "done"} for reply in replies)
    assert len(sent(bedrock)) == 9


# Verify an interrupted reply leaves the agent ready for the messages waiting behind it.
def test_queued_messages_survive_interrupted_replies(bedrock):
    bedrock.converse_stream.side_effect = lambda **_: model_stream(
        "Part", stop="guardrail_intervened"
    )
    with ThreadPoolExecutor() as pool:
        list(pool.map(lambda i: call({"message": f"Message {i}"}), range(5)))
    assert bedrock.converse_stream.call_count == 5


# Verify calls without a readable user are rejected before any model call.
@pytest.mark.parametrize(
    "headers",
    [
        {},
        {SESSION_HEADER: "session-1"},
        {**token({}), SESSION_HEADER: "session-1"},
        {**token({"sub": 1}), SESSION_HEADER: "session-1"},
        {**token({"sub": ""}), SESSION_HEADER: "session-1"},
        {**token(["sub"]), SESSION_HEADER: "session-1"},
        {"Authorization": "Bearer invalid", SESSION_HEADER: "session-1"},
        {"Authorization": "Bearer a.!.c", SESSION_HEADER: "session-1"},
    ],
)
def test_missing_owner_is_rejected(bedrock, headers):
    response = call({"message": "Hi"}, headers=headers)
    assert response.status_code == 400
    assert response.json() == {"error": "A signed-in user is required"}
    bedrock.converse_stream.assert_not_called()


# Verify session IDs that AgentCore Memory would refuse are rejected before any model call.
@pytest.mark.parametrize("session", [None, "", "a" * 101, "a.b", "a:b", "-a", "_a"])
def test_invalid_session_is_rejected(bedrock, session):
    headers = token({"sub": "user-1"})
    if session is not None:
        headers[SESSION_HEADER] = session
    response = call({"message": "Hi"}, headers=headers)
    assert response.status_code == 400
    assert response.json() == {
        "error": "A session ID of at most 100 letters, digits, hyphens, or underscores is required"
    }
    bedrock.converse_stream.assert_not_called()


# Verify every session ID that AgentCore Memory accepts is allowed.
@pytest.mark.parametrize("session", ["a", "9", "Z-_9" * 25])
def test_valid_session_is_accepted(session):
    assert events(call({"message": "Hi"}, session=session))[-1] == {"type": "done"}


# Verify memory failures reach the caller and the logs without their details.
def test_memory_failure_is_sanitized(bedrock, memory, monkeypatch, caplog):
    def fail(**_):
        raise RuntimeError("prompt-marker")

    call({"message": "First"})
    monkeypatch.setattr(memory, "create_event", fail)
    assert events(call({"message": "prompt-marker"})) == [ERROR]
    assert "prompt-marker" not in caplog.text


# Verify a message at the size limit is accepted.
def test_message_at_limit_is_accepted(bedrock):
    assert events(call({"message": "a" * 48 * 1024}))[-1] == {"type": "done"}


# Verify invalid payloads are rejected before any model call.
@pytest.mark.parametrize(
    "payload",
    [
        {},
        [],
        None,
        {"message": None},
        {"message": 1},
        {"message": " \n"},
        {"message": "a" * (48 * 1024 + 1)},
        {"message": "\ud800"},
    ],
)
def test_invalid_payload_is_rejected(bedrock, payload):
    response = call(payload)
    assert response.status_code == 400
    assert response.json() == {"error": "Message must be non-empty and at most 48 KiB"}
    bedrock.converse_stream.assert_not_called()


# Verify model failures reach the caller and the logs without their details.
def test_model_failure_is_sanitized(bedrock, caplog):
    caplog.set_level(logging.DEBUG, "bedrock_agentcore.app")
    bedrock.converse_stream.side_effect = RuntimeError("secret-marker")
    assert events(call({"message": "Hi"})) == [ERROR]
    messages = [r.getMessage() for r in caplog.records if r.name == main.logger.name]
    assert "Agent reply failed: RuntimeError" in messages
    assert "secret-marker" not in caplog.text


# Verify an overloaded model is retried briefly instead of leaving the user waiting.
def test_overloaded_model_fails_quickly(bedrock, monkeypatch):
    wait = AsyncMock()
    monkeypatch.setattr(model_retry_strategy, "_wait_for_retry_delay", wait)
    bedrock.converse_stream.side_effect = ModelThrottledException("prompt-marker")
    assert events(call({"message": "Hi"})) == [ERROR]
    assert bedrock.converse_stream.call_count == 3
    assert [call.args[0] for call in wait.await_args_list] == [1, 2]


# Verify an overload during a reply ends it instead of repeating the text already sent.
def test_overload_during_reply_does_not_repeat_text(bedrock, monkeypatch):
    def interrupted():
        yield from model_stream("Hello")["stream"][:4]
        raise EventStreamError(
            {"Error": {"Code": "throttlingException"}}, "ConverseStream"
        )

    monkeypatch.setattr(model_retry_strategy, "_wait_for_retry_delay", AsyncMock())
    bedrock.converse_stream.side_effect = [
        {"stream": interrupted()},
        model_stream("Hello"),
    ]
    assert events(call({"message": "Hi"})) == [
        {"type": "delta", "text": "Hello"},
        ERROR,
    ]


# Verify a configured stop sequence counts as a complete reply.
def test_stop_sequence_completes_reply(bedrock):
    bedrock.converse_stream.side_effect = lambda **_: model_stream(
        "Hello", stop="stop_sequence"
    )
    assert events(call({"message": "Hi"}))[-1] == {"type": "done"}


# Verify incomplete replies end with an error instead of a completion event.
@pytest.mark.parametrize("stop", ["max_tokens", "guardrail_intervened"])
def test_interrupted_reply_reports_error(bedrock, stop):
    bedrock.converse_stream.side_effect = lambda **_: model_stream("Part", stop=stop)
    result = events(call({"message": "Hi"}))
    assert result[-1] == ERROR
    assert {"type": "done"} not in result


# Verify the deployed redaction setting keeps prompts, reasoning, and replies out of output.
def test_prompts_and_replies_stay_out_of_traces_and_logs(
    bedrock, monkeypatch, capfd, caplog
):
    monkeypatch.setenv("OTEL_SEMCONV_STABILITY_OPT_IN", "gen_ai_unredacted_attributes=")
    exporter = InMemorySpanExporter()
    provider = TracerProvider()
    provider.add_span_processor(SimpleSpanProcessor(exporter))
    monkeypatch.setattr(tracer.trace_api, "get_tracer_provider", lambda: provider)
    monkeypatch.setattr(tracer, "_tracer_instance", None)
    caplog.set_level(logging.INFO)
    bedrock.converse_stream.side_effect = lambda **_: model_stream("reply-marker")
    assert events(call({"message": "prompt-marker"}))[-1] == {"type": "done"}
    spans = exporter.get_finished_spans()
    assert spans
    output = "".join(span.to_json() for span in spans) + caplog.text
    output += "".join(capfd.readouterr())
    assert "prompt-marker" not in output
    assert "reasoning-marker" not in output
    assert "reply-marker" not in output
