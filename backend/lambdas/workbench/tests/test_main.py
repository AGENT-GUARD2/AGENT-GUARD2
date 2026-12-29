"""Workbench target boundary tests.

Purpose:
    Check the Gateway target's dispatch, argument validation and error sanitizing.

Responsibilities:
    - Route each authorized tool name to its handler with its single argument.
    - Reject malformed requests and untrusted tool names before starting a session.
    - Replace provider failures with a generic error.
"""

from contextlib import nullcontext
from types import SimpleNamespace
from unittest.mock import Mock

import pytest

import main


def context(name):
    return SimpleNamespace(
        client_context=SimpleNamespace(
            custom={
                "bedrockAgentCoreToolName": name,
                "bedrockAgentCorePropagatedHeaders": {"quota_subject": "a" * 64},
            }
        )
    )


@pytest.fixture
def handlers(monkeypatch):
    run = Mock(return_value={"stdout": "1\n", "stderr": "", "exit_code": 0})
    visit = Mock(return_value={"url": "https://example.org/", "unavailable": True})
    monkeypatch.setitem(main.TOOLS, "execute_python", ("code", run))
    monkeypatch.setitem(main.TOOLS, "browse_page", ("url", visit))
    monkeypatch.setattr(main.quota, "slot", lambda subject: nullcontext())
    return run, visit


# Dispatch each Gateway tool name to its handler with the validated argument.
def test_dispatch(handlers, monkeypatch):
    run, visit = handlers
    lease = Mock(side_effect=lambda subject: nullcontext())
    monkeypatch.setattr(main.quota, "slot", lease)
    result = main.lambda_handler(
        {"code": "print(1)"}, context("workbench___execute_python")
    )
    assert result == run.return_value
    run.assert_called_once_with("print(1)")
    result = main.lambda_handler(
        {"url": "https://example.org/"}, context("workbench___browse_page")
    )
    assert result == visit.return_value
    visit.assert_called_once_with("https://example.org/")
    assert lease.call_count == 2
    lease.assert_called_with("a" * 64)


# Refuse other targets, unknown tools and extra or missing arguments without a session.
@pytest.mark.parametrize(
    "event,name",
    [
        ({"code": "x"}, "demo___execute_python"),
        ({"code": "x"}, "workbench___read_document"),
        ({"code": "x"}, "workbench___"),
        ({"code": "x"}, None),
        ({"url": "https://example.org/"}, "workbench___execute_python"),
        ({"code": "x", "url": "y"}, "workbench___execute_python"),
        ({}, "workbench___browse_page"),
    ],
)
def test_rejects_requests(handlers, event, name):
    run, visit = handlers
    with pytest.raises(ValueError, match="^Invalid tool request$"):
        main.lambda_handler(event, context(name))
    run.assert_not_called()
    visit.assert_not_called()


# Require Gateway client context and an object event.
@pytest.mark.parametrize(
    "event,ctx",
    [
        ([], context("workbench___execute_python")),
        ({"code": "x"}, SimpleNamespace()),
        ({"code": "x"}, SimpleNamespace(client_context=SimpleNamespace(custom=None))),
    ],
)
def test_requires_gateway_context(handlers, event, ctx):
    with pytest.raises(TypeError, match="^Invalid tool request$"):
        main.lambda_handler(event, ctx)


# Replace provider failures with a generic error and log only the type.
def test_sanitizes_failures(handlers, caplog):
    run, _ = handlers
    run.side_effect = KeyError("Private")
    with pytest.raises(RuntimeError, match="^Tool execution failed$") as error:
        main.lambda_handler({"code": "x"}, context("workbench___execute_python"))
    assert error.value.__cause__ is None
    assert caplog.messages == ["Tool execute_python failed: KeyError"]
    assert "Private" not in caplog.text


# Refuse a tool call when the authenticated interceptor identity is missing.
def test_missing_quota_identity(handlers):
    ctx = context("workbench___execute_python")
    del ctx.client_context.custom["bedrockAgentCorePropagatedHeaders"]
    with pytest.raises(TypeError, match="^Invalid tool request$"):
        main.lambda_handler({"code": "x"}, ctx)
    handlers[0].assert_not_called()
