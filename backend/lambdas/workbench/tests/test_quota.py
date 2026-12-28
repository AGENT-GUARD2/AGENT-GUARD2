"""Gateway quota interceptor tests.

Purpose:
    Verify per-user limits before Gateway dispatches tool calls.

Responsibilities:
    - Derive a stable subject from the Gateway-authorized token.
    - Enforce atomic quota consumption and fail closed on errors.
    - Preserve MCP requests that do not invoke a tool.
"""

import base64
import hashlib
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
    digest = hashlib.sha256(b"user-123").hexdigest()
    assert result == {
        "interceptorOutputVersion": "1.0",
        "mcp": {
            "transformedGatewayRequest": {
                "body": request()["mcp"]["gatewayRequest"]["body"],
                "headers": {"quota_subject": digest},
            }
        },
    }
    client.update_item.assert_called_once_with(
        TableName="table",
        Key={"id": {"S": f"quota#gateway#{digest}#2"}},
        UpdateExpression="SET expires_at = :expiry ADD #count :one",
        ConditionExpression="attribute_not_exists(#count) OR #count < :limit",
        ExpressionAttributeNames={"#count": "count"},
        ExpressionAttributeValues={
            ":expiry": {"N": "300"},
            ":one": {"N": "1"},
            ":limit": {"N": "30"},
        },
    )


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
    assert quota.lambda_handler(request(), None) == {
        "interceptorOutputVersion": "1.0",
        "mcp": {
            "transformedGatewayResponse": {
                "statusCode": 429,
                "body": {
                    "jsonrpc": "2.0",
                    "id": 9,
                    "error": {"code": -32000, "message": "Tool quota exceeded"},
                },
            }
        },
    }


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
    with pytest.raises(ValueError, match="^Invalid Gateway (identity|request)$"):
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


# Enforce the verified identity byte limit with multibyte and ASCII subjects.
@pytest.mark.parametrize("value", ["x" * 512, "é" * 256])
def test_subject_byte_boundary(value):
    assert quota.subject(request(value)["mcp"]["gatewayRequest"]["headers"]) == value
    with pytest.raises(ValueError, match="^Invalid Gateway identity$"):
        quota.subject(request(value + "x")["mcp"]["gatewayRequest"]["headers"])


# Enforce authorization scheme and the complete token-length boundary.
def test_token_boundary_and_scheme():
    token = request()["mcp"]["gatewayRequest"]["headers"]["Authorization"]
    bounded = token + "x" * (16384 - len(token.removeprefix("Bearer ")))
    assert quota.subject({"Authorization": bounded}) == "user-123"
    for value in (
        bounded + "x",
        token.replace("Bearer ", "Basic "),
        token.replace("Bearer ", "Bearer\t"),
    ):
        with pytest.raises(ValueError, match="^Invalid Gateway identity$"):
            quota.subject({"Authorization": value})


# Propagate unexpected DynamoDB client errors instead of claiming quota exhaustion.
def test_storage_client_error(monkeypatch):
    client = Mock()
    client.update_item.side_effect = ClientError(
        {"Error": {"Code": "AccessDeniedException", "Message": "private"}}, "UpdateItem"
    )
    monkeypatch.setattr(quota, "client", lambda: client)
    monkeypatch.setenv("COORDINATION_TABLE", "table")
    with pytest.raises(ClientError):
        quota.lambda_handler(request(), None)


# Decode unpadded verified subjects of different lengths without losing payload bytes.
@pytest.mark.parametrize("value", ["x" * size for size in range(1, 21)])
def test_subject_padding(value):
    assert quota.subject(request(value)["mcp"]["gatewayRequest"]["headers"]) == value


# Preserve an unclassified AWS failure even when its error response lacks a code.
def test_storage_client_error_without_error_field(monkeypatch):
    client = Mock()
    client.update_item.side_effect = ClientError({}, "UpdateItem")
    monkeypatch.setattr(quota, "client", lambda: client)
    monkeypatch.setenv("COORDINATION_TABLE", "table")
    with pytest.raises(ClientError):
        quota.lambda_handler(request(), None)
