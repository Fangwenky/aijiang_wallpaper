# WKWebView 渲染兼容性 spike（ADR-0002 确认切换原生外壳后）

> 仅用于验证 WKWebView 能否承载 v0.1 的渲染能力，不是产品实现。结果见 [docs/research/wkwebview-render-spike.md](../../docs/research/wkwebview-render-spike.md)，数据见 [docs/research/evidence/wkwebview-spike-summary.json](../../docs/research/evidence/wkwebview-spike-summary.json)。

## 验证内容

- **WebGL / PixiJS**：`web/spike.html` 用 PixiJS 8.24.0（WebGL 渲染器）在透明 WKWebView 里按 30fps 绘制 48 个动态 Sprite；`web/glmin.html` 是不带库的裸 WebGL 最小页（1 个四边形），用来区分「WebKit WebGL 固定开销」与「Pixi/场景开销」。
- **透明视频**：`generate-assets.sh` 用 ffmpeg 生成 4s 透明素材：VP9 alpha WebM（`libvpx-vp9`，`alpha_mode=1`）与 HEVC with alpha MP4（`hevc_videotoolbox -tag:v hvc1`）。
  - `web/spike.html?scene=video|both`：WKWebView 页内 `<video>` 自动播放/手势后播放、canvas alpha 探针、逐秒 fps。
  - `web/autoplay.html`：静态 `<video autoplay muted>` 手势与自动播放策略实验页。
  - `SpikeApp.swift --avplayer=<path>`：原生 `AVQueuePlayer` + `AVPlayerLooper` + `AVPlayerLayer` 透明子窗口播放（对照）。
- **能力探测**：WebGL1/2、WebGPU adapter、WebCodecs `VideoDecoder`、`OffscreenCanvas`、`requestVideoFrameCallback`、`AudioContext`、`canPlayType`/MediaSource，以及渲染器名称（`WebGL_debug_renderer_info`）。

## 运行

```bash
cd prototypes/m0-wkwebview-spike
./generate-assets.sh
swiftc -O SpikeApp.swift -o m0-spike -framework Cocoa -framework WebKit -framework AVFoundation -framework QuartzCore
swiftc -O tools/pixel.swift -o tools/bin/pixel

# 视觉验证（--backdrop 绿色底窗用于判断透明合成；性能测量时不要加）
./m0-spike --scene=webgl --backdrop --duration=10 --stats=artifacts/webgl.jsonl
./m0-spike --url http://127.0.0.1:8791/spike.html --page=spike.html --scene=both --video=mp4 --backdrop --active --simclick --duration=12 --stats=artifacts/both.jsonl
./m0-spike --scene=none --backdrop --avplayer=assets/spinner-alpha.mp4 --duration=10 --stats=artifacts/av.jsonl

# 性能（60s，外部 cputime 差分 + WebKit XPC 进程）
./measure.sh webgl-spike 60 -- --scene=webgl --duration=70
./measure.sh webgl-small 60 -- --scene=webgl --canvas=small --count=24 --duration=70
./measure.sh glmin 45 -- --page=glmin.html --scene=none --duration=55
```

参数：`--scene webgl|video|both|none`、`--video mp4|webm`、`--page <file>`、`--url <baseURL>`、`--canvas small`、`--count N`、`--avplayer <path>`、`--backdrop`、`--active`、`--simclick`、`--x/--y/--w/--h`（左上角原点逻辑点）、`--duration`、`--stats`、`--label`。

> `web/assets/` 下的 pixi.min.js（MIT，含 `PIXI-LICENSE.txt` 可随脚本下载）与 webm/mp4、`m0-spike` 二进制、`artifacts/`、`tools/bin/` 均在 `.gitignore` 中，由 `generate-assets.sh` / 编译命令重建。

## 结果摘要（2026-12-22，macOS 27 arm64）

- WebGL2 + PixiJS 可用（Apple GPU，WebGL 2.0，30fps 稳定）；透明窗口合成正确；WebGPU adapter、WebCodecs、OffscreenCanvas、rVFC 可用。
- 页内 `<video>`：**自动播放被手势策略拦截**（`mediaTypesRequiringUserActionForPlayback=[]` + muted 仍 `NotAllowedError`，一次窗口点击后 `play()` 成功）；**VP9 alpha WebM alpha 丢失**（不透明粉色矩形）；**HEVC alpha mp4 手势后播放且 alpha 正确**。
- 原生 `AVPlayerLayer` + `AVPlayerLooper`：**无需手势**、HEVC alpha 正确透出下层、循环正常；同场景 CPU 低于页内 `<video>`（15.70% vs 20.18%），RSS 更低（170.3 vs 223.9 MB）。
- 性能：WebGL 场景 12.97–13.37% CPU（裸 WebGL 最小页 11.19%），内存 139–169 MB；WebGL+原生 AVPlayerLayer 15.70% / 170 MB。**CPU 超过 8% 待机预算**，需在 v0.1 用真实角色运行时优化并复测（详见报告 §2）。

## 限制

- 测量未包含 VideoToolbox/系统媒体辅助进程；WebGPU 渲染、音频实际出声、真实 PixiJS 角色运行时、Live2D/Spine、10 分钟长测均未验证。
