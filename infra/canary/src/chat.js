/*
 * Chat API client for the canary.
 *
 * Purpose:
 *   Call the same HTTP contract the web client uses for chat and history.
 *
 * Responsibilities:
 *   - Stream a chat reply and classify its outcome from the SSE events.
 *   - Save turns and delete conversations through the history endpoint, retrying throttled deletes.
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
async function sendMessage({ baseUrl, token, message, conversationId, fetchImpl = fetch, timeoutMs = STREAM_TIMEOUT_MS, onStatus }) {
  const started = performance.now();
  const response = await fetchImpl(`${baseUrl}/api/v1/chat/messages/stream`, {
    method: "POST",
    headers: { "Content-Type": "application/json", Authorization: token },
    body: JSON.stringify({ message, ...(conversationId ? { conversationId } : {}) }),
    signal: AbortSignal.timeout(timeoutMs),
  });
  return readMessage(response, started, onStatus);
}

// Read the same bounded-duration public SSE contract from the API or a fresh Runtime session.
async function readMessage(response, started, onStatus) {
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
      } else if (event === "status") {
        onStatus?.(data);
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

const DELETE_ATTEMPTS = 4;
const retryable = (error) => /HTTP (429|5\d\d)$/.test(error.message);

// Remove a conversation created by the canary; deletes are idempotent, so throttling is retried.
async function deleteConversation({ id, sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms)), ...rest }) {
  for (let attempt = 1; ; attempt += 1) {
    try {
      return await postHistory({ ...rest, payload: { action: "delete", id } });
    } catch (error) {
      if (attempt >= DELETE_ATTEMPTS || !retryable(error)) throw error;
      await sleep(1000 * 2 ** attempt * (0.5 + Math.random() / 2));
    }
  }
}

module.exports = { parseEvents, sendMessage, readMessage, saveTurn, deleteConversation };
