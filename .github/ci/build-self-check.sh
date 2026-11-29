#!/usr/bin/env bash
set -euo pipefail

helpers=$(cd "$(dirname "$0")" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
mkdir -p "$scratch/project/.github/ci" "$scratch/bin"
cp "$helpers/build.sh" "$scratch/project/.github/ci/build.sh"
cat > "$scratch/bin/mock" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
case "$(basename "$0") $*" in
  'python3 scripts/build.py --prepare') touch "$fixture/prepared" ;;
  'python3 scripts/build.py')
    test -f "$fixture/frontend-done" && test -f "$fixture/python-done"
    touch "$fixture/packaged" ;;
  'npm --prefix frontend ci '*)
    test -f "$fixture/prepared"
    touch "$fixture/frontend-started"
    if [[ ${interrupt:-false} == true ]]; then
      sleep 30 &
      echo "$!" > "$fixture/child"
      wait
    fi
    for ((i=0; i<100; i++)); do
      [[ ! -f "$fixture/python-started" ]] || break
      sleep 0.05
    done
    test -f "$fixture/python-started"
    [[ ${failure:-} != frontend ]] ;;
  'npm --prefix frontend run build') touch "$fixture/frontend-done" ;;
  'uv export '*)
    test -f "$fixture/prepared"
    touch "$fixture/python-started"
    for ((i=0; i<100; i++)); do
      [[ ! -f "$fixture/frontend-started" ]] || break
      sleep 0.05
    done
    test -f "$fixture/frontend-started"
    [[ ${failure:-} != python ]] ;;
  'uv pip install '*) touch "$fixture/python-done" ;;
  *) echo "Unexpected command: $0 $*" >&2; exit 1 ;;
esac
MOCK
chmod +x "$scratch/bin/mock"
ln -s mock "$scratch/bin/npm"
ln -s mock "$scratch/bin/uv"
ln -s mock "$scratch/bin/python3"
export PATH="$scratch/bin:$PATH"

for failure in none frontend python; do
  export failure fixture="$scratch/$failure"
  mkdir "$fixture"
  if bash "$scratch/project/.github/ci/build.sh" >"$fixture/log" 2>&1; then
    [[ "$failure" == none && -f "$fixture/packaged" ]]
  else
    [[ "$failure" != none && ! -f "$fixture/packaged" ]]
    if [[ "$failure" == frontend ]]; then
      test -f "$fixture/python-done"
    else
      test -f "$fixture/frontend-done"
    fi
  fi
done

export fixture="$scratch/interrupt" interrupt=true failure=none
mkdir "$fixture"
bash "$scratch/project/.github/ci/build.sh" >"$fixture/log" 2>&1 &
build_pid=$!
for ((i=0; i<100; i++)); do
  [[ ! -f "$fixture/child" ]] || break
  sleep 0.05
done
if [[ ! -f "$fixture/child" ]]; then
  kill "$build_pid" 2>/dev/null || true
  wait "$build_pid" || true
  exit 1
fi
kill -TERM "$build_pid"
if wait "$build_pid"; then exit 1; fi
if kill -0 "$(cat "$fixture/child")" 2>/dev/null; then
  echo 'Build left a child process running' >&2
  exit 1
fi
test ! -f "$fixture/packaged"
