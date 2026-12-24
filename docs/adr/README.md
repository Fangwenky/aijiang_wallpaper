# 架构决策记录（ADR）

| 编号 | 标题 | 状态 |
| --- | --- | --- |
| [0001](0001-macos-window-strategy.md) | macOS 舞台窗口策略：桌面层透明窗口为默认，置顶浮窗为可选，原壁纸不可被修改 | Accepted（基于 M0 实测） |
| [0002](0002-shell-electron-vs-native-wkwebview.md) | 舞台外壳选型：Electron vs 原生 Swift 舞台进程 + WKWebView | Accepted（2026-12-22 已确认切换原生；渲染 spike 已完成） |
| [0003](0003-renderer-backend-and-render-path.md) | 舞台渲染后端与渲染路径：默认 CSS 合成后端，PixiJS/Canvas2D 可选；原生命中掩码与本地只读 scheme | Accepted（2026-12-22，基于 v0.1 迭代 1 实测） |
| [0004](0004-bubble-affection-video.md) | 气泡附着桌面层 DOM、台词包宿主注入、SQLite 好感度、原生 AVPlayerLayer 透明视频与性能口径 | Accepted（2026-12-22，基于 v0.1 迭代 2 实测） |
| [0005](0005-agent-connector-settings.md) | Agent 连接器（AF_UNIX Socket + 状态文件兜底 + Claude Code hooks）与原生 AppKit 设置面板 | Accepted（2026-12-22，v0.1 迭代 3） |
| [0006](0006-self-drawn-wallpaper-default.md) | 默认壁纸形态改为自绘壁纸层（整屏 Core Animation 主题背景 + WKWebView 同窗合成） | Accepted（2026-12-22，v0.1 迭代 4；取代 ADR-0001 决策 1/3） |
| [0007](0007-local-character-packs.md) | 用户本地角色包目录、严格校验、合并优先级与显示规则 | Accepted（2026-12-22，v0.1 迭代 5） |
| [0008](0008-settings-swiftui-night-glass.md) | 设置窗口/首次引导改为 SwiftUI 夜航玻璃风格；菜单栏重组、统一反馈与 UI 偏好独立存储 | Accepted（2026-12-23，v0.1 迭代 6） |
| [0009](0009-wallpaper-visual-night-glass.md) | 壁纸渲染层视觉升级：深色玻璃气泡、Agent 状态 HUD、升级卡与点击反馈、主题强调色联动（含性能数据与降级路径） | Accepted（2026-12-23，v0.1 迭代 7） |
| [0010](0010-schedule-activities.md) | 活动与日程：待机活动、番茄钟、定时提醒、空闲休息与系统通知（配置 schema v4、设置「日程」页、渲染层容器动画与性能数据） | Accepted（2026-12-23，v0.2 迭代 8） |
| [0011](0011-codex-notify-mcp-server.md) | Codex notify 适配器与 stdio MCP Server（白名单载荷解析、配置生成预览/确认/冲突保护、JSON-RPC 2.0 工具、共享事件分发、通用状态文件与设置 Agent 联动页） | Accepted（2026-12-23，v0.2 迭代 9） |
| [0012](0012-llm-chat-enhancement.md) | 可选 LLM 对话增强（OpenAI 兼容端点、Keychain 存 Key、宿主代发请求与本地回退、单飞/冷却/退避/限流、config schema v5、设置「陪伴」页 AI 对话卡片） | Accepted（2026-12-23，v0.2 迭代 10） |
| [0013](0013-dynamic-character-runtime.md) | 动态角色运行时：角色包 v2（分层表情/弹簧物理/动态 WebP 与精灵表片段/状态映射）、默认展示本地动态 AI 娘与显式选择标记、Live2D 离线烘焙、许可边界 | Accepted（2026-12-23，v0.3 迭代 1） |
| [0014](0014-metal-single-pass-scene-rendering.md) | 原生 Metal 单 pass 动态场景渲染：温馨二次元生活场景 `sunlit-study`、状态/时段联动、S0–S3 降级、旧主题迁移与性能口径 | Accepted（2026-12-23，v0.3 迭代 2） |
| [0015](0015-illustrated-scene-art.md) | 场景主美术升级为 AI 精绘插画底图 + Metal 动态层：`sunlit-study` 三时段变体与独立睡猫贴图、资源压缩与打包、缺资源回退程序化、6 draw calls 与性能口径 | Accepted（2026-12-24，v0.3 迭代 3） |
| [0016](0016-absolute-cpu-time-performance.md) | 绝对 CPU 时间性能口径（ms/s）与自适应预算：挂起/电池/锁屏/遮挡/空闲真正停掉片段解码与渲染、动态 WebP 需求驱动（`clip-self`）、渲染层 10 ms/s 与场景 18 ms/s 自适应预算、定时器合并与 1Hz 心跳、`--simulate-idle` 测试钩子 | Accepted（2026-12-24，v0.3 迭代 4） |

格式：背景 → 决策 → 依据（实测）→ 后果 → 备选。
