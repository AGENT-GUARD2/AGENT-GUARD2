"""Per-user tool call quota at the authenticated Gateway.

Purpose:
    Bound the rate at which one caller can consume shared tool capacity.

Responsibilities:
    - Identify callers from tokens verified by the Gateway authorizer.
    - Atomically consume a time-limited quota before tool dispatch.
    - Reject exhausted budgets and fail closed on storage failures.
"""

import base64
import hashlib
import json
import os
import re
import time
import uuid
from contextlib import contextmanager
from functools import cache

import boto3
from botocore.config import Config
from botocore.exceptions import ClientError

WINDOW_SECONDS = 60
TOOL_LIMIT = 30
DIGEST = re.compile(r"[a-f0-9]{64}\Z")
# A timed-out Lambda can leave a session alive until its own 60-second timeout.
SLOT_SECONDS = 150


@cache
def client():
    return boto3.client(
        "dynamodb",
        config=Config(
            connect_timeout=2, read_timeout=3, retries={"total_max_attempts": 1}
        ),
    )


def subject(headers):
    try:
        values = [
            value for key, value in headers.items() if key.lower() == "authorization"
        ]
        if len(values) != 1 or not isinstance(values[0], str):
            raise ValueError
        scheme, token = values[0].split(" ", 1)
        if scheme.lower() != "bearer" or len(token) > 16384:
            raise ValueError
        parts = token.split(".")
        if len(parts) != 3:
            raise ValueError
        payload = parts[1]
        claims = json.loads(
            base64.urlsafe_b64decode(payload + "=" * (-len(payload) % 4))
        )
        value = claims["sub"]
        if not isinstance(value, str) or not value or len(value.encode("utf-8")) > 512:
            raise ValueError
        return value
    except (AttributeError, KeyError, TypeError, ValueError, UnicodeError) as error:
        raise ValueError("Invalid Gateway identity") from error


def lambda_handler(event, context):
    try:
        request = event["mcp"]["gatewayRequest"]
        body = request["body"]
        if not isinstance(body, dict):
            raise ValueError
        caller = subject(request["headers"])
    except (KeyError, TypeError) as error:
        raise ValueError("Invalid Gateway request") from error
    if body.get("method") == "tools/call":
        window = int(time.time()) // WINDOW_SECONDS
        digest = hashlib.sha256(caller.encode()).hexdigest()
        try:
            client().update_item(
                TableName=os.environ["COORDINATION_TABLE"],
                Key={"id": {"S": f"quota#gateway#{digest}#{window}"}},
                UpdateExpression="SET expires_at = :expiry ADD #count :one",
                ConditionExpression="attribute_not_exists(#count) OR #count < :limit",
                ExpressionAttributeNames={"#count": "count"},
                ExpressionAttributeValues={
                    ":expiry": {"N": str((window + 3) * WINDOW_SECONDS)},
                    ":one": {"N": "1"},
                    ":limit": {"N": str(TOOL_LIMIT)},
                },
            )
        except ClientError as error:
            if (
                error.response.get("Error", {}).get("Code")
                != "ConditionalCheckFailedException"
            ):
                raise
            return {
                "interceptorOutputVersion": "1.0",
                "mcp": {
                    "transformedGatewayResponse": {
                        "statusCode": 429,
                        "body": {
                            "jsonrpc": "2.0",
                            "id": body.get("id"),
                            "error": {"code": -32000, "message": "Tool quota exceeded"},
                        },
                    }
                },
            }
    return {
        "interceptorOutputVersion": "1.0",
        "mcp": {
            "transformedGatewayRequest": {
                "body": body,
                "headers": {
                    "quota_subject": hashlib.sha256(caller.encode()).hexdigest()
                },
            }
        },
    }


@contextmanager
def slot(subject_digest):
    if not isinstance(subject_digest, str) or DIGEST.fullmatch(subject_digest) is None:
        raise ValueError("Invalid Gateway identity")
    owner = uuid.uuid4().hex
    now = int(time.time())
    table = os.environ["COORDINATION_TABLE"]
    for index in range(2):
        key = {"id": {"S": f"quota#workbench#{subject_digest}#{index}"}}
        try:
            client().put_item(
                TableName=table,
                Item={
                    **key,
                    "owner": {"S": owner},
                    "expires_at": {"N": str(now + SLOT_SECONDS)},
                },
                ConditionExpression="attribute_not_exists(id) OR expires_at < :now",
                ExpressionAttributeValues={":now": {"N": str(now)}},
            )
            break
        except ClientError as error:
            if (
                error.response.get("Error", {}).get("Code")
                != "ConditionalCheckFailedException"
            ):
                raise
    else:
        raise RuntimeError("Tool concurrency quota exceeded")
    try:
        yield
    except BaseException:
        raise
    else:
        client().delete_item(
            TableName=table,
            Key=key,
            ConditionExpression="#owner = :owner",
            ExpressionAttributeNames={"#owner": "owner"},
            ExpressionAttributeValues={":owner": {"S": owner}},
        )
