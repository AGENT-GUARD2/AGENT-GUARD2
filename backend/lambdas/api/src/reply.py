"""Safety-checked AgentCore replies.

Purpose:
    Connect authenticated chat requests to the deployed Strands Runtime.

Responsibilities:
    - Invoke only the deployment-selected Runtime endpoint using the caller's Cognito bearer token.
    - Reuse one Runtime session per user and conversation, and validate bounded JSON replies.
    - Withhold all text on failed responses and close response streams.
"""

import hashlib
import http.client
import json
import os
import socket
import threading
from contextlib import closing
from urllib.parse import quote_plus, urlencode

from http_helpers import valid_text
from stream_events import events


class ToolDeniedError(ValueError):
    pass


class RuntimeReplyError(ValueError):
    pass


def session_id(user, conversation_id=None):
    """Derive the Runtime session from the owner, so a session never serves two users."""
    # Each new session is a fresh microVM that fetches every role prompt, and GetPrompt is
    # capped at 10 requests per second per account, so sessions are reused across turns.
    # shortcut: AgentCore may reject concurrent requests on one session (two tabs on one
    # conversation); they fail closed as a Runtime error. Revisit if the UI allows parallel turns.
    return hashlib.sha256(f"{user}\n{conversation_id or ''}".encode()).hexdigest()


class ReplyStream:
    """Let a disconnected consumer interrupt the blocking upstream socket."""

    def __init__(self, message, token, session, conversation_id):
        self.connection = None
        self.socket = None
        self.stopped = threading.Event()
        self.source = runtime_reply(self, message, token, session, conversation_id)

    def __iter__(self):
        return self

    def __next__(self):
        return next(self.source)

    def cancel(self):
        self.stopped.set()
        conn = self.connection
        if conn is not None:
            if self.socket is not None:
                try:
                    self.socket.shutdown(socket.SHUT_RDWR)
                except OSError:
                    pass
            conn.close()

    def close(self):
        self.source.close()


def reply(message, token, session, conversation_id=None):
    return ReplyStream(message, token, session, conversation_id)


def runtime_reply(owner, message, token, session, conversation_id):
    conn = http.client.HTTPSConnection(os.environ["AGENTCORE_RUNTIME_HOST"], timeout=3)
    owner.connection = conn
    try:
        if owner.stopped.is_set():
            return
        conn.connect()
        owner.socket = conn.sock
        conn.sock.settimeout(100)
        if owner.stopped.is_set():
            return
        path = (
            "/runtimes/"
            + quote_plus(os.environ["AGENTCORE_RUNTIME_ARN"])
            + "/invocations?"
            + urlencode({"qualifier": os.environ["AGENTCORE_RUNTIME_ENDPOINT"]})
        )
        conn.request(
            "POST",
            path,
            body=json.dumps(
                {
                    "prompt": message,
                    **(
                        {"conversation_id": conversation_id}
                        if conversation_id is not None
                        else {}
                    ),
                }
            ).encode(),
            headers={
                "Authorization": f"Bearer {token}",
                "Content-Type": "application/json",
                "Accept": "text/event-stream",
                "X-Amzn-Bedrock-AgentCore-Runtime-Session-Id": session,
            },
        )
        with closing(conn.getresponse()) as stream:
            media_type = stream.getheader("Content-Type", "").partition(";")[0].strip()
            if stream.status == 403 and media_type == "application/json":
                body = stream.read(1025)
                if len(body) <= 1024:
                    try:
                        denial = json.loads(body)
                    except ValueError:
                        pass
                    else:
                        if denial == {"error": "tool_denied"}:
                            raise ToolDeniedError("Tool access denied")
            if stream.status == 200 and media_type == "text/event-stream":
                for event in events(stream):
                    if isinstance(event, tuple) and event[0] == "error":
                        if event[1] == "tool_denied":
                            raise ToolDeniedError("Tool access denied")
                        raise RuntimeReplyError(event[1])
                    yield event
                return
            if stream.status != 200 or media_type != "application/json":
                raise ValueError("Runtime response failed")
            # JSON may escape each UTF-8 character; cap the envelope before decoding.
            body = stream.read(1300001)
            if len(body) > 1300000:
                raise ValueError("Runtime response too large")
            value = json.loads(body)
            if isinstance(value, dict) and set(value) == {"error"}:
                code = value["error"]
                if code == "tool_denied":
                    raise ToolDeniedError("Tool access denied")
                if code in (
                    "configuration_unavailable",
                    "input_blocked",
                    "output_blocked",
                    "safety_unavailable",
                    "conversation_unavailable",
                    "memory_unavailable",
                    "generation_unavailable",
                    "rate_limited",
                ):
                    raise RuntimeReplyError(code)
            if (
                not isinstance(value, dict)
                or set(value) != {"reply"}
                or not valid_text(value["reply"], 200 * 1024)
            ):
                raise ValueError("Invalid Runtime response")
            for offset in range(0, len(value["reply"]), 512):
                yield value["reply"][offset : offset + 512]
    finally:
        conn.close()
