/*
 * Scenario runner for the canary.
 *
 * Purpose:
 *   Validate scenario definitions and run them for many virtual users at once.
 *
 * Responsibilities:
 *   - Reject malformed scenarios and plans above the prompt budget.
 *   - Execute each scenario like the web client: save, stream, save, then delete.
 *   - Sign every user in, start their flows spread over the ramp, then summarize results.
 */

const crypto = require("node:crypto");
const chat = require("./chat.js");

const ROLES = new Set(["reader", "evaluator"]);
const EXPECT = /^(done|error:[a-z_]+|http:\d{3})(\|(done|error:[a-z_]+|http:\d{3}))*$/;
const MAX_FAILURES_REPORTED = 20;

function invalid(name, reason) {
  throw new Error(`Invalid scenario ${name}: ${reason}`);
}

// Reject a scenario file that could send malformed or unbounded traffic.
function validateScenarios(document) {
  const entries = Object.entries(document ?? {});
  if (!entries.length) invalid("set", "no scenarios defined");
  for (const [name, scenario] of entries) {
    if (!ROLES.has(scenario?.role)) invalid(name, "role must be reader or evaluator");
    if (!Array.isArray(scenario.turns) || !scenario.turns.length) invalid(name, "turns required");
    if (scenario.stateless && scenario.turns.length !== 1) invalid(name, "stateless scenarios have one turn");
    for (const turn of scenario.turns) {
      const hasMessage = typeof turn.message === "string";
      const hasFiller = Number.isInteger(turn.fillerBytes) && turn.fillerBytes > 0;
      if (hasMessage === hasFiller) invalid(name, "each turn needs a message or fillerBytes");
      if (!scenario.stateless && (!hasMessage || !turn.message)) invalid(name, "conversation turns need a non-empty message");
      if (!EXPECT.test(turn.expect ?? "")) invalid(name, "expect must be done, error:<code> or http:<status>");
    }
  }
}

const expand = (text, nonce) => text.replaceAll("{nonce}", nonce);

function observed(result) {
  if (result.outcome === "error") return `error:${result.code}`;
  if (result.outcome === "http") return `http:${result.status}`;
  return result.outcome;
}

// Run one scenario for one signed-in user and always remove the conversation it created.
async function runScenario(scenario, ctx) {
  const nonce = ctx.nonce();
  const token = scenario.invalidToken ? "invalid" : ctx.token;
  const conversationId = scenario.stateless ? undefined : ctx.uuid();
  const result = { ok: true, ttfbMs: 0, durationMs: 0 };
  let created = false;
  try {
    for (const [index, turn] of scenario.turns.entries()) {
      const message = turn.fillerBytes ? "a".repeat(turn.fillerBytes) : expand(turn.message, nonce);
      const identity = { baseUrl: ctx.baseUrl, token };
      const record = { id: ctx.uuid(), prompt: message, reply: "", state: "pending", stage: 0, createdAt: ctx.now() };
      const conversation = { id: conversationId, title: [...message].slice(0, 48).join("") };
      if (conversationId) {
        created = true;
        await ctx.saveTurn({ ...identity, conversation, turn: record });
      }
      const reply = await ctx.sendMessage({ ...identity, message, conversationId });
      result.ttfbMs = Math.max(result.ttfbMs, reply.ttfbMs ?? 0);
      result.durationMs += reply.durationMs ?? 0;
      if (conversationId) {
        const state = reply.outcome === "done" ? "complete" : "failed";
        await ctx.saveTurn({ ...identity, conversation, turn: { ...record, reply: reply.text ?? "", state, stage: 3 } });
      }
      const actual = observed(reply);
      if (!turn.expect.split("|").includes(actual)) {
        throw new Error(`turn ${index + 1}: expected ${turn.expect}, observed ${actual}`);
      }
      if (turn.contains && !(reply.text ?? "").toLowerCase().includes(expand(turn.contains, nonce).toLowerCase())) {
        throw new Error(`turn ${index + 1}: missing expected text`);
      }
    }
  } catch (error) {
    result.ok = false;
    result.error = error.message;
  } finally {
    if (created) {
      try {
        await ctx.deleteConversation({ baseUrl: ctx.baseUrl, token, id: conversationId });
      } catch (error) {
        if (result.ok) result.error = `cleanup failed: ${error.message}`;
        result.ok = false;
      }
    }
  }
  return result;
}

function promptCount(scenarios, users) {
  return users.reduce(
    (sum, user) =>
      sum + Object.values(scenarios).filter((scenario) => scenario.role === user.role).reduce((turns, scenario) => turns + scenario.turns.length, 0),
    0,
  );
}

const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

// Sign in everyone in small batches to respect Cognito rate limits, then start user flows evenly
// across the ramp: each first request opens Runtime sessions whose prompt reads share 10/s.
async function runAll({ scenarios, users, ctx = {}, maxPrompts = Infinity, signInBatch = 20, rampMs = 0, sleep = wait, runScenario: run = runScenario }) {
  const planned = promptCount(scenarios, users);
  if (planned > maxPrompts) throw new Error(`Planned ${planned} prompts exceeds the prompt budget of ${maxPrompts}`);
  const sessions = new Array(users.length);
  for (let start = 0; start < users.length; start += signInBatch) {
    await Promise.all(
      users.slice(start, start + signInBatch).map(async (user, offset) => {
        try {
          sessions[start + offset] = { token: await user.signIn() };
        } catch (error) {
          sessions[start + offset] = { error: error.message };
        }
      }),
    );
  }
  const perUser = await Promise.all(
    users.map(async (user, index) => {
      const { token, error } = sessions[index];
      if (error) return [{ user: user.id, scenario: "sign-in", ok: false, error, ttfbMs: 0, durationMs: 0 }];
      if (rampMs > 0 && index > 0) await sleep(Math.round((rampMs * index) / users.length));
      const rows = [];
      for (const [name, scenario] of Object.entries(scenarios)) {
        if (scenario.role !== user.role) continue;
        rows.push({ user: user.id, scenario: name, ...(await run(scenario, { ...ctx, token })) });
      }
      return rows;
    }),
  );
  return perUser.flat();
}

function percentile(values, fraction) {
  if (!values.length) return 0;
  const sorted = [...values].sort((a, b) => a - b);
  return sorted[Math.max(0, Math.ceil(fraction * sorted.length) - 1)];
}

function summarize(results) {
  const byScenario = {};
  for (const row of results) {
    (byScenario[row.scenario] ??= []).push(row);
  }
  const failed = results.filter((row) => !row.ok);
  return {
    total: results.length,
    failed: failed.length,
    successPercent: results.length ? (100 * (results.length - failed.length)) / results.length : 0,
    byScenario: Object.fromEntries(
      Object.entries(byScenario).map(([name, rows]) => [
        name,
        {
          total: rows.length,
          failed: rows.filter((row) => !row.ok).length,
          p50Ms: percentile(rows.map((row) => row.durationMs), 0.5),
          p95Ms: percentile(rows.map((row) => row.durationMs), 0.95),
          ttfbP95Ms: percentile(rows.map((row) => row.ttfbMs), 0.95),
        },
      ]),
    ),
    failures: failed.slice(0, MAX_FAILURES_REPORTED).map(({ user, scenario, error }) => ({ user, scenario, error })),
  };
}

const realContext = (baseUrl) => ({
  baseUrl,
  uuid: () => crypto.randomUUID(),
  nonce: () => crypto.randomBytes(4).toString("hex"),
  now: () => Date.now(),
  sendMessage: chat.sendMessage,
  saveTurn: chat.saveTurn,
  deleteConversation: chat.deleteConversation,
});

module.exports = { validateScenarios, runScenario, runAll, summarize, realContext };
