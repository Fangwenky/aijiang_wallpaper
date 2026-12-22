# ADR-0002：舞台外壳选型（Electron vs 原生 Swift 舞台进程 + WKWebView）

- 状态：**Accepted — 已确认切换**（2026-12-22 用户答复「接受切换原生」；基于 M0 实测与随后的渲染兼容性 spike）
- 相关：`docs/research/m0-macos-window.md` §3.5–3.6、§4；`docs/research/wkwebview-render-spike.md`（ADR-0002 后续 spike）；`docs/PLAN.md` §2.2 / §3.1 / §8
- 决策影响：v0.1 MVP 的舞台外壳（原生 Swift 舞台进程 + WKWebView）、模块宿主语言、透明视频承载方式、渲染器性能优化与复测计划

## 背景

用户把性能定为**硬约束**：待机 CPU 平均 ≤ 8%（Apple Silicon，Activity Monitor 口径）、稳定内存 ≤ 300 MB、遮挡/锁屏/空闲/电池供电时降帧或暂停。PLAN 要求 M0 用实测数据决定是否继续使用 Electron；若 Electron 透明窗口实测明显不达标，必须给出 Tauri 2 或「原生舞台进程 + Web 渲染」的对比原型与切换建议并写 ADR。

## 实测数据（同一渲染页：`stage.html/stage.js`，1512×982@2x，单屏单角色，占位 Canvas2D，target 30fps，浮层可见）

| 指标 | 预算 | Electron 45.8.2 | 原生 Swift + WKWebView |
| --- | --- | --- | --- |
| CPU（进程树 cputime 差分，均值，120s/90s） | ≤ 8% | **9.60%**（max 10.49%；关命中轮询 8.55%） | **7.75%**（max 8.2%） |
| 内存 RSS（进程树之和，均值） | ≤ 300 MB | **364.9 MB**（357–370；空透明窗口下限 **305.3 MB**） | **122.3 MB**（120.9–124.2） |
| 实测帧率 | 30 fps 上限 | 28.3 fps（27–29） | 29.9 fps（稳态 29–31） |
| 结构 | — | 4 进程（Browser 135 MB + GPU 68 + Utility 41 + Renderer 105） | 4 进程（宿主 60 MB + WebKit GPU 23 + WebContent 27 + Networking 12） |

补充：空闲 1fps 时 Electron CPU 0.98%（外部口径）、模拟锁屏 0.38%、全屏遮挡 0.06%；内存不随状态显著下降（346–355 MB）。

## 决策

**推荐把舞台外壳切换为「原生 Swift 舞台进程（AppKit `NSWindow` 桌面层透明窗口）+ `WKWebView` 渲染」**，并保留现有 Web 渲染页、TypeScript/PixiJS 角色运行时、设置面板等 Web 资产；Electron 原型保留为对照与回退实现，通过同一 `window.m0` 桥接契约共享渲染层。

理由：
1. Electron **内存结构性超预算**：空透明窗口已 305 MB > 300 MB，任何渲染优化都无法达标；带角色 365 MB（+22%）。
2. Electron CPU 9.60% > 8%，即使去掉命中轮询仍 8.55%；原生 7.75% 满足预算（余量 0.25pp）。
3. 原生原型已实测达到 29.9 fps 与 122 MB，且桌面层窗口能力（§ADR-0001）在原生侧同样成立（`kCGDesktopWindowLevel`）。
4. WKWebView 与 Tauri 2 使用同一系统 WebView，原生原型相当于 Tauri 2 的 Web 渲染侧上限数据；Tauri 2 还需引入 Rust 宿主与额外窗口插件代码，收益不明确，故不作为首选。

条件与边界：
- 若用户认为可放宽硬约束（内存 ≥ 450 MB 且接受 CPU 约 9.6%，或愿意等 WebGL 渲染器上线后复测），可保留 Electron；此时需用户显式修改 PLAN 预算，不默认放宽。
- 若 v0.1 的 WKWebView 渲染兼容性/性能验证失败（spike 已通过兼容性，WebGL CPU 仍待优化，见下节），回退 Electron 并把预算问题重新提交用户决定。

## 用户确认与实施约束（2026-12-22）

- **用户已确认**：接受把舞台外壳切换为「原生 Swift 舞台进程 + WKWebView」（Electron 原型保留为对照与回退，不再作为默认实现路径）。
- **渲染兼容性 spike 已完成**（详见 `docs/research/wkwebview-render-spike.md`，原型 `prototypes/m0-wkwebview-spike/`）：
  - ✅ **WebGL2 + PixiJS(WebGL) 可用**（Apple GPU、WebGL 2.0、30fps 稳定 29.9fps，透明窗口合成正确）；WebGPU adapter、WebCodecs `VideoDecoder`、`OffscreenCanvas`、`requestVideoFrameCallback` 均可用；内存 139–224 MB（满足 ≤300 MB）。
  - ⚠️ **CPU 预算风险**：PixiJS WebGL 场景 12.97–13.37% CPU；连裸 WebGL 最小页（1 个四边形，800×1000 backing，30fps）也要 11.19% —— WKWebView 的 WebGL 呈现链路存在约 11% 的固定开销（WebContent 5.06% + 宿主 3.31% + GPU 2.79%），高于待机 ≤ 8% 预算。v0.1 必须带真实角色运行时做专项优化与复测；若优化后仍不满足，**不得默认放宽预算**，需把选项（调整待机帧率/预算、或回退方案）提交用户决定。
  - ❌ **WKWebView 页内 `<video>` 不能自动播放**：即使 `mediaTypesRequiringUserActionForPlayback = []`、muted、autoplay 且窗口激活，`play()` 仍 `NotAllowedError`；一次真实用户点击后才可播放（音频同理）。
  - ❌ **VP9 alpha WebM 不支持透明**：可播放但 alpha 通道被忽略，透明区渲染为不透明矩形（证据 17）。
  - ✅ **HEVC with alpha（hvc1）可由原生 `AVPlayerLayer` 正确透明播放**：无需手势、循环正常（70s 内 17 次回绕）；比页内 `<video>` 便宜（同场景 15.70% vs 20.18% CPU、170.3 vs 223.9 MB；AVPlayerLayer 采样未含 VideoToolbox 辅助进程）。
- **因此实现约束**：
  1. 角色主渲染 = WKWebView 内 PixiJS/Canvas 分层渲染；透明视频层 = Swift 宿主内的 `AVPlayerLayer`（HEVC alpha mp4），与 WebView 分层合成，**不把透明视频交给页内 `<video>`**。
  2. 角色包「透明视频」格式定为 HEVC with alpha（`.mp4`/`hvc1`），不再规划 VP9 alpha WebM；分层 PNG + 参数动画为必选默认格式。
  3. 桥接契约 `window.m0` 用 `WKScriptMessageHandler`（白名单消息）+ 受限 `evaluateJavaScript` 替换 Electron preload；安全验收 S1/S2 按 WKWebView 等价控制执行（仅本地打包内容、无远程导航/iframe、Web 内容无原生能力、最小桥接面）。
  4. 待机帧率/静态零重绘/遮挡锁屏暂停等省电策略必须在 v0.1 平台层实现并复测；WebGL CPU 优化结果写入 v0.1 性能验收。

## 后果

正面：
- 待机内存与 CPU 均满足硬预算，电池续航与「不打扰」体验更可控；进程结构简单（单 Swift 宿主 + 系统 WebKit XPC）。
- 桌面层窗口、停用、托盘、快捷键盘直接用 AppKit 实现，少一层 Chromium 间接。

代价与风险（v0.1 前必须处理）：
1. **渲染兼容性未验证**：WKWebView 的 WebGL/WebGPU、透明 WebM（VP9 alpha）、音频、Live2D/Spine 运行时兼容性与 Chromium 不同；M0 只验证了 Canvas2D 占位渲染。**必须先做 spike**：同一 PixiJS 场景 + 透明视频在 WKWebView 里跑通并测性能。
2. **Web 侧能力需重新桥接**：Electron preload API（光标、状态推送、日志、帧率上报）要改为 `WKScriptMessageHandler` / `evaluateJavaScript`；主进程逻辑（状态机、存储、连接器宿主、WebSocket-free Unix Socket）在 Swift 侧或独立本地进程实现；TS 代码复用范围需要重新划分（建议：核心纯 TS 状态机/角色运行时保留，宿主与系统集成 Swift 化）。
3. **WKWebView 帧调度**：实测 rAF 约 30Hz 且抖动，原型需要容差 4 ms 才能稳定 30fps；正式实现用 `requestAnimationFrame` + 容差或定时器驱动。
4. **命中测试、停用、退出/崩溃清理、多显示器**：原生原型尚未实现，需按 ADR-0001 在 Swift 侧实现并复验（尤其 kill -9 后无残留）。
5. **跨平台**：Windows 支持（v1.0 后）需要另一套原生窗口层（或届时评估 Tauri 2 复用 Rust 宿主）；Electron 的跨平台性会失去。
6. 长测内存/唤醒泄漏、GPU 隔离占用、电池功耗仍未测（报告 §5），切换后在 v0.1 性能验收补齐。

## 备选

| 备选 | 评估 |
| --- | --- |
| 保留 Electron 45 | ❌ 内存下限 305 MB 已超 300 MB 硬预算；CPU 9.6% 超 8%；除非用户明确放宽预算 |
| Tauri 2（Rust 宿主 + WKWebView） | ⚠️ 与原生原型共用 WKWebView，内存预计同量级（未实测）；需评估 Tauri 2 在 macOS 27 上的桌面层窗口支持与 Rust 引入成本；作为原生方案回退选项 |
| 原生 Swift + WKWebView（推荐 → **已采用**，ADR Accepted） | ✅ 实测 CPU 7.75%、内存 122 MB、29.9 fps；spike 已验证 WebGL/PixiJS 兼容（CPU 待优化），透明视频改走原生 AVPlayerLayer + HEVC alpha |
| 原生 Swift + 自绘渲染（Metal/CoreAnimation） | 不评估：放弃 Web 角色生态与 Live2D/Web 技术栈，投入过大 |

## 后续行动

1. ✅ 用户已确认切换原生（2026-12-22）；PLAN §3.1 与 README 技术路线已同步。
2. ✅ 渲染兼容性 spike 已完成（`docs/research/wkwebview-render-spike.md`）：WebGL/PixiJS 可用，透明视频定为原生 `AVPlayerLayer` + HEVC alpha；WebGL CPU 偏高列为 v0.1 首要优化项。
3. ⏭️ v0.1 平台层实现：Swift 舞台宿主（桌面层窗口、命中穿透、停用/退出/崩溃清理、多显示器、锁屏/遮挡暂停）+ WKWebView 渲染层 + `window.m0` 桥接 + AVPlayerLayer 透明视频层；随后用真实角色运行时复测 30fps 待机 CPU/内存。
4. 人工补测：锁屏/睡眠唤醒、Stage Manager、显示桌面、真实点击、物理外接屏；以及 AVPlayerLayer 场景 VideoToolbox 辅助进程 CPU、10 分钟长测。
