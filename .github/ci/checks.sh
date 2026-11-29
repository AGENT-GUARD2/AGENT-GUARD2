#!/usr/bin/env bash
set -euo pipefail

changes() (
  local base=$1 head=$2 path component file
  local frontend=false backend=false streaming=false infra=false workflow=false frontend_scan=false backend_scan=false streaming_scan=false
  file=$(mktemp)
  trap 'rm -f "$file"' EXIT
  git diff --name-only --no-renames -z "$base...$head" > "$file"
  while IFS= read -r -d '' path; do
    case "$path" in
      .github/ci/build.sh) infra=true; workflow=true ;;
      .github/workflows/*|.github/ci/*|.github/actionlint.yaml) workflow=true ;;
      frontend/docs/*.md|backend/docs/*.md|infra/docs/*.md) ;;
      frontend/README.md|frontend/CHANGELOG.md|backend/README.md|backend/CHANGELOG.md|infra/README.md|infra/CHANGELOG.md) ;;
      frontend/Dockerfile|backend/Dockerfile|frontend/.dockerignore|backend/.dockerignore) ;;
      frontend/*) frontend=true ;;
      backend/streaming/*) streaming=true ;;
      backend/*) backend=true ;;
      scripts/*) backend=true; infra=true; workflow=true ;;
      infra/*) infra=true ;;
    esac
    for component in frontend backend streaming; do
      local directory=$component
      [[ "$component" != streaming ]] || directory=backend/streaming
      case "$path" in
        .github/ci/trivy.sh)
          [[ -d "$directory" ]] || continue ;;
        backend/streaming/*)
          [[ "$component" == streaming && ( "$path" == */package.json || "$path" == */package-lock.json ) ]] || continue ;;
        frontend/package-lock.json|frontend/package.json|backend/uv.lock|backend/pyproject.toml|backend/streaming/package.json|backend/streaming/package-lock.json)
          [[ "$path" == "$directory/"* ]] || continue ;;
        "$directory/"*)
          [[ -f "$directory/Dockerfile" ]] || continue ;;
        *) continue ;;
      esac
      printf -v "${component}_scan" '%s' true
    done
  done < "$file"
  jq -cn --argjson frontend "$frontend" --argjson backend "$backend" \
    --argjson frontend_scan "$frontend_scan" --argjson backend_scan "$backend_scan" \
    --argjson streaming "$streaming" --argjson streaming_scan "$streaming_scan" \
    --argjson infra "$infra" --argjson workflow "$workflow" \
    '{$frontend, $backend, $streaming, $frontend_scan, $backend_scan, $streaming_scan, $infra, $workflow}'
)

gate() {
  jq -e '
    . as $jobs
    | ($jobs.route.outputs.changes | fromjson) as $changes
    | ($changes + {route:true, secrets:true, infra_scan:$changes.infra}) as $expected
    | ($jobs | keys) == ($expected | keys)
      and all($expected | to_entries[]; $jobs[.key].result == (if .value then "success" else "skipped" end))
  ' >/dev/null
}

case "$1" in
  changes) changes "$2" "$3" ;;
  gate) gate ;;
  *) exit 2 ;;
esac
