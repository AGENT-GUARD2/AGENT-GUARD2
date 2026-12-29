// Coordinate one immutable pilot phase without placing captured content in workflow state.
const crypto = require("node:crypto");
const {
  DATASET,
  DATASET_HASH,
  OVERHEAD_CENTS,
  validateInput,
  reservation,
  deterministic,
  spans,
  summarize,
  judgeFailure,
} = require("./campaign.js");

const key = (state, suffix) =>
  `${state.campaign_id}/${state.phase}/${suffix}.json`;
const errorCapture = (started, prompt) => ({
  outcome: "transport_error",
  text: "",
  activities: [],
  started,
  finished: Date.now(),
  prompt,
});

function createWorkflow(io) {
  async function prepare(event) {
    const state = {
      ...validateInput(event.input),
      execution_id: event.execution_id,
      index: 0,
    };
    if (typeof state.execution_id !== "string" || !state.execution_id)
      throw new Error("Missing execution identity");
    const snapshot = await io.snapshot();
    if (state.phase === "baseline") {
      await io.create(state.campaign_id, {
        dataset: DATASET_HASH,
        spent: OVERHEAD_CENTS,
        phase: "baseline",
        owner: state.execution_id,
        snapshot,
      });
    } else {
      const campaign = await io.read(state.campaign_id);
      if (
        campaign.dataset !== DATASET_HASH ||
        campaign.phase !== "baseline_complete"
      )
        throw new Error("Baseline unavailable or dataset changed");
      if (JSON.stringify(campaign.snapshot) === JSON.stringify(snapshot))
        throw new Error("Candidate must differ from baseline");
      if (
        campaign.snapshot.corpus_sha256 !== snapshot.corpus_sha256 ||
        campaign.snapshot.model !== snapshot.model
      )
        throw new Error("Corpus and shared model must match the baseline");
      await io.advance(state, "baseline_complete", "candidate", snapshot);
    }
    return state;
  }

  async function invoke(state) {
    const item = DATASET[state.index];
    if (!item) throw new Error("Invalid case index");
    const campaign = await io.owned(state);
    if (
      JSON.stringify(await io.snapshot()) !== JSON.stringify(campaign.snapshot)
    )
      throw new Error("Deployment changed during phase");
    await io.claim(state, `invoke-${state.index}`, reservation("invoke"));
    const started = Date.now();
    let capture;
    try {
      const token = await io.signIn(item.role);
      capture = {
        ...(await io.invoke(item.prompt, token)),
        prompt: item.prompt,
        started,
        finished: Date.now(),
      };
    } catch {
      capture = errorCapture(started, item.prompt);
    }
    // Detect drift after the request as well; do not present a mixed deployment as comparable.
    capture.deployment_stable =
      JSON.stringify(await io.snapshot()) === JSON.stringify(campaign.snapshot);
    capture.traceId = crypto.randomBytes(16).toString("hex");
    capture.spanId = crypto.randomBytes(8).toString("hex");
    capture.deterministic =
      capture.deployment_stable && deterministic(item, capture);
    await io.write(key(state, item.id), capture);
    return {
      ...state,
      index: state.index + 1,
      more: state.index + 1 < DATASET.length,
    };
  }

  async function judge(state) {
    const item = DATASET[state.index];
    if (!item) throw new Error("Invalid case index");
    await io.owned(state);
    const capture = await io.load(key(state, item.id));
    if (capture.outcome === "done" && capture.deployment_stable) {
      await io.claim(state, `judge-${state.index}`, reservation("judge"));
      try {
        capture.judge = await io.evaluate(
          spans(capture, `${state.campaign_id}-${state.phase}-${item.id}`),
        );
      } catch (error) {
        capture.judge = judgeFailure(error);
      }
    } else {
      capture.judge = { skipped: "invocation_failed" };
    }
    await io.write(key(state, item.id), capture);
    return {
      ...state,
      index: state.index + 1,
      more: state.index + 1 < DATASET.length,
    };
  }

  async function report(state) {
    const campaign = await io.owned(state);
    const rows = await Promise.all(
      DATASET.map((item) => io.load(key(state, item.id))),
    );
    const summary = summarize(rows);
    const report = {
      campaign_id: state.campaign_id,
      phase: state.phase,
      dataset: DATASET_HASH,
      snapshot: campaign.snapshot,
      reserved_usd: campaign.spent / 100,
      budget_usd: 10,
      summary,
    };
    if (state.phase === "candidate")
      report.baseline = (
        await io.load(`${state.campaign_id}/baseline/summary.json`)
      ).summary;
    await io.write(key(state, "summary"), report);
    await io.advance(
      state,
      state.phase,
      `${state.phase}_complete`,
      campaign.snapshot,
    );
    io.log(report);
    return {
      campaign_id: state.campaign_id,
      phase: state.phase,
      report_key: key(state, "summary"),
      reserved_usd: report.reserved_usd,
    };
  }

  return async (event) => {
    if (event.action === "prepare") return prepare(event);
    const { state } = event;
    if (
      !state ||
      !Number.isInteger(state.index) ||
      state.index < 0 ||
      !["baseline", "candidate"].includes(state.phase)
    )
      throw new Error("Invalid workflow state");
    validateInput({ campaign_id: state.campaign_id, phase: state.phase });
    if (event.action === "invoke") return invoke(state);
    if (event.action === "judge") return judge(state);
    if (event.action === "report") return report(state);
    throw new Error("Invalid workflow action");
  };
}

module.exports = { createWorkflow };
