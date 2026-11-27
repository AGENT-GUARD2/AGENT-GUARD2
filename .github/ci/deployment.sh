#!/usr/bin/env bash
set -euo pipefail

api() { gh api --method GET "repos/$GITHUB_REPOSITORY/$1"; }

plan_run() {
  local run=$1 workflow
  [[ "$run" =~ ^[1-9][0-9]*$ ]] || { echo "Invalid run ID." >&2; return 1; }
  workflow=$(api actions/workflows/terraform.yml | jq -er .id)
  api "actions/runs/$run" | jq -ce --argjson workflow "$workflow" --arg repo "$GITHUB_REPOSITORY" '
    select(.workflow_id == $workflow and .event == "push" and .conclusion == "success"
      and .head_repository.full_name == $repo and (.head_sha | test("^[0-9a-f]{40}$"))
      and (.head_branch | type == "string" and length > 0))'
}

on_main() {
  local tip
  tip=$(api git/ref/heads/main | jq -er '.object.sha | select(test("^[0-9a-f]{40}$"))')
  api "compare/$1...$tip" | jq -e '.status == "ahead" or .status == "identical"' >/dev/null
}

resolve_plan() {
  local run=$1 target=$2 directory=$3 operation=$4 expected metadata attempt name manifest sha branch checksum
  case "$operation" in
    apply) expected=plan ;;
    destroy) expected=plan-destroy ;;
    *) return 1 ;;
  esac
  metadata=$(plan_run "$run")
  sha=$(jq -er .head_sha <<< "$metadata")
  branch=$(jq -er .head_branch <<< "$metadata")
  if [[ "$sha" != "${APPROVAL_SHA:?}" || "$branch" != "${APPROVAL_BRANCH:?}" ]]; then
    echo "Approve from the plan's branch at the same commit. Generate a fresh plan if the branch has moved." >&2
    return 1
  fi
  case "$target" in
    dev) ;;
    prod) [[ "$branch" == main ]] && on_main "$sha" || return 1 ;;
    *) echo "Unknown deployment environment." >&2; return 1 ;;
  esac
  attempt=$(jq -er .run_attempt <<< "$metadata")
  name="terraform-$expected-$target-$attempt"
  gh run download "$run" --repo "$GITHUB_REPOSITORY" --name "$name" --dir "$directory"
  manifest="$directory/manifest.json"
  checksum=$(sha256sum "$directory/bundle.tar" | cut -d ' ' -f 1)
  jq -e --arg target "$target" --arg expected "$expected" --arg run "$run" \
    --arg sha "$sha" --arg branch "$branch" --arg checksum "$checksum" '
    .environment == $target and .operation == $expected and .push_run == $run
      and .sha == $sha and .branch == $branch and .checksum == $checksum
      and (.backend | test("^[0-9a-f]{64}$"))' "$manifest" >/dev/null
  printf 'sha=%s\nartifact=%s\nchecksum=%s\nbackend=%s\n' "$sha" "$name" "$checksum" "$(jq -er .backend "$manifest")"
}

case "$1" in
  operation)
    case "$2" in
      apply) ;;
      destroy) [[ ${ENABLE_DESTROY:-} == true ]] || { echo "Destroy is disabled." >&2; exit 1; } ;;
      *) exit 2 ;;
    esac ;;
  plan) resolve_plan "$2" "$3" "$4" "$5" ;;
  *) exit 2 ;;
esac
