import json
from decimal import Decimal

from aws_lambda_powertools import Logger, Tracer
from aws_lambda_powertools.event_handler import APIGatewayRestResolver, Response
from aws_lambda_powertools.utilities.typing import LambdaContext

import history
from services import UnauthorizedError, identity

logger = Logger(service="agent-guard-api")
tracer = Tracer(service="agent-guard-api")
app = APIGatewayRestResolver()
HEADERS = {"Cache-Control": "no-store", "X-Content-Type-Options": "nosniff"}


def response(status, body):
    return Response(
        status_code=status,
        content_type="application/json",
        headers=HEADERS,
        body=json.dumps(
            body,
            default=lambda value: int(value) if isinstance(value, Decimal) else value,
        ),
    )


def request_body(event):
    body = event.get("body")
    if event.get("isBase64Encoded") or not isinstance(body, str):
        return None
    try:
        if len(body.encode()) > 300000:
            return None
        value = json.loads(body)
        return value if isinstance(value, dict) else None
    except ValueError, UnicodeError:
        return None


def valid_text(value, limit, nonempty=True):
    if not isinstance(value, str) or (nonempty and not value.strip()):
        return False
    try:
        return len(value.encode()) <= limit
    except UnicodeError:
        return False


def history_request(event):
    value = request_body(event)
    if not value:
        return None
    action = value.get("action")
    if action in ("delete", "rename"):
        if history.valid_id(value.get("id")) and (
            action == "delete" or valid_text(value.get("title"), 1024)
        ):
            return value
        return None
    c, t = value.get("conversation"), value.get("turn")
    if not isinstance(c, dict) or not isinstance(t, dict):
        return None
    if (
        action != "save"
        or not history.valid_id(c.get("id"))
        or not valid_text(c.get("title"), 1024)
        or not history.valid_id(t.get("id"))
        or not valid_text(t.get("prompt"), 48 * 1024)
        or not valid_text(t.get("reply"), 200 * 1024, False)
        or not isinstance(t.get("state"), str)
        or t.get("state")
        not in {"pending", "checking", "generating", "complete", "stopped", "failed"}
        or type(t.get("stage")) is not int
        or not 0 <= t["stage"] <= 3
        or type(t.get("createdAt")) is not int
        or not 0 <= t["createdAt"] <= 9007199254740991
    ):
        return None
    return {
        "action": "save",
        "conversation": {key: c[key] for key in ("id", "title")},
        "turn": {
            key: t[key]
            for key in ("id", "prompt", "reply", "state", "stage", "createdAt")
        },
    }


@app.get("/api/v1/healthz")
def health():
    return response(200, {"status": "ok"})


@app.get("/api/v1/me")
def me():
    try:
        return response(200, identity(app.current_event.raw_event))
    except UnauthorizedError:
        return response(401, {"error": "Authentication required"})


@app.get("/api/v1/chat/history")
@app.post("/api/v1/chat/history")
def chat_history():
    event = app.current_event.raw_event
    try:
        user = identity(event)["id"]
    except UnauthorizedError:
        return response(401, {"error": "Authentication required"})
    try:
        if event["httpMethod"] == "GET":
            result = []
            for c in history.list_conversations(user):
                turns = [
                    {
                        key: t[key]
                        for key in (
                            "id",
                            "prompt",
                            "reply",
                            "state",
                            "stage",
                            "createdAt",
                        )
                    }
                    for t in history.list_turns(user, c["id"])
                ]
                result.append({"id": c["id"], "title": c["title"], "turns": turns})
            return response(200, result)
        request = history_request(event)
        if request is None:
            return response(400, {"error": "Invalid history request"})
        if request["action"] == "save":
            history.save_turn(user, request["conversation"], request["turn"])
        elif request["action"] == "rename":
            history.rename_conversation(user, request["id"], request["title"])
        else:
            history.delete_conversation(user, request["id"])
        return response(200, {"ok": True})
    except Exception:  # noqa: BLE001 - sanitize history errors at the API boundary
        return response(500, {"error": "History unavailable"})


@logger.inject_lambda_context(
    correlation_id_path="requestContext.requestId", clear_state=True
)
@tracer.capture_lambda_handler(capture_response=False, capture_error=False)
def lambda_handler(event: dict, context: LambdaContext):
    try:
        return app.resolve(event, context)
    except Exception as error:  # noqa: BLE001 - sanitize all failures at the API boundary
        logger.error("request_failed", error_type=type(error).__name__)
        return {
            "statusCode": 500,
            "headers": {
                "Content-Type": "application/json",
                "Cache-Control": "no-store",
            },
            "body": '{"error":"Request failed"}',
        }
