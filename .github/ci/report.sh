#!/usr/bin/env bash

ci_escape() {
  local value=$1
  value=${value//'%'/'%25'}
  value=${value//$'\r'/'%0D'}
  value=${value//$'\n'/'%0A'}
  printf '%s' "$value"
}

ci_summary() {
  [[ -n ${GITHUB_STEP_SUMMARY:-} ]] || return 0
  if ! { printf '%s\n' "$1" >> "$GITHUB_STEP_SUMMARY"; } 2>/dev/null; then
    printf '::warning::Could not append CI execution summary. See the operation log.\n' >&2 || :
  fi
}

ci_cell() {
  local value=$1
  value=${value//'&'/'&amp;'}
  value=${value//'<'/'&lt;'}
  value=${value//'|'/'&#124;'}
  value=${value//$'\r'/' '}
  value=${value//$'\n'/' '}
  printf '%s' "$value"
}

ci_finish() {
  local code=$1 elapsed=$((SECONDS - ci_started)) status=success
  (( code == 0 )) || status=failure
  printf '%s: %s (exit %s, %ss)\n::endgroup::\n' "$(ci_escape "$ci_name")" "$status" "$code" "$elapsed" >&2 || :
  if (( code != 0 )); then
    printf '::error::%s failed (exit %s). %s\n' "$(ci_escape "$ci_name")" "$code" "$(ci_escape "$ci_reproduce")" >&2 || :
  fi
  ci_summary "
| Operation | Status | Exit code | Duration |
| --- | --- | --- | --- |
| $(ci_cell "$ci_name") | $status | $code | ${elapsed}s |
"
  exit "$code"
}

# Call directly under set -e, never in an if/!/&&/|| condition: Bash disables errexit there.
ci_run() (
  set -euo pipefail
  ci_name=$1 ci_reproduce=$2 ci_started=$SECONDS
  shift 2
  trap 'ci_finish "$?"' EXIT
  printf '::group::%s\nReproduce/context: %s\n' "$(ci_escape "$ci_name")" "$(ci_escape "$ci_reproduce")" >&2 || :
  "$@"
)
