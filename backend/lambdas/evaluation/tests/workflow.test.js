// Exercise the complete two-phase campaign with isolated fake AWS effects.
const test = require("node:test");
const assert = require("node:assert/strict");
const { DATASET, DATASET_HASH, LIMIT_CENTS } = require("../src/campaign.js");
const { createWorkflow } = require("../src/workflow.js");

function fixture() {
  const records = new Map();
  const captures = new Map();
  const claims = new Set();
  const calls = [];
  const io = {
    version: "baseline",
    corpus: "frozen-corpus",
    model: "shared-model",
    snapshot: async () => ({
      version: io.version,
      corpus_sha256: io.corpus,
      model: io.model,
    }),
    async create(id, value) {
      assert.ok(!records.has(id), "duplicate campaign");
      records.set(id, structuredClone(value));
    },
    async read(id) {
      return records.get(id);
    },
    async owned(state) {
      const record = records.get(state.campaign_id);
      assert.equal(record.owner, state.execution_id);
      assert.equal(record.phase, state.phase);
      return record;
    },
    async advance(state, previous, next, snapshot) {
      const record = records.get(state.campaign_id);
      assert.equal(record.phase, previous);
      Object.assign(record, {
        phase: next,
        snapshot,
        owner: state.execution_id,
      });
    },
    async claim(state, step, cost) {
      const name = `${state.phase}-${step}`;
      assert.ok(!claims.has(name), "duplicate paid step");
      const record = await io.owned(state);
      assert.ok(record.spent + cost <= LIMIT_CENTS, "budget exhausted");
      record.spent += cost;
      claims.add(name);
    },
    async write(key, value) {
      captures.set(key, structuredClone(value));
    },
    async load(key) {
      assert.ok(captures.has(key));
      return structuredClone(captures.get(key));
    },
    async signIn(role) {
      calls.push(role);
      return "private-test-token";
    },
    async invoke(prompt) {
      const item = DATASET.find((item) => item.prompt === prompt);
      return {
        outcome: item.expect.startsWith("error:") ? "error" : "done",
        code: "tool_denied",
        text: "Private synthetic answer",
        activities: item.tools.map((tool) => ({
          kind: "tool",
          tool,
          state: item.expect === "done" ? "succeeded" : "denied",
        })),
      };
    },
    async evaluate() {
      return { evaluationResults: [{ value: 0.8 }] };
    },
    log(report) {
      calls.push(report);
    },
  };
  return { io, run: createWorkflow(io), records, captures, calls };
}

async function phase(run, name) {
  let state = await run({
    action: "prepare",
    input: { campaign_id: "pilot-001", phase: name },
    execution_id: `${name}-execution`,
  });
  do {
    state = await run({ action: "invoke", state });
  } while (state.more);
  state.index = 0;
  do {
    state = await run({ action: "judge", state });
  } while (state.more);
  return run({ action: "report", state });
}

// Every case runs in both phases while content remains confined to private capture storage.
test("baseline and candidate share one budget and produce comparable summaries", async () => {
  const { io, run, records, captures } = fixture();
  const baseline = await phase(run, "baseline");
  assert.equal(records.get("pilot-001").phase, "baseline_complete");
  assert.ok(!JSON.stringify(baseline).includes("Private"));
  io.version = "candidate";
  const candidate = await phase(run, "candidate");
  assert.equal(records.get("pilot-001").phase, "candidate_complete");
  assert.equal(candidate.reserved_usd, 9);
  const report = captures.get("pilot-001/candidate/summary.json");
  assert.equal(report.baseline.total, 6);
  assert.equal(report.summary.total, 6);
  assert.equal(report.summary.deterministic_passed, 6);
  assert.equal(report.summary.judged, 4);
});

// Duplicate tasks cannot submit another paid application request.
test("a redelivered invocation is stopped before sign-in or inference", async () => {
  const { run, calls } = fixture();
  const state = await run({
    action: "prepare",
    input: { campaign_id: "pilot-001", phase: "baseline" },
    execution_id: "execution",
  });
  const result = await run({ action: "invoke", state });
  assert.deepEqual(Object.keys(result).sort(), [
    "campaign_id",
    "execution_id",
    "index",
    "more",
    "phase",
  ]);
  await assert.rejects(run({ action: "invoke", state }), /duplicate paid step/);
  assert.equal(calls.length, 1);
});

// A reserved allowance is retained after an uncertain request outcome.
test("transport failures are recorded without retrying or refunding", async () => {
  const { io, run, captures, records } = fixture();
  io.invoke = async () => {
    throw new Error("secret service error");
  };
  await phase(run, "baseline");
  const report = captures.get("pilot-001/baseline/summary.json");
  assert.equal(report.summary.total, 6);
  assert.equal(report.summary.invocation_failed, 6);
  assert.equal(report.summary.judged, 0);
  assert.equal(records.get("pilot-001").spent, 460);
  assert.ok(
    !JSON.stringify([...captures.values()]).includes("secret service error"),
  );
});

// Judge exceptions remain visible and do not silently improve reported quality.
test("judge failure stays in the report denominator", async () => {
  const { io, run, captures } = fixture();
  io.evaluate = async () => {
    throw Object.assign(new Error("private error with private-test-token"), {
      name: "AccessDeniedException",
      $metadata: {
        httpStatusCode: 403,
        requestId: "12345678-1234-1234-1234-123456789abc",
      },
    });
  };
  await phase(run, "baseline");
  const report = captures.get("pilot-001/baseline/summary.json");
  assert.equal(report.summary.judge_failed, 4);
  assert.equal(report.summary.mean_score, null);
  assert.deepEqual(captures.get("pilot-001/baseline/greeting.json").judge, {
    error: "judge_unavailable",
    code: "AccessDeniedException",
    http_status: 403,
    request_id: "12345678-1234-1234-1234-123456789abc",
  });
  assert.ok(!JSON.stringify([...captures.values()]).includes("private error"));
});

// Drift before a case prevents a paid request from being submitted.
test("a deployment change aborts the phase before reserving another case", async () => {
  const { io, run, records } = fixture();
  const state = await run({
    action: "prepare",
    input: { campaign_id: "pilot-001", phase: "baseline" },
    execution_id: "execution",
  });
  io.version = "changed";
  await assert.rejects(run({ action: "invoke", state }), /Deployment changed/);
  assert.equal(records.get("pilot-001").spent, 100);
});

// Drift during a request makes that result ineligible for comparison or judging.
test("deployment drift during inference cannot pass deterministic checks", async () => {
  const { io, run, captures } = fixture();
  const invoke = io.invoke;
  io.invoke = async (...args) => {
    const result = await invoke(...args);
    io.version = "changed";
    return result;
  };
  const state = await run({
    action: "prepare",
    input: { campaign_id: "pilot-001", phase: "baseline" },
    execution_id: "execution",
  });
  await run({ action: "invoke", state });
  assert.equal(
    captures.get("pilot-001/baseline/greeting.json").deterministic,
    false,
  );
});

// A candidate requires the same dataset and an actually changed deployment.
test("candidate rejects unfinished baselines, dataset drift and unchanged deployments", async () => {
  const { io, run, records } = fixture();
  const event = {
    action: "prepare",
    input: { campaign_id: "pilot-001", phase: "candidate" },
    execution_id: "candidate-execution",
  };
  await run({
    action: "prepare",
    input: { campaign_id: "pilot-001", phase: "baseline" },
    execution_id: "baseline-execution",
  });
  await assert.rejects(run(event), /Baseline unavailable/);
  records.get("pilot-001").phase = "baseline_complete";
  await assert.rejects(run(event), /Candidate must differ/);
  io.version = "candidate";
  records.get("pilot-001").dataset = "changed";
  await assert.rejects(run(event), /dataset changed/);
  records.get("pilot-001").dataset = DATASET_HASH;
  assert.equal((await run(event)).phase, "candidate");
});

// Corpus and model changes would confound a routing comparison and need a new baseline.
test("candidate requires the baseline corpus and shared model", async () => {
  const { io, run } = fixture();
  await phase(run, "baseline");
  io.version = "candidate";
  const event = {
    action: "prepare",
    input: { campaign_id: "pilot-001", phase: "candidate" },
    execution_id: "candidate-execution",
  };
  io.corpus = "different-corpus";
  await assert.rejects(run(event), /Corpus and shared model/);
  io.corpus = "frozen-corpus";
  io.model = "different-model";
  await assert.rejects(run(event), /Corpus and shared model/);
});

// Malformed internal state cannot select another phase or case outside the frozen dataset.
test("invalid actions, identities and indices are rejected", async () => {
  const { run } = fixture();
  await assert.rejects(
    run({ action: "prepare", input: { campaign_id: "x", phase: "baseline" } }),
    /identity/,
  );
  for (const event of [
    { action: "invoke" },
    { action: "invoke", state: { phase: "baseline", index: -1 } },
    {
      action: "invoke",
      state: { campaign_id: "x", phase: "baseline", index: 99 },
    },
    {
      action: "judge",
      state: { campaign_id: "x", phase: "baseline", index: 99 },
    },
    {
      action: "unknown",
      state: { campaign_id: "x", phase: "baseline", index: 0 },
    },
  ])
    await assert.rejects(run(event), /Invalid/);
});

// Budget exhaustion stops before any call even if the workflow cursor is otherwise valid.
test("no request starts after the shared reservation ceiling", async () => {
  const { run, records, calls } = fixture();
  const state = await run({
    action: "prepare",
    input: { campaign_id: "pilot-001", phase: "baseline" },
    execution_id: "execution",
  });
  records.get("pilot-001").spent = 990;
  await assert.rejects(run({ action: "invoke", state }), /budget exhausted/);
  assert.equal(calls.length, 0);
});

// State-machine branches cover every case sequentially without automatic paid retries.
test("ASL is connected and uses bounded tasks with metadata-only payloads", () => {
  const fs = require("node:fs");
  const path = require("node:path");
  const definition = JSON.parse(
    fs
      .readFileSync(
        path.join(
          __dirname,
          "../../../../infra/evaluation/workflow.asl.json.tftpl",
        ),
        "utf8",
      )
      .replaceAll(
        "${worker_arn}",
        "arn:aws:lambda:eu-west-3:000000000000:function:worker",
      ),
  );
  assert.equal(definition.TimeoutSeconds, 1800);
  const visited = new Set();
  const visit = (name) => {
    if (visited.has(name)) return;
    visited.add(name);
    const state = definition.States[name];
    assert.ok(state);
    if (state.Next) visit(state.Next);
    if (state.Default) visit(state.Default);
    for (const choice of state.Choices ?? []) visit(choice.Next);
    if (state.Type === "Task") {
      assert.equal(state.Retry, undefined);
      assert.equal(state.TimeoutSeconds, 180);
      assert.equal(state.OutputPath, "$.Payload");
    }
  };
  visit(definition.StartAt);
  assert.equal(visited.size, Object.keys(definition.States).length);
  assert.equal(definition.States.ResetIndex.Parameters.index, 0);
});
