"""Per-user inference quota.

Purpose:
    Bound inference requests from each native-authorized caller across runtimes.

Responsibilities:
    - Derive a private counter key from the verified caller subject.
    - Atomically enforce a fixed-window limit in the shared coordination table.
    - Fail closed if the quota service cannot decide.
"""

import base64
import hashlib
import json
import os
import time
from functools import lru_cache

import boto3
from botocore.config import Config
from botocore.exceptions import ClientError

WINDOW_SECONDS = 60
MAX_INVOCATIONS = 12
MAX_SUBJECT_BYTES = 10240


class QuotaExceeded(Exception):
    pass


@lru_cache
def client():
    return boto3.client(
        "dynamodb",
        region_name=os.environ["AWS_REGION"],
        config=Config(
            connect_timeout=3, read_timeout=5, retries={"total_max_attempts": 1}
        ),
    )


def consume(credential):
    try:
        payload = credential.split(".")[1]
        subject = json.loads(
            base64.urlsafe_b64decode(payload + "=" * (-len(payload) % 4))
        )["sub"]
        if (
            not isinstance(subject, str)
            or not subject.strip()
            or len(subject.encode("utf-8")) > MAX_SUBJECT_BYTES
        ):
            raise ValueError
    except (IndexError, KeyError, TypeError, ValueError):
        raise ValueError("Invalid caller subject") from None
    window = int(time.time()) // WINDOW_SECONDS
    subject_hash = hashlib.sha256(subject.encode()).hexdigest()
    try:
        client().update_item(
            TableName=os.environ["COORDINATION_TABLE"],
            Key={"id": {"S": f"quota#runtime#{subject_hash}#{window}"}},
            UpdateExpression="SET expires_at = :expiry ADD #count :one",
            ConditionExpression="attribute_not_exists(#count) OR #count < :limit",
            ExpressionAttributeNames={"#count": "count"},
            ExpressionAttributeValues={
                ":one": {"N": "1"},
                ":limit": {"N": str(MAX_INVOCATIONS)},
                ":expiry": {"N": str((window + 1) * WINDOW_SECONDS + 120)},
            },
        )
    except ClientError as error:
        if error.response["Error"]["Code"] == "ConditionalCheckFailedException":
            raise QuotaExceeded from None
        raise
