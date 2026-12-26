/*
 * Chat API client for the canary.
 *
 * Purpose:
 *   Call the same HTTP contract the web client uses for chat and history.
 *
 * Responsibilities:
 *   - Stream a chat reply and classify its outcome from the SSE events.
 *   - Save turns and delete conversations through the history endpoint.
 *   - Measure first-byte and total latency for each request.
 */

const STREAM_TIMEOUT_MS = 130_000;

// Parse complete SSE frames and return the unfinished remainder.
function parseEvents(buffer) {
  const frames = buffer.split("\n\n");
  const rest = frames.pop();
  const events = [];
  for (const frame of frames) {
    let event = "message";
    const data = [];
    let named = false;
    for (const line of frame.split("\n")) {
      if (line.startsWith("event:")) {
        event = line.slice(6).trim();
        named = true;
      } else if (line.startsWith("data:")) {
        data.push(line.slice(5).trim());
        named = true;
      }
    }
    if (!named) continue;
    let parsed = {};
    try {
      parsed = data.length ? JSON.parse(data.join("\n")) : {};
    } catch {
      parsed = {};
    }
    events.push({ event, data: parsed });
  }
  return { events, rest };
}

// Send one message and report whether it completed, errored, was rejected or was cut short.
async function sendMessage({ baseUrl, token, message, conversationId, fetchImpl = fetch, timeoutMs = STREAM_TIMEOUT_MS }) {
  const started = performance.now();
  const response = await fetchImpl(`${baseUrl}/api/v1/chat/messages/stream`, {
    method: "POST",
    headers: { "Content-Type": "application/json", Authorization: token },
    body: JSON.stringify({ message, ...(conversationId ? { conversationId } : {}) }),
    signal: AbortSignal.timeout(timeoutMs),
  });
  const elapsed = () => Math.round(performance.now() - started);
  if (!response.ok || !(response.headers.get("content-type") ?? "").includes("text/event-stream")) {
    await response.body?.cancel();
    return { outcome: "http", status: response.status, text: "", ttfbMs: elapsed(), durationMs: elapsed() };
  }
  const decoder = new TextDecoder();
  let pending = "";
  let text = "";
  let ttfbMs = 0;
  let outcome = "truncated";
  let code;
  for await (const chunk of response.body) {
    pending += decoder.decode(chunk, { stream: true }).replaceAll("\r\n", "\n");
    const parsed = parseEvents(pending);
    pending = parsed.rest;
    for (const { event, data } of parsed.events) {
      if (event === "delta") {
        if (!ttfbMs) ttfbMs = elapsed();
        text += data.text ?? "";
      } else if (event === "done") {
        outcome = "done";
      } else if (event === "error") {
        outcome = "error";
        code = data.code;
      }
    }
  }
  return { outcome, status: response.status, code, text, ttfbMs: ttfbMs || elapsed(), durationMs: elapsed() };
}

async function postHistory({ baseUrl, token, payload, fetchImpl = fetch }) {
  const response = await fetchImpl(`${baseUrl}/api/v1/chat/history`, {
    method: "POST",
    headers: { "Content-Type": "application/json", Authorization: token },
    body: JSON.stringify(payload),
    signal: AbortSignal.timeout(30_000),
  });
  await response.body?.cancel();
  if (!response.ok) throw new Error(`History ${payload.action} returned HTTP ${response.status}`);
}

// Persist a turn so the next request can use the conversation for short-term recall.
function saveTurn({ conversation, turn, ...rest }) {
  return postHistory({ ...rest, payload: { action: "save", conversation, turn } });
}

// Remove a conversation created by the canary.
function deleteConversation({ id, ...rest }) {
  return postHistory({ ...rest, payload: { action: "delete", id } });
}

module.exports = { parseEvents, sendMessage, saveTurn, deleteConversation };
