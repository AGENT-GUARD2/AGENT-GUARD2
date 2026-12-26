/*
 * CloudWatch Synthetics canary entry point.
 *
 * Purpose:
 *   Run synthetic chat flows against the deployed application on demand.
 *
 * Responsibilities:
 *   - Validate run configuration supplied by Terraform environment variables.
 *   - Load synthetic account credentials from encrypted Parameter Store entries.
 *   - Run the selected scenarios for the configured number of concurrent users.
 *   - Publish per-scenario metrics and fail the canary below the success threshold.
 */

const { signIn } = require("./srp.js");
const { validateScenarios, runAll, summarize, realContext } = require("./runner.js");
const allScenarios = require("./scenarios.json");

const NAMESPACE = "AgentGuard/Canary";

function integer(env, name, min, max) {
  const value = Number(env[name]);
  if (!Number.isInteger(value) || value < min || value > max) throw new Error(`Invalid ${name}`);
  return value;
}

// Turn environment variables into validated, typed settings before any request is sent.
function readConfig(env) {
  const text = (name, pattern) => {
    if (!pattern.test(env[name] ?? "")) throw new Error(`Invalid ${name}`);
    return env[name];
  };
  const minSuccessPercent = Number(env.MIN_SUCCESS_PERCENT);
  if (!(minSuccessPercent >= 0 && minSuccessPercent <= 100)) throw new Error("Invalid MIN_SUCCESS_PERCENT");
  const names = (env.SCENARIOS ?? "all").trim();
  return {
    baseUrl: text("BASE_URL", /^https:\/\/[^/\s]+$/),
    poolId: text("USER_POOL_ID", /^[\w-]+_\w+$/),
    clientId: text("CLIENT_ID", /^\w+$/),
    region: text("AWS_REGION", /^[a-z0-9-]+$/),
    credentialsPath: text("CREDENTIALS_PATH", /^\/[\w./-]*\/$/),
    concurrency: integer(env, "CONCURRENCY", 1, 1000),
    maxPrompts: integer(env, "MAX_TOTAL_PROMPTS", 1, 100000),
    rampSeconds: integer(env, "RAMP_SECONDS", 0, 600),
    minSuccessPercent,
    scenarioNames: names === "all" ? null : names.split(",").map((name) => name.trim()),
  };
}

// Read every synthetic account below the credentials path; the name prefix carries the role.
async function loadAccounts({ path, send }) {
  const accounts = [];
  let token;
  do {
    const page = await send({ Path: path, WithDecryption: true, NextToken: token });
    for (const parameter of page.Parameters ?? []) {
      const name = parameter.Name.split("/").pop();
      const role = name.split("-")[0];
      if (role !== "reader" && role !== "evaluator") throw new Error(`Unexpected account name: ${name}`);
      const { email, password } = JSON.parse(parameter.Value);
      accounts.push({ name, role, email, password });
    }
    token = page.NextToken;
  } while (token);
  // Accounts alternate roles by number, so the first N always mix readers and evaluators.
  return accounts.sort((a, b) => Number(a.name.split("-")[1]) - Number(b.name.split("-")[1]));
}

// Write CloudWatch Embedded Metric Format records that the Lambda log group turns into metrics.
function emitMetrics(summary, { users, log = console.log, now = Date.now }) {
  const timestamp = now();
  const record = (dimensions, metrics, values) =>
    log(JSON.stringify({ _aws: { Timestamp: timestamp, CloudWatchMetrics: [{ Namespace: NAMESPACE, Dimensions: dimensions, Metrics: metrics }] }, ...values }));
  for (const [name, stats] of Object.entries(summary.byScenario)) {
    record(
      [["Scenario"]],
      [
        { Name: "Runs", Unit: "Count" },
        { Name: "Failures", Unit: "Count" },
        { Name: "DurationP50", Unit: "Milliseconds" },
        { Name: "DurationP95", Unit: "Milliseconds" },
        { Name: "FirstByteP95", Unit: "Milliseconds" },
      ],
      { Scenario: name, Runs: stats.total, Failures: stats.failed, DurationP50: stats.p50Ms, DurationP95: stats.p95Ms, FirstByteP95: stats.ttfbP95Ms },
    );
  }
  record(
    [[]],
    [
      { Name: "VirtualUsers", Unit: "Count" },
      { Name: "ScenarioRuns", Unit: "Count" },
      { Name: "ScenarioFailures", Unit: "Count" },
      { Name: "SuccessPercent", Unit: "Percent" },
    ],
    { VirtualUsers: users, ScenarioRuns: summary.total, ScenarioFailures: summary.failed, SuccessPercent: summary.successPercent },
  );
}

const defaults = {
  loadAccounts,
  runAll,
  emitMetrics,
  log: console.log,
};

// Run the configured scenarios and throw when the success rate is below the minimum.
async function run(config, deps = {}) {
  const { loadAccounts: load, runAll: execute, emitMetrics: publish, log } = { ...defaults, ...deps };
  const scenarios = Object.fromEntries(
    Object.entries(allScenarios).filter(([name]) => !config.scenarioNames || config.scenarioNames.includes(name)),
  );
  if (config.scenarioNames) {
    const unknown = config.scenarioNames.filter((name) => !(name in allScenarios));
    if (unknown.length) throw new Error(`Unknown scenarios: ${unknown.join(", ")}`);
  }
  validateScenarios(scenarios);
  const accounts = await load({ path: config.credentialsPath, send: deps.send });
  if (accounts.length < config.concurrency) {
    throw new Error(`Only ${accounts.length} synthetic accounts exist for ${config.concurrency} concurrent users`);
  }
  const users = accounts.slice(0, config.concurrency).map((account) => ({
    id: account.name,
    role: account.role,
    signIn: () =>
      signIn({ region: config.region, clientId: config.clientId, poolId: config.poolId, username: account.email, password: account.password }),
  }));
  const results = await execute({ scenarios, users, ctx: realContext(config.baseUrl), maxPrompts: config.maxPrompts, rampMs: config.rampSeconds * 1000 });
  const summary = summarize(results);
  publish(summary, { users: users.length });
  log(JSON.stringify({ canary: "summary", users: users.length, total: summary.total, failed: summary.failed, successPercent: summary.successPercent, failures: summary.failures }));
  if (summary.successPercent < config.minSuccessPercent) {
    throw new Error(`${summary.failed} of ${summary.total} scenario runs failed; first: ${summary.failures[0]?.scenario}: ${summary.failures[0]?.error}`);
  }
  return summary;
}

// The Lambda runtime provides the AWS SDK; load it only inside the deployed canary.
async function handler() {
  const { SSMClient, GetParametersByPathCommand } = require("@aws-sdk/client-ssm");
  const client = new SSMClient({});
  return run(readConfig(process.env), { send: (input) => client.send(new GetParametersByPathCommand(input)) });
}

module.exports = { readConfig, loadAccounts, emitMetrics, run, handler };
