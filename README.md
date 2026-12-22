# AI 酱壁纸引擎（aijiang_wallpaper）

把主流大模型的拟人化「AI 娘」放到电脑桌面上，做成活的动态壁纸：她会在桌面上活动、偶尔说说话、和你培养好感度，还能在你用本机 Agent 工具干活时，直接在壁纸上展示工作状态。

> **当前状态：v0.1 MVP 完成（2026-12-22，迭代 3 收尾）：Agent 连接器 + 最小设置窗口 + MVP 验收**
> 在迭代 1（原生 Swift 桌面层舞台宿主 + WKWebView 渲染、默认 CSS 后端）与迭代 2（气泡/好感度/透明视频）基础上，迭代 3 落地：① **Agent 连接器**：`aijiang-agent` CLI（emit / hooks claude-code / mcp 预留）+ 本机 AF_UNIX Socket（`~/.aijiang/run/aijiang.sock`，目录 0700 / socket 0600，同 uid 校验，无任何 TCP/UDP）+ 通用状态文件监听兜底（`~/.aijiang/agents/*.json`，0600 原子写、TTL 清理、去重、拒绝符号链接）+ Claude Code hooks 配置生成/预览 diff/显式 `--confirm` 备份合并（不自动改用户 `~/.claude`）+ 状态→角色动作/表情/小额气泡映射（1 秒内切换、TTL 自动回落、多会话聚合）+ done 加好感度经验；`summary` 默认丢弃，需设置窗口显式开启。② **最小设置窗口**（原生 AppKit 普通窗口 level 0、不置顶、可滚动，从菜单栏「设置…」打开）：角色包/渲染后端/待机帧率、气泡开关与频率、台词包覆盖、好感度查看与确认重置、连接器状态与 summary 开关、一键复制 Claude Code 3 步接入指引、隐私与数据目录、关于/版本；`config.json` schema v2 校验迁移/0700/0600（ADR-0005）。③ **MVP 验收**：逐条对照 PLAN §5 与 S1–S9 实测（详见 [docs/research/v0.1-mvp-acceptance.md](docs/research/v0.1-mvp-acceptance.md)）。
> **默认启动（`bash scripts/run-stage.sh` 无参数）是桌面层壁纸形态**：窗口层级 `-2147483622`（壁纸之上、Finder 图标之下、普通窗口之下），不抢焦点、不挡窗口；设置窗口仅在显式打开时出现且为普通 level 0 窗口；气泡、Agent 小额提示与视频都附着在桌面层窗口，没有独立置顶窗。`--level floating` 仅保留为显式测量/对照开关（启动写 warning），**不是默认形态，不要日常使用**。
> 性能实测（macOS 27 arm64，虚拟显示器 3200×2000@1x，默认桌面层，CSS + 气泡 + 好感度 + Agent 连接器，外部 cputime 口径）：待机 30fps 60 s **CPU 均值 7.21%、内存 157.4 MB（峰 173.4）、fps 30.1**；待机 10 分钟长测 **CPU 均值 7.56%（单点峰 8.89%）、RSS 峰 172.5 MB、fps 30.1**；空闲 0fps **0.47%**、遮挡 **0.30%**、模拟锁屏 **0.47%**、停用 **0.12%（RSS 53 MB）**、电池策略 15fps **6.08%**；Agent 活跃压力场景（每 2 s 切换状态持续 55 s）**8.09% / RSS 185.7 MB**（非待机口径，如实记录）。待机满足 CPU ≤8% / 内存 ≤300 MB 硬预算，未放宽预算（详见 [v0.1 MVP 验收报告](docs/research/v0.1-mvp-acceptance.md)）。
> 安全与恢复：连接器不开放网络端口（`lsof` 无 TCP/UDP）、默认无遥测/无网络（`sandbox-exec` 禁网实测可运行）、`summary` 默认关闭且日志脱敏；停用/正常退出/`kill -9` 后截图区域像素差 0.000、无残留窗口/进程、壁纸 Store md5 不变。真实锁屏/睡眠唤醒、Stage Manager、物理外接屏、真实电池功耗、Codex notify/MCP Server、Physical 文件选择面板点击留待后续/人工。
> **测试口径硬约束（2026-12-22）**：测试不得移动用户真实鼠标或注入系统级鼠标/键盘事件（禁止 `CGWarpMouseCursorPosition`、`CGEventPost`、cliclick、AppleScript 模拟点击等）；交互测试使用虚拟显示器默认桌面层 + 应用内测试钩子（`--simclick`、`--settings-selftest` 等）或单测；需要真实界面操作时使用宿主 Computer Use 受控方式，测试后清理进程/窗口/虚拟显示器。
> M0 实测与原型保留在 `prototypes/`，报告见 [docs/research/](docs/research/)、决策见 [docs/adr/](docs/adr/)、规划见 [docs/PLAN.md](docs/PLAN.md)、Agent 接入见 [docs/agent-connector.md](docs/agent-connector.md)。

## 快速开始（本机构建与运行）

环境：macOS 13+（开发机 macOS 27 arm64）、Xcode Command Line Tools（Swift 5.9+）、Node.js + pnpm 12。

```bash
pnpm install
bash scripts/build-all.sh      # 渲染层 typecheck + 单测 + Vite 构建 + Swift release 编译 + 组装 dist/Aijiang.app（含 aijiang-agent）
bash scripts/run-stage.sh      # 启动舞台（菜单栏「AI」图标；默认桌面层壁纸形态：壁纸之上、Finder 图标之下、普通窗口之下）
```

> **默认启动就是桌面层**（层级 `-2147483622`），不抢焦点、不挡普通窗口，气泡、Agent 提示与视频都附着在该桌面层窗口内；`--level floating`（层级 3）**仅用于显式测量/对照**（启动会写 warning），不是默认形态，不要日常使用。

接入 Agent 与打开设置（3 步接入 Claude Code 详见 [docs/agent-connector.md](docs/agent-connector.md)）：

```bash
# 1) 打开设置窗口（或点菜单栏「AI」图标 →「设置…」）；窗口内可改角色/渲染/帧率/气泡、
#    查看与重置好感度、看连接器状态、复制 Claude Code 3 步接入指引、切换 summary 采集。
./dist/Aijiang.app/Contents/MacOS/AijiangStage --open-settings

# 2) 预览 / 安全写入 Claude Code hooks（默认只展示 diff；--confirm 才先备份 .bak-<ts> 再合并写入）
AG='./dist/Aijiang.app/Contents/MacOS/aijiang-agent'
$AG hooks claude-code --target ~/.claude/settings.json            # 预览，不写文件
$AG hooks claude-code --target ~/.claude/settings.json --confirm  # 确认后备份并写入

# 3) 手动上报测试（Host 未启动时自动写 ~/.aijiang/agents/*.json 兜底）
$AG emit --source claude-code --session-id demo --state running_tool --tool-name Bash --project demo
$AG hooks claude-code            # 查看可复制的 hooks JSON
```

常用参数（完整列表见 `apps/desktop/Sources/AijiangStage/Options.swift`）：

- `--character <pack-id>`：切换 `resources/characters/` 下已打包角色（也可用菜单栏「角色」子菜单；默认 `aijiang-original-default`；视频演示包 `aijiang-original-video-demo`）
- `--renderer auto|css|pixi|canvas`：渲染后端（`auto` 默认 → `css`）
- `--fps 30`、`--idle-sec 60`、`--level desktop|floating`（floating 仅测量/对照）、`--display main|<id>`、`--stats <path.jsonl>`、`--duration <sec>`、`--start-disabled`
- 气泡：`--bubble-min <sec>`、`--bubble-max <sec>`、`--bubble-cooldown <sec>`、`--bubble-duration <ms>`、`--bubble-click-cooldown <sec>`、`--no-bubble`、`--dialogue <path.json>`
- 好感度：`--affection-db <path>`、`--reset-affection`、`--click-xp <n>`、`--companion-interval <sec>`、`--companion-xp <n>`
- 视频：`--no-video`（回退分层 PNG）
- Agent 连接器 / 设置：`--agent-home <dir>`（覆盖连接器目录，默认 `~/.aijiang`，测试用短路径）、`--open-settings`（打开设置窗口，测试钩子）、`--settings-selftest`（应用内设置自检，不注入 OS 输入）
- 测试钩子：`--simclick <delay>`、`--simclick-count <n>`、`--simclick-interval <sec>`、`--test-remote-nav <delay>`、`--ignore-battery`、`--ignore-occlusion`、`--simulate-battery`、`--simulate-lock`、`--no-tray`、`--no-hotkeys`、`--verbose`

控制方式：

- 菜单栏「AI」图标：查看状态摘要（含 Agent 聚合状态）、好感度等级摘要（「好感度 Lv.N · x/need XP（累计 total）」）与子菜单（互动次数/陪伴分钟/重置好感度…）、**设置…（⌘,）**、暂停/继续、停用/启用、切换角色、退出。
- 全局快捷键（Carbon `RegisterEventHotKey`，无需辅助功能权限）：`⌥⌘D` 停用/启用（停用即销毁舞台窗口），`⌥⌘P` 暂停/继续。
- 停用、正常退出（菜单/`SIGTERM`/`SIGINT`）与异常退出（`kill -9`）后桌面即本机原壁纸；应用不调用系统壁纸 API、不写壁纸文件。
- 配置文件：`~/Library/Application Support/Aijiang/config.json`（schema v2，目录 0700、文件 0600；角色/渲染后端/帧率/空闲阈值/气泡频率 `bubble`/台词覆盖 `dialoguePath`/连接器 `agentConnector.captureSummary`，无密钥；旧版自动迁移回写，损坏文件保留现场并记录错误）；台词覆盖优先级：`--dialogue` > 设置窗口选择 > `~/Library/Application Support/Aijiang/dialogue.json`。
- Agent 连接器目录：`~/.aijiang/run/aijiang.sock`（AF_UNIX，0600，目录 0700）与 `~/.aijiang/agents/*.json`（0600 原子写，目录 0700）；默认只采集状态枚举/工具名/项目目录名/时间戳，`summary` 默认丢弃；不监听网络端口。
- 好感度数据：`~/Library/Application Support/Aijiang/affection.sqlite`（0600；自动维护 `.bak`，损坏自动恢复/重建；菜单栏或 `--reset-affection` 重置）。
- 透明视频：`--character aijiang-original-video-demo` 体验原创 HEVC with alpha 演示（160×200@8fps，默认包仍纯 PNG）；视频不可用自动回退分层 PNG；素材生成 `bash scripts/generate-video-demo.sh`（需 ffmpeg，仅开发期）。
- 开发测试：`pnpm --dir packages/renderer typecheck`、`pnpm --dir packages/renderer test`（28 项）、`swift test --package-path apps/desktop`（23 项；仅装 Command Line Tools 的环境若报 Swift Testing 宏缺失，追加 `-Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing`）、`bash scripts/build-all.sh`；性能采样器 `scripts/perf/measure.py`（复现命令见 [v0.1 MVP 验收报告](docs/research/v0.1-mvp-acceptance.md)）。测试不得移动/注入真实鼠标键盘（见下）。
- **测试口径硬约束**：测试禁止移动用户系统光标或注入系统级鼠标/键盘事件（`CGWarpMouseCursorPosition`、`CGEventPost`、cliclick、AppleScript 模拟点击等）；交互行为用应用内测试钩子（`--simclick`、`--settings-selftest`、进程内 action 分发）或单测验证；必须真实界面操作时用宿主的 Computer Use 受控方式；性能/截图优先在虚拟显示器 + 默认桌面层，禁止在用户主屏弹浮窗，结束清理测试进程/窗口/虚拟显示器。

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
| v0.1 MVP ✅ | macOS 单角色：角色舞台 + 本地气泡 + 基础好感度 + Claude Code Hook / 通用 CLI 状态展示 + 设置面板与菜单栏（含暂停/停用开关）。**迭代 1 完成（2026-12-22）**：原生 Swift 舞台外壳 + 角色舞台（角色包 v1 + 分层 PNG 参数动画）+ 性能过关（[报告](docs/research/v0.1-iter1-stage.md)）。**迭代 2 完成（2026-12-22）**：气泡说话 + 基础好感度 + 透明视频（原生 AVPlayerLayer HEVC alpha、回退 PNG、原创演示包，[报告](docs/research/v0.1-iter2-bubble-affection-video.md)）。**迭代 3 完成（2026-12-22，MVP 收尾）**：Agent 连接器（`aijiang-agent` CLI、本机 Unix Socket、状态文件监听、Claude Code hooks 生成/预览/确认写入、状态映射/多会话聚合/TTL、done 经验）+ 原生 AppKit 最小设置窗口（菜单栏打开）+ 逐条对照 PLAN §5 验收与性能复测（[验收报告](docs/research/v0.1-mvp-acceptance.md)、[连接器文档](docs/agent-connector.md)、[ADR-0005](docs/adr/0005-agent-connector-settings.md)） |
| v0.2 | 活动与日程、更多 Agent 连接器、LLM 对话、桌宠互动、置顶浮窗陪伴模式、多显示器 |
| v1.0 | GitHub Releases + DMG 签名公证分发、角色包管理、模块 SDK、可选 Live2D 适配器、多角色 |

## 技术路线（已定，基于 M0 实测与渲染 spike）

- **客户端外壳**：**原生 Swift 舞台进程（AppKit 桌面层透明窗口） + WKWebView 渲染**（2026-12-22 用户确认，[ADR-0002](docs/adr/0002-shell-electron-vs-native-wkwebview.md) Accepted）。依据：Electron 未满足性能硬预算（CPU 9.6%、内存 365 MB，空窗口下限 305 MB）；同渲染页原生原型达标（CPU 7.75%、内存 122 MB、29.9fps）。Web 渲染层（TS/PixiJS/角色包）保留；Electron 原型保留为对照与回退
- **角色渲染**：自研轻量角色运行时 + 可插拔后端——**默认 CSS 合成后端**（`<img>` 分层仅更新动层 transform，ADR-0003）；PixiJS WebGL 保留为可选（`--renderer pixi`，实测 12.2% 超预算）；Canvas2D 可选（8.26%）；开放角色包格式 v1（分层 PNG/WebP + 参数动画；可选透明视频 HEVC with alpha 已由原生 `AVPlayerLayer` + `AVPlayerLooper` 承载，v0.1 迭代 2 落地）；气泡为桌面层窗口内 DOM，台词包格式 v1 由宿主注入；好感度为本地 SQLite（备份/损坏恢复）；Live2D / Spine 作为不内置的可选适配器（v1.0）
- **Agent 接入**：本地 `aijiang-agent` CLI + AF_UNIX Socket（0600，目录 0700，同 uid 校验）+ 状态文件兜底监听 + Claude Code hooks 适配器/生成器 + 角色状态映射/多会话聚合/TTL 回落（v0.1 已完成）；MCP Server（预留 `aijiang-agent mcp`）、Codex `notify` 与其他工具适配器留待 v0.2；不开放网络端口
- **设置窗口**：v0.1 采用原生 AppKit 普通窗口（level 0，不置顶，`ConfigStore` schema v2 校验迁移）；React/WKWebView 设置页留待 v0.2 按需演进（[ADR-0005](docs/adr/0005-agent-connector-settings.md)）
- **平台顺序**：macOS（arm64）优先，Windows 在 v1.0 之后评估
- **分发**：GitHub Releases + DMG（Developer ID 签名、公证；自动更新需签名校验）

## 文档

- [项目规划（docs/PLAN.md）](docs/PLAN.md)：产品定位、平台可行性、技术选型与架构、模块清单、里程碑、目录结构、风险与合规、已定事项
- [M0 技术预研报告（docs/research/m0-macos-window.md）](docs/research/m0-macos-window.md)：macOS 27 上的窗口层级、穿透/命中、多显示器、全屏/Stage Manager、睡眠唤醒与性能实测
- [WKWebView 渲染兼容性 spike 报告（docs/research/wkwebview-render-spike.md）](docs/research/wkwebview-render-spike.md)：WebGL/PixiJS、透明视频（HEVC alpha vs VP9 alpha）、自动播放策略、性能与实现约束
- [架构决策记录（docs/adr/）](docs/adr/)：[ADR-0001 窗口策略](docs/adr/0001-macos-window-strategy.md)（Accepted）、[ADR-0002 外壳选型](docs/adr/0002-shell-electron-vs-native-wkwebview.md)（Accepted，原生 Swift + WKWebView）
- [v0.1 迭代 1 报告（docs/research/v0.1-iter1-stage.md）](docs/research/v0.1-iter1-stage.md)：实现清单、多状态性能实测、原壁纸恢复、S1–S9 安全核对与遗留项；[角色包格式 v1（docs/character-pack-format.md）](docs/character-pack-format.md)
- [v0.1 迭代 2 报告（docs/research/v0.1-iter2-bubble-affection-video.md）](docs/research/v0.1-iter2-bubble-affection-video.md)：气泡/好感度/透明视频实现要点、虚拟屏桌面层性能实测、视频素材优化过程、S1–S9 与复现命令；[台词包格式 v1（docs/dialogue-pack-format.md）](docs/dialogue-pack-format.md)
- [ADR-0003 渲染后端与渲染路径](docs/adr/0003-renderer-backend-and-render-path.md)：默认 CSS 合成后端的实测依据与备选；[ADR-0004 气泡/好感度/透明视频与桌面层测试口径](docs/adr/0004-bubble-affection-video.md)；[ADR-0005 Agent 连接器与原生 AppKit 设置面板](docs/adr/0005-agent-connector-settings.md)
- [v0.1 MVP 验收报告（docs/research/v0.1-mvp-acceptance.md）](docs/research/v0.1-mvp-acceptance.md)：逐条对照 PLAN §5 与 S1–S9 的实测结果、性能复测表、设置面板自检、遗留项与 v0.2 建议
- [Agent 连接器文档（docs/agent-connector.md）](docs/agent-connector.md)：3 步接入 Claude Code、CLI 用法、Socket/状态文件协议、状态映射与聚合、隐私默认与常见问题
- [M0 实测数据汇总（JSON）](docs/research/evidence/m0-metrics-summary.json)、[spike 数据汇总（JSON）](docs/research/evidence/wkwebview-spike-summary.json)、[迭代 1 数据汇总（JSON）](docs/research/evidence/v01-iter1-summary.json)、[迭代 2 数据汇总（JSON）](docs/research/evidence/v01-iter2-summary.json)、[迭代 3 / MVP 数据汇总（JSON）](docs/research/evidence/v01-iter3-summary.json) 与 [证据截图](docs/research/evidence/)
- 原型：[Electron 原型说明](prototypes/m0-electron/README.md)、[原生 WKWebView 对比原型说明](prototypes/m0-native-wkwebview/README.md)、[WKWebView 渲染 spike 原型说明](prototypes/m0-wkwebview-spike/README.md)

## 素材与合规声明

- 本项目**不内置任何受版权保护的模型形象、同人素材、字体或音频**；M0 原型中的占位角色是程序绘制的原创简单形象。
- 角色包素材由用户自备，或使用明确可授权的资源；角色包与引擎本体分离分发。
- 涉及第三方模型品牌、Live2D / Spine 等技术与素材授权时，遵守相应许可协议，详见规划文档「风险与合规」章节。
- 应用不修改系统壁纸设置、不替换或写入壁纸文件；停用、退出或崩溃后桌面恢复为本机原壁纸。
- 默认无遥测、无网络请求、最小采集；所有用户数据仅本地存储。

## 许可证

引擎代码采用 [MIT 许可证](LICENSE)（Copyright (c) 2026 Fangwenky）。MIT 仅覆盖引擎代码；角色素材、模型、字体、音频不在本许可证范围内。
