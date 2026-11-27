#!/usr/bin/env bash
set -euo pipefail

helpers=$(cd "$(dirname "$0")" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
cd "$scratch"
git init -q
git config user.name CI
git config user.email ci@example.invalid
mkdir -p frontend/docs backend/streaming docs
touch frontend/app backend/app
git add .
git commit -qm base
base=$(git rev-parse HEAD)

touch docs/readme frontend/README.md frontend/docs/guide.md backend/CHANGELOG.md
git add .
git commit -qm docs
bash "$helpers/checks.sh" changes "$base" HEAD |
  jq -e '([.[]] | any) | not' >/dev/null

git mv frontend/app backend/frontend
git commit -qm move
bash "$helpers/checks.sh" changes "$base" HEAD |
  jq -e '.frontend and .backend and (.infra or .workflow | not)' >/dev/null

mkdir -p .github/ci
touch .github/ci/plan-table.jq
git add .
git commit -qm workflow
changes=$(bash "$helpers/checks.sh" changes HEAD^ HEAD)
jq -e '[to_entries[] | select(.value) | .key] == ["workflow"]' <<< "$changes" >/dev/null

needs=$(jq -cn --arg changes "$changes" '{
  route:{result:"success",outputs:{$changes}}, secrets:{result:"success"},
  frontend:{result:"skipped"},backend:{result:"skipped"},
  frontend_scan:{result:"skipped"},backend_scan:{result:"skipped"},
  streaming:{result:"skipped"},streaming_scan:{result:"skipped"},
  infra:{result:"skipped"},workflow:{result:"success"}
}')
bash "$helpers/checks.sh" gate <<< "$needs"
for result in failure cancelled skipped; do
  if jq --arg result "$result" '.workflow.result = $result' <<< "$needs" |
    bash "$helpers/checks.sh" gate; then
    echo "Gate accepted workflow result: $result" >&2
    exit 1
  fi
done

touch .github/ci/trivy.sh
git add .
git commit -qm scanner
bash "$helpers/checks.sh" changes HEAD^ HEAD |
  jq -e '.workflow and .frontend_scan and .backend_scan and (.frontend or .backend or .infra | not)' >/dev/null
touch backend/uv.lock
git add .
git commit -qm lock
bash "$helpers/checks.sh" changes HEAD^ HEAD |
  jq -e '.backend and .backend_scan and (.frontend or .frontend_scan or .workflow or .infra | not)' >/dev/null
touch frontend/Dockerfile
git add .
git commit -qm image
bash "$helpers/checks.sh" changes HEAD^ HEAD |
  jq -e '.frontend_scan and (.frontend or .backend or .backend_scan or .workflow or .infra | not)' >/dev/null

table=$(jq -n '{
  resource_changes: ([
    ["create"], ["create"], ["update"], ["delete"],
    ["create","delete"], ["delete","create"], ["no-op"]
  ] | map({mode:"managed", type:"aws_example",address:"private",change:{actions: .,after:"private"}}))
}' | jq -r -f "$helpers/plan-table.jq")
[[ "$table" == *'Create | 2 |'* && "$table" == *'Update | 1 |'* &&
   "$table" == *'Delete | 1 |'* && "$table" == *'Replace (delete first) | 1 |'* &&
   "$table" == *'Replace (create first) | 1 |'* && "$table" != *private* ]]
[[ $(jq -nr -f "$helpers/plan-table.jq") == "No managed resource changes." ]]

mkdir bin
export PATH="$scratch/bin:$PATH" GITHUB_REPOSITORY=owner/repo

export fixture_sha=1111111111111111111111111111111111111111
export fixture_branch=main fixture_event=push fixture_ancestry=identical
export fixture_environment=prod
export APPROVAL_SHA=$fixture_sha APPROVAL_BRANCH=$fixture_branch
cat > bin/gh <<'MOCK'
#!/usr/bin/env bash
set -eu
if [[ $1 == run && $2 == download && $3 == 200 && $7 == "terraform-${fixture_operation:-plan}-$fixture_environment-1" ]]; then
  mkdir -p "${9}"
  echo bundle > "${9}/bundle.tar"
  hash=$(sha256sum "${9}/bundle.tar" | cut -d ' ' -f 1)
  jq -n --arg sha "$fixture_sha" --arg hash "$hash" --arg env "$fixture_environment" \
    --arg branch "$fixture_branch" --arg operation "${fixture_operation:-plan}" --arg run "${fixture_manifest_run:-200}" \
    '{$sha,branch:$branch,operation:$operation,environment:$env,push_run:$run,checksum:$hash,backend:$hash}' > "${9}/manifest.json"
  if [[ ${fixture_corrupt:-false} == true ]]; then echo altered >> "${9}/bundle.tar"; fi
  exit
fi
case "$4" in
  */actions/workflows/terraform.yml) echo '{"id":2}' ;;
  */actions/runs/200)
    jq -n --arg branch "$fixture_branch" --arg event "$fixture_event" --arg sha "$fixture_sha" \
      --arg repo "${fixture_repo:-owner/repo}" --arg conclusion "${fixture_conclusion:-success}" \
      --argjson workflow "${fixture_workflow:-2}" \
      '{workflow_id:$workflow,$event,$conclusion,head_repository:{full_name:$repo},
        head_branch:$branch,head_sha:$sha,run_attempt:1}' ;;
  */git/ref/heads/main) jq -n --arg sha "$fixture_sha" '{object:{$sha}}' ;;
  */compare/*) jq -n --arg status "$fixture_ancestry" '{$status}' ;;
  *) exit 1 ;;
esac
MOCK
chmod +x bin/gh
deploy() { bash "$helpers/deployment.sh" "$@"; }
reject() {
  if deploy "$@" >/dev/null 2>&1; then
    echo "Unexpectedly accepted deployment: $*" >&2
    exit 1
  fi
}
for fixture_branch in topic/nested/example develop main; do
  APPROVAL_BRANCH=$fixture_branch fixture_environment=dev \
    deploy plan 200 dev "$scratch/download" apply | grep -qx "sha=$fixture_sha"
  if [[ "$fixture_branch" != main ]]; then
    APPROVAL_BRANCH=$fixture_branch reject plan 200 prod "$scratch/download" apply
  fi
done
deploy plan 200 prod "$scratch/download" apply | grep -qx "sha=$fixture_sha"
reject plan 200 dev "$scratch/download" apply
APPROVAL_BRANCH=feature/other reject plan 200 prod "$scratch/download" apply
APPROVAL_SHA=2222222222222222222222222222222222222222 reject plan 200 prod "$scratch/download" apply
fixture_ancestry=diverged reject plan 200 prod "$scratch/download" apply
fixture_event=pull_request reject plan 200 prod "$scratch/download" apply
fixture_event=workflow_run reject plan 200 prod "$scratch/download" apply
fixture_event=workflow_dispatch reject plan 200 prod "$scratch/download" apply
fixture_repo=other/repo reject plan 200 prod "$scratch/download" apply
fixture_workflow=99 reject plan 200 prod "$scratch/download" apply
fixture_conclusion=failure reject plan 200 prod "$scratch/download" apply
fixture_manifest_run=100 reject plan 200 prod "$scratch/download" apply
fixture_corrupt=true reject plan 200 prod "$scratch/download" apply
reject plan invalid prod "$scratch/download" apply
reject plan 200 invalid "$scratch/download" apply

reject operation plan
reject operation plan-destroy
ENABLE_DESTROY='' reject operation destroy
ENABLE_DESTROY=false reject operation destroy
ENABLE_DESTROY=true deploy operation destroy
reject plan 200 prod "$scratch/download" destroy
fixture_operation=plan-destroy reject plan 200 prod "$scratch/download" apply
fixture_operation=plan-destroy deploy plan 200 prod "$scratch/download" destroy | grep -qx "sha=$fixture_sha"
fixture_operation=plan-destroy fixture_branch=feature/example APPROVAL_BRANCH=feature/example \
  reject plan 200 prod "$scratch/download" destroy

# Streaming manifests select the Node checks and scan without selecting Python.
touch backend/streaming/package-lock.json
git add .
git commit -qm streaming
bash "$helpers/checks.sh" changes HEAD^ HEAD |
  jq -e '.streaming and .streaming_scan and (.backend or .backend_scan | not)' >/dev/null

mkdir dependency-bin
cat > dependency-bin/id <<'MOCK'
#!/bin/bash
printf '%s\n' "$fixture_uid"
MOCK
cat > dependency-bin/apt-get <<'MOCK'
#!/bin/bash
printf 'apt-get %s\n' "$*" >> "$fixture_log"
if [[ "$1" == "${fixture_fail_command:-install}" ]]; then exit "${fixture_exit:-0}"; fi
MOCK
cat > dependency-bin/sudo <<'MOCK'
#!/bin/bash
echo sudo >> "$fixture_log"
exec "$@"
MOCK
chmod +x dependency-bin/*
export fixture_log="$scratch/install.log"
for fixture_uid in 0 1000; do
  export fixture_uid
  : > "$fixture_log"
  PATH="$scratch/dependency-bin" /bin/bash "$helpers/terraform-dependencies.sh"
  [[ $(grep -c '^apt-get ' "$fixture_log") == 2 ]]
  grep -qx 'apt-get install -y --no-install-recommends unzip' "$fixture_log"
  if [[ "$fixture_uid" == 0 ]]; then
    ! grep -qx sudo "$fixture_log"
  else
    [[ $(grep -c '^sudo$' "$fixture_log") == 2 ]]
  fi
done
for fixture_fail_command in update install; do
  if PATH="$scratch/dependency-bin" fixture_fail_command=$fixture_fail_command fixture_exit=42 \
    /bin/bash "$helpers/terraform-dependencies.sh"; then
    echo 'Dependency setup ignored an installation failure' >&2
    exit 1
  fi
done
cp dependency-bin/id dependency-bin/unzip
: > "$fixture_log"
PATH="$scratch/dependency-bin" /bin/bash "$helpers/terraform-dependencies.sh"
[[ ! -s "$fixture_log" ]]
