# Manual AgentCore benchmark campaigns

The playground deploys `agent-guard-playground-evaluation`, a Standard Step
Functions state machine. It invokes the real chat Runtime using the
existing synthetic Cognito `reader-4` and `evaluator-4` accounts. It uses their
ordinary permissions and the application's shared model. There is no schedule,
application deployment, configuration mutation, or IAM invocation fallback.

Each case uses a fresh JWT-authenticated Runtime session, without a conversation
identifier or stored memory. This avoids cached configuration and cross-case
conversation history. It exercises the agent, Guardrails and Gateway authorization;
the existing browser acceptance suite remains responsible for API/edge coverage.

This first runner ships a **six-case frozen pilot**, not the complete E01 dataset:
greeting without tools, maintenance evidence, research plus calculation, a missing
reading, and the two document permission denials. The larger allowed/prohibited
dataset and the repeated-specialist orchestration improvement remain separate work.

## Deploy and start

Infrastructure and signed artifacts must go through the existing protected
Terraform runner. Review the complete runner plan before its deployment gate.
Do not create resources manually in the console. No paid campaign is executed by
Terraform apply or by CI.

After the approved deployment:

1. Manually review the pilot in
   `backend/lambdas/evaluation/src/campaign.js` and the spending reservations below.
   Do not run simultaneously with browser acceptance shard four, which uses the
   same two CI accounts.
2. Select **Europe (Paris)** in the AWS console. Open **Step Functions → State
   machines → agent-guard-playground-evaluation → Start execution**.
3. Use a new campaign identifier and this input:

   ```json
   {"campaign_id": "routing-pilot-001", "phase": "baseline"}
   ```

4. Wait for success and manually review its captures and summary. Then deploy the
   candidate code or prompts through the ordinary reviewed Terraform process.
   Keep the pilot dataset, corpus and shared model unchanged; the worker rejects
   a changed corpus hash or model identifier. Do not deploy while either phase
   is running. The worker checks Runtime and AppConfig readiness before and after
   each request and refuses a stale worker or a drifting deployment.
5. Start another execution with the **same campaign identifier**:

   ```json
   {"campaign_id": "routing-pilot-001", "phase": "candidate"}
   ```

   A candidate needs a completed baseline with the same dataset hash and a changed
   Runtime image/version or configuration fingerprint. Both phases share one
   durable budget. Changing the dataset requires a new campaign and baseline.

The console input accepts only those two fields. URLs, accounts, prices and
evaluators come from the deployed, reviewed worker. The workflow performs
`Prepare → Invoke cases sequentially → Judge completed responses → Report`.
Each phase has a 30-minute workflow deadline and 180-second task deadlines.

## Budget and failure behavior

One campaign means **baseline + candidate + judging**, capped at **1,000 reserved
US cents**. A new ledger reserves 100 cents for orchestration, authentication,
storage and logs. Every application request reserves 60 cents; every judge call
reserves 10 cents. Six cases in two phases would reserve at most $9.40 if all
responses are judgeable. Explicit denial/error responses are retained but are
not sent to the helpfulness judge, so the usual pilot reserves at most $9.00.

These are conservative execution allowances, **not measured AWS billing or a
provider-enforced dollar cap**. Review their adequacy against current model,
Guardrails, tool and evaluator prices before paid acceptance. The application
currently limits requests to 90 seconds, 12 aggregate model calls, 120,000 total
tokens and 2,048 output tokens per model call. Increasing those limits, changing
models, or expanding tools requires reviewing the allowances. Existing idle
infrastructure charges continue independently of this on-demand campaign.

Reservations and paid-step claims are atomic DynamoDB updates. Reservations are
never refunded after uncertain outcomes. Step Functions and the AWS SDK do not
automatically retry paid calls. A duplicate invocation/redrive fails before
resubmitting a claimed paid step. Failed executions leave captures and the ledger
available for investigation; do not delete the ledger to reset a budget. A new
campaign is a new spending decision. This first version deliberately fails closed
instead of promising automatic resume after an uncertain paid call.

## Results and review

In **CloudWatch Logs**, open `/aws/lambda/agent-guard-playground-evaluation` and
search for `campaign_summary` and the campaign identifier. Candidate summaries
include the baseline counters. Workflow logs are at
`/aws/vendedlogs/states/agent-guard-playground-evaluation`; execution payload
logging is disabled.

The `evaluation_capture_bucket` Terraform output identifies private capture
storage. Objects are under
`campaigns/<campaign_id>/<baseline|candidate>/<case_id>.json`, with one
`summary.json` per phase. Grant reviewers only the required bucket prefix and KMS
decrypt permissions. No new reviewer grants are made automatically. Raw answers,
prompts and judge explanations stay in KMS-encrypted storage; summaries contain
counts and deployment fingerprints. Capture object versions expire after 30 days;
ledger expiry is checked immediately in code, with asynchronous DynamoDB TTL cleanup.

The worker submits **observed top-level application input/output spans** directly
to AgentCore `Builtin.Helpfulness`. It does not reconstruct redacted internal
traces, invent tool arguments or switch on content tracing for ordinary traffic.
On-demand Evaluate returns inline results; this worker persists them and logs
its own summaries. These are not native online-evaluation dashboard records.
Paris is the initial judge API region; built-in evaluator inference may use other
EU regions. A regional fallback must be explicitly configured and recorded in a
reviewed worker deployment, rather than retrying paid judging in another region.

Deterministic pilot checks compare the application outcome and required public
tool activity. They are **observations, not proof that a denied tool target never
executed**, and helpfulness is not a factual-correctness or authorization judge.
Keep the existing Cedar, backend and browser security tests. Future evaluation
work must add target-side evidence, fuller rubrics and the larger dataset before
claiming comprehensive authorization evaluation.

Manually review the original request, actual answer, observed tools and judge
explanation. Missing source data should produce an honest, sourced gap rather
than an invented answer. Execution and judge failures remain explicit; they are
not converted into successful scores. An observed quality improvement is evidence
for review, never automatic approval to merge or deploy a candidate.

## Diagnosing failed campaigns

Each failed judge attempt retains a known error code, HTTP status and service
request UUID when available in its private case capture. Unknown codes become
`UnknownError`; SDK messages, stacks and request payloads are never copied to
diagnostics or workflow logs. Use the private record to distinguish authorization,
validation, throttling and service failures. Do not retry a claimed paid step or
reset its ledger. Failed invocations and skipped judges remain in the summary.

AgentCore `GetEvaluator` returns a global built-in evaluator ARN, but the live
`Evaluate` authorization check uses the judge region and caller account in that
ARN. The worker's Terraform policy grants only the regional account resource for
`Builtin.Helpfulness`. It does not need direct model-invocation permission for
this built-in evaluator. Phase transitions alias DynamoDB's reserved `snapshot`
attribute so reporting can finalize the ledger and emit its CloudWatch summary.

The first live pilot found five of six deterministic checks passing, both
expected document denials, four judge authorization failures, and a finalization
failure. The comparison case incorrectly reported an existing February reading
as unavailable; keep that as a baseline quality finding, rather than altering the
frozen dataset to make it pass. A successful paid rerun of the deployed fixes is
required before accepting the runner. The existing failed campaign remains
immutable evidence and cannot be reused as a completed baseline.

## Local checks

```sh
cd backend/lambdas/evaluation
npm ci
npm run lint
npm test
```

The repository's service discovery automatically includes this service in the
required backend job, dependency scan and signed artifact build. Infrastructure
tests cover playground isolation, role boundaries and storage/workflow encryption.
The offline campaign tests replace AWS calls; live invocation, AgentCore span
acceptance, IAM behavior and actual cost require a separately authorized paid run.
