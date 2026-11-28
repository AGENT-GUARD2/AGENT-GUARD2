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
  infra:{result:"skipped"},infra_scan:{result:"skipped"},workflow:{result:"success"}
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

export GITHUB_REF=refs/heads/main GH_TOKEN=fixture-token GITHUB_API_URL=https://api.github.com
cat > bin/curl <<'MOCK'
#!/usr/bin/env bash
set -eu
[[ $1 == --fail && $2 == --silent && $3 == --show-error ]]
[[ $4 == -H && $5 == 'Authorization: Bearer fixture-token' ]]
[[ $6 == -H && $7 == 'Accept: application/vnd.github+json' ]]
[[ $8 == https://api.github.com/repos/owner/repo/environments/dev || $8 == https://api.github.com/repos/owner/repo/environments/prod ]]
[[ ${fixture_http_failure:-false} != true ]] || exit 22
printf '%s\n' "${fixture_protection:?}"
MOCK
chmod +x bin/curl
export fixture_protection='{"can_admins_bypass":false,"protection_rules":[{"type":"required_reviewers","reviewers":[{"type":"User"}]}]}'
deploy() { bash "$helpers/deployment.sh" "$@"; }
reject() {
  if deploy "$@" >/dev/null 2>&1; then
    echo "Unexpectedly accepted deployment: $*" >&2
    exit 1
  fi
}
for GITHUB_REF in refs/heads/topic/nested/example refs/heads/develop refs/heads/main; do
  deploy protection dev
  if [[ "$GITHUB_REF" != refs/heads/main ]]; then
    reject protection prod
  fi
done
deploy protection prod
reject protection invalid
fixture_protection='{"protection_rules":[]}' reject protection dev
fixture_protection='{"can_admins_bypass":false,"protection_rules":[{"type":"required_reviewers","reviewers":[]}]}' reject protection dev
fixture_protection='{"can_admins_bypass":true,"protection_rules":[{"type":"required_reviewers","reviewers":[{}]}]}' reject protection dev
fixture_protection='not-json' reject protection dev
fixture_http_failure=true reject protection dev
GH_TOKEN='' reject protection dev
reject operation destroy

# Streaming manifests select the Node checks and scan without selecting Python.
touch backend/streaming/package-lock.json
git add .
git commit -qm streaming
bash "$helpers/checks.sh" changes HEAD^ HEAD |
  jq -e '.streaming and .streaming_scan and (.backend or .backend_scan | not)' >/dev/null

# Ciphertext is checked against the trusted plan-job checksum before decryption.
export TF_PLAN_PASSPHRASE=ci-fixture-only
printf 'fixture bundle' > "$scratch/plain"
deploy encrypt "$scratch/plain" "$scratch/encrypted"
deploy decrypt "$scratch/encrypted" "$scratch/restored"
cmp "$scratch/plain" "$scratch/restored"
TF_PLAN_PASSPHRASE=wrong reject decrypt "$scratch/encrypted" "$scratch/rejected"
TF_PLAN_PASSPHRASE='' reject encrypt "$scratch/plain" "$scratch/rejected"

infra_needs=$(jq '.route.outputs.changes |= (fromjson | .infra = true | tojson) | .infra.result = "success" | .infra_scan.result = "success"' <<< "$needs")
bash "$helpers/checks.sh" gate <<< "$infra_needs"
for result in failure cancelled skipped; do
  if jq --arg result "$result" '.infra_scan.result = $result' <<< "$infra_needs" | bash "$helpers/checks.sh" gate; then
    echo "Gate accepted infrastructure scan result: $result" >&2
    exit 1
  fi
done
