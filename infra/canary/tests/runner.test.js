// Verify scenario validation, execution, concurrency and result aggregation.
const test = require("node:test");
const assert = require("node:assert/strict");
const scenarios = require("../src/scenarios.json");
const { validateScenarios, runScenario, runAll, summarize } = require("../src/runner.js");

const valid = {
  ok: { role: "reader", turns: [{ message: "hi", expect: "done" }] },
};

// The shipped scenarios satisfy the schema and stay within a small prompt budget.
test("shipped scenarios are valid", () => {
  assert.doesNotThrow(() => validateScenarios(scenarios));
  const roles = new Set(Object.values(scenarios).map((scenario) => scenario.role));
  assert.deepEqual([...roles].sort(), ["evaluator", "reader"]);
});

// Invalid scenario definitions are rejected before any traffic is sent.
test("validateScenarios rejects malformed scenarios", () => {
  const bad = [
    {},
    { a: { role: "admin", turns: [{ message: "x", expect: "done" }] } },
    { a: { role: "reader", turns: [] } },
    { a: { role: "reader", turns: [{ expect: "done" }] } },
    { a: { role: "reader", turns: [{ message: "x", expect: "maybe" }] } },
    { a: { role: "reader", stateless: true, turns: [{ message: "x", expect: "done" }, { message: "y", expect: "done" }] } },
    { a: { role: "reader", turns: [{ message: "", expect: "done" }] } },
    { a: { role: "reader", turns: [{ message: "x", fillerBytes: 5, expect: "done" }] } },
  ];
  for (const doc of bad) assert.throws(() => validateScenarios(doc), /Invalid scenario/);
});

function context(overrides = {}) {
  const calls = [];
  return {
    calls,
    ctx: {
      uuid: (() => {
        let n = 0;
        return () => `00000000-0000-4000-8000-${String(++n).padStart(12, "0")}`;
      })(),
      nonce: () => "n0nce",
      now: () => 1700000000000,
      sendMessage: async (args) => {
        calls.push(["send", args.message, args.conversationId]);
        return { outcome: "done", status: 200, text: "teal n0nce", ttfbMs: 5, durationMs: 9 };
      },
      saveTurn: async (args) => calls.push(["save", args.turn.state]),
      deleteConversation: async () => calls.push(["delete"]),
      ...overrides,
    },
  };
}

// A conversation turn saves, streams, saves the reply and is deleted at the end.
test("runScenario saves each turn around the stream and deletes the conversation", async () => {
  const { calls, ctx } = context();
  const result = await runScenario({ role: "reader", turns: [{ message: "hi {nonce}", expect: "done", contains: "{nonce}" }] }, ctx);
  assert.equal(result.ok, true);
  assert.deepEqual(calls.map((call) => call[0] + (call[1] ?? "")), ["savepending", "sendhi n0nce", "savecomplete", "delete"]);
});

// Stateless scenarios neither save history nor send a conversation identifier.
test("runScenario keeps stateless requests out of history", async () => {
  const { calls, ctx } = context();
  await runScenario({ role: "reader", stateless: true, turns: [{ message: "hi", expect: "done" }] }, ctx);
  assert.deepEqual(calls, [["send", "hi", undefined]]);
});

// An invalid-token scenario sends a token that is not the user's own.
test("runScenario can send an invalid token", async () => {
  let token;
  const { ctx } = context({ token: "real", sendMessage: async (args) => { token = args.token; return { outcome: "http", status: 401, ttfbMs: 1, durationMs: 1 }; } });
  const result = await runScenario({ role: "reader", stateless: true, invalidToken: true, turns: [{ message: "hi", expect: "http:401|http:403" }] }, ctx);
  assert.equal(result.ok, true);
  assert.equal(token, "invalid");
});

// A failed cleanup is reported so leaked conversations are noticed.
test("runScenario fails when the conversation cannot be deleted", async () => {
  const { ctx } = context({ deleteConversation: async () => { throw new Error("History delete returned HTTP 500"); } });
  const result = await runScenario(valid.ok, ctx);
  assert.equal(result.ok, false);
  assert.match(result.error, /cleanup failed/);
});

// Filler turns build an oversized message of the requested byte length.
test("runScenario expands fillerBytes", async () => {
  const { calls, ctx } = context({ sendMessage: async (args) => ({ outcome: "http", status: 400, ttfbMs: 1, durationMs: 1, args }) });
  const result = await runScenario({ role: "reader", stateless: true, turns: [{ fillerBytes: 49153, expect: "http:400" }] }, ctx);
  assert.equal(result.ok, true);
  assert.equal(calls.length, 0);
});

// Unexpected outcomes fail the scenario and name the expectation, still cleaning up.
test("runScenario fails on an unexpected outcome and still deletes", async () => {
  const { calls, ctx } = context({ sendMessage: async () => ({ outcome: "error", code: "generation_unavailable", ttfbMs: 1, durationMs: 1 }) });
  const result = await runScenario(valid.ok, ctx);
  assert.equal(result.ok, false);
  assert.match(result.error, /expected done, observed error:generation_unavailable/);
  assert.equal(calls.at(-1)[0], "delete");
});

// A missing expected substring fails the scenario.
test("runScenario checks expected text", async () => {
  const { ctx } = context();
  const result = await runScenario({ role: "reader", turns: [{ message: "hi", expect: "done", contains: "purple" }] }, ctx);
  assert.equal(result.ok, false);
  assert.match(result.error, /missing expected text/);
});

// A thrown transport error becomes a failed result without escaping.
test("runScenario converts exceptions into failures", async () => {
  const { ctx } = context({ sendMessage: async () => { throw new Error("socket hang up"); } });
  const result = await runScenario(valid.ok, ctx);
  assert.equal(result.ok, false);
  assert.match(result.error, /socket hang up/);
});

// All virtual users sign in before any flow starts, then run concurrently.
test("runAll signs everyone in first and runs flows together", async () => {
  const order = [];
  let active = 0;
  let peak = 0;
  const users = Array.from({ length: 5 }, (_, index) => ({
    id: `u${index}`,
    role: "reader",
    signIn: async () => { order.push(`in${index}`); return "token"; },
  }));
  const run = async () => {
    order.push("run");
    active += 1;
    peak = Math.max(peak, active);
    await new Promise((resolve) => setTimeout(resolve, 10));
    active -= 1;
    return { ok: true, ttfbMs: 1, durationMs: 2 };
  };
  const results = await runAll({ scenarios: valid, users, runScenario: run, signInBatch: 2 });
  assert.equal(results.length, 5);
  assert.equal(order.slice(0, 5).every((entry) => entry.startsWith("in")), true);
  assert.equal(peak, 5);
});

// With a ramp, user N waits N/users of it before its first scenario; the first user starts at once.
test("runAll spreads user start times across the ramp", async () => {
  const waits = [];
  const users = Array.from({ length: 4 }, (_, index) => ({ id: `u${index}`, role: "reader", signIn: async () => "t" }));
  const results = await runAll({
    scenarios: valid,
    users,
    rampMs: 1000,
    sleep: async (ms) => { waits.push(ms); },
    runScenario: async () => ({ ok: true, ttfbMs: 1, durationMs: 1 }),
  });
  assert.equal(results.length, 4);
  assert.deepEqual(waits, [250, 500, 750]);
});

// A user that cannot sign in is recorded as a failure instead of aborting the run.
test("runAll records sign-in failures", async () => {
  const users = [
    { id: "ok", role: "reader", signIn: async () => "t" },
    { id: "bad", role: "reader", signIn: async () => { throw new Error("Cognito sign-in failed: NotAuthorizedException"); } },
  ];
  const results = await runAll({ scenarios: valid, users, runScenario: async () => ({ ok: true, ttfbMs: 1, durationMs: 1 }), signInBatch: 5 });
  assert.deepEqual(results.map((result) => result.ok), [true, false]);
  assert.match(results[1].error, /NotAuthorizedException/);
});

// Only scenarios for the user's role run, and the prompt budget is enforced up front.
test("runAll filters scenarios by role and enforces the prompt budget", async () => {
  const two = {
    r: { role: "reader", turns: [{ message: "a", expect: "done" }] },
    e: { role: "evaluator", turns: [{ message: "b", expect: "done" }, { message: "c", expect: "done" }] },
  };
  const seen = [];
  const users = [{ id: "u", role: "evaluator", signIn: async () => "t" }];
  await runAll({ scenarios: two, users, runScenario: async (scenario) => { seen.push(scenario.role); return { ok: true, ttfbMs: 1, durationMs: 1 }; }, signInBatch: 1 });
  assert.deepEqual(seen, ["evaluator"]);
  await assert.rejects(runAll({ scenarios: two, users, maxPrompts: 1, runScenario: async () => ({}), signInBatch: 1 }), /exceeds the prompt budget/);
});

// The summary computes the success rate, percentiles and metric records.
test("summarize aggregates results per scenario", () => {
  const results = [
    { scenario: "a", ok: true, ttfbMs: 10, durationMs: 100 },
    { scenario: "a", ok: false, ttfbMs: 0, durationMs: 300, error: "boom" },
    { scenario: "b", ok: true, ttfbMs: 20, durationMs: 200 },
  ];
  const summary = summarize(results);
  assert.equal(summary.total, 3);
  assert.equal(summary.failed, 1);
  assert.equal(summary.successPercent.toFixed(1), "66.7");
  assert.equal(summary.byScenario.a.failed, 1);
  assert.equal(summary.byScenario.a.p95Ms, 300);
  assert.equal(summary.failures[0].error, "boom");
});
