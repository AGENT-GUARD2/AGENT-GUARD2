#!/usr/bin/env bash
set -euo pipefail

changes() (
  local base=$1 head=$2 path file
  local frontend=false backend=false infra=false workflow=false frontend_scan=false
  file=$(mktemp)
  trap 'rm -f "$file"' EXIT
  git diff --name-only --no-renames -z "$base...$head" > "$file"
  while IFS= read -r -d '' path; do
    case "$path" in
      .github/ci/build.sh) backend=true; infra=true; workflow=true ;;
      .github/ci/trivy.sh) frontend_scan=true; backend=true; workflow=true ;;
      .github/workflows/terraform.yml) backend=true; infra=true; workflow=true ;;
      .github/workflows/*|.github/ci/*|.github/actionlint.yaml) backend=true; workflow=true ;;
      frontend/docs/*.md|backend/docs/*.md|infra/docs/*.md) ;;
      frontend/README.md|frontend/CHANGELOG.md|backend/README.md|backend/CHANGELOG.md|infra/README.md|infra/CHANGELOG.md) ;;
      frontend/*) frontend=true; infra=true ;;
      backend/*) backend=true; infra=true ;;
      scripts/*) backend=true; infra=true; workflow=true ;;
      infra/*) infra=true ;;
    esac
    case "$path" in
      frontend/package.json|frontend/package-lock.json|frontend/Dockerfile|frontend/.dockerignore) frontend_scan=true ;;
      frontend/*) [[ ! -f frontend/Dockerfile ]] || frontend_scan=true ;;
    esac
  done < "$file"
  jq -cn --argjson frontend "$frontend" --argjson backend "$backend" \
    --argjson frontend_scan "$frontend_scan" --argjson infra "$infra" --argjson workflow "$workflow" \
    '{$frontend, $backend, $frontend_scan, $infra, $workflow}'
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
