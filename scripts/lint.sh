#!/bin/bash
# Runs shellcheck from the built image. Usage: scripts/lint.sh [image]
# Gives the image only the scripts, no network and no .git, since it contains upstream's code
set -euo pipefail
cd "$(dirname "$0")/.."
docker run --rm --platform linux/amd64 --network none -v "$PWD/scripts:/src/scripts:ro" \
  -v "$PWD/entrypoint-wrapper.sh:/src/entrypoint-wrapper.sh:ro" -v "$PWD/peek:/src/peek:ro" -w /src --entrypoint shellcheck \
  "${1:-claude-rex-container:test}" entrypoint-wrapper.sh peek scripts/lint.sh scripts/test.sh scripts/update.sh
