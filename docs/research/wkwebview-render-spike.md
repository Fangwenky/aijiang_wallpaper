# WKWebView 渲染兼容性 spike 报告

> 2026-12-22 · macOS 27.0（Build 26A428）arm64 · 1512×982@2x 屏幕 · spike 窗口 860×700@2x（浮层 level 3；视觉验证用绿色底窗，性能测量时移除底窗）
> 本报告是用户在 2026-12-22 确认「接受切换原生 Swift 舞台进程 + WKWebView」（ADR-0002 Accepted）后，按 ADR 后续行动完成的渲染兼容性验证。
> 相关：`docs/adr/0002-shell-electron-vs-native-wkwebview.md`、`docs/research/m0-macos-window.md`、原型 `prototypes/m0-wkwebview-spike/`、数据 `docs/research/evidence/wkwebview-spike-summary.json`

## 1. 结论摘要

| 验证项 | 结果 | 说明 |
| --- | --- | --- |
| WebGL2 + PixiJS（8.24.0）渲染 | ✅ 可用 | WebGL2 上下文正常，`glRenderer = Apple GPU`，36 个扩展；PixiJS WebGL 渲染器 30fps 稳定（实测 29.9 fps）。WebGPU adapter 也可用（`webgpu: true`，仅探测，未测渲染） |
| 透明窗口 + WebGL 合成 | ✅ 通过 | 透明背景 WKWebView 叠在绿色底窗上，WebGL 画布透明区域透出底窗（证据 [15]） |
| `<video>` 自动播放 | ❌ 被手势策略拦截 | `WKWebViewConfiguration.mediaTypesRequiringUserActionForPlayback = []` + `muted` + `autoplay` 仍 `NotAllowedError`（`webView.configuration` 回读为 0）。用合成 NSEvent 点击窗口后 `play()` 成功，说明 macOS 27 WKWebView 对页内 `<video>` 仍要求一次用户手势 |
| `<video>` + HEVC with alpha（hvc1，VideoToolbox 编码 mp4） | ✅ 手势后可播、alpha 正确 | 播放后截图透明区透出底窗（证据 [18]）；canvas `drawImage` 读回 alpha：透明占比 0.881、角部 `[0,0,0,0]` |
| `<video>` + VP9 alpha WebM | ⚠️ 可播但 **alpha 丢失** | 透明区域渲染为不透明粉色矩形（证据 [17]）；canvas 读回 alpha 全为 255（不透明占比 1.0） |
| 原生 AVPlayerLayer + AVPlayerLooper + HEVC alpha | ✅ 无需手势、alpha 正确、循环正常 | 透明子窗口内播放；alpha 透明区透出底窗（证据 [16]）；70s 内循环 4s 视频 17 次回绕，`currentTime` 0.78–3.78s，item status 始终 ready |
| 其他 Web API | ✅ 可用 | `VideoDecoder`（WebCodecs）✅、`OffscreenCanvas` ✅、`requestVideoFrameCallback` ✅、`AudioContext` 可创建（状态 suspended，未验证实际出声）；`canPlayType` 对 vp9 / av1 / h264 / hvc1 都返回 `probably` |

**性能量级（外部 cputime 差分 + 进程树 + WebKit XPC 进程，间隔 3s，每场景约 60s）**

| 场景（spike，PixiJS WebGL + 占位圆点） | CPU 均值（max） | RSS 均值（max） | 帧率 | 备注 |
| --- | --- | --- | --- | --- |
| 全窗 WebGL 画布 860×700@2x，48 sprites | **13.37%**（16.03%） | 165.6 MB（193.2） | 29.9 fps | WebContent 7.45% + 宿主 3.29% + GPU 2.64% |
| 小画布 WebGL 400×500@2x，24 sprites | **12.97%**（17.00%） | 168.8 MB（193.3） | 29.9 fps | 缩小画布/减少 sprite 几乎不降 CPU（WebContent 7.06%） |
| 裸 WebGL 最小页（1 个四边形，800×1000 backing，30fps） | **11.19%**（11.80%） | 138.8 MB（140.6） | 30.0 fps | 说明 WKWebView WebGL 呈现链路本身有 **约 11%** 的固定开销（WebContent 5.06% + 宿主 3.31% + GPU 2.79%） |
| WebGL + 页内 `<video>` HEVC alpha（点击后播放） | **20.18%**（21.25%） | 223.9 MB（228.7） | pixi 29.9 / video ≈25.5 fps | WebKit GPU 进程升到 7.31%，WebContent 9.43% |
| WebGL + 原生 AVPlayerLayer（HEVC alpha 循环） | **15.70%**（18.66%） | 170.3 MB（198.8） | pixi 29.9 fps；AVPlayer rate 1 | 比页内 `<video>` 低约 4.5pp CPU、低约 54 MB；宿主 5.56%（含 AVPlayerLayer 合成） |
| 对照：M0 原生 Canvas2D 舞台页（1512×982@2x，小包围盒 canvas） | 7.73% | 123.6 MB | 29.9 fps | 来自 `m0-macos-window.md` §3.6，不同会话测量，仅作量级参考 |

> 绝对 CPU 与系统整体负载、前台窗口数量有关；本次所有 spike 场景在用户前台应用运行的情况下测得（浮窗可见）。AVPlayerLayer 场景的采样只覆盖 app 进程树 + WebKit XPC 进程，**未包含 VideoToolbox / 系统媒体解码辅助进程**（若存在）。

## 2. 对 v0.1 的结论与约束（必须遵守）

1. **渲染主路径可用，但 WebGL 的 CPU 预算有风险**：WKWebView + PixiJS(WebGL) 能跑通 30fps，内存在预算内（139–224 MB < 300 MB），但连「只画一个四边形」的裸 WebGL 最小页在 860×700@2x 透明窗下也要 ~11% CPU（超过待机 ≤ 8% 硬预算），完整 Pixi 场景约 13%。v0.1 必须带真实角色运行时做专项优化与复测；候选优化：静态时零重绘/空闲降帧（预算允许空闲/遮挡/锁屏时暂停）、减少每帧 GL 调用与纹理切换、把非角色区域移出 WebGL、评估 Canvas2D/DOM 混合渲染。**如优化后仍无法在 30fps 下满足 ≤ 8%，需由用户决定是调整待机帧率/预算，还是回退方案——不得默认放宽预算。**
2. **透明视频的格式与承载方式（ADR-0002 的实现约束）**：
   - 透明视频统一使用 **HEVC with alpha（`.mp4`/`hvc1`，VideoToolbox 编码）**，由 **原生 `AVPlayerLayer`**（Swift 宿主）承载；不要用 WKWebView 页内 `<video>` 交付透明视频（自动播放被手势拦截、VP9 alpha 不支持、HEVC alpha 虽可播但更贵）。
   - 角色包规范里「透明视频」格式写为 HEVC alpha mp4；**不支持 VP9 alpha WebM**（spike 实测 opaque）。分层 PNG + 参数动画（PixiJS/Canvas）仍是默认必选格式，透明视频作为可选高级格式。
   - 原生视频层与 WKWebView 的分层合成（子窗口/子层）以及命中穿透、多显示器、锁屏暂停需在 v0.1 平台层一并实现并复验。
3. **需要用户手势的页内媒体**：WKWebView 中 `<video>` 播放（以及音频）需要一次真实用户点击；自动播放不可依赖。若未来做页内音频（TTS 等），也要在 `Window.m0` 桥接契约与交互设计里处理首次手势。
4. **内存**：所有场景 RSS 139–224 MB，距离 300 MB 预算有余量；仍需 10 分钟以上长测确认 WebGL/AVPlayer 不泄漏。

## 3. 环境与方法

- 宿主：`SpikeApp.swift`（AppKit 透明 `NSWindow`，`level = 3`，`ignoresMouseEvents=true`，`WKWebView` `drawsBackground=false` + `underPageBackgroundColor = .clear`；`mediaTypesRequiringUserActionForPlayback = []`；`WKUserContentController` 消息回传 JSONL）。
- 底窗：`--backdrop` 创建同 frame 的绿色不透明窗（`level-1`），用来判断透明区域是否真的透出下层（WebGL 透明画布 / 视频 alpha）。
- 页面：`web/spike.html`（scene=webgl / video / both）、`web/autoplay.html`（静态 `<video autoplay muted>` 手势实验）、`web/glmin.html`（裸 WebGL 最小页）。
- 素材：`generate-assets.sh` 用 ffmpeg 生成 512×512@30fps 4s 的 `yuva420p` 透明圆盘：`libvpx-vp9`（WebM，带 `alpha_mode=1`）与 `hevc_videotoolbox -tag:v hvc1`（MP4，alpha 质量 0.9）；PixiJS 8.24.0 UMD（MIT）从 jsDelivr 获取。
- 采样：`measure.sh` 启动 spike（3s 后寻找新出现的 `com.apple.WebKit*` XPC 进程），调用 M0 的 `tools/sampler.py`（外部 `ps` cputime 差分，100% = 1 核）记录进程树 + WebKit XPC 进程的 CPU 与 RSS；每场景 60s（glmin 45s）。
- 视觉验证：`screencapture -x -R40,40,860,700` 截取窗口区域，`tools/bin/pixel` 按逻辑点坐标采样像素颜色。
- 手势实验：`--simclick` 在 2.2s 向窗口发送合成 `NSEvent` 鼠标按下/抬起（WebKit 将其视为用户手势）。

## 4. 关键现象记录

1. **自动播放被拒**：`play()` 立即以 `NotAllowedError: The request is not allowed by the user agent or the platform in the current context...` 拒绝；`loadeddata`/`canplay` 正常（readyState=4），但 `paused=true`。排除 file:// 与 http://127.0.0.1 差异（两者一致）、排除 `muted` 属性（`defaultMuted=true` + 标记属性一致）、排除窗口激活态（accessory 与 `.regular` 激活都一致），并确认 `webView.configuration.mediaTypesRequiringUserActionForPlayback.rawValue == 0`。合成窗口点击后 `click` 事件触发，`play()` 立即 resolve 并进入 `playing`。
2. **VP9 alpha WebM**：WebKit `canPlayType('video/webm; codecs="vp9"')` 为 `probably`，播放正常，但透明通道被忽略：截图中视频元素 320×320 区域整体为不透明粉色（235,143,221），与底窗绿色（89,189,84）无关；canvas 读回 alpha 全 255。
3. **HEVC alpha MP4**：页内 `<video>` 手势后播放，透明区透出底窗绿色；canvas 读回透明占比 0.881、四角 `[0,0,0,0]`，说明 WebKit 正确解码 VideoToolbox alpha 并合成。
4. **AVPlayerLayer**：`AVQueuePlayer` + `AVPlayerLooper` + `AVPlayerLayer`（`videoGravity=.resizeAspect`）放在透明子窗口（`level+1`），无需手势直接播放，截图为绿色底窗上的浅蓝圆盘（无任何不透明矩形）；70s 内 17 次循环正常。
5. **WebGL**：`gl.getParameter(UNMASKED_RENDERER_WEBGL) = "Apple GPU"`、`WebGL 2.0`、`MAX_TEXTURE_SIZE=16384`；PixiJS `preference:'webgl'` 初始化后 `renderer.gl` 存在；自管 rAF 循环（`frameInterval - 4ms` 容差）稳定 29.9–30fps。
6. **裸 WebGL 最小页也 ~11% CPU**：单四边形、无外部库、30fps，WebContent 5.06% + GPU 2.79% + 宿主 3.31%。这解释了为什么 Pixi 场景无论全窗还是小画布都在 13% 左右：固定呈现开销占主导，与画布像素数/精灵数量关系不大（在 860×700@2x 规模下）。

## 5. 未验证 / 限制

- AVPlayerLayer 场景未统计 VideoToolbox / 系统媒体解码辅助进程（若存在），真实 CPU 可能略高于 15.7%；需在 v0.1 用 `ps` 全量或 `powermetrics` 复核。
- WebGPU 仅探测 adapter 可用，未测渲染性能与稳定性；WebCodecs 也未测实际解码。
- 真实 PixiJS 角色运行时（分层角色、遮罩、滤镜、粒子）、Live2D/Spine 运行时未测。
- 音频只创建 `AudioContext`（suspended），未验证出声与手势后状态；TTS/音频延迟未测。
- 长时（>10 分钟）WebGL/AVPlayer 内存与 CPU 漂移、锁屏/遮挡/睡眠时 WebGL 是否自动停 rAF（页内 `visibilitychange`/rAF 行为已在 M0 对 Canvas2D 验证，WebGL 需复测）。
- 透明视频的色边/预乘 alpha 在浅色/深色壁纸上的观感未系统评估（本次只验证通道正确性）。
- 采样系统负载未做空载基线标定；跨会话绝对 CPU 可能有 ±1–2pp 波动。

## 6. 复现

```bash
cd prototypes/m0-wkwebview-spike
./generate-assets.sh                     # 生成 web/assets 的 webm/mp4/pixi.min.js
swiftc -O SpikeApp.swift -o m0-spike -framework Cocoa -framework WebKit -framework AVFoundation -framework QuartzCore
swiftc -O tools/pixel.swift -o tools/bin/pixel

# 视觉：WebGL + 透明合成（绿色底窗）
./m0-spike --scene=webgl --backdrop --duration=10 --label=caps --stats=artifacts/caps.jsonl &
sleep 4; screencapture -x -R40,40,860,700 artifacts/webgl-region.png

# 页内 <video>：本地 HTTP + 合成点击（alpha 探针需同源，故用本地 HTTP）
(cd web && python3 -m http.server 8791 --bind 127.0.0.1 &)
./m0-spike --url http://127.0.0.1:8791/spike.html --page=spike.html --scene=both --video=mp4 --backdrop --active --simclick --duration=12 --label=both

# 原生 AVPlayerLayer
./m0-spike --scene=none --backdrop --avplayer=assets/spinner-alpha.mp4 --duration=10 --label=av

# 性能采样（60s）：webgl / webgl-small / glmin / both / webgl-avnative
./measure.sh webgl-spike 60 -- --scene=webgl --duration=70
./measure.sh webgl-small 60 -- --scene=webgl --canvas=small --count=24 --duration=70
./measure.sh glmin 45 -- --page=glmin.html --scene=none --duration=55
```

参数：`--scene webgl|video|both|none`、`--video mp4|webm`、`--page <file>`、`--url <baseURL>`、`--canvas small`、`--count N`、`--avplayer <path>`、`--backdrop`、`--active`、`--simclick`、`--x/--y/--w/--h`（左上角原点逻辑点）、`--duration`、`--stats`、`--label`。

## 7. 证据索引（docs/research/evidence/）

| # | 文件 | 内容 |
| --- | --- | --- |
| 15 | `15-wkwebview-webgl-pixi.jpg` | WKWebView 中 PixiJS(WebGL) 48 sprites 渲染在透明窗口上（绿色为底窗，透出即透明正确） |
| 16 | `16-wkwebview-hevc-alpha-avplayerlayer.jpg` | 原生 AVPlayerLayer 播放 HEVC alpha 视频：只有圆盘可见，无矩形底 |
| 17 | `17-wkwebview-vp9-alpha-opaque.jpg` | 页内 `<video>` 播放 VP9 alpha WebM：透明区域变成不透明粉色矩形（alpha 丢失） |
| 18 | `18-wkwebview-hevc-alpha-video.jpg` | 页内 `<video>`（手势后）播放 HEVC alpha mp4：透明区域透出底窗（alpha 正确） |
| — | `wkwebview-spike-summary.json` | 能力清单、各场景 CPU/RSS/帧率与进程拆分、兼容性结论、限制 |
