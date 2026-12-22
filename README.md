# AI 酱壁纸引擎（aijiang_wallpaper）

把主流大模型的拟人化「AI 娘」放到电脑桌面上，做成活的动态壁纸：她会在桌面上活动、偶尔说说话、和你培养好感度，还能在你用本机 Agent 工具干活时，直接在壁纸上展示工作状态。

> **当前状态：M0 技术预研已完成（2026-12-22），待确认外壳选型**
> 已记录用户拍板的五项决定（MIT、性能优先、桌面动态壁纸且停用/退出还原本机原壁纸、安全验收项、仅 GitHub Releases 分发）。
> M0 实测（macOS 27 arm64）：桌面层透明窗口策略通过——角色位于系统壁纸之上、桌面图标之下，停用/退出/崩溃后桌面与基线逐像素一致且系统壁纸设置未变。性能：Electron 45 待机 30fps CPU 9.60%、内存 365 MB（空窗口下限 305 MB），**未满足** 8% / 300 MB 硬预算；同渲染页的原生 Swift + WKWebView 原型 CPU 7.75%、内存 122 MB，**满足**预算 → [ADR-0002](docs/adr/0002-shell-electron-vs-native-wkwebview.md) 推荐切换外壳（Proposed，待确认）。
> 原型在 `prototypes/m0-electron/` 与 `prototypes/m0-native-wkwebview/`；实测报告见 [docs/research/m0-macos-window.md](docs/research/m0-macos-window.md)，决策见 [docs/adr/](docs/adr/)，规划见 [docs/PLAN.md](docs/PLAN.md)。功能实现尚未开始。

## 这是什么

和普通「动态壁纸软件」不同，AI 酱壁纸引擎不只是一个会动的背景：

- **拟人角色**：角色是舞台的主角，有表情、动作、待机行为和性格。
- **养成与陪伴**：好感度、对话气泡、日程与活动，让角色随着相处发生变化。
- **Agent 工作状态层**：连接电脑上的主流 Agent 工具（Claude Code、Codex 等），在壁纸上实时显示「她在干活 / 在思考 / 等你确认 / 完成了」。

## 已定的产品原则

- **桌面动态壁纸是默认形态**：角色以透明桌面层窗口叠在系统壁纸之上、桌面图标之下，不接管系统壁纸。
- **原壁纸保障**：角色不启动、被停用（暂停/停用开关）、退出或异常崩溃时，桌面就是本机原壁纸——应用不修改系统壁纸设置、不替换或写入壁纸文件。
- **性能优先（硬约束）**：待机 CPU 平均 ≤ 8%、稳定内存 ≤ 300 MB，遮挡/锁屏/空闲/电池供电时自动降帧或暂停；性能预算不达标不得进入下一阶段。
- **安全与隐私默认**：渲染进程 `contextIsolation` + `sandbox`、禁用 `nodeIntegration`；连接器只走本机 Unix Socket（0600）与用户目录状态文件、不开放网络端口；API Key 只存 Keychain；默认无遥测、最小采集；依赖锁定与审计；更新需签名校验；最小系统权限。
- **仅 GitHub Releases + DMG 分发**（不规划 Mac App Store）。

## 规划中的功能

- 🎭 **角色舞台**：默认桌面层透明窗口（桌面动态壁纸），可选置顶浮窗陪伴模式，支持多显示器
- 💬 **气泡对话**：偶尔说话、点击互动、可选的 LLM 对话（用户自备 API Key）
- 📅 **活动与日程**：待机活动、番茄钟、定时提醒、空闲状态感知
- 💗 **好感度培养**：互动、陪伴与 Agent 任务积累经验，解锁等级与台词
- 🔌 **Agent 连接器**：通过 CLI / Hook / MCP / 状态文件监听本机 Agent 工具的工作状态
- 🧩 **模块系统**：配置驱动的插件式模块，可开关、可扩展

## 路线图

| 阶段 | 目标 |
| --- | --- |
| M0 技术预研 ✅ | 已完成：桌面层窗口/穿透命中/多显示器/全屏/Mission Control 实测通过；原壁纸恢复（停用/退出/崩溃）逐像素验证通过；性能未达标的 Electron 与达标原生 WKWebView 原型已对比 → 窗口策略 ADR-0001 已定，外壳切换 ADR-0002 待确认；Stage Manager、真实锁屏/睡眠唤醒待人工补测 |
| v0.1 MVP | macOS 单角色：角色舞台 + 本地气泡 + 基础好感度 + Claude Code Hook / 通用 CLI 状态展示 + 设置面板与菜单栏（含暂停/停用开关） |
| v0.2 | 活动与日程、更多 Agent 连接器、LLM 对话、桌宠互动、置顶浮窗陪伴模式、多显示器 |
| v1.0 | GitHub Releases + DMG 签名公证分发、角色包管理、模块 SDK、可选 Live2D 适配器、多角色 |

## 技术路线（初步结论，以 M0 实测为准）

- **客户端外壳**：M0 实测 Electron 未满足性能硬预算（CPU 9.6%、内存 365 MB，空窗口下限 305 MB）；同渲染页的原生 Swift 舞台进程 + WKWebView 达标（CPU 7.75%、内存 122 MB）。**推荐切换为原生 Swift 舞台进程 + WKWebView 渲染（[ADR-0002](docs/adr/0002-shell-electron-vs-native-wkwebview.md)，待确认）**；Web 渲染层（TS/PixiJS/角色包）保留，Electron 原型作对照与回退
- **角色渲染**：PixiJS + 自研开放角色包格式（分层 PNG / 序列帧 / WebM 透明视频），Live2D / Spine 作为不内置的可选适配器（v1.0，按建议执行，用户未单独答复优先级）
- **Agent 接入**：本地 CLI + Unix Socket（0600）+ MCP Server + 各工具 Hook/Notify 适配器；不开放网络端口
- **平台顺序**：macOS（arm64）优先，Windows 在 v1.0 之后评估
- **分发**：GitHub Releases + DMG（Developer ID 签名、公证；自动更新需签名校验）

## 文档

- [项目规划（docs/PLAN.md）](docs/PLAN.md)：产品定位、平台可行性、技术选型与架构、模块清单、里程碑、目录结构、风险与合规、已定事项
- [M0 技术预研报告（docs/research/m0-macos-window.md）](docs/research/m0-macos-window.md)：macOS 27 上的窗口层级、穿透/命中、多显示器、全屏/Stage Manager、睡眠唤醒与性能实测
- [架构决策记录（docs/adr/）](docs/adr/)：[ADR-0001 窗口策略](docs/adr/0001-macos-window-strategy.md)、[ADR-0002 外壳选型](docs/adr/0002-shell-electron-vs-native-wkwebview.md)
- [M0 实测数据汇总（JSON）](docs/research/evidence/m0-metrics-summary.json) 与 [证据截图](docs/research/evidence/)
- 原型：[Electron 原型说明](prototypes/m0-electron/README.md)、[原生 WKWebView 对比原型说明](prototypes/m0-native-wkwebview/README.md)

## 素材与合规声明

- 本项目**不内置任何受版权保护的模型形象、同人素材、字体或音频**；M0 原型中的占位角色是程序绘制的原创简单形象。
- 角色包素材由用户自备，或使用明确可授权的资源；角色包与引擎本体分离分发。
- 涉及第三方模型品牌、Live2D / Spine 等技术与素材授权时，遵守相应许可协议，详见规划文档「风险与合规」章节。
- 应用不修改系统壁纸设置、不替换或写入壁纸文件；停用、退出或崩溃后桌面恢复为本机原壁纸。
- 默认无遥测、无网络请求、最小采集；所有用户数据仅本地存储。

## 许可证

引擎代码采用 [MIT 许可证](LICENSE)（Copyright (c) 2026 Fangwenky）。MIT 仅覆盖引擎代码；角色素材、模型、字体、音频不在本许可证范围内。
