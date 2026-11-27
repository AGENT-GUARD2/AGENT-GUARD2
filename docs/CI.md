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

PR jobs use the repository's `agentguard-isolated` runner pool. The runner image needs Git, Bash, jq, and a working Docker daemon. The Terraform workflow uses GitHub-hosted Ubuntu runners so their AWS credentials are isolated from machines that execute PR code.

| Directory | Required layout | Local checks |
| --- | --- | --- |
| `frontend/` | Node 22, `package.json`, `package-lock.json`, and npm scripts for `lint` and `typecheck`. Include Vitest in the lockfile. | `npm ci`, `npm run lint`, `npm exec --no -- vitest run`, `npm run typecheck` |
| `backend/` | Python 3.11, uv `pyproject.toml` and `uv.lock`, application code under `src/`, tests under `tests/`, and Bandit, Ruff, pytest and pytest-cov in the dev dependencies. | `uv sync --locked`, `uv run --locked bandit -r src`, `uv run --locked ruff check .`, `uv run --locked ruff format --check .`, `uv run --locked pytest --cov=src --cov-fail-under=85` |
| `infra/` | Terraform 1.12.2 root, committed `.terraform.lock.hcl`, S3 backend with locking configured, and `environments/dev.tfvars` and `environments/prod.tfvars` with non-secret values. | `terraform fmt -check -recursive`, `terraform init -backend=false -input=false -lockfile=readonly`, `terraform validate`. From the repo root, run `docker run --rm -v "$PWD/infra:/infra:ro" bridgecrew/checkov:3.2.524 -d /infra --framework terraform --quiet`. |

Run component commands in their directory. From the repo root, use `RUNNER_TEMP="${TMPDIR:-/tmp}" bash .github/ci/trivy.sh frontend` or substitute `backend`. A component Dockerfile uses its component directory as the build context. For CI changes, run `actionlint` 1.7.7 and `bash .github/ci/self-check.sh`. Gitleaks scans every PR, including secrets removed in later commits. To reproduce it locally on the PR merge commit, use the CI command with the same base and merge SHAs.

Once GitHub supports branch protection for this private repository, get approval to enable the ruleset for `main` and `develop`. Require a PR and the `CI gate` status from GitHub Actions. Block force pushes and deletion and leave the bypass list empty. Bootstrap the workflows via the branch promotion PR before requiring a check that GitHub has yet to see.

## Bootstrap the project state bucket

The **Bootstrap Terraform state bucket** workflow creates the dedicated Agent Guard bucket in `eu-west-3`. It derives the name from `agent-guard2-tfstate-` and the first 16 hexadecimal digits of the SHA-256 hash of the AWS account ID. The bucket has versioning, default SSE-KMS encryption, public access blocks, and a TLS-only policy. S3 sends bucket events to EventBridge and aborts incomplete multipart uploads after seven days. The lifecycle rule preserves completed state versions.

Configure the repository variable `TF_BOOTSTRAP_ROLE_ARN` with an authorized GitHub OIDC role restricted to this repository’s `refs/heads/main` and the STS audience. The workflow needs permission to list buckets, manage the dedicated bucket and its settings, and read and write its bootstrap state and lock. Application roles should be restricted to their own environment’s state and lock.

Dispatch from `main` with the approval field empty to generate a read-only plan. Review the resource table, source commit, and approval digest. To authorize creation and state migration, dispatch again from the same commit with that digest. The runner rebuilds the plan and checks the digest before applying. The first apply uses temporary runner storage and migrates the bucket’s own state to `bootstrap/terraform.tfstate` in the new bucket. Later runs read that state. If creation is interrupted before migration, inspect the bucket’s project tags and settings and recover the existing resources through reviewed Terraform imports on the runner before retrying.

Use this bucket as `TF_STATE_BUCKET` for the project’s Terraform environments. The existing deployment workflow uses separate `dev/` and `prod/` state keys.

## Manual Terraform deployment

Each branch push creates a Terraform run for the pushed tip. Its summary lists the manual plan commands for that commit. A push with an open PR also triggers the separate PR checks.

| Source branch of the push | Available environments |
| --- | --- |
| `main` | `dev`, `prod` |
| Any other branch | `dev` |

To plan, use the command in the push summary, or select **Actions → Terraform → Run workflow**, choose workflow branch `main`, operation **plan**, the environment, and the push run ID. The manual workflow reads the source branch and SHA from GitHub and validates eligibility before entering a deployment environment. The selected commit stays pinned if the branch advances. Production additionally requires that commit to remain in the history of `main`.

Review the plan summary, then manually dispatch **apply** from `main` with the same environment and the successful plan run ID. Apply verifies the push, environment, backend and encrypted plan before using the saved plan. Plans expire after one day. Generate a fresh plan for artifacts created under the earlier PR-based workflow.

Configure the GitHub environments `dev-plan`, `prod-plan`, `dev`, and `prod` to allow deployments only from `main`. Set `AWS_ROLE_ARN`, `AWS_REGION`, and `TF_STATE_BUCKET` in each. Plan and apply for the same environment must target the same state location. The key is `dev/terraform.tfstate` or `prod/terraform.tfstate`. Restrict each AWS OIDC role to its repository and GitHub environment. Plan roles can read state and managed resources. Apply roles can update only their environment, including its state and lock. Use a different age key pair per environment, with `PLAN_AGE_RECIPIENT` in the plan environment variables and `PLAN_AGE_IDENTITY` in the corresponding apply environment secrets.

As components land, use Terraform content hashes and provider resources for files already present on the runner. Build compiled assets from the selected SHA before planning, and extend the encrypted plan artifact to include the exact local files needed on apply, with verified hashes. Add a separate manual artifact preparation workflow only when the runtime requires remote artifacts. Publish images to a Terraform-managed ECR repository by digest or file bundles to a Terraform-managed private, versioned S3 bucket by object version and checksum. Pass that immutable reference into the deployment plan. Provision storage first through an approved Terraform plan and apply.
