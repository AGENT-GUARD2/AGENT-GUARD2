"""Per-user history operation capacity.

Purpose:
    Prevent one caller from occupying the shared history request pool.

Responsibilities:
    - Limit concurrent history operations across API instances.
    - Expire abandoned leases and release only the caller's own lease.
    - Deny requests when capacity cannot be checked.
"""

import logging
import os
import time
from contextlib import contextmanager
from functools import lru_cache
from uuid import uuid4

import boto3
from botocore.config import Config
from botocore.exceptions import ClientError

import archive_records

LEASE_SECONDS = 150
SLOTS_PER_USER = 2
LOGGER = logging.getLogger(__name__)


class CapacityExceeded(Exception):
    pass


class CapacityUnavailable(RuntimeError):
    pass


@lru_cache
def client():
    return boto3.client(
        "dynamodb",
        config=Config(
            connect_timeout=2, read_timeout=3, retries={"total_max_attempts": 1}
        ),
    )


@contextmanager
def slot(user):
    owner = uuid4().hex
    now = int(time.time())
    try:
        table = os.environ["COORDINATION_TABLE"]
        dynamodb = client()
        for index in range(SLOTS_PER_USER):
            key = {
                "id": {"S": f"quota#history#{archive_records.actor(user)}#{index}"}
            }
            try:
                dynamodb.put_item(
                    TableName=table,
                    Item={
                        **key,
                        "owner": {"S": owner},
                        "expires_at": {"N": str(now + LEASE_SECONDS)},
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
            raise CapacityExceeded
    except CapacityExceeded:
        raise
    except Exception:  # noqa: BLE001 - prevent archive work when capacity cannot be verified
        raise CapacityUnavailable("History capacity unavailable") from None
    try:
        yield
    finally:
        try:
            dynamodb.delete_item(
                TableName=table,
                Key=key,
                ConditionExpression="#owner = :owner",
                ExpressionAttributeNames={"#owner": "owner"},
                ExpressionAttributeValues={":owner": {"S": owner}},
            )
        except Exception:  # noqa: BLE001 - expiry bounds the lease after release failure
            LOGGER.warning("History capacity lease release failed")
