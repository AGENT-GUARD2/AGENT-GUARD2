# Synthetic canaries

Playground only. Two CloudWatch Synthetics canaries run scripted chat flows against the deployed app. Neither has a schedule: each `start-canary` call runs once.

| Canary | Virtual users | Purpose |
| --- | --- | --- |
| `agent-guard-playground-flows` | 2 (one reader, one evaluator) | Every scenario once. Quick regression check. |
| `agent-guard-playground-load` | 100 (50 readers, 50 evaluators) | Every scenario for all users at once. Passes at 95% success or more. |

## Run

```bash
aws synthetics start-canary --name agent-guard-playground-flows --region eu-west-3
aws synthetics get-canary-runs --name agent-guard-playground-flows --region eu-west-3 --query 'CanaryRuns[0].Status'
```

Each run sends real model requests. A 100-user run plans about 700 prompts; `MAX_TOTAL_PROMPTS` stops a run that would exceed its budget before any request is sent.

## How it works

- Code: `infra/canary/src`, packaged by `scripts/build.py` as `artifacts/canary.zip`. Tests: `node --test infra/canary/tests/*.test.js`.
- Accounts: 100 Terraform-generated Cognito users (`canary-<role>-<nnn>@example.invalid`). Credentials sit in encrypted SSM parameters under `/agent-guard-playground/canary/`. Roles alternate by number, so the first N accounts always mix readers and evaluators.
- Sign-in: SRP (the only flow the web client allows). All users sign in first, in batches of 20, then every flow starts together.
- Scenarios: `infra/canary/src/scenarios.json`. Single and multi-prompt flows, tool use per role, and bad input (empty, oversized, invalid token, prompt injection, denied tools). Assertions check outcomes (HTTP status, `done`, or `error:<code>`), not model wording.
- Cleanup: each conversation is deleted at the end of its scenario. Long-term memory extracted from the synthetic prompts is not reset by the canary.
- Metrics: namespace `AgentGuard/Canary` (per-scenario runs, failures, p50/p95 duration, first-byte p95; overall users, runs, failures, success percent), plus the standard `CloudWatchSynthetics` metrics.

## Alarms during a load run

- `agent-guard-playground-4XXError` fires on every 100-user run, because the bad-input scenarios return 400, 401 and 403 on purpose.
- `agent-guard-playground-config-failure` is the automatic AppConfig rollback trigger. Prompt-read failures under load fire it. Do not run the load canary while a deployment is applying.

## Network and firewall

The canaries run in their own VPC and leave through one NAT gateway. The WAF `rate-limit` rule skips that single address (`aws_wafv2_ip_set.canary`), so 100 users do not trip the 2,000 requests per five minutes per-IP limit. Managed rule groups still inspect canary requests, which is why the oversized-message scenario accepts a WAF 403 as well as an API 400. VPC flow logs of the canary network are kept for a year.

## Limits

In playground the API Lambda reserves 150 concurrent executions and the mock tool target 25, so 100 users are not throttled by Lambda (dev and prod keep 25 and 5). The first 100-user run at 25 failed 336 of 550 scenario runs with HTTP 429.

Every new Runtime session is a fresh microVM that reads the three managed prompts, and Bedrock `GetPrompt` is fixed at 10 requests per second per account (not adjustable). The API used to open a new session for every request, which capped the whole account at about 3 chat requests per second: the second 100-user run made 2,910 `GetPrompt` calls in 90 seconds, 1,975 were throttled, and 200 of 550 scenario runs failed with `configuration_unavailable`. The API now reuses one session per user and conversation (a SHA-256 of the Cognito subject and conversation ID), so prompts are read once per conversation. The prompt client keeps 3 backed-off attempts for short bursts; more retries only add load under sustained throttling.

The load canary starts its 100 users evenly over 120 seconds (`RAMP_SECONDS`), because each scenario opens a new conversation and so a new session. A full run still needs about 900 `GetPrompt` calls, so the ramp keeps the average under the 10 per second limit.

Conversation deletes retry 429 and 5xx responses up to four times, so throttling does not leave canary conversations behind.

A run lasts at most 14 minutes. Cognito sign-in rates, Bedrock and AgentCore quotas are the likely ceilings for the load canary; throttling shows up as failed scenarios.
