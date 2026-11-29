# CI performance implementation plan

This plan describes work to reduce deployment time while preserving the reviewed Terraform plan and approval flow. Timing instrumentation and parallel builds are implemented; measure them on the runner before choosing subsequent changes.

Provider cache investigation found that ephemeral runner directories changed the cache version on every job. The workflow now uses a stable relative path; validate cold and warm runs before claiming a speedup.

## Baseline

Recent successful runs on November 28–29, 2026 showed the following durations. Confirm the baseline against current runs before implementing later stages; the workflow or runner image may have changed.

| Phase | Observed duration |
| --- | ---: |
| Complete plan job | Approximately 10–11 minutes |
| Build deployment inputs | 1:24–1:42 |
| Combined Terraform plan step | About 3 minutes |
| Python setup | 50–56 seconds per job |
| Terraform provider cache post-step | 1:36–1:38 per job |
| Combined Terraform apply step | 2:10–2:54 |

The combined plan and apply steps include initialization and other commands, so their timings do not isolate Terraform graph execution. The cache timings do not establish why the post-step took that long.

## 1. Measure individual phases

Add elapsed-time logging to `.github/ci/build.sh` for frontend installation and build, streaming installation while it remains, Python dependency export and installation, and final packaging. In `.github/workflows/terraform.yml`, measure `terraform init`, `terraform plan`, plan summarization, bundle creation and encryption, apply-side initialization, and `terraform apply` separately.

Use simple elapsed-time logging or separate workflow steps where that preserves cleanup behavior. Keep the plaintext plan in its temporary directory and retain the encrypted artifact and checksum flow. Do not log secrets, raw plan JSON, state, or decrypted artifacts.

**Acceptance:** A successful run shows the duration of each phase without exposing sensitive data.

## 2. Parallelize deployment builds

The frontend build and Python dependency preparation are independent until final packaging. Run them concurrently inside the existing plan job:

```text
Prepare artifacts directory
        ├── Frontend npm install → frontend build ──┐
        └── Python export → Python install ─────────┤
                                                    ↓
                                       Package deployment artifacts
                                                    ↓
                                             Terraform plan
```

1. Run `python3 scripts/build.py --prepare` first. It deletes and recreates `artifacts`; running it concurrently with installation could delete files being written.
2. Start frontend installation and build in one background process and Python export and ARM64 wheel installation in another.
3. Record both process IDs and explicitly wait for both. Return failure if either branch fails; `set -e` alone does not reliably handle background failures.
4. Run `python3 scripts/build.py` only after both branches succeed. Handle interruption or failure so no background process remains running after the script exits.
5. Verify the streaming lockfile and callers. The streaming package currently declares no dependencies, and `scripts/build.py` packages its source directly; remove the deployment build's streaming `npm ci` if it has no required side effects. Keep the separate streaming CI checks.

Add a focused self-check that both branches are awaited, either failure fails the script, and packaging does not run on failure. Run the real build with the required Node, Python, and `uv` versions. Compare the artifact file list and hashes against a sequential build from the same source and dependency versions, and investigate differences. Run the applicable workflow and script checks, including `.github/ci/self-check.sh` and `scripts/tests`.

**Acceptance:** The artifacts remain equivalent, failures propagate correctly, and the build phase is faster on the actual runner. The saving is bounded by the shorter parallel branch and may be reduced by CPU, disk, or network contention.

## 3. Investigate the Terraform provider cache

1. Inspect cache logs from several recent runs. Determine whether each restored an exact hit, attempted a save, or spent time compressing or transferring data.
2. Check cache key and scope, size, restore and save durations, and runner network throughput.
3. Compare the current GitHub cache with a preinstalled provider mirror or a persistent local cache only if the runner lifecycle and trust boundaries allow it. [GitHub stores self-hosted runner caches remotely](https://docs.github.com/en/actions/concepts/workflows-and-actions/dependency-caching).
4. For a persistent cache, define ownership, permissions, concurrent access, versioning, and cleanup. Do not share a writable provider cache between untrusted jobs and privileged deployment jobs.
5. Retain the committed provider lockfile and `terraform init -lockfile=readonly`. Do not cache state, plans, credentials, or Terraform backend metadata.

**Acceptance:** Repeated runs show reduced total job time, including cache save and cleanup, while retaining provider verification. Compare cold and warm runs rather than relying on a single result.

## 4. Reduce runner setup time

1. Identify how the `terraform-arm64` runner image is built and whether jobs run on ephemeral or persistent machines.
2. Add Python 3.14 and the pinned `uv` version to the image with the libraries and paths required by the workflow. Consider Node 22 after measuring its setup cost.
3. Replace setup actions only when the image reliably supplies the required version. Verify versions in the workflow, as it already does for Terraform.
4. Update runner documentation and workflow tests that assert tool setup.

**Acceptance:** Plan and apply use the expected versions, applicable checks pass, and setup time decreases. Prepare and review runner image changes first; follow the repository's AWS and infrastructure approval rules if rollout changes AWS resources.

## 5. Tune Terraform after measuring

1. Review the new initialization, plan, and apply timings and resource-level apply logs.
2. If graph execution is the bottleneck and independent resources are waiting, benchmark a modest increase from Terraform's default parallelism of 10, such as 15 or 20, against comparable plans. Watch for AWS throttling and retries. See [Terraform's dependency graph documentation](https://developer.hashicorp.com/terraform/internals/graph).
3. Inspect whether repeated deployments change resources unnecessarily, particularly Lambda package hashes, signing jobs, and frontend S3 objects. Fix any confirmed nondeterminism at its root while preserving package signing and saved-plan review.
4. Identify AWS-side waits such as CloudFront propagation, Signer jobs, and dependent Lambda updates; a faster runner cannot eliminate the time AWS needs to complete an operation.

Do not make `-refresh=false`, routine `-target`, disabled locking for apply, or removal of manual approval the default speed strategy. Continue applying the exact reviewed saved plan.

**Acceptance:** Terraform tuning has comparable before-and-after timings, no new throttling or unintended resource changes, and a reviewed plan before apply.

## 6. Validate and compare

For each optimization, collect several comparable runs and distinguish cold-cache from warm-cache results. Record runner type, CPU and memory, cache hit or miss and save time, phase durations, total job time, queue and approval waits separately, and whether comparable resources changed in the plan.

Run repository-required checks locally before any authorized commit or CI run. Remote workflow dispatches and reruns, runner changes, and Terraform applies require the approvals in `AGENTS.md`; Terraform operations that change infrastructure or state must run on GitHub Actions after manual approval.

Make a separate cache or runner-image change once the measurements identify the best opportunity.
