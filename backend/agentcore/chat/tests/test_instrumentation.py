"""Bedrock instrumentation privacy regression.

Purpose:
    Exercise the installed AWS telemetry distribution before application startup.

Responsibilities:
    - Apply the container's early instrumentation environment in an isolated process.
    - Export real botocore request and response events without contacting AWS.
    - Keep message content private while preserving model usage telemetry.
"""

import os
import shlex
import subprocess
import sys
from pathlib import Path
from textwrap import dedent


# Verify ADOT startup and botocore export redact both directions before the app is imported.
def test_container_instrumentation_keeps_messages_private():
    root = Path(__file__).resolve().parents[1]
    environment = {
        "PATH": os.environ["PATH"],
        "AWS_ACCESS_KEY_ID": "testing",
        "AWS_SECRET_ACCESS_KEY": "testing",
        "AWS_DEFAULT_REGION": "eu-west-3",
        "AWS_EC2_METADATA_DISABLED": "true",
        "AGENT_OBSERVABILITY_ENABLED": "true",
        "OTEL_TRACES_EXPORTER": "none",
        "OTEL_METRICS_EXPORTER": "none",
        "OTEL_LOGS_EXPORTER": "none",
    }
    for line in (root / "Dockerfile").read_text().splitlines():
        if line.startswith("ENV "):
            for setting in shlex.split(line[4:]):
                name, value = setting.split("=", 1)
                if name.startswith("OTEL_"):
                    environment[name] = value
    result = subprocess.run(  # nosec B603 - fixed interpreter and synthetic offline program
        [
            sys.executable,
            "-c",
            dedent("""
                import boto3
                from unittest.mock import MagicMock, patch
                from botocore.awsrequest import AWSResponse
                from botocore.eventstream import EventStream
                from botocore.stub import Stubber
                from amazon.opentelemetry.distro.aws_opentelemetry_distro import AwsOpenTelemetryDistro
                from opentelemetry.instrumentation.botocore import BotocoreInstrumentor
                from opentelemetry.sdk._logs import LoggerProvider
                from opentelemetry.sdk._logs.export import SimpleLogRecordProcessor, InMemoryLogRecordExporter
                from opentelemetry.sdk.trace import TracerProvider
                from opentelemetry.sdk.trace.export import SimpleSpanProcessor
                from opentelemetry.sdk.trace.export.in_memory_span_exporter import InMemorySpanExporter

                AwsOpenTelemetryDistro().configure()
                logs = InMemoryLogRecordExporter()
                logger_provider = LoggerProvider()
                logger_provider.add_log_record_processor(SimpleLogRecordProcessor(logs))
                spans = InMemorySpanExporter()
                tracer_provider = TracerProvider()
                tracer_provider.add_span_processor(SimpleSpanProcessor(spans))
                BotocoreInstrumentor().instrument(
                    tracer_provider=tracer_provider, logger_provider=logger_provider,
                )
                client = boto3.client("bedrock-runtime")
                response = {
                    "output": {"message": {"role": "assistant", "content": [{"text": "PRIVATE_REPLY"}]}},
                    "stopReason": "end_turn",
                    "usage": {"inputTokens": 7, "outputTokens": 3, "totalTokens": 10},
                    "metrics": {"latencyMs": 1},
                }
                request = dict(
                    modelId="amazon.nova-2-lite-v1:0",
                    system=[{"text": "PRIVATE_SYSTEM"}],
                    messages=[
                        {"role": "user", "content": [{"text": "PRIVATE_PROMPT"}]},
                        {"role": "assistant", "content": [{"toolUse": {"toolUseId": "call", "name": "lookup", "input": {"query": "PRIVATE_ARGUMENT"}}}]},
                        {"role": "user", "content": [{"toolResult": {"toolUseId": "call", "content": [{"text": "PRIVATE_RESULT"}]}}]},
                    ],
                    inferenceConfig={"maxTokens": 16},
                )
                with Stubber(client) as stub:
                    stub.add_response("converse", response)
                    client.converse(**request)
                stream = MagicMock(spec=EventStream)
                stream.__iter__.return_value = iter([
                    {"messageStart": {"role": "assistant"}},
                    {"contentBlockStart": {"start": {}, "contentBlockIndex": 0}},
                    {"contentBlockDelta": {"delta": {"text": "PRIVATE_STREAM_REPLY"}, "contentBlockIndex": 0}},
                    {"contentBlockStop": {"contentBlockIndex": 0}},
                    {"messageStop": {"stopReason": "end_turn"}},
                    {"metadata": {"usage": response["usage"], "metrics": response["metrics"]}},
                ])
                with patch.object(client._endpoint, "make_request", return_value=(
                    AWSResponse("https://offline.invalid", 200, {}, None), {"stream": stream},
                )):
                    list(client.converse_stream(**request)["stream"])
                records = [record.log_record for record in logs.get_finished_logs()]
                assert {"gen_ai.user.message", "gen_ai.choice"} <= {record.event_name for record in records}
                assert sum(record.event_name == "gen_ai.choice" for record in records) == 2
                exported = repr([(record.body, record.attributes) for record in records])
                exported += repr([dict(span.attributes) for span in spans.get_finished_spans()])
                assert "PRIVATE_" not in exported, "Message content reached the ordinary exporter"
                assert any(span.attributes.get("gen_ai.usage.input_tokens") == 7 for span in spans.get_finished_spans())
            """),
        ],
        env=environment,
        capture_output=True,
        text=True,
        timeout=30,
        check=False,
    )
    assert result.returncode == 0, result.stderr
