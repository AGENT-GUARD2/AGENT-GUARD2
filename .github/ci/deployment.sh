#!/usr/bin/env bash
set -euo pipefail

api() { gh api --method GET "repos/$GITHUB_REPOSITORY/$1" "${@:2}"; }

source_sha() (
  set -e
  local target=$1 revision=$2 ci=$3 run attempt workflow metadata number pr head base branch temp tested commit merged
  [[ "$ci" =~ ^([1-9][0-9]*)/([1-9][0-9]*)$ ]] || { echo "Expected CI run ID/attempt." >&2; return 1; }
  run=${BASH_REMATCH[1]}
  attempt=${BASH_REMATCH[2]}
  workflow=$(api actions/workflows/ci.yml | jq -er .id)
  metadata=$(api "actions/runs/$run/attempts/$attempt" | jq -ce --argjson workflow "$workflow" --arg repo "$GITHUB_REPOSITORY" '
    select(.workflow_id == $workflow and .event == "pull_request" and .conclusion == "success"
      and .head_repository.full_name == $repo)')
  head=$(jq -er .head_sha <<< "$metadata")
  branch=$(jq -er .head_branch <<< "$metadata")
  temp=$(mktemp -d)
  trap 'rm -rf "$temp"' EXIT
  gh run download "$run" --repo "$GITHUB_REPOSITORY" --name "ci-source-$attempt" --dir "$temp"
  number=$(jq -er '.pr | numbers | select(. > 0 and . == floor)' "$temp/ci-source.json")
  tested=$(jq -er .sha "$temp/ci-source.json")
  pr=$(api "pulls/$number" | jq -ce --arg repo "$GITHUB_REPOSITORY" --arg branch "$branch" '
    select(.base.repo.full_name == $repo and .head.repo.full_name == $repo and .head.ref == $branch)')
  base=$(jq -er .base.ref <<< "$pr")
  jq -e --argjson number "$number" --arg base "$base" --argjson pr "$pr" '
    if (.pull_requests | length) > 0 then any(.pull_requests[]; .number == $number and .base.ref == $base)
    else .head_sha == $pr.head.sha end' <<< "$metadata" >/dev/null
  case "$base:$branch" in
    main:develop|develop:feature/?*) ;;
    *) echo "Invalid PR branch route." >&2; return 1 ;;
  esac
  [[ "$tested" =~ ^[0-9a-f]{40}$ ]] || return 1
  commit=$(api "git/commits/$tested" | jq -ce --arg head "$head" '
    select((.parents | length) == 2 and .parents[1].sha == $head)')
  case "$revision:$target:$base" in
    preview:dev:*)
      [[ $(jq -er .state <<< "$pr") == open ]] || return 1
      printf '%s\n' "$tested" ;;
    merged:prod:main|merged:dev:develop)
      merged=$(jq -er --arg head "$head" 'select(.merged and .head.sha == $head) | .merge_commit_sha' <<< "$pr")
      api "git/commits/$merged" | jq -e --argjson tested "$commit" '.tree.sha == $tested.tree.sha' >/dev/null
      api "compare/$merged...$base" | jq -e '.status == "ahead" or .status == "identical"' >/dev/null
      printf '%s\n' "$merged" ;;
    *) echo "Invalid revision and environment for this PR." >&2; return 1 ;;
  esac
)

fetch_plan() {
  local run=$1 directory=$2 attempt workflow manifest environment revision ci sha current
  [[ "$run" =~ ^[1-9][0-9]*$ ]] || { echo "Invalid plan run ID." >&2; return 1; }
  workflow=$(api actions/workflows/terraform.yml | jq -er .id)
  attempt=$(api "actions/runs/$run" | jq -er --argjson workflow "$workflow" '
    select(.workflow_id == $workflow and .event == "workflow_dispatch"
      and .head_branch == "main" and .conclusion == "success") | .run_attempt')
  gh run download "$run" --repo "$GITHUB_REPOSITORY" --name "terraform-plan-$attempt" --dir "$directory"
  manifest="$directory/manifest.json"
  environment=$(jq -er .environment "$manifest")
  revision=$(jq -er .revision "$manifest")
  ci=$(jq -er .ci "$manifest")
  sha=$(jq -er .sha "$manifest")
  current=$(source_sha "$environment" "$revision" "$ci")
  [[ "$current" == "$sha" ]] || { echo "CI revision no longer matches the saved plan." >&2; return 1; }
  printf 'sha=%s\n' "$sha"
}

case "$1" in
  source) source_sha "$2" "$3" "$4" ;;
  fetch) fetch_plan "$2" "$3" ;;
  *) exit 2 ;;
esac
