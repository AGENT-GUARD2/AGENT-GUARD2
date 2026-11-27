#!/usr/bin/env bash
set -euo pipefail

component=$1
scanner=aquasec/trivy:0.76.2
docker run --rm -v "$PWD/$component:/scan:ro" "$scanner" fs \
  --scanners vuln --include-dev-deps --exit-code 1 /scan

if [[ -f "$component/Dockerfile" ]]; then
  docker build -t "ci-$component" "$component"
  docker save "ci-$component" -o "$RUNNER_TEMP/$component-image.tar"
  docker run --rm -v "$RUNNER_TEMP:/scan:ro" "$scanner" image \
    --scanners vuln --exit-code 1 --input "/scan/$component-image.tar"
fi
