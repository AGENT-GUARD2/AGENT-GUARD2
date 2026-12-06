#!/usr/bin/env bash
set -euo pipefail

helpers=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$helpers/../.." && pwd)
source "$helpers/report.sh"
tools="$root/backend/lambdas/api/.venv/bin"
scratch=$(mktemp -d)
trap 'status=$?; rm -rf "$scratch" || printf "::warning::Could not remove known-issue fixture.\n" >&2; exit "$status"' EXIT

case "${1:-}" in
  bandit)
    printf 'assert True, "CI_DIAGNOSTIC_DEMO_BANDIT"\n' > "$scratch/known_issue.py"
    ci_run 'Known issue: Bandit B101 assertion' \
      'Intentional fixture. Reproduce: bash .github/ci/known-issues.sh bandit. Remove the branch demo after inspection.' \
      "$tools/bandit" -r "$scratch"
    ;;
  terraform)
    cat > "$scratch/main.tf" <<'HCL'
output "CI_DIAGNOSTIC_DEMO_TERRAFORM" {
  value = var.ci_diagnostic_demo_undeclared
}
HCL
    ci_run 'Known issue: undeclared Terraform variable' \
      'Intentional fixture. Reproduce: bash .github/ci/known-issues.sh terraform. No backend or providers are used.' \
      terraform -chdir="$scratch" validate -no-color
    ;;
  mutation)
    mkdir "$scratch/src" "$scratch/tests"
    cat > "$scratch/pyproject.toml" <<'TOML'
[tool.mutmut]
source_paths = ["src/"]
pytest_add_cli_args_test_selection = ["tests/"]

[tool.pytest.ini_options]
pythonpath = ["src"]
TOML
    cat > "$scratch/src/diagnostic.py" <<'PY'
def greeting():
    return "CI_DIAGNOSTIC_DEMO_MUTATION"
PY
    cat > "$scratch/tests/test_diagnostic.py" <<'PY'
from diagnostic import greeting


def test_greeting():
    assert isinstance(greeting(), str)
PY
    cd "$scratch"
    export PATH="$tools:$PATH"
    ci_run 'Known issue: mutation campaign' \
      'Intentional fixture. Reproduce: bash .github/ci/known-issues.sh mutation. Its test checks the type but misses string changes.' \
      "$tools/mutmut" run
    results() { "$tools/mutmut" results | tee "$scratch/results"; }
    ci_run 'Known issue: raw mutation results' 'Inspect the surviving mutation below.' results
    while IFS=: read -r name _status; do
      name=${name//[[:space:]]/}
      [[ -n "$name" ]] || continue
      ci_run "Known issue: mutation diff $name" 'Inspect the original mutmut diff below.' "$tools/mutmut" show "$name"
    done < "$scratch/results"
    ci_run 'Known issue: reject mutation survivors' \
      'Intentional test gap: the test accepts any string, so a changed greeting survives. Remove the branch demo after inspection.' \
      test ! -s "$scratch/results"
    ;;
  *) printf 'Usage: %s {bandit|terraform|mutation}\n' "$0" >&2; exit 2 ;;
esac
