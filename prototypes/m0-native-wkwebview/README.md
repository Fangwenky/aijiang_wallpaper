# M0 对比原型 · 原生 Swift 舞台进程 + WKWebView

> 仅用于 M0 外壳对比（ADR-0002），不是产品实现。只实现了透明窗口 + 同一套舞台渲染页 + 帧率统计，未实现命中测试/停用/托盘/快捷键。

## 用途

在相同渲染页面（`../m0-electron/src/stage`）、相同窗口尺寸/DPR/帧率目标下，与 Electron 原型对比 CPU / 内存。结果见 [docs/research/m0-macos-window.md](../../docs/research/m0-macos-window.md) §3.6 与 [docs/adr/0002-shell-electron-vs-native-wkwebview.md](../../docs/adr/0002-shell-electron-vs-native-wkwebview.md)。

## 实现要点

- `NSWindow`：borderless、`isOpaque=false`、`backgroundColor=.clear`、`hasShadow=false`、`ignoresMouseEvents=true`、`collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]`。
- 层级：默认 `CGWindowLevelForKey(.desktopWindow) + 1`（原 -2147483623 → -2147483622，仍在 Finder 桌面图标 -2147483603 之下）；`--level floating` 用层级 3（与 Electron 浮层同条件对比）。
- `WKWebView`：`setValue(false, forKey: "drawsBackground")` + `underPageBackgroundColor = .clear`；通过 `WKUserScript` 注入 `window.m0` shim（getConfig/cursor/setHit/reportFps/reportClick/log/onState），`reportFps` 经 `WKScriptMessageHandler` 回传宿主。
- `--stats`：写 JSONL（meta/fps/occ/event）。进程树 CPU/内存用 `../m0-electron/tools/sampler.py` 采样（WebKit 的 WebContent/GPU/Networking 是 XPC 进程，需把启动前后新出现的 WebKit pid 通过 `--extra` 传入）。

## 运行

```bash
swiftc -O StageApp.swift -o m0-native -framework Cocoa -framework WebKit
./m0-native --level floating --frame 0,0,1512,982 --stage ../m0-electron/src/stage --stats ../m0-electron/artifacts/native.jsonl
```

参数：`--stats` / `--label` / `--level desktop|floating` / `--frame x,y,w,h` / `--stage <dir>` / `--fps 30`。

## 实测（2026-12-22，1512×982@2x，90s）

- fps 29.9（稳态 29–31）；CPU **7.75%**（max 8.2%，cputime 差分口径）；RSS **122.3 MB**（120.9–124.2）。
- 对照 Electron 45 同页面：CPU 9.60%、RSS 364.9 MB、fps 28.3。
- 注意：WKWebView 的 rAF 约 30Hz 且抖动，`stage.js` 需要 4ms 容差才能稳定 30fps（已调整）。

## 未验证 / 风险

WebGL/WebGPU、透明 WebM(VP9 alpha)、音频、Live2D/Spine 兼容性未测；命中测试、停用、退出清理、多显示器、锁屏暂停均未在此原型实现。
