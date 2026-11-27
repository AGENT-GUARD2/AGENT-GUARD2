#!/usr/bin/env bash
set -euo pipefail

if command -v unzip >/dev/null; then
  exit 0
fi

installer=(apt-get)
if [[ $(id -u) != 0 ]]; then
  installer=(sudo apt-get)
fi
"${installer[@]}" update
"${installer[@]}" install -y --no-install-recommends unzip
