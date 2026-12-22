#!/bin/bash
# 构建 Web 渲染层并组装舞台目录 build/stage（renderer/ + characters/）。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
if [ -f pnpm-lock.yaml ]; then
  pnpm install --frozen-lockfile
else
  pnpm install
fi
pnpm --dir packages/renderer typecheck
pnpm --dir packages/renderer test
pnpm --dir packages/renderer build
rm -rf "$ROOT/build/stage"
mkdir -p "$ROOT/build/stage"
cp -R "$ROOT/packages/renderer/dist" "$ROOT/build/stage/renderer"
cp -R "$ROOT/resources/characters" "$ROOT/build/stage/characters"
echo "stage assembled at $ROOT/build/stage"
