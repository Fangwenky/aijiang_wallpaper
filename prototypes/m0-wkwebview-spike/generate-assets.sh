#!/bin/bash
# 重新生成 spike 测试素材（ffmpeg 透明 VP9 alpha WebM / HEVC alpha MP4）与 PixiJS。
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p web/assets
# 1) 透明 VP9 alpha WebM：512x512@30fps 4s，粉色圆环在透明底上绕圈
ffmpeg -hide_banner -loglevel error -y -f lavfi -i "color=c=white:s=512x512:r=30:d=4,format=rgba" \
  -vf "geq=r='255':g='120':b='220':a='if(lt(hypot(X-256-110*cos(2*PI*T),Y-256-110*sin(2*PI*T)),100),255,0)'" \
  -c:v libvpx-vp9 -pix_fmt yuva420p -auto-alt-ref 0 -b:v 0 -crf 30 -row-mt 1 -an web/assets/spinner-alpha.webm
# 2) 透明 HEVC alpha MP4（hvc1，Apple VideoToolbox alpha 编码）
ffmpeg -hide_banner -loglevel error -y -f lavfi -i "color=c=white:s=512x512:r=30:d=4,format=rgba" \
  -vf "geq=r='120':g='220':b='255':a='if(lt(hypot(X-256-110*cos(2*PI*T),Y-256-110*sin(2*PI*T)),100),255,0)'" \
  -c:v hevc_videotoolbox -pix_fmt yuva420p -alpha_quality 0.9 -tag:v hvc1 -b:v 2000k -an web/assets/spinner-alpha.mp4
# 3) PixiJS 8（MIT）UMD 构建
curl -fsSL -o web/assets/pixi.min.js https://cdn.jsdelivr.net/npm/pixi.js@8.24.0/dist/pixi.min.js
curl -fsSL -o web/assets/PIXI-LICENSE.txt https://cdn.jsdelivr.net/npm/pixi.js@8.24.0/LICENSE
echo "assets ready:"; ls -la web/assets
