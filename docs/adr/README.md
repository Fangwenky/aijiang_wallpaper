# 架构决策记录（ADR）

| 编号 | 标题 | 状态 |
| --- | --- | --- |
| [0001](0001-macos-window-strategy.md) | macOS 舞台窗口策略：桌面层透明窗口为默认，置顶浮窗为可选，原壁纸不可被修改 | Accepted（基于 M0 实测） |
| [0002](0002-shell-electron-vs-native-wkwebview.md) | 舞台外壳选型：Electron vs 原生 Swift 舞台进程 + WKWebView | Accepted（2026-12-22 已确认切换原生；渲染 spike 已完成） |
| [0003](0003-renderer-backend-and-render-path.md) | 舞台渲染后端与渲染路径：默认 CSS 合成后端，PixiJS/Canvas2D 可选；原生命中掩码与本地只读 scheme | Accepted（2026-12-22，基于 v0.1 迭代 1 实测） |
| [0004](0004-bubble-affection-video.md) | 气泡附着桌面层 DOM、台词包宿主注入、SQLite 好感度、原生 AVPlayerLayer 透明视频与性能口径 | Accepted（2026-12-22，基于 v0.1 迭代 2 实测） |

格式：背景 → 决策 → 依据（实测）→ 后果 → 备选。
