import json

from aws_lambda_powertools import Logger, Tracer

from routes import route
from services import UnauthorizedError

logger = Logger(service="agent-guard-api")
tracer = Tracer(service="agent-guard-api")


@tracer.capture_lambda_handler(capture_response=False, capture_error=False)
def lambda_handler(event, context):
    try:
        status, body = route(event)
    except UnauthorizedError:
        status, body = 401, {"error": "Authentication required"}
    except Exception as error:  # noqa: BLE001 - sanitize all failures at the API boundary
        # Record only the failure category; exceptions can contain request content.
        logger.error("request_failed", error_type=type(error).__name__)
        status, body = 500, {"error": "Request failed"}
    logger.info("request_complete", status=status)
    return {
        "statusCode": status,
        "headers": {"Content-Type": "application/json", "Cache-Control": "no-store"},
        "body": json.dumps(body),
    }
