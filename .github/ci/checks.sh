#!/usr/bin/env bash
set -euo pipefail

changes() (
  local base=$1 head=$2 path component file
  local frontend=false backend=false infra=false bootstrap=false workflow=false frontend_scan=false backend_scan=false
  file=$(mktemp)
  trap 'rm -f "$file"' EXIT
  git diff --name-only --no-renames -z "$base...$head" > "$file"
  while IFS= read -r -d '' path; do
    case "$path" in
      .github/workflows/*|.github/ci/*|.github/actionlint.yaml) workflow=true ;;
      frontend/docs/*.md|backend/docs/*.md|infra/docs/*.md) ;;
      frontend/README.md|frontend/CHANGELOG.md|backend/README.md|backend/CHANGELOG.md|infra/README.md|infra/CHANGELOG.md) ;;
      frontend/Dockerfile|backend/Dockerfile|frontend/.dockerignore|backend/.dockerignore) ;;
      frontend/*) frontend=true ;;
      backend/*) backend=true ;;
      infra/*) infra=true ;;
      bootstrap/*) bootstrap=true ;;
    esac
    case "$path" in
      .github/ci/bootstrap.sh|.github/ci/bootstrap-test.sh|.github/workflows/bootstrap.yml) bootstrap=true ;;
    esac
    for component in frontend backend; do
      case "$path" in
        .github/ci/trivy.sh)
          [[ -d "$component" ]] || continue ;;
        frontend/package-lock.json|frontend/package.json|backend/uv.lock|backend/pyproject.toml)
          [[ "$path" == "$component/"* ]] || continue ;;
        "$component/"*)
          [[ -f "$component/Dockerfile" ]] || continue ;;
        *) continue ;;
      esac
      printf -v "${component}_scan" '%s' true
    done
  done < "$file"
  jq -cn --argjson frontend "$frontend" --argjson backend "$backend" \
    --argjson frontend_scan "$frontend_scan" --argjson backend_scan "$backend_scan" \
    --argjson bootstrap "$bootstrap" --argjson infra "$infra" --argjson workflow "$workflow" \
    '{$frontend, $backend, $frontend_scan, $backend_scan, $infra, $bootstrap, $workflow}'
)

gate() {
  jq -e '
    . as $jobs
    | (($jobs.route.outputs.changes | fromjson) + {route:true, secrets:true}) as $expected
    | ($jobs | keys) == ($expected | keys)
      and all($expected | to_entries[]; $jobs[.key].result == (if .value then "success" else "skipped" end))
  ' >/dev/null
}

case "$1" in
  changes) changes "$2" "$3" ;;
  gate) gate ;;
  *) exit 2 ;;
esac
