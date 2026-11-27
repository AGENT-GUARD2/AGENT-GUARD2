#!/usr/bin/env bash
set -euo pipefail

api() { gh api --method GET "repos/$GITHUB_REPOSITORY/$1"; }

workflow_run() {
  local run=$1 event=$2 workflow
  [[ "$run" =~ ^[1-9][0-9]*$ ]] || { echo "Invalid run ID." >&2; return 1; }
  workflow=$(api actions/workflows/terraform.yml | jq -er .id)
  api "actions/runs/$run" | jq -ce --argjson workflow "$workflow" --arg event "$event" --arg repo "$GITHUB_REPOSITORY" '
    select(.workflow_id == $workflow and .event == $event and .conclusion == "success"
      and .head_repository.full_name == $repo and (.head_sha | test("^[0-9a-f]{40}$"))
      and (.head_branch | type == "string" and length > 0))'
}

on_main() {
  local tip
  tip=$(api git/ref/heads/main | jq -er '.object.sha | select(test("^[0-9a-f]{40}$"))')
  api "compare/$1...$tip" | jq -e '.status == "ahead" or .status == "identical"' >/dev/null
}

source_sha() (
  set -e
  local target=$1 push=$2 metadata sha
  metadata=$(workflow_run "$push" push)
  sha=$(jq -er .head_sha <<< "$metadata")
  case "$target" in
    dev) ;;
    prod)
      jq -e '.head_branch == "main"' <<< "$metadata" >/dev/null
      on_main "$sha" ;;
    *) echo "Unknown deployment environment." >&2; return 1 ;;
  esac
  printf '%s\n' "$sha"
)

resolve_plan() {
  local run=$1 target=$2 directory=$3 metadata attempt name manifest push sha checksum
  metadata=$(workflow_run "$run" workflow_dispatch)
  jq -e '.head_branch == "main"' <<< "$metadata" >/dev/null
  on_main "$(jq -er .head_sha <<< "$metadata")"
  attempt=$(jq -er .run_attempt <<< "$metadata")
  name="terraform-plan-$attempt"
  gh run download "$run" --repo "$GITHUB_REPOSITORY" --name "$name" --dir "$directory"
  manifest="$directory/manifest.json"
  jq -e --arg target "$target" '.environment == $target' "$manifest" >/dev/null
  push=$(jq -er .push_run "$manifest")
  sha=$(source_sha "$target" "$push")
  checksum=$(sha256sum "$directory/plan.age" | cut -d ' ' -f 1)
  jq -e --arg sha "$sha" --arg checksum "$checksum" '
    .sha == $sha and .checksum == $checksum and (.backend | test("^[0-9a-f]{64}$"))' "$manifest" >/dev/null
  printf 'sha=%s\nartifact=%s\nchecksum=%s\nbackend=%s\n' "$sha" "$name" "$checksum" "$(jq -er .backend "$manifest")"
}

case "$1" in
  source) source_sha "$2" "$3" ;;
  plan) resolve_plan "$2" "$3" "$4" ;;
  *) exit 2 ;;
esac
