# Web foundation

The frontend is a React/TypeScript/Vite application. It loads public Cognito settings from `/runtime-config.json`, generated as an S3 object by Terraform. Builds contain no pool IDs, client IDs, credentials, or deployment environment. Cognito sessions use sessionStorage for restoration in the same tab; conversation history is stored in browser localStorage, scoped by the authenticated user ID, and remains on the device across sign-out and browser sessions. Passwords are cleared after successful authentication. Accounts are invitation-only; user creation and account recovery administration require separately approved AWS operations.

The initial interface is an explicitly labeled demonstration. It has no agent, tools, server-side conversation storage, uploads, or public registration. The prompt monitor is a simulated illustration, not evidence of validation or tool execution. Browser text rendering escapes user and assistant messages. Login supports SRP, the initial password challenge, password resets, session restoration/refresh, and local sign-out. Sign-out clears tokens in this tab and displayed messages, but saved local history remains until deleted. Existing issued ID tokens remain valid until expiry (15 minutes); this is not an immediate server-side revocation mechanism.

## API

`infra/openapi/openapi.json.tftpl` is the single API specification. The build copies it unchanged into deployment artifacts. Terraform renders its integration and authorizer values and uses the rendered hash to trigger deployment.

| Method and path | Authentication | Response |
| --- | --- | --- |
| GET `/api/v1/healthz` | Public | `{"status":"ok"}` |
| GET `/api/v1/me` | Cognito ID token, matching app client | Validated `id` and `email` claims |
| POST `/api/v1/chat/messages/stream` | Same authorizer | `text/event-stream` |

Submit JSON `{"message":"Hello"}` with 1–4,000 Unicode code points and non-whitespace content. Invalid requests receive a JSON error before stream metadata. Stream events are `delta` with `{"text":"..."}`, `done` with `{"demo":true}`, or `error` with a sanitized `{"message":"..."}`. A connection ending without `done` is interrupted. Stop cancels fetch and invalidates pending state updates. The independently replaceable async reply generator is `backend/lambdas/stream/reply.mjs`.

The streaming integration uses AWS's response-streaming invocation URI and `responseTransferMode: STREAM`. `awslambda.HttpResponseStream.from` writes the HTTP metadata and eight-byte delimiter required by API Gateway. See [AWS streaming integration requirements](https://docs.aws.amazon.com/apigateway/latest/developerguide/response-transfer-mode-lambda.html).

The OpenAPI response declares `text/event-stream` without a response model because API Gateway rejects primitive string response models during import. The Lambda still sends the SSE content type and event payloads; Terraform keeps import warnings fatal.

## Local development and deployment

Run `uv sync --locked` in `backend/lambdas/api/` and `npm ci` in `frontend/` and `backend/lambdas/stream/`. From the repository root, `bash .github/ci/build.sh` builds ARM64 Python wheels, deterministic Lambda ZIPs, the frontend, and the single OpenAPI template into ignored `artifacts/`. Python 3.14, Node 22, and uv are required. Use `npm run dev` in `frontend/` with a locally provided public runtime config to connect to an approved environment.

Terraform 1.13.5 manages separate dev/prod states, defaulting to Paris (`eu-west-3`). CloudFront serves encrypted private S3 objects through OAC and forwards `/api/*` requests, including Authorization, to the regional API with caching and compression disabled. Only navigation requests on the frontend behavior are rewritten; API errors and missing assets retain their real statuses. Public runtime config and index content are not cached. Existing state storage and GitHub OIDC roles must be provisioned separately.

API Gateway has one CloudWatch role per account and region. The dev state owns that account setting, and its policy accepts both environments' access log groups. Provision dev before prod in a shared account; do not use this root alongside another owner of that account setting. Cognito deletion protection intentionally prevents accidental removal.

Each branch push starts **Deploy dev**; `main` also starts **Deploy prod**. Both call the shared Terraform workflow, build the exact SHA, and wait for **Review deployments** before applying the saved plan in the same run. The encrypted deployment artifact contains the plan and exact build files; apply verifies the checksum and backend and restores those files without rebuilding. Configure the environment reviewers and encryption secrets described in [CI and deployment](CI.md) before rollout.

## Observability and verification after deployment

Gateway access logs contain request ID, status, latency, and X-Ray trace ID only. Execution body logging is disabled. Powertools captures neither responses nor errors, and application logs omit request events, identities, tokens, credentials, and conversation content. Lambdas use active X-Ray; streaming logs include only request ID, service name, and duration. CloudWatch alarms cover gateway 4XX/5XX errors, a dedicated access-log metric for HTTP 429 throttles, and each Lambda's errors/throttles. Alarms have no notification destination in this foundation.

The application logging role has the seven actions in AWS's [AmazonAPIGatewayPushToCloudWatchLogs](https://docs.aws.amazon.com/aws-managed-policy/latest/reference/AmazonAPIGatewayPushToCloudWatchLogs.html), scoped to application log groups and `/aws/apigateway/welcome`; only `DescribeLogGroups` requires `*`. API Gateway assumes this service role independently of the runner role. CloudTrail confirmed that account setup was denied when creating `/aws/apigateway/welcome`, even though the runner had administrator access. Both the bare setup-group ARN and its stream ARN pattern are allowed, as are bare and stream ARNs under `/aws/apigateway/agent-guard-*`. The existing logging role and inline policy are updated in place through Terraform.

After an approved deployment, verify direct S3 access is denied, unauthenticated `/me` and streaming calls fail, temporary-password and reset flows work, authorized streaming arrives incrementally through CloudFront, cancellation works, unknown API paths do not return the SPA, and gateway/Lambda X-Ray traces correlate. These require a deployed environment and administrator-created user.
