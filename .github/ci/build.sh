#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."

python3 scripts/build.py --prepare
npm --prefix frontend ci --prefer-offline --no-audit
npm --prefix frontend run build
python3 scripts/build.py
