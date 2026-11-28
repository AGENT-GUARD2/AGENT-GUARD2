#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
npm --prefix frontend ci --prefer-offline --no-audit
npm --prefix frontend run build
npm --prefix backend/streaming ci --prefer-offline --no-audit
python3 scripts/build.py --prepare
uv export --project backend --locked --no-dev --no-emit-project --format requirements-txt --output-file artifacts/requirements.txt
uv pip install --python-version 3.11 --python-platform aarch64-manylinux2014 --only-binary :all: \
  --target artifacts/python --requirements artifacts/requirements.txt
python3 scripts/build.py
