"""Per-user inference quota tests.

Purpose:
    Verify runtime requests share an atomic caller-specific rate limit.

Responsibilities:
    - Bind counters to verified caller identity and fixed time windows.
    - Deny exhausted quotas and propagate storage failures.
"""

import base64
import hashlib
import json
from unittest.mock import Mock

import pytest
from botocore.exceptions import ClientError

import quota

USER = "11111111-1111-4111-8111-111111111111"


def credential(subject=USER):
    body = (
        base64.urlsafe_b64encode(json.dumps({"sub": subject}).encode())
        .decode()
        .rstrip("=")
    )
    return f"Bearer header.{body}.signature"


# Use one atomic counter for each verified caller and minute.
def test_atomic_subject_counter(monkeypatch):
    client = Mock()
    monkeypatch.setattr(quota, "client", lambda: client)
    monkeypatch.setenv("COORDINATION_TABLE", "coordination")
    monkeypatch.setattr(quota.time, "time", lambda: 120)
    quota.consume(credential())
    client.update_item.assert_called_once_with(
        TableName="coordination",
        Key={
            "id": {
                "S": f"quota#runtime#{hashlib.sha256(USER.encode()).hexdigest()}#2"
            }
        },
        UpdateExpression="SET expires_at = :expiry ADD #count :one",
        ConditionExpression="attribute_not_exists(#count) OR #count < :limit",
        ExpressionAttributeNames={"#count": "count"},
        ExpressionAttributeValues={
            ":one": {"N": "1"},
            ":limit": {"N": "12"},
            ":expiry": {"N": "300"},
        },
    )


# Return a quota denial only for the conditional limit failure.
def test_denial_and_storage_failure(monkeypatch):
    client = Mock()
    monkeypatch.setattr(quota, "client", lambda: client)
    monkeypatch.setenv("COORDINATION_TABLE", "coordination")
    client.update_item.side_effect = ClientError(
        {"Error": {"Code": "ConditionalCheckFailedException", "Message": "private"}},
        "UpdateItem",
    )
    with pytest.raises(quota.QuotaExceeded):
        quota.consume(credential())
    client.update_item.side_effect = RuntimeError("private")
    with pytest.raises(RuntimeError):
        quota.consume(credential())


# Refuse malformed or missing verified subject claims before touching storage.
@pytest.mark.parametrize(
    "value",
    [
        "Bearer invalid",
        credential(""),
        credential("  "),
        credential(123),
        credential("x" * (quota.MAX_SUBJECT_BYTES + 1)),
    ],
)
def test_invalid_subject(monkeypatch, value):
    client = Mock()
    monkeypatch.setattr(quota, "client", lambda: client)
    with pytest.raises(ValueError):
        quota.consume(value)
    client.update_item.assert_not_called()


# Accept verified subjects without assuming Cognito uses a UUID format.
def test_non_uuid_subject(monkeypatch):
    client = Mock()
    monkeypatch.setattr(quota, "client", lambda: client)
    monkeypatch.setenv("COORDINATION_TABLE", "coordination")
    quota.consume(credential("cognito-user-subject"))
    assert client.update_item.call_count == 1


# Resolve the DynamoDB endpoint from the Runtime's AWS_REGION setting.
def test_client_uses_runtime_region(monkeypatch):
    monkeypatch.setenv("AWS_REGION", "eu-west-3")
    monkeypatch.delenv("AWS_DEFAULT_REGION", raising=False)
    factory = Mock()
    monkeypatch.setattr(quota.boto3, "client", factory)
    quota.client.cache_clear()
    try:
        quota.client()
        assert factory.call_args.args == ("dynamodb",)
        assert factory.call_args.kwargs["region_name"] == "eu-west-3"
    finally:
        quota.client.cache_clear()
