"""AgentCore agent entry point.

Purpose:
    Answer runtime invocations with streamed replies from the Strands agent.

Responsibilities:
    - Validate the message, the session, and the caller before any model call.
    - Keep one agent per user session and store its conversation in AgentCore Memory.
    - Stream reply text and sanitize errors without logging prompts or replies.
"""

import asyncio
import base64
import json
import logging
import os
import re
from contextlib import aclosing
from functools import lru_cache

import boto3
from bedrock_agentcore import BedrockAgentCoreApp
from bedrock_agentcore.memory.integrations.strands.config import AgentCoreMemoryConfig
from bedrock_agentcore.memory.integrations.strands.session_manager import (
    AgentCoreMemorySessionManager,
)
from starlette.responses import JSONResponse
from strands import Agent, ModelRetryStrategy
from strands.models import BedrockModel
from strands.types.exceptions import ModelThrottledException

MESSAGE_LIMIT = 48 * 1024

# AgentCore Memory accepts fewer session IDs than AgentCore Runtime.
SESSION_ID = re.compile(r"[a-zA-Z0-9][a-zA-Z0-9_-]{0,99}")

app = BedrockAgentCoreApp()
logger = logging.getLogger("bedrock_agentcore.app")

# Memory errors can quote the stored message, so keep the library's own error logs silent.
logging.getLogger("bedrock_agentcore.memory").setLevel(logging.CRITICAL)


@lru_cache
def aws():
    # Use the model's region, because the AWS libraries otherwise fall back to a US one.
    region = os.environ["BEDROCK_INFERENCE_PROFILE_ARN"].split(":")[3]
    return boto3.Session(region_name=region)


@lru_cache
def model():
    # Ergo always reasons before replying, and its reasoning counts toward this limit.
    # The model is chosen in infra/agentcore.tf (aws_bedrock_inference_profile.agent).
    return BedrockModel(
        boto_session=aws(),
        model_id=os.environ["BEDROCK_INFERENCE_PROFILE_ARN"],
        max_tokens=8192,
    )


class ConversationMemory(AgentCoreMemorySessionManager):
    # The default skips as many messages as were trimmed before, even once those have expired.
    def list_messages(self, **query):
        return super().list_messages(**{**query, "offset": 0})


# Key on the user too: a session ID alone must not give access to someone's conversation.
@lru_cache
def session_agent(user, session):
    memory = ConversationMemory(
        AgentCoreMemoryConfig(
            memory_id=os.environ["AGENT_MEMORY_ID"],
            actor_id=user,
            session_id=session,
        ),
        boto_session=aws(),
    )
    failures = []
    read = memory.memory_client.list_events

    def list_events(**query):
        try:
            return read(**query)
        except Exception as error:
            failures.append(error)
            raise

    memory.memory_client.list_events = list_events

    # The default callback handler prints replies to the runtime logs.
    agent = Agent(
        model=model(),
        session_manager=memory,
        callback_handler=None,
        # The default waits about two minutes in silence when Bedrock is overloaded.
        retry_strategy=ModelRetryStrategy(max_attempts=3, initial_delay=1),
    )

    # The library hides failed reads and would start again with an empty conversation.
    if failures:
        raise failures[0]
    agent.conversation_manager.apply_management(agent)

    # Strands rejects a message sent while the agent is still answering another.
    return agent, asyncio.Lock()


# AgentCore Runtime has already verified the token's signature before calling the agent.
def caller(headers):
    try:
        claims = headers["Authorization"].split(".")[1]
        user = json.loads(base64.urlsafe_b64decode(claims + "=="))["sub"]
    except IndexError, KeyError, TypeError, ValueError:
        return None
    return user if isinstance(user, str) else None


def valid_message(value):
    if not isinstance(value, str) or not value.strip():
        return False
    try:
        return len(value.encode()) <= MESSAGE_LIMIT
    except UnicodeError:
        return False


# Bedrock requires a conversation to start with a user message and then alternate roles.
def drop_unanswered(messages):
    next_role = "user"
    for index in reversed(range(len(messages))):
        if messages[index]["role"] == next_role:
            del messages[index]
        else:
            next_role = messages[index]["role"]

    # A long conversation restored from memory can start on a reply whose question is gone.
    if messages and messages[0]["role"] == "assistant":
        del messages[0]


async def stream_reply(message, user, session):
    try:
        agent, lock = session_agent(user, session)
        seen = set()
        async with lock:
            drop_unanswered(agent.messages)

            # Close the stream before unlocking, or the next message finds the agent still busy.
            async with aclosing(agent.stream_async(message)) as stream:
                async for event in stream:
                    seen.update(event)
                    if text := event.get("data"):
                        yield {"type": "delta", "text": text}

                    # A retry restarts the reply, which would repeat the text already sent.
                    if "data" in seen and "event_loop_throttled_delay" in event:
                        raise ModelThrottledException

                    if "result" in event and event["result"].stop_reason not in {
                        "end_turn",
                        "stop_sequence",
                    }:
                        raise ValueError
        yield {"type": "done"}
    except Exception as error:  # noqa: BLE001 - sanitize errors after streaming begins
        # Exception messages can quote the prompt, so log only the error type.
        logger.error("Agent reply failed: %s", type(error).__name__)
        yield {
            "type": "error",
            "message": "Response interrupted. Please try again.",
        }


@app.entrypoint
async def invoke(payload, context):
    message = payload.get("message") if isinstance(payload, dict) else None
    if not valid_message(message):
        return JSONResponse(
            {"error": "Message must be non-empty and at most 48 KiB"}, status_code=400
        )

    user = caller(context.request_headers)
    if not user:
        return JSONResponse({"error": "A signed-in user is required"}, status_code=400)
    if not SESSION_ID.fullmatch(context.session_id or ""):
        return JSONResponse(
            {
                "error": "A session ID of at most 100 letters, digits, hyphens, or underscores is required"
            },
            status_code=400,
        )
    return stream_reply(message, user, context.session_id)


if __name__ == "__main__":
    app.run()
