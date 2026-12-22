#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
bash "$ROOT/scripts/build-renderer.sh"
bash "$ROOT/scripts/build-app.sh"
echo "all built: $ROOT/dist/Aijiang.app"
