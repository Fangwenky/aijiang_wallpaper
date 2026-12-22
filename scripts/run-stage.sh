#!/bin/bash
# 运行已构建的舞台应用（可追加 --character / --renderer / --stats / --duration 等参数）。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [ -x "$ROOT/dist/Aijiang.app/Contents/MacOS/AijiangStage" ]; then
  exec "$ROOT/dist/Aijiang.app/Contents/MacOS/AijiangStage" "$@"
else
  exec "$ROOT/apps/desktop/.build/release/aijiang-stage" --stage-dir "$ROOT/build/stage" "$@"
fi
