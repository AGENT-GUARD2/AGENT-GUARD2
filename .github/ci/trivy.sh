#!/usr/bin/env bash
set -euo pipefail

component=$1
directory=$component
[[ "$component" != streaming ]] || directory=backend/streaming
scanner=aquasec/trivy:0.76.2
docker run --rm -v "$PWD/$directory:/scan:ro" "$scanner" fs \
  --scanners vuln --include-dev-deps --exit-code 1 /scan

if [[ -f "$directory/Dockerfile" ]]; then
  docker build -t "ci-$component" "$directory"
  docker save "ci-$component" -o "$RUNNER_TEMP/$component-image.tar"
  docker run --rm -v "$RUNNER_TEMP:/scan:ro" "$scanner" image \
    --scanners vuln --exit-code 1 --input "/scan/$component-image.tar"
fi
