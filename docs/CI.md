# CI and deployment

Use `feature/*` branches for work. Open a PR into `develop` for integration, then promote `develop` to `main` through a PR. Pushing to any branch starts the Terraform deployment workflow. Every branch can deploy to dev, and `main` can also deploy to production.

## Pull request workflow

```mermaid
flowchart TD
    Feature["feature/* → develop PR"] --> CI["Pull request CI · custom runners"]
    Promote["develop → main PR"] --> CI
    CI --> Route["Validate branch routing and detect changed paths"]
    CI --> Secrets["Gitleaks · every PR"]
    Route -->|frontend changes| Frontend["Frontend · Trivy, lint, Vitest, type-check"]
    Route -->|backend changes| Backend["Backend · Trivy, Bandit, Ruff, pytest, 85% coverage"]
    Route -->|infra changes| Infra["Terraform · format, validate, Checkov"]
    Route -->|shared CI changes| Workflow["Workflow lint and self-checks"]
    Route --> Gate{"CI gate"}
    Secrets --> Gate
    Frontend --> Gate
    Backend --> Gate
    Infra --> Gate
    Workflow --> Gate
    Gate -->|Applicable checks pass| Green["CI requirement satisfied"]
    Gate -->|Any required check fails| Failure["Merge blocked when branch protection is active"]
```

Opening, reopening, updating or retargeting a PR checks its changed paths. A title or body edit skips the runner jobs and leaves the existing CI gate in place. Gitleaks and the gate cover documentation changes too.

Component changes select their own suite. Component README.md and CHANGELOG.md files at the component root and Markdown guides under its docs directory skip component tests. Dockerfile and .dockerignore edits select the affected image scan. Trivy runs for the affected dependency manifests and lockfiles, or for changes anywhere in a component with a Dockerfile because those files are in its build context. Editing the Trivy helper selects scanners for existing components. Workflow and CI helper changes select workflow validation.

## Component contracts and local checks

Terraform workflow jobs and PR infrastructure checks use the repository's `terraform-arm64` runner pool. Other PR checks use `agentguard-isolated`. The runner image needs Git, Bash, jq, GitHub CLI (`gh`), Python 3, and a working Docker daemon. Terraform setup downloads the pinned release, verifies its SHA-256 checksum, and extracts it with Python into `RUNNER_TEMP`; it does not require `sudo`, `apt-get`, or `unzip`. Terraform jobs assume their environment's AWS role through GitHub OIDC.

| Directory | Required layout | Local checks |
| --- | --- | --- |
| `frontend/` | Node 22, `package.json`, `package-lock.json`, and npm scripts for `lint` and `typecheck`. Include Vitest in the lockfile. | `npm ci`, `npm run lint`, `npm exec --no -- vitest run`, `npm run typecheck` |
| `backend/` | Python 3.11, uv `pyproject.toml` and `uv.lock`, application code under `src/`, tests under `tests/`, and Bandit, Ruff, pytest and pytest-cov in the dev dependencies. | `uv sync --locked`, `uv run --locked bandit -r src`, `uv run --locked ruff check .`, `uv run --locked ruff format --check .`, `uv run --locked pytest --cov=src --cov-fail-under=85` |
| `infra/` | Terraform 1.12.2 root, committed `.terraform.lock.hcl`, S3 backend with locking configured, and `environments/dev.tfvars` and `environments/prod.tfvars` with non-secret values. | `terraform fmt -check -recursive`, `terraform init -backend=false -input=false -lockfile=readonly`, `terraform validate`. From the repo root, run `docker run --rm -v "$PWD/infra:/infra:ro" bridgecrew/checkov:3.2.524 -d /infra --framework terraform --quiet`. |

Run component commands in their directory. From the repo root, use `RUNNER_TEMP="${TMPDIR:-/tmp}" bash .github/ci/trivy.sh frontend` or substitute `backend`. A component Dockerfile uses its component directory as the build context. For CI changes, run `actionlint` 1.7.7 and `bash .github/ci/self-check.sh`. Gitleaks scans every PR, including secrets removed in later commits. To reproduce it locally on the PR merge commit, use the CI command with the same base and merge SHAs.

When updating Terraform providers, run `terraform -chdir=infra providers lock -platform=linux_arm64 -platform=darwin_arm64` and include the lock file changes. This records package hashes for the Linux ARM64 CI runners and Apple Silicon development machines so `init -lockfile=readonly` and subsequent commands can verify the installed providers.

Once GitHub supports branch protection for this private repository, get approval to enable the ruleset for `main` and `develop`. Require a PR and the `CI gate` status from GitHub Actions. Block force pushes and deletion and leave the bypass list empty. Introduce the workflows via the branch promotion PR before requiring a check that GitHub has yet to see.

## Automatic Terraform plans and manual apply

Every branch push starts **Terraform** directly from the pushed branch, using that branch’s workflow definition and exact commit. All branches generate a dev plan; `main` also generates a production plan. Runs appear under their triggering branch in Actions. An open PR continues to run its separate CI checks. The former source-push/workflow-run handoff is removed.

Terraform init, plan, and apply stream their output directly to the Actions step logs, including failures. Terraform show errors are logged too; its JSON output feeds the resource summary. Temporary plan files are cleaned up after the step without deleting diagnostic logs.

Review the resource table in the plan summary. To approve the saved plan, run the command in that summary or dispatch **Terraform** from the same branch with operation `apply`, the target environment, and the **Terraform plan run ID**. The dispatch must use the same commit as the plan; if the branch has moved, generate and review a fresh plan. Each environment has its own deployment artifact, which expires after one day. Production approvals require `main` and verify its history. To refresh expired plans, rerun all jobs in the automatic planning run. Plans from the former `workflow_run` handoff must be regenerated. Manual dispatch requires the workflow to be registered on the default branch, but `--ref` selects the branch version to execute; see [GitHub’s manual workflow guidance](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/manually-run-a-workflow).

### Optional destroy

Setting the GitHub Actions repository variable `ENABLE_TERRAFORM_DESTROY` to `true` adds an automatic destroy plan for each eligible environment. Review its deletion table and manually dispatch `destroy` to apply it. Clearing the variable blocks subsequent destroy approvals. Ordinary apply accepts only the regular plan.

Configure `dev-plan` and `dev` to allow the repository branches trusted to plan and deploy to dev. Keep `prod-plan` and `prod` restricted to `main`. Preserve required reviewers on apply environments. Environment branch policies that allow only `main` will block feature-branch runs even with the corrected workflow. These remote settings require separate explicit approval to change. Set `AWS_ROLE_ARN`, `AWS_REGION`, and `TF_STATE_BUCKET` in each. Use an existing S3 state bucket. Plan and apply for the same environment must target the same state location. The key is `dev/terraform.tfstate` or `prod/terraform.tfstate`. Restrict each AWS OIDC role to its repository and GitHub environment. Plan roles can read state and managed resources. Apply roles can update only their environment, including its state and lock.

As components land, use Terraform content hashes and provider resources for files already present on the runner. Build compiled assets from the selected SHA before planning, and extend the plan artifact to include the exact local files needed on apply, with verified hashes. Add a separate manual artifact preparation workflow only when the runtime requires remote artifacts. Publish images to a Terraform-managed ECR repository by digest or file bundles to a Terraform-managed private, versioned S3 bucket by object version and checksum. Pass that immutable reference into the deployment plan. Provision storage first through an approved Terraform plan and apply.

## Web foundation additions

The `backend/streaming/` Node 22 package has separate required `streaming` and `streaming_scan` jobs. Run `npm ci`, `npm run lint`, and `npm test` in that directory. Frontend checks now also run the production build. Python CI checks the deployment helpers under `scripts/` alongside the application suite. The coverage gate still measures all code under `backend/src/` at 85% or higher.

Run `bash .github/ci/build.sh` from the repository root before local Terraform validation. The same helper builds the selected source SHA on the plan runner. `scripts/artifacts.py` packages the saved plan with the exact deployment inputs and SHA-256 hashes inside `bundle.tar`; apply restores and verifies those files without rebuilding. Artifacts have no additional application encryption and expire after one day. Age keys are no longer required. Generate a fresh plan after this workflow change; older encrypted artifacts cannot be applied by this workflow. See [the web foundation guide](WEB.md) for architecture and operational prerequisites.

## Dev runner permissions

The manually provisioned `agent-guard-dev-plan` role trusts this repository’s immutable OIDC subject for `dev-plan`. It can list the dedicated state bucket and read only `dev/terraform.tfstate`. Bucket-level listing is necessary so a missing initial state returns 404 instead of access denied; it grants no production object reads or state writes.

The `dev` apply environment uses a separate `agent-guard-dev-deploy` role. Its direct policies derive from the dev plan’s IAM Policy Autopilot baseline, with resource and tag restrictions retained in the identity policies. Named resources use dev prefixes, tagged resources require `Project=AGENT-GUARD` and `Environment=dev`, state writes are restricted to the dev state and lock files, and PassRole is restricted to the three dev service roles. CloudFront control creation APIs without resource/tag authorization have create-only exceptions. API Gateway account logging remains a shared regional setting managed by the dev root.

Permissions boundaries were removed at the user’s request. Service roles rely on their Terraform-managed inline policies. The deployment role can manage inline policies on the three dev service roles; this permits indirect privilege escalation through a service role, so its access must be limited to trusted maintainers and reviewed plans. Production runner roles remain separately configured and approved. Future infrastructure changes may require regenerating the deployment policy.
