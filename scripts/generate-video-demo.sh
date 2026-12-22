#!/bin/bash
# 生成原创透明视频演示素材（HEVC with alpha / hvc1）：CoreGraphics 逐帧绘制 → ffmpeg VideoToolbox 编码。
# 需要本机 ffmpeg（仅开发期生成素材用；播放不依赖 ffmpeg）。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$ROOT/build/tmp/video-frames"
OUT="$ROOT/resources/characters/aijiang-original-video-demo/video/aura-alpha.mp4"
rm -rf "$TMP"
mkdir -p "$TMP" "$(dirname "$OUT")"
swift "$ROOT/scripts/generate-video-demo.swift" "$TMP"
ffmpeg -hide_banner -loglevel error -y -framerate 8 -i "$TMP/frame_%03d.png" \
  -c:v hevc_videotoolbox -pix_fmt yuva420p -alpha_quality 0.85 -tag:v hvc1 -b:v 500k -an "$OUT"
echo "video ready: $OUT ($(du -h "$OUT" | cut -f1))"
