"""AgentCore agent entry point.

Purpose:
    Answer runtime invocations with streamed replies from the Strands agent.

Responsibilities:
    - Validate the invocation message before any model call.
    - Stream reply text and sanitize errors without logging prompts or replies.
"""

import logging
import os
from functools import lru_cache

from bedrock_agentcore import BedrockAgentCoreApp
from starlette.responses import JSONResponse
from strands import Agent
from strands.models import BedrockModel

MESSAGE_LIMIT = 48 * 1024

app = BedrockAgentCoreApp()
logger = logging.getLogger("bedrock_agentcore.app")


@lru_cache
def model():
    return BedrockModel(
        model_id=os.environ["BEDROCK_INFERENCE_PROFILE_ARN"], max_tokens=2048
    )


def valid_message(value):
    if not isinstance(value, str) or not value.strip():
        return False
    try:
        return len(value.encode()) <= MESSAGE_LIMIT
    except UnicodeError:
        return False


async def stream_reply(message):
    try:
        # The default callback handler prints replies to the runtime logs.
        agent = Agent(model=model(), callback_handler=None)
        async for event in agent.stream_async(message):
            if text := event.get("data"):
                yield {"type": "delta", "text": text}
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
async def invoke(payload):
    message = payload.get("message") if isinstance(payload, dict) else None
    if not valid_message(message):
        return JSONResponse(
            {"error": "Message must be non-empty and at most 48 KiB"}, status_code=400
        )
    return stream_reply(message)


if __name__ == "__main__":
    app.run()
