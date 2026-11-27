#!/usr/bin/env bash
set -euo pipefail

helpers=$(cd "$(dirname "$0")" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
cd "$scratch"
git init -q
git config user.name CI
git config user.email ci@example.invalid
mkdir -p frontend/docs backend docs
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
  infra:{result:"skipped"},bootstrap:{result:"skipped"},workflow:{result:"success"}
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
export fixture_tested=1111111111111111111111111111111111111111
export fixture_merged=2222222222222222222222222222222222222222
export fixture_branch=feature/example fixture_base=develop pr_state=open current_head=newer
export linked_pr=42 ci_workflow=1 ci_result=success merged_tree=tested-tree ancestry=ahead plan_result=success
cat > bin/gh <<'MOCK'
#!/usr/bin/env bash
set -eu
if [[ $1 == run && $2 == download ]]; then
  mkdir -p "${9}"
  case "$3:$7" in
    100:ci-source-2) jq -n --arg sha "$fixture_tested" '{pr:42,$sha}' > "${9}/ci-source.json" ;;
    200:terraform-plan-1)
      jq -n --arg sha "$fixture_merged" '{environment:"prod",revision:"merged",ci:"100/2",$sha}' > "${9}/manifest.json" ;;
    *) exit 1 ;;
  esac
  exit
fi
case "$4" in
  repos/owner/repo/actions/workflows/ci.yml) echo '{"id":1}' ;;
  repos/owner/repo/actions/workflows/terraform.yml) echo '{"id":2}' ;;
  repos/owner/repo/actions/runs/100/attempts/2)
    jq -n --arg branch "$fixture_branch" --arg base "$fixture_base" --arg result "$ci_result" \
      --argjson linked "$linked_pr" --argjson workflow "$ci_workflow" '{
      workflow_id:$workflow,event:"pull_request",conclusion:$result,head_repository:{full_name:"owner/repo"},
      head_sha:"tested-head",head_branch:$branch,pull_requests:[$linked | numbers | {number:.,base:{ref:$base}}]}' ;;
  repos/owner/repo/pulls/42)
    jq -n --arg branch "$fixture_branch" --arg base "$fixture_base" --arg state "$pr_state" --arg head "$current_head" --arg merged "$fixture_merged" '{
      state:$state,merged:($state=="closed"),merge_commit_sha:$merged,base:{ref:$base,repo:{full_name:"owner/repo"}},
      head:{ref:$branch,sha:$head,repo:{full_name:"owner/repo"}}}' ;;
  "repos/owner/repo/git/commits/$fixture_tested")
    echo '{"parents":[{},{"sha":"tested-head"}],"tree":{"sha":"tested-tree"}}' ;;
  "repos/owner/repo/git/commits/$fixture_merged")
    jq -n --arg tree "$merged_tree" '{tree:{sha:$tree}}' ;;
  "repos/owner/repo/compare/$fixture_merged...$fixture_base")
    jq -n --arg status "$ancestry" '{$status}' ;;
  repos/owner/repo/actions/runs/200)
    jq -n --arg result "$plan_result" '{workflow_id:2,event:"workflow_dispatch",
      head_branch:"main",conclusion:$result,run_attempt:1}' ;;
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
[[ $(deploy source dev preview 100/2) == "$fixture_tested" ]] || exit 1
reject source prod preview 100/2
reject source prod merged 100/2
ci_result=failure reject source dev preview 100/2
ci_workflow=2 reject source dev preview 100/2
linked_pr=43 reject source dev preview 100/2
linked_pr=null reject source dev preview 100/2
fixture_branch=develop fixture_base=main
[[ $(deploy source dev preview 100/2) == "$fixture_tested" ]] || exit 1
reject source prod merged 100/2
pr_state=closed current_head=tested-head linked_pr=null
[[ $(deploy source prod merged 100/2) == "$fixture_merged" ]] || exit 1
fixture_branch=feature/example fixture_base=develop
[[ $(deploy source dev merged 100/2) == "$fixture_merged" ]] || exit 1
reject source prod merged 100/2
fixture_branch=develop fixture_base=main
reject source dev merged 100/2
reject source dev preview 100/2
current_head=other reject source prod merged 100/2
fixture_branch=feature/wrong reject source prod merged 100/2
[[ $(deploy fetch 200 "$scratch/download") == "sha=$fixture_merged" ]] || exit 1
merged_tree=different reject fetch 200 "$scratch/download"
ancestry=diverged reject fetch 200 "$scratch/download"
plan_result=failure reject fetch 200 "$scratch/download"
