#!/usr/bin/env bash
set -euo pipefail
umask 077

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp bootstrap/main.tf bootstrap/.terraform.lock.hcl "$work/"
cd "$work"
account=$(aws sts get-caller-identity --query Account --output text)
suffix=$(printf '%s' "$account" | sha256sum | cut -c1-16)
export TF_VAR_bucket="agent-guard2-tfstate-$suffix"
state_key=bootstrap/terraform.tfstate

configure_backend() {
  cat > backend.tf <<BACKEND
terraform {
  backend "s3" {
    bucket       = "$TF_VAR_bucket"
    key          = "$state_key"
    region       = "eu-west-3"
    use_lockfile = true
  }
}
BACKEND
}

existing=$(aws s3api list-buckets --query "Buckets[?Name=='$TF_VAR_bucket'].Name" --output text)
if [[ -n "$existing" ]]; then
  aws s3api head-object --bucket "$TF_VAR_bucket" --key "$state_key" \
    --expected-bucket-owner "$account" >/dev/null 2>&1 ||
    { echo "::error::Bucket exists but its bootstrap state is unavailable. Inspect it before recovery."; exit 1; }
  configure_backend
fi
terraform init -input=false -lockfile=readonly >init.log 2>&1 ||
  { echo "::error::Bootstrap initialization failed."; exit 1; }
terraform plan -input=false -lock=false -out=plan >plan.log 2>&1 ||
  { echo "::error::Bootstrap plan failed."; exit 1; }
terraform show -json plan >plan.json
jq -e 'all(.resource_changes[]?; .change.actions == ["create"] or .change.actions == ["no-op"])' plan.json >/dev/null ||
  { echo "::error::Bootstrap only creates missing bucket resources. Review drift separately."; exit 1; }
if ! jq -e 'any(.resource_changes[]?; .change.actions == ["create"])' plan.json >/dev/null; then
  echo 'The dedicated state bucket is already configured.' >> "$GITHUB_STEP_SUMMARY"
  exit 0
fi
digest=$(jq -cS --arg commit "$GITHUB_SHA" '{commit:$commit, terraform_version, variables, resource_changes}' plan.json |
  sha256sum | cut -d ' ' -f 1)
{
  echo '### Agent Guard state bucket in eu-west-3'
  jq -r -f "$GITHUB_WORKSPACE/.github/ci/plan-table.jq" plan.json
  printf '\nApproval digest **%s**\n' "$digest"
} >> "$GITHUB_STEP_SUMMARY"
[[ -n "$APPROVED_PLAN" ]] || exit 0
[[ "$digest" == "$APPROVED_PLAN" ]] || { echo "::error::Reviewed plan does not match."; exit 1; }

apply_status=0
terraform apply -input=false -lock-timeout=60s plan >apply.log 2>&1 || apply_status=$?
if [[ -z "$existing" && -s terraform.tfstate ]]; then
  configure_backend
  terraform init -input=false -migrate-state -force-copy -lockfile=readonly >migration.log 2>&1 ||
    { echo "::error::State migration failed. Inspect the bucket and recover its bootstrap state before retrying."; exit 1; }
fi
exit "$apply_status"
