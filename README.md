# AI 酱壁纸引擎（aijiang_wallpaper）

把主流大模型的拟人化「AI 娘」放到电脑桌面上，做成活的动态壁纸：她会在桌面上活动、偶尔说说话、和你培养好感度，还能在你用本机 Agent 工具干活时，直接在壁纸上展示工作状态。

> **当前状态：v0.1 迭代 1 完成（2026-12-22）：舞台外壳 + 角色舞台 + 性能过关**
> 已落地原生 Swift 桌面层舞台宿主（AppKit 透明窗口 + WKWebView）、共享 TS 渲染层与自研开放角色包格式 v1（含原创程序绘制占位角色包，无第三方素材）。
> 性能实测（macOS 27 arm64，主屏 1512×982@2x，单角色，外部 cputime 口径）：默认 CSS 合成后端待机 30fps **CPU 约 5.1%、内存 137–175 MB、fps 30.6**，满足 CPU ≤8% / 内存 ≤300 MB 硬预算；PixiJS WebGL 12.20%、Canvas2D 8.26% 超/略超预算，故默认改 CSS 并保留 `--renderer pixi|canvas` 可选（[ADR-0003](docs/adr/0003-renderer-backend-and-render-path.md)，未放宽预算）。10 分钟长测 CPU 4.96% / 内存 127.3 MB / fps 30.6；空闲 0fps 0.34%、遮挡 0.23%、模拟锁屏 0.24%、停用 0%、电池 15fps 4.27%。多状态数据见 [v0.1 迭代 1 报告](docs/research/v0.1-iter1-stage.md)。
> 停用、正常退出、`kill -9` 后桌面恢复本机原壁纸（无残留窗口/进程，壁纸 Store 文件未改）；远程导航拦截、无网络端口、依赖审计 0 漏洞。透明视频（HEVC with alpha）格式已定义与校验，原生 `AVPlayerLayer` 播放推迟到下一迭代；真实锁屏/睡眠唤醒、Stage Manager、物理外接屏等列遗留项。
> M0 实测与原型保留在 `prototypes/`，报告见 [docs/research/](docs/research/)、决策见 [docs/adr/](docs/adr/)、规划见 [docs/PLAN.md](docs/PLAN.md)。

## 快速开始（本机构建与运行）

环境：macOS 13+（开发机 macOS 27 arm64）、Xcode Command Line Tools（Swift 5.9+）、Node.js + pnpm 12。

```bash
pnpm install
bash scripts/build-all.sh      # 渲染层 typecheck + 单测 + Vite 构建 + Swift release 编译 + 组装 dist/Aijiang.app
bash scripts/run-stage.sh      # 启动舞台（菜单栏出现「AI」图标，默认桌面层窗口 + 原创占位角色）
```

常用参数（完整列表见 `apps/desktop/Sources/AijiangStage/Options.swift`）：

- `--character <pack-id>`：切换 `resources/characters/` 下已打包角色（也可用菜单栏「角色」子菜单；默认 `aijiang-original-default`）
- `--renderer auto|css|pixi|canvas`：渲染后端（`auto` 默认 → `css`）
- `--fps 30`、`--idle-sec 60`、`--level desktop|floating`、`--display main|<id>`、`--stats <path.jsonl>`、`--duration <sec>`、`--start-disabled`
- 测试钩子：`--simclick <delay>`、`--test-remote-nav <delay>`、`--ignore-battery`、`--ignore-occlusion`、`--simulate-battery`、`--simulate-lock`、`--no-tray`、`--no-hotkeys`、`--verbose`

控制方式：

- 菜单栏「AI」图标：查看状态摘要、暂停/继续、停用/启用、切换角色、退出。
- 全局快捷键（Carbon `RegisterEventHotKey`，无需辅助功能权限）：`⌥⌘D` 停用/启用（停用即销毁舞台窗口），`⌥⌘P` 暂停/继续。
- 停用、正常退出（菜单/`SIGTERM`/`SIGINT`）与异常退出（`kill -9`）后桌面即本机原壁纸；应用不调用系统壁纸 API、不写壁纸文件。
- 配置文件：`~/Library/Application Support/Aijiang/config.json`（目录 0700、文件 0600；仅角色/渲染后端/帧率/空闲阈值，无密钥）。
- 开发测试：`pnpm typecheck`、`pnpm test:renderer`、`pnpm build`；性能采样器 `scripts/perf/measure.py`（复现命令见 v0.1 迭代 1 报告）。

## 这是什么

和普通「动态壁纸软件」不同，AI 酱壁纸引擎不只是一个会动的背景：

- **拟人角色**：角色是舞台的主角，有表情、动作、待机行为和性格。
- **养成与陪伴**：好感度、对话气泡、日程与活动，让角色随着相处发生变化。
- **Agent 工作状态层**：连接电脑上的主流 Agent 工具（Claude Code、Codex 等），在壁纸上实时显示「她在干活 / 在思考 / 等你确认 / 完成了」。

## 已定的产品原则

- **桌面动态壁纸是默认形态**：角色以透明桌面层窗口叠在系统壁纸之上、桌面图标之下，不接管系统壁纸。
- **原壁纸保障**：角色不启动、被停用（暂停/停用开关）、退出或异常崩溃时，桌面就是本机原壁纸——应用不修改系统壁纸设置、不替换或写入壁纸文件。
- **性能优先（硬约束）**：待机 CPU 平均 ≤ 8%、稳定内存 ≤ 300 MB，遮挡/锁屏/空闲/电池供电时自动降帧或暂停；性能预算不达标不得进入下一阶段。
- **安全与隐私默认**：Web 内容仅在 WKWebView 沙箱化 WebContent 进程加载本地打包内容（自定义只读 scheme + 严格 CSP、禁止远程导航/iframe），桥接只暴露白名单消息；连接器只走本机 Unix Socket（0600）与用户目录状态文件、不开放网络端口；API Key 只存 Keychain；默认无遥测、最小采集；依赖锁定与审计；更新需签名校验；最小系统权限。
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
| M0 技术预研 ✅ | 已完成：桌面层窗口/穿透命中/多显示器/全屏/Mission Control 实测通过；原壁纸恢复（停用/退出/崩溃）逐像素验证通过；性能对比后用户确认切换原生 Swift + WKWebView（ADR-0002 Accepted）；渲染兼容性 spike 完成（WebGL/PixiJS 可用、CPU 待优化；透明视频走原生 AVPlayerLayer + HEVC alpha；VP9 alpha WebM 不支持）；Stage Manager、真实锁屏/睡眠唤醒待人工补测 |
| v0.1 MVP | macOS 单角色：角色舞台 + 本地气泡 + 基础好感度 + Claude Code Hook / 通用 CLI 状态展示 + 设置面板与菜单栏（含暂停/停用开关）。**迭代 1 完成（2026-12-22）：原生 Swift 舞台外壳 + 角色舞台（角色包 v1 + 分层 PNG 参数动画）+ 性能过关（5.1% CPU / 137–175 MB，见 [报告](docs/research/v0.1-iter1-stage.md)）；气泡、好感度、Agent 连接器、设置面板与透明视频在后续迭代** |
| v0.2 | 活动与日程、更多 Agent 连接器、LLM 对话、桌宠互动、置顶浮窗陪伴模式、多显示器 |
| v1.0 | GitHub Releases + DMG 签名公证分发、角色包管理、模块 SDK、可选 Live2D 适配器、多角色 |

## 技术路线（已定，基于 M0 实测与渲染 spike）

- **客户端外壳**：**原生 Swift 舞台进程（AppKit 桌面层透明窗口） + WKWebView 渲染**（2026-12-22 用户确认，[ADR-0002](docs/adr/0002-shell-electron-vs-native-wkwebview.md) Accepted）。依据：Electron 未满足性能硬预算（CPU 9.6%、内存 365 MB，空窗口下限 305 MB）；同渲染页原生原型达标（CPU 7.75%、内存 122 MB、29.9fps）。Web 渲染层（TS/PixiJS/角色包）保留；Electron 原型保留为对照与回退
- **角色渲染**：自研轻量角色运行时 + 可插拔后端——**默认 CSS 合成后端**（`<img>` 分层仅更新动层 transform，待机 CPU ~5.1%，ADR-0003）；PixiJS WebGL 保留为可选（`--renderer pixi`，实测 12.2% 超预算）；Canvas2D 可选（8.26%）；开放角色包格式 v1（分层 PNG/WebP + 参数动画，`video` HEVC with alpha 字段已定义校验，播放推迟到下一迭代，由原生 `AVPlayerLayer` 承载）；Live2D / Spine 作为不内置的可选适配器（v1.0）
- **Agent 接入**：本地 CLI + Unix Socket（0600）+ MCP Server + 各工具 Hook/Notify 适配器；不开放网络端口
- **平台顺序**：macOS（arm64）优先，Windows 在 v1.0 之后评估
- **分发**：GitHub Releases + DMG（Developer ID 签名、公证；自动更新需签名校验）

## 文档

- [项目规划（docs/PLAN.md）](docs/PLAN.md)：产品定位、平台可行性、技术选型与架构、模块清单、里程碑、目录结构、风险与合规、已定事项
- [M0 技术预研报告（docs/research/m0-macos-window.md）](docs/research/m0-macos-window.md)：macOS 27 上的窗口层级、穿透/命中、多显示器、全屏/Stage Manager、睡眠唤醒与性能实测
- [WKWebView 渲染兼容性 spike 报告（docs/research/wkwebview-render-spike.md）](docs/research/wkwebview-render-spike.md)：WebGL/PixiJS、透明视频（HEVC alpha vs VP9 alpha）、自动播放策略、性能与实现约束
- [架构决策记录（docs/adr/）](docs/adr/)：[ADR-0001 窗口策略](docs/adr/0001-macos-window-strategy.md)（Accepted）、[ADR-0002 外壳选型](docs/adr/0002-shell-electron-vs-native-wkwebview.md)（Accepted，原生 Swift + WKWebView）
- [v0.1 迭代 1 报告（docs/research/v0.1-iter1-stage.md）](docs/research/v0.1-iter1-stage.md)：实现清单、多状态性能实测、原壁纸恢复、S1–S9 安全核对与遗留项；[角色包格式 v1（docs/character-pack-format.md）](docs/character-pack-format.md)
- [ADR-0003 渲染后端与渲染路径](docs/adr/0003-renderer-backend-and-render-path.md)：默认 CSS 合成后端的实测依据与备选
- [M0 实测数据汇总（JSON）](docs/research/evidence/m0-metrics-summary.json)、[spike 数据汇总（JSON）](docs/research/evidence/wkwebview-spike-summary.json)、[迭代 1 数据汇总（JSON）](docs/research/evidence/v01-iter1-summary.json) 与 [证据截图](docs/research/evidence/)
- 原型：[Electron 原型说明](prototypes/m0-electron/README.md)、[原生 WKWebView 对比原型说明](prototypes/m0-native-wkwebview/README.md)、[WKWebView 渲染 spike 原型说明](prototypes/m0-wkwebview-spike/README.md)

## 素材与合规声明

- 本项目**不内置任何受版权保护的模型形象、同人素材、字体或音频**；M0 原型中的占位角色是程序绘制的原创简单形象。
- 角色包素材由用户自备，或使用明确可授权的资源；角色包与引擎本体分离分发。
- 涉及第三方模型品牌、Live2D / Spine 等技术与素材授权时，遵守相应许可协议，详见规划文档「风险与合规」章节。
- 应用不修改系统壁纸设置、不替换或写入壁纸文件；停用、退出或崩溃后桌面恢复为本机原壁纸。
- 默认无遥测、无网络请求、最小采集；所有用户数据仅本地存储。

## 许可证

引擎代码采用 [MIT 许可证](LICENSE)（Copyright (c) 2026 Fangwenky）。MIT 仅覆盖引擎代码；角色素材、模型、字体、音频不在本许可证范围内。
