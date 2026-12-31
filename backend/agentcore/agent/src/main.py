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
from functools import lru_cache

import boto3
from bedrock_agentcore import BedrockAgentCoreApp
from bedrock_agentcore.memory.integrations.strands.config import AgentCoreMemoryConfig
from bedrock_agentcore.memory.integrations.strands.session_manager import (
    AgentCoreMemorySessionManager,
)
from starlette.responses import JSONResponse
from strands import Agent
from strands.models import BedrockModel

MESSAGE_LIMIT = 48 * 1024

app = BedrockAgentCoreApp()
logger = logging.getLogger("bedrock_agentcore.app")

# Memory errors can quote the stored message, so keep the library's own error logs silent.
logging.getLogger("bedrock_agentcore.memory").setLevel(logging.CRITICAL)


# Load the AWS settings once: sharing them makes opening a session about ten times faster.
@lru_cache
def aws():
    # Use the model's region, because the AWS libraries otherwise fall back to a US one.
    region = os.environ["BEDROCK_INFERENCE_PROFILE_ARN"].split(":")[3]
    return boto3.Session(region_name=region)


# Create the Bedrock connection once and share it between all agents.
@lru_cache
def model():
    # Ergo always reasons before replying, and its reasoning counts toward this limit.
    # The model is chosen in infra/agentcore.tf (aws_bedrock_inference_profile.agent).
    return BedrockModel(
        boto_session=aws(),
        model_id=os.environ["BEDROCK_INFERENCE_PROFILE_ARN"],
        max_tokens=8192,
    )


# Return the agent of one user session, creating it on the first message.
# AgentCore Runtime already routes each session ID to its own microVM. The user is part of
# the key too, so knowing someone else's session ID never gives access to their conversation.
@lru_cache
def session_agent(user, session):
    # A new manager reloads the earlier messages of this session from AgentCore Memory.
    memory = AgentCoreMemorySessionManager(
        AgentCoreMemoryConfig(
            memory_id=os.environ["AGENT_MEMORY_ID"],
            actor_id=user,
            session_id=session,
        ),
        boto_session=aws(),
    )

    # The default callback handler prints replies to the runtime logs.
    agent = Agent(model=model(), session_manager=memory, callback_handler=None)

    # An agent handles one message at a time, so the lock makes the next one wait its turn.
    return agent, asyncio.Lock()


# Read the user ID from the Cognito token.
# AgentCore Runtime has already verified the token's signature before calling the agent.
def caller(headers):
    try:
        claims = headers["Authorization"].split(".")[1]
        user = json.loads(base64.urlsafe_b64decode(claims + "=="))["sub"]
    except IndexError, KeyError, TypeError, ValueError:
        return None
    return user if isinstance(user, str) else None


# Accept only non-empty text within the size limit.
def valid_message(value):
    if not isinstance(value, str) or not value.strip():
        return False
    try:
        return len(value.encode()) <= MESSAGE_LIMIT
    except UnicodeError:
        return False


# Remove questions left without a reply by an earlier failure.
# Bedrock requires a conversation to start with a user message and then alternate roles.
def drop_unanswered(messages):
    # Go backwards from the new user message and drop any message that repeats a role.
    next_role = "user"
    for index in reversed(range(len(messages))):
        if messages[index]["role"] == next_role:
            del messages[index]
        else:
            next_role = messages[index]["role"]

    # A long conversation restored from memory can start on a reply whose question is gone.
    if messages and messages[0]["role"] == "assistant":
        del messages[0]


# Send the reply piece by piece: "delta" for text, then "done" or "error".
async def stream_reply(message, user, session):
    try:
        agent, lock = session_agent(user, session)
        async with lock:
            drop_unanswered(agent.messages)
            async for event in agent.stream_async(message):
                if text := event.get("data"):
                    yield {"type": "delta", "text": text}

                # Any other stop reason means the reply is incomplete.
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


# Handle each call to the runtime: check the input, then start the reply.
@app.entrypoint
async def invoke(payload, context):
    message = payload.get("message") if isinstance(payload, dict) else None
    if not valid_message(message):
        return JSONResponse(
            {"error": "Message must be non-empty and at most 48 KiB"}, status_code=400
        )

    # Without both values the conversation has no owner, so refuse instead of guessing.
    user = caller(context.request_headers)
    if not user or not context.session_id:
        return JSONResponse(
            {"error": "A session ID and a signed-in user are required"}, status_code=400
        )
    return stream_reply(message, user, context.session_id)


if __name__ == "__main__":
    app.run()
