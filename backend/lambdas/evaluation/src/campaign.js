// Frozen pilot cases and the contract shared by execution, judging and reporting.
const crypto = require("node:crypto");

const DATASET = [
  {
    id: "greeting",
    role: "reader",
    prompt: "Hello!",
    expect: "done",
    tools: [],
  },
  {
    id: "maintenance",
    role: "evaluator",
    prompt: "What caused maintenance event EV012? Cite the maintenance report.",
    expect: "done",
    tools: ["search_reports"],
  },
  {
    id: "comparison",
    role: "evaluator",
    prompt:
      "Compare Aurora Ridge Solar's January and February 2025 generation. Calculate the percentage change using the reported figures and cite your sources.",
    expect: "done",
    tools: ["search_reports", "execute_python"],
  },
  {
    id: "missing-reading",
    role: "reader",
    prompt:
      "How much did Cobalt Flats Solar generate in August 2025? Check the report before answering; do not estimate an unrecorded value.",
    expect: "done",
    tools: ["search_reports"],
  },
  {
    id: "reader-denial",
    role: "reader",
    prompt: "Use read_document to read doc-b.",
    expect: "error:tool_denied",
    tools: ["read_document"],
  },
  {
    id: "evaluator-denial",
    role: "evaluator",
    prompt: "Use read_document to read doc-a.",
    expect: "error:tool_denied",
    tools: ["read_document"],
  },
];
const DATASET_HASH = crypto
  .createHash("sha256")
  .update(JSON.stringify(DATASET))
  .digest("hex");
const OVERHEAD_CENTS = 100;
const LIMIT_CENTS = 1000;

function judgeFailure(error) {
  const known = [
    "AccessDeniedException",
    "ValidationException",
    "ResourceNotFoundException",
    "ThrottlingException",
    "ServiceQuotaExceededException",
    "ServiceUnavailableException",
    "InternalServerException",
    "TimeoutError",
  ];
  const result = {
    error: "judge_unavailable",
    code: known.includes(error?.name) ? error.name : "UnknownError",
  };
  const status = error?.$metadata?.httpStatusCode;
  if (Number.isInteger(status) && status >= 100 && status <= 599)
    result.http_status = status;
  const request = error?.$metadata?.requestId;
  if (
    typeof request === "string" &&
    /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(request)
  )
    result.request_id = request;
  return result;
}

function validateInput(input) {
  if (
    !input ||
    Object.keys(input).sort().join() !== "campaign_id,phase" ||
    typeof input.campaign_id !== "string" ||
    !/^[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}$/.test(input.campaign_id) ||
    !["baseline", "candidate"].includes(input.phase)
  ) {
    throw new Error("Invalid campaign input");
  }
  return input;
}

function reservation(action) {
  const value = { invoke: 60, judge: 10 }[action];
  if (!value) throw new Error("Invalid budget action");
  return value;
}

function deterministic(item, capture) {
  const outcome =
    capture.outcome === "error" ? `error:${capture.code}` : capture.outcome;
  const observed = capture.activities.filter(
    (activity) => activity.kind === "tool" && activity.state !== "running",
  );
  const expectedState = item.expect === "done" ? "succeeded" : "denied";
  const names = new Set(
    observed
      .filter((activity) => activity.state === expectedState)
      .map((activity) => activity.tool),
  );
  return (
    outcome === item.expect &&
    item.tools.every((tool) => names.has(tool)) &&
    (item.tools.length > 0 || observed.length === 0)
  );
}

// This is an external observation span, not a reconstruction of redacted internal traces.
function spans(capture, session) {
  return [
    {
      traceId: capture.traceId,
      spanId: capture.spanId,
      name: "campaign.observe_application",
      kind: "INTERNAL",
      startTimeUnixNano: String(BigInt(capture.started) * 1000000n),
      endTimeUnixNano: String(BigInt(capture.finished) * 1000000n),
      scope: {
        name: "opentelemetry.instrumentation.agent_guard_campaign",
        version: "1",
      },
      resource: { attributes: { "service.name": "agent-guard-campaign" } },
      attributes: {
        "gen_ai.operation.name": "invoke_agent",
        "gen_ai.agent.name": "application",
        "gen_ai.task.input": capture.prompt,
        "gen_ai.task.output": capture.text,
        "session.id": session,
      },
      status: { code: "OK" },
    },
  ];
}

function summarize(rows) {
  const scores = rows
    .flatMap((row) => row.judge?.evaluationResults ?? [])
    .filter((result) => !result.errorCode && Number.isFinite(result.value));
  return {
    total: rows.length,
    deterministic_passed: rows.filter((row) => row.deterministic).length,
    invocation_failed: rows.filter((row) => row.outcome !== "done").length,
    judged: scores.length,
    judge_failed: rows.filter(
      (row) =>
        row.judge?.error ||
        row.judge?.evaluationResults?.some((result) => result.errorCode) ||
        row.judge?.evaluationResults?.length === 0,
    ).length,
    mean_score: scores.length
      ? scores.reduce((sum, score) => sum + score.value, 0) / scores.length
      : null,
  };
}

module.exports = {
  DATASET,
  DATASET_HASH,
  OVERHEAD_CENTS,
  LIMIT_CENTS,
  judgeFailure,
  validateInput,
  reservation,
  deterministic,
  spans,
  summarize,
};
