#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."

timed() {
  local label=$1 start=$SECONDS
  shift
  "$@"
  printf '%s: %ss\n' "$label" "$((SECONDS - start))"
}

python3 scripts/build.py --prepare

# Give each branch its own process group so interruption also stops its children.
set -m
frontend_pid= python_pid=
cleanup() {
  for pid in "$frontend_pid" "$python_pid"; do
    [[ -z "$pid" ]] || kill -TERM -- "-$pid" 2>/dev/null || true
  done
  wait 2>/dev/null || true
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

(
  timed 'Frontend install' npm --prefix frontend ci --prefer-offline --no-audit
  timed 'Frontend build' npm --prefix frontend run build
) &
frontend_pid=$!
(
  timed 'Python dependency export' uv export --project backend --locked --no-dev --no-emit-project --format requirements-txt --output-file artifacts/requirements.txt
  timed 'Python dependency install' uv pip install --python-version 3.11 --python-platform aarch64-manylinux2014 --only-binary :all: \
    --target artifacts/python --requirements artifacts/requirements.txt
) &
python_pid=$!

status=0
wait "$frontend_pid" || status=1
frontend_pid=
wait "$python_pid" || status=1
python_pid=
(( status == 0 )) || exit "$status"
timed 'Deployment packaging' python3 scripts/build.py
