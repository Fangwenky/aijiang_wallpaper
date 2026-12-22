#!/bin/bash
# 编译 M0 原型使用的 Swift / ObjC 测试辅助工具到 tools/bin/
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p tools/bin
for name in winlist imgdiff mouse apps spaces; do
  swiftc -O "tools/${name}.swift" -o "tools/bin/${name}"
done
clang -O tools/vdisplay.m -o tools/bin/vdisplay -framework Cocoa -framework CoreGraphics -fobjc-arc
echo "built:" && ls -1 tools/bin
