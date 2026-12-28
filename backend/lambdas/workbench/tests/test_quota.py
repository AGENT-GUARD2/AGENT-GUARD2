"""Gateway quota interceptor tests.

Purpose:
    Verify per-user limits before Gateway dispatches tool calls.

Responsibilities:
    - Derive a stable subject from the Gateway-authorized token.
    - Enforce atomic quota consumption and fail closed on errors.
    - Preserve MCP requests that do not invoke a tool.
"""

import base64
import json
from unittest.mock import Mock

import pytest
from botocore.exceptions import ClientError

import quota


def request(subject="user-123", method="tools/call"):
    payload = (
        base64.urlsafe_b64encode(json.dumps({"sub": subject}).encode())
        .decode()
        .rstrip("=")
    )
    return {
        "mcp": {
            "gatewayRequest": {
                "headers": {"Authorization": f"Bearer x.{payload}.y"},
                "body": {"jsonrpc": "2.0", "id": 9, "method": method},
            }
        }
    }


# Allow authenticated tool calls only after an atomic quota update.
def test_tool_call_consumes_quota(monkeypatch):
    client = Mock()
    monkeypatch.setattr(quota, "client", lambda: client)
    monkeypatch.setattr(quota.time, "time", lambda: 120)
    monkeypatch.setenv("COORDINATION_TABLE", "table")
    result = quota.lambda_handler(request(), None)
    forwarded = result["mcp"]["transformedGatewayRequest"]
    assert forwarded["body"] == request()["mcp"]["gatewayRequest"]["body"]
    assert len(forwarded["headers"]["quota_subject"]) == 64
    args = client.update_item.call_args.kwargs
    assert args["TableName"] == "table"
    assert args["Key"]["id"]["S"].startswith("quota#gateway#")
    assert args["ExpressionAttributeValues"][":limit"] == {"N": "30"}
    assert args["ExpressionAttributeValues"][":expiry"] == {"N": "300"}
    assert "attribute_not_exists" in args["ConditionExpression"]


# Accept Cognito subject strings without assuming UUID formatting.
def test_non_uuid_subject(monkeypatch):
    client = Mock()
    monkeypatch.setattr(quota, "client", lambda: client)
    monkeypatch.setenv("COORDINATION_TABLE", "table")
    quota.lambda_handler(request("identity:é@example.invalid"), None)
    client.update_item.assert_called_once()


# Short-circuit an exhausted user without invoking a target.
def test_exhausted_quota(monkeypatch):
    client = Mock()
    client.update_item.side_effect = ClientError(
        {"Error": {"Code": "ConditionalCheckFailedException", "Message": ""}},
        "UpdateItem",
    )
    monkeypatch.setattr(quota, "client", lambda: client)
    monkeypatch.setenv("COORDINATION_TABLE", "table")
    response = quota.lambda_handler(request(), None)["mcp"][
        "transformedGatewayResponse"
    ]
    assert response["statusCode"] == 429
    assert response["body"]["id"] == 9


# Refuse malformed identity and storage failures before target dispatch.
@pytest.mark.parametrize(
    "event",
    [
        {},
        request(""),
        {"mcp": {"gatewayRequest": {"headers": {}, "body": {"method": "tools/call"}}}},
        {"mcp": {"gatewayRequest": {"headers": {}, "body": None}}},
    ],
)
def test_rejects_bad_identity(event):
    with pytest.raises(ValueError):
        quota.lambda_handler(event, None)


# Avoid charging discovery requests against the tool call budget.
def test_discovery_does_not_consume_quota(monkeypatch):
    client = Mock()
    monkeypatch.setattr(quota, "client", lambda: client)
    quota.lambda_handler(request(method="tools/list"), None)
    client.update_item.assert_not_called()


# Fail closed if DynamoDB cannot enforce the limit.
def test_storage_failure_is_not_ignored(monkeypatch):
    client = Mock()
    client.update_item.side_effect = RuntimeError("unavailable")
    monkeypatch.setattr(quota, "client", lambda: client)
    monkeypatch.setenv("COORDINATION_TABLE", "table")
    with pytest.raises(RuntimeError):
        quota.lambda_handler(request(), None)


# Use a bounded per-user slot and release only the lease held by this invocation.
def test_slot_is_released(monkeypatch):
    client = Mock()
    monkeypatch.setattr(quota, "client", lambda: client)
    monkeypatch.setattr(quota.time, "time", lambda: 100)
    monkeypatch.setenv("COORDINATION_TABLE", "table")
    with quota.slot("a" * 64):
        client.delete_item.assert_not_called()
    put = client.put_item.call_args.kwargs
    delete = client.delete_item.call_args.kwargs
    assert put["Item"]["expires_at"] == {"N": "250"}
    assert delete["Key"] == {"id": put["Item"]["id"]}
    assert delete["ExpressionAttributeValues"][":owner"] == put["Item"]["owner"]


# Retain a slot until expiry when an interrupted call may leave a session alive.
def test_slot_retained_on_error(monkeypatch):
    client = Mock()
    monkeypatch.setattr(quota, "client", lambda: client)
    monkeypatch.setenv("COORDINATION_TABLE", "table")
    with pytest.raises(RuntimeError), quota.slot("a" * 64):
        raise RuntimeError("failed")
    client.delete_item.assert_not_called()


# Reject another workbench session when both of the user's slots are occupied.
def test_all_slots_busy(monkeypatch):
    client = Mock()
    client.put_item.side_effect = ClientError(
        {"Error": {"Code": "ConditionalCheckFailedException", "Message": ""}},
        "PutItem",
    )
    monkeypatch.setattr(quota, "client", lambda: client)
    monkeypatch.setenv("COORDINATION_TABLE", "table")
    with pytest.raises(RuntimeError, match="quota"), quota.slot("a" * 64):
        pytest.fail("entered an unavailable slot")
    assert client.put_item.call_count == 2
    client.delete_item.assert_not_called()


# Require the interceptor's digest rather than a caller-controlled argument.
@pytest.mark.parametrize("value", [None, "user-123", "g" * 64, "a" * 65])
def test_invalid_slot_subject(value):
    with pytest.raises(ValueError), quota.slot(value):
        pytest.fail("entered a slot with an invalid subject")
