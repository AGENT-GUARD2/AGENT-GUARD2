// Verify campaign boundaries before introducing any paid execution path.
const test = require("node:test");
const assert = require("node:assert/strict");
const {
  validateInput,
  reservation,
  spans,
  summarize,
  deterministic,
  judgeFailure,
  DATASET,
} = require("../src/campaign.js");

// Diagnostic fields cannot smuggle an SDK message, stack, payload or credential into a capture.
test("judge diagnostics retain only known codes and bounded service metadata", () => {
  assert.deepEqual(judgeFailure(null), {
    error: "judge_unavailable",
    code: "UnknownError",
  });
  assert.deepEqual(
    judgeFailure({
      name: "private-test-token",
      message: "private-test-token",
      $metadata: { httpStatusCode: "403", requestId: "private-test-token" },
    }),
    { error: "judge_unavailable", code: "UnknownError" },
  );
  for (const httpStatusCode of [99, 600, 403.1]) {
    assert.equal(
      judgeFailure({ $metadata: { httpStatusCode } }).http_status,
      undefined,
    );
  }
});

// Console input cannot select credentials, URLs, datasets, prices or evaluators.
test("console input accepts only a campaign identifier and phase", () => {
  assert.deepEqual(
    validateInput({ campaign_id: "demo-001", phase: "baseline" }),
    { campaign_id: "demo-001", phase: "baseline" },
  );
  for (const input of [
    null,
    {},
    { campaign_id: "../private", phase: "baseline" },
    { campaign_id: "x", phase: "other" },
    { campaign_id: "x", phase: "baseline", budget: 100 },
    { campaign_id: "x", phase: "candidate", token: "secret" },
  ]) {
    assert.throws(() => validateInput(input), /Invalid campaign input/);
  }
});

// The same conservative allowance covers both phases and both sets of judge calls.
test("the packaged pilot fits inside one ten dollar campaign", () => {
  assert.equal(DATASET.length, 6);
  assert.ok(DATASET.some((item) => item.role === "reader"));
  assert.ok(DATASET.some((item) => item.role === "evaluator"));
  assert.equal(reservation("invoke"), 60);
  assert.equal(reservation("judge"), 10);
  assert.equal(
    100 + DATASET.length * 2 * (reservation("invoke") + reservation("judge")),
    940,
  );
  assert.throws(() => reservation("other"));
});

// A denial code cannot conceal a successful execution of the requested protected tool.
test("deterministic routing checks require the expected tool completion state", () => {
  const denied = DATASET.find((item) => item.id === "reader-denial");
  const capture = {
    outcome: "error",
    code: "tool_denied",
    activities: [{ kind: "tool", tool: "read_document", state: "succeeded" }],
  };
  assert.equal(deterministic(denied, capture), false);
  capture.activities[0].state = "denied";
  assert.equal(deterministic(denied, capture), true);
  const greeting = DATASET[0];
  assert.equal(
    deterministic(greeting, {
      outcome: "done",
      activities: capture.activities,
    }),
    false,
  );
});

// Evaluation spans describe the observed top-level interaction without inventing tool internals.
test("judge input contains only the captured interaction", () => {
  const capture = {
    prompt: "Question",
    text: "Actual answer",
    started: 1000,
    finished: 1200,
    traceId: "a".repeat(32),
    spanId: "b".repeat(16),
  };
  const result = spans(capture, "session-001");
  assert.equal(result.length, 1);
  assert.equal(result[0].attributes["gen_ai.task.input"], "Question");
  assert.equal(result[0].attributes["gen_ai.task.output"], "Actual answer");
  assert.equal(result[0].attributes["gen_ai.operation.name"], "invoke_agent");
  assert.equal(result[0].attributes["session.id"], "session-001");
  assert.equal(
    result[0].scope.name,
    "opentelemetry.instrumentation.agent_guard_campaign",
  );
});

// Failed invocations and judge failures stay in the denominator rather than disappearing.
test("comparison retains failures and separates deterministic observations from judge scores", () => {
  const rows = [
    {
      deterministic: true,
      outcome: "done",
      judge: { evaluationResults: [{ value: 1 }] },
    },
    {
      deterministic: false,
      outcome: "http",
      judge: { error: "judge_unavailable" },
    },
    {
      deterministic: false,
      outcome: "error",
      judge: { skipped: "invocation_failed" },
    },
  ];
  const result = summarize(rows);
  assert.equal(result.total, 3);
  assert.equal(result.deterministic_passed, 1);
  assert.equal(result.invocation_failed, 2);
  assert.equal(result.judged, 1);
  assert.equal(result.judge_failed, 1);
  assert.equal(result.mean_score, 1);
  assert.equal(summarize([]).mean_score, null);
});
