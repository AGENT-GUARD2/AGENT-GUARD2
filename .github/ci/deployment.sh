#!/usr/bin/env bash
set -euo pipefail

# Refuse automatic apply when the environment approval rule is missing.
case "${1:-}" in
  protection)
    case "$2" in
      dev) ;;
      prod) [[ ${GITHUB_REF:?} == refs/heads/main ]] || exit 1 ;;
      *) exit 2 ;;
    esac
    curl --fail --silent --show-error \
      -H "Authorization: Bearer ${GH_TOKEN:?}" \
      -H 'Accept: application/vnd.github+json' \
      "${GITHUB_API_URL:?}/repos/${GITHUB_REPOSITORY:?}/environments/$2" |
      jq -e 'any(.protection_rules[]?;
        .type == "required_reviewers" and (.reviewers | length > 0))
        and .can_admins_bypass == false' >/dev/null || {
          echo 'Configure required reviewers and disable administrator bypass on the apply environment.' >&2
          exit 1
        }
    ;;
  encrypt|decrypt)
    : "${TF_PLAN_PASSPHRASE:?Set the same plan encryption secret on plan and apply environments.}"
    flag=-e
    if [[ "$1" == decrypt ]]; then flag=-d; fi
    openssl enc -aes-256-cbc -pbkdf2 -iter 200000 -salt "$flag" \
      -pass env:TF_PLAN_PASSPHRASE -in "$2" -out "$3"
    ;;
  *) exit 2 ;;
esac
