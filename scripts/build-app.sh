#!/bin/bash
# 编译 Swift 舞台宿主并组装 dist/Aijiang.app（未签名，本地内测用）。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
if [ ! -f "$ROOT/build/stage/renderer/index.html" ]; then
  echo "build/stage missing; run scripts/build-renderer.sh first" >&2
  exit 1
fi
swift build -c release --package-path "$ROOT/apps/desktop"
APP="$ROOT/dist/Aijiang.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/stage"
cp "$ROOT/apps/desktop/.build/release/aijiang-stage" "$APP/Contents/MacOS/AijiangStage"
cp "$ROOT/apps/desktop/.build/release/aijiang-agent" "$APP/Contents/MacOS/aijiang-agent"
chmod +x "$APP/Contents/MacOS/AijiangStage" "$APP/Contents/MacOS/aijiang-agent"
cp "$ROOT/apps/desktop/Info.plist" "$APP/Contents/Info.plist"
cp -R "$ROOT/build/stage/renderer" "$APP/Contents/Resources/stage/renderer"
cp -R "$ROOT/build/stage/characters" "$APP/Contents/Resources/stage/characters"
# AI 精绘场景资源（午后/傍晚/夜晚底图 + 透明猫贴图）
if [ -d "$ROOT/resources/scenes" ]; then
  mkdir -p "$APP/Contents/Resources/Scenes"
  cp -R "$ROOT/resources/scenes/." "$APP/Contents/Resources/Scenes/"
fi
echo "app assembled at $APP"
