// Verify configuration parsing, credential loading and the canary handler outcome.
const test = require("node:test");
const assert = require("node:assert/strict");
const { readConfig, loadAccounts, emitMetrics, run } = require("../src/index.js");

const env = {
  BASE_URL: "https://d111.cloudfront.net",
  USER_POOL_ID: "eu-west-3_x",
  CLIENT_ID: "client",
  AWS_REGION: "eu-west-3",
  CREDENTIALS_PATH: "/agent-guard-playground/canary/",
  CONCURRENCY: "4",
  MAX_TOTAL_PROMPTS: "100",
  RAMP_SECONDS: "0",
  SCENARIOS: "all",
  MIN_SUCCESS_PERCENT: "100",
};

const accounts = Array.from({ length: 4 }, (_, index) => ({
  name: `reader-00${index}`,
  role: "reader",
  email: `a${index}@example.invalid`,
  password: "x",
}));

// Valid environment variables become typed configuration.
test("readConfig parses the run configuration", () => {
  const config = readConfig(env);
  assert.equal(config.concurrency, 4);
  assert.equal(config.minSuccessPercent, 100);
  assert.equal(config.rampSeconds, 0);
  assert.deepEqual(config.scenarioNames, null);
});

// The ramp must be a whole number of seconds within the canary timeout.
test("readConfig bounds the start ramp", () => {
  assert.equal(readConfig({ ...env, RAMP_SECONDS: "120" }).rampSeconds, 120);
  for (const value of [undefined, "-1", "601", "1.5"]) {
    assert.throws(() => readConfig({ ...env, RAMP_SECONDS: value }), /RAMP_SECONDS/);
  }
});

// Missing or unsafe values are rejected before any request is made.
test("readConfig rejects invalid configuration", () => {
  assert.throws(() => readConfig({ ...env, BASE_URL: "http://insecure.example" }), /BASE_URL/);
  assert.throws(() => readConfig({ ...env, CONCURRENCY: "0" }), /CONCURRENCY/);
  assert.throws(() => readConfig({ ...env, CLIENT_ID: "" }), /CLIENT_ID/);
  assert.throws(() => readConfig({ ...env, MIN_SUCCESS_PERCENT: "101" }), /MIN_SUCCESS_PERCENT/);
});

// A scenario list selects named scenarios only.
test("readConfig selects named scenarios", () => {
  assert.deepEqual(readConfig({ ...env, SCENARIOS: "a, b" }).scenarioNames, ["a", "b"]);
});

// Credentials are read page by page and the role comes from the parameter name.
test("loadAccounts pages through parameters and derives roles", async () => {
  const pages = [
    { Parameters: [{ Name: "/p/canary/reader-001", Value: '{"email":"a@example.invalid","password":"x"}' }], NextToken: "n" },
    { Parameters: [{ Name: "/p/canary/evaluator-002", Value: '{"email":"b@example.invalid","password":"y"}' }] },
  ];
  const send = async (command) => pages.shift() ?? assert.fail(JSON.stringify(command));
  const accounts = await loadAccounts({ path: "/p/canary/", send });
  assert.deepEqual(accounts.map((account) => [account.role, account.email]), [["reader", "a@example.invalid"], ["evaluator", "b@example.invalid"]]);
});

// Metrics are written as CloudWatch Embedded Metric Format lines.
test("emitMetrics writes one EMF record per scenario and one overall", () => {
  const lines = [];
  emitMetrics(
    { total: 2, failed: 1, successPercent: 50, byScenario: { a: { total: 2, failed: 1, p50Ms: 5, p95Ms: 9, ttfbP95Ms: 3 } } },
    { users: 2, log: (line) => lines.push(JSON.parse(line)), now: () => 1700000000000 },
  );
  assert.equal(lines.length, 2);
  assert.equal(lines[0]._aws.CloudWatchMetrics[0].Namespace, "AgentGuard/Canary");
  assert.equal(lines[0].Scenario, "a");
  assert.equal(lines[1].VirtualUsers, 2);
});

// The run fails when the success rate is below the configured minimum.
test("run throws when the success threshold is missed", async () => {
  const config = readConfig({ ...env, MIN_SUCCESS_PERCENT: "100" });
  const deps = {
    loadAccounts: async () => accounts,
    runAll: async () => [{ scenario: "s", ok: false, error: "boom", ttfbMs: 0, durationMs: 1 }],
    emitMetrics: () => {},
    log: () => {},
  };
  await assert.rejects(run(config, deps), /1 of 1 scenario runs failed/);
});

// Asking for more users than accounts fails before any sign-in.
test("run rejects a concurrency above the account count", async () => {
  const config = readConfig({ ...env, CONCURRENCY: "5" });
  await assert.rejects(run(config, { loadAccounts: async () => accounts }), /Only 4 synthetic accounts/);
});

// An unknown scenario name is rejected so a typo cannot silently run nothing.
test("run rejects unknown scenario names", async () => {
  const config = readConfig({ ...env, SCENARIOS: "nope" });
  await assert.rejects(run(config, { loadAccounts: async () => accounts }), /Unknown scenarios: nope/);
});

// The run returns normally when every scenario passes, passing the ramp in milliseconds.
test("run resolves when every scenario passes", async () => {
  const config = readConfig({ ...env, RAMP_SECONDS: "120" });
  let rampMs;
  const deps = {
    loadAccounts: async () => accounts,
    runAll: async (options) => {
      rampMs = options.rampMs;
      return [{ scenario: "s", ok: true, ttfbMs: 1, durationMs: 1 }];
    },
    emitMetrics: () => {},
    log: () => {},
  };
  const summary = await run(config, deps);
  assert.equal(summary.failed, 0);
  assert.equal(rampMs, 120000);
});
