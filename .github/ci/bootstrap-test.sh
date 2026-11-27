#!/usr/bin/env bash
set -euo pipefail
export GITHUB_WORKSPACE="$PWD" GITHUB_SHA=example
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export GITHUB_STEP_SUMMARY="$scratch/summary" CALLS="$scratch/calls"
mkdir "$scratch/bin"
export PATH="$scratch/bin:$PATH"
cat > "$scratch/bin/aws" <<'MOCK'
#!/usr/bin/env bash
case "$1 $2" in
  'sts get-caller-identity') echo fixture ;;
  's3api list-buckets') echo "${EXISTING:-}" ;;
  's3api head-object') exit "${STATE_STATUS:-0}" ;;
  *) exit 1 ;;
esac
MOCK
cat > "$scratch/bin/terraform" <<'MOCK'
#!/usr/bin/env bash
echo "$*" >> "$CALLS"
case "$1" in
  init|plan) ;;
  show) jq -n --arg action "${ACTION:-create}" '{resource_changes:[{type:"aws_s3_bucket",mode:"managed",change:{actions:[$action]}}]}' ;;
  apply) echo '{}' > terraform.tfstate; exit "${APPLY_STATUS:-0}" ;;
  *) exit 1 ;;
esac
MOCK
chmod +x "$scratch/bin/"*
run() { APPROVED_PLAN="$1" bash .github/ci/bootstrap.sh; }
run ''
digest=$(sed -n 's/^Approval digest \*\*\([a-f0-9]*\)\*\*$/\1/p' "$GITHUB_STEP_SUMMARY")
[[ ${#digest} == 64 ]] || exit 1
if run wrong >/dev/null || grep -q '^apply' "$CALLS"; then exit 1; fi
run "$digest"
grep -q '^init .* -migrate-state ' "$CALLS"
: > "$CALLS"
if APPLY_STATUS=1 run "$digest"; then exit 1; fi
grep -q '^init .* -migrate-state ' "$CALLS"
: > "$CALLS"
if EXISTING=bucket STATE_STATUS=1 run "$digest" >/dev/null; then exit 1; fi
if ACTION=delete run "$digest" >/dev/null; then exit 1; fi
EXISTING=bucket ACTION=no-op run ''
if grep -q '^apply' "$CALLS"; then exit 1; fi
