// Verify the chat stream client, SSE parsing and conversation history calls.
const test = require("node:test");
const assert = require("node:assert/strict");
const { parseEvents, sendMessage, saveTurn, deleteConversation } = require("../src/chat.js");

// Campaigns can observe public lifecycle events without changing the existing canary result contract.
test("sendMessage forwards status metadata to an optional observer", async () => {
  const statuses = [];
  const response = stream(['event: status\ndata: {"kind":"tool","tool":"read_document","state":"denied"}\n\nevent: error\ndata: {"code":"tool_denied"}\n\n']);
  const result = await sendMessage({ baseUrl: "https://x.example", token: "t", message: "Read doc-b", fetchImpl: async () => response, onStatus: (value) => statuses.push(value) });
  assert.equal(result.code, "tool_denied");
  assert.deepEqual(statuses, [{ kind: "tool", tool: "read_document", state: "denied" }]);
});

function stream(chunks, status = 200, type = "text/event-stream") {
  const body = new ReadableStream({
    start(controller) {
      for (const chunk of chunks) controller.enqueue(new TextEncoder().encode(chunk));
      controller.close();
    },
  });
  return new Response(body, { status, headers: { "content-type": type } });
}

// Events split across chunks are reassembled and comments are ignored.
test("parseEvents handles partial frames and keepalive comments", () => {
  const first = parseEvents('event: delta\ndata: {"text":"Hel"}\n\n: keepalive\n\nevent: del');
  assert.deepEqual(first.events, [{ event: "delta", data: { text: "Hel" } }]);
  const second = parseEvents(first.rest + 'ta\ndata: {"text":"lo"}\n\nevent: done\ndata: {}\n\n');
  assert.deepEqual(second.events.map((entry) => entry.event), ["delta", "done"]);
});

// A completed stream reports the joined text and a first-byte time.
test("sendMessage reports a completed reply", async () => {
  let request;
  const fetchImpl = async (url, init) => {
    request = { url, init };
    return stream(['event: delta\ndata: {"text":"Hel"}\n\n', 'event: delta\ndata: {"text":"lo"}\n\nevent: done\ndata: {}\n\n']);
  };
  const result = await sendMessage({ baseUrl: "https://x.example", token: "t", message: "hi", conversationId: "c", fetchImpl });
  assert.equal(result.outcome, "done");
  assert.equal(result.text, "Hello");
  assert.equal(request.url, "https://x.example/api/v1/chat/messages/stream");
  assert.equal(request.init.headers.Authorization, "t");
  assert.deepEqual(JSON.parse(request.init.body), { message: "hi", conversationId: "c" });
  assert.ok(result.ttfbMs >= 0 && result.durationMs >= result.ttfbMs);
});

// A stateless request omits the conversation identifier.
test("sendMessage omits conversationId when absent", async () => {
  let body;
  const fetchImpl = async (_url, init) => {
    body = JSON.parse(init.body);
    return stream(["event: done\ndata: {}\n\n"]);
  };
  await sendMessage({ baseUrl: "https://x.example", token: "t", message: "hi", fetchImpl });
  assert.deepEqual(body, { message: "hi" });
});

// A stream error event exposes its code.
test("sendMessage reports an error event code", async () => {
  const fetchImpl = async () => stream(['event: error\ndata: {"message":"No","code":"input_blocked"}\n\n']);
  const result = await sendMessage({ baseUrl: "https://x.example", token: "t", message: "hi", fetchImpl });
  assert.deepEqual([result.outcome, result.code], ["error", "input_blocked"]);
});

// A pre-stream rejection is reported by HTTP status.
test("sendMessage reports an HTTP rejection", async () => {
  const fetchImpl = async () => new Response("{}", { status: 400, headers: { "content-type": "application/json" } });
  const result = await sendMessage({ baseUrl: "https://x.example", token: "t", message: "", fetchImpl });
  assert.deepEqual([result.outcome, result.status], ["http", 400]);
});

// A stream that ends without done or error is a failure, not a pass.
test("sendMessage reports a truncated stream", async () => {
  const fetchImpl = async () => stream(['event: delta\ndata: {"text":"x"}\n\n']);
  const result = await sendMessage({ baseUrl: "https://x.example", token: "t", message: "hi", fetchImpl });
  assert.equal(result.outcome, "truncated");
});

// History writes use the documented save and delete payloads.
test("saveTurn and deleteConversation post the history payloads", async () => {
  const bodies = [];
  const fetchImpl = async (url, init) => {
    assert.equal(url, "https://x.example/api/v1/chat/history");
    bodies.push(JSON.parse(init.body));
    return Response.json({});
  };
  await saveTurn({ baseUrl: "https://x.example", token: "t", conversation: { id: "c", title: "T" }, turn: { id: "u", prompt: "p" }, fetchImpl });
  await deleteConversation({ baseUrl: "https://x.example", token: "t", id: "c", fetchImpl });
  assert.deepEqual(bodies, [
    { action: "save", conversation: { id: "c", title: "T" }, turn: { id: "u", prompt: "p" } },
    { action: "delete", id: "c" },
  ]);
});

// A failed history write raises so the scenario is marked failed.
test("saveTurn raises when history rejects the write", async () => {
  const fetchImpl = async () => new Response("{}", { status: 500 });
  await assert.rejects(
    saveTurn({ baseUrl: "https://x.example", token: "t", conversation: {}, turn: {}, fetchImpl }),
    /History save returned HTTP 500/,
  );
});

// Deletes retry throttled or failed responses so cleanup does not leak conversations.
test("deleteConversation retries 429 and 5xx responses with backoff", async () => {
  const statuses = [429, 503, 200];
  const delays = [];
  const fetchImpl = async () => new Response("{}", { status: statuses.shift() });
  await deleteConversation({ baseUrl: "https://x.example", token: "t", id: "c", fetchImpl, sleep: async (ms) => delays.push(ms) });
  assert.equal(statuses.length, 0);
  assert.equal(delays.length, 2);
  assert.ok(delays[1] > delays[0]);
});

// A delete that keeps failing reports the last status after the retry budget.
test("deleteConversation gives up after four attempts", async () => {
  let calls = 0;
  const fetchImpl = async () => {
    calls += 1;
    return new Response("{}", { status: 429 });
  };
  await assert.rejects(
    deleteConversation({ baseUrl: "https://x.example", token: "t", id: "c", fetchImpl, sleep: async () => {} }),
    /History delete returned HTTP 429/,
  );
  assert.equal(calls, 4);
});

// A client error is not retried because repeating it cannot succeed.
test("deleteConversation does not retry a 403", async () => {
  let calls = 0;
  const fetchImpl = async () => {
    calls += 1;
    return new Response("{}", { status: 403 });
  };
  await assert.rejects(deleteConversation({ baseUrl: "https://x.example", token: "t", id: "c", fetchImpl, sleep: async () => {} }), /HTTP 403/);
  assert.equal(calls, 1);
});
