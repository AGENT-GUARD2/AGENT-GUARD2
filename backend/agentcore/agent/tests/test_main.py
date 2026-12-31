"""Agent entry point tests.

Purpose:
    Verify the runtime HTTP contract with a simulated Bedrock model.

Responsibilities:
    - Verify streamed replies, input validation, and sanitized failures.
    - Verify prompts and replies stay out of logs and traces.
"""

import json
import logging
from unittest.mock import MagicMock

import pytest
from opentelemetry.sdk.trace import TracerProvider
from opentelemetry.sdk.trace.export import SimpleSpanProcessor
from opentelemetry.sdk.trace.export.in_memory_span_exporter import InMemorySpanExporter
from starlette.testclient import TestClient
from strands.telemetry import tracer

import main

ERROR = {"type": "error", "message": "Response interrupted. Please try again."}


def model_stream(*texts, stop="end_turn"):
    return {
        "stream": [
            {"messageStart": {"role": "assistant"}},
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


@pytest.fixture
def bedrock(monkeypatch):
    monkeypatch.setenv("AWS_DEFAULT_REGION", "eu-west-3")
    monkeypatch.setenv("BEDROCK_INFERENCE_PROFILE_ARN", "test-profile")
    main.model.cache_clear()
    client = MagicMock()
    client.converse_stream.side_effect = lambda **_: model_stream("Hello", " there")
    monkeypatch.setattr(main.model(), "client", client)
    yield client
    main.model.cache_clear()


def call(payload):
    return TestClient(main.app).post("/invocations", content=json.dumps(payload))


def events(response):
    return [
        json.loads(frame.removeprefix("data: "))
        for frame in response.text.split("\n\n")
        if frame
    ]


# Verify a valid message reaches the configured profile and streams its reply.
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
    assert request["modelId"] == "test-profile"
    assert request["inferenceConfig"]["maxTokens"] == 2048
    assert request["messages"] == [{"role": "user", "content": [{"text": "Hi"}]}]


# Verify one invocation never sees the messages of another.
def test_invocations_do_not_share_messages(bedrock):
    call({"message": "First"})
    call({"message": "Second"})
    assert "First" not in str(bedrock.converse_stream.call_args.kwargs["messages"])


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


# Verify the deployed redaction setting keeps prompts and replies out of output.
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
    assert "reply-marker" not in output
