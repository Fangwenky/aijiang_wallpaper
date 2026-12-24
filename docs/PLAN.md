# AI 酱壁纸引擎 · 项目规划

> 状态：规划稿 v11（2026-12-23，**v0.2 收尾验收完成**：全量单测（Swift 85 项 / 17 套件、渲染层 62 项 / 9 文件）/typecheck/build-all 与全部应用内自检通过；原壁纸恢复像素差 0.000、壁纸 Store md5 不变、无 TCP/UDP 监听、目录 0700/文件 0600、无残留进程；性能复测默认角色待机 30 s/60 s **8.91%/8.86%**（当前主机 load 2.7–2.9、WindowServer 40–45%，略超 ≤8% 预算 0.9pp，**未放宽预算**，判为环境基线漂移 + WebKit 渲染基础负载）、本地大立绘 7.83%/8.24%、内置视频演示包 11.04%/10.86%、RSS 全部 ≤224.5 MB、空闲 0.43%/锁屏 0.42%/遮挡 0.28%/电池 7.61% 达标；6 个已合并工作树与 7 个本地分支已清理只剩 main；早间验收截图包 `build/morning-review/`（24 张 + INDEX.md，不进 git）；验收报告 [docs/research/v0.2-acceptance.md](research/v0.2-acceptance.md)；待用户拍板：公开仓库 v01-iter5 第三方角色证据图清理、隐私页文案修正、待机 CPU 处置；此前 v0.2 迭代 10 完成：可选 LLM 对话增强——默认关闭且不联网，用户自备 OpenAI 兼容端点 + macOS Keychain 存 Key，宿主代发请求与本地回退，设置「陪伴」页「AI 对话（实验）」卡片，config schema v5，[ADR-0012](adr/0012-llm-chat-enhancement.md)；此前 v0.2 迭代 9 完成：Codex notify 适配器 + stdio MCP Server + 通用状态文件文档 + 设置 Agent 联动页更新，[ADR-0011](adr/0011-codex-notify-mcp-server.md)；此前 v0.2 迭代 8 完成：活动与日程——待机活动 / 番茄钟 / 定时提醒 / 空闲休息 + 设置「日程」页 + config schema v4，[ADR-0010](adr/0010-schedule-activities.md)；v0.1 迭代 7 完成：壁纸渲染层视觉升级——深色玻璃气泡 / Agent 状态 HUD / 点击与升级反馈 / 主题强调色联动 / 可访问性与性能复测，[ADR-0009](adr/0009-wallpaper-visual-night-glass.md)；迭代 6 完成按 [PRD 体验审视](product/prd-review.md) 与 [UI/UX 改版规范](design/ui-redesign.md) 的设置窗口（SwiftUI 夜航玻璃 5 页）、首次引导（5 步）、菜单栏信息架构与统一反馈，[ADR-0008](adr/0008-settings-swiftui-night-glass.md)，应用版本 0.2.0-dev）。此前 v0.1 迭代 5 完成用户本地角色包 [ADR-0007](adr/0007-local-character-packs.md)；默认壁纸形态保持自绘壁纸层动态壁纸 [ADR-0006](adr/0006-self-drawn-wallpaper-default.md)。已记录用户拍板的决定（MIT、性能优先、桌面动态壁纸且停用/退出/崩溃还原本机原壁纸、安全验收项、仅 GitHub Releases 分发；2026-12-22 迭代 4 起默认形态为**自绘壁纸层动态壁纸**，旧「透明叠加」降为内部对照），详见第 8 节。
> **v0.3 迭代 4 已完成（2026-12-24，绝对 CPU 时间口径性能优化）**：按用户要求改以**绝对 CPU 时间（ms/s）**建立口径并系统优化——采样器 `scripts/perf/measure.py` 新增进程树 `cpuMsPerSec`/`cpuMsPerFrame`/`cpuSecPerHour`/分进程 ms/s/`wakeupsPerSec`/powermetrics `energyPowerMean`/渲染层 `effectiveFps·level·workMs·clipDecode·driver`/场景线程 CPU，并修复末尾短窗口 `ps` 量化伪峰值；基线剖析默认动态角色 `deepseek-live` 82.0 ms/s（WebContent 42.9 = 52%，主要是 `ImageDecoder`/`ImageIO` 动画 WebP 解码 + 30fps rAF 样式布局绘制 + 常驻 setInterval；AijiangStage 30.2 = 37%，4Hz/1Hz 定时器 + 场景 1.1–2.1 ms/s + WebKit IPC/CA；WebKit GPU 9.0 = 11%）。优化：锁屏/遮挡/空闲/电池/暂停/停用统一 0fps 挂起（渲染层 `setSuspended` 释放片段 `src` 只留静态 poster、停 rAF/定时器、只上报一次 0fps；电池从 15fps 改为完全暂停）；动态 WebP 片段需求驱动（`clip-self`、rAF 0、1Hz 心跳，点击/状态变化/恢复临时起 rAF）；渲染层 `AdaptiveFrameBudget`（L0 30/L1 24/L2 20/L3 15/L4 15fps 关片段解码，JS 工作预算 10 ms/s、2s 窗口、慢帧比例 >0.3 降级、12s 迟滞升级）；场景 `backgroundCPUBudgetMsPerSec = 18 ms/s`（实测 `cpuMsPerFrame/cpuMsPerSec`）+ GPU 4/6ms、10s 滞回、>1.8× 直接 S2；移除渲染层常驻 setInterval、宿主 4Hz+1Hz+1Hz 合并为单 1Hz `housekeepingTick`；片段激活跳过隐藏层样式、延迟挂载源、`.suspended` 关闭 will-change/transition；新增 `--simulate-idle` 钩子。复测（虚拟显示器 displayID 53，3200×2000@1x，真实角色 17 包隔离副本，预热 5s/40s/3s，主机 load 5–7 噪声大，同场配对）：默认动态角色 **82.0 → 62.1 ms/s（−24.3%）**（重复配对 114.4→66.3 −42.0%、127.1→70.6 −44.5%，三轮均值 −38.5%）；仅背景（内置占位 v1 仍 rAF 30fps）69.5→74.1（+6.6%，四轮配对均值 +3.4% 噪声内持平）；锁屏 **59.9 → 1.2（−98.0%）**、电池 **82.9 → 1.2（−98.6%）**、遮挡 3.4 → 1.2（−64.7%）、空闲（`--simulate-idle`，基线取同 `targetFps=0` 路径）**59.9 → 1.2（−98.0%）**；唤醒默认 16.99→13.29/s、暂停态 ≤0.6/s，POWER 暂停态 0；RSS 峰值全部 ≤300MB（最高 271.4MB）；GPU 8 轮 S0 15fps 基线 1.939/p95 2.256ms、优化 2.039/2.766ms（均 ≤4ms，p95 差异判为主机争用噪声，shader/draw call/粒子未改），场景线程 CPU 0.105ms/帧、1.60ms/s；typecheck 通过、渲染层 **84 项 / 11 文件**、Swift **102 项 / 19 套件**全绿；[ADR-0016](adr/0016-absolute-cpu-time-performance.md)、[迭代 4 报告](research/v0.3-iter4-absolute-performance.md)。
> **v0.3 迭代 3 已完成（2026-12-24，暖阳书房 AI 精绘插画 + Metal 动态层）**：用 MiniMax 图片生成模型重做默认场景 `sunlit-study` 主美术——文生图 5 候选评估后选用 `v1-1`（node 477272270038095：暖奶油最治愈、窗台正中天然圆垫承接睡猫、右下圆形编织地毯承接角色锚点、左桌茶杯清晰、右灯/彩灯/风铃位置明确、无人物文字水印），以它为参考图编辑生成同构图傍晚/夜晚变体与独立睡猫，抠图裁剪为透明 `cat.png`；压缩入仓 `resources/scenes/sunlit-study/{afternoon,dusk,night}.jpg`（2560×1600，1.20/1.01/0.91MB）+ `cat.png`（720×523 RGBA 0.57MB，合计 3.68MB；源文件/生成记录在 `build/art-source/` 不进 git）；新增 `Scenes/IllustratedScene.swift`（时段权重 `SceneTimeOfDay.weights(hour:)`、猫贴图布局、资源定位与 RGBA8 纹理加载），`SceneShaders.swift` 新增 `sceneIllustrated`/`stageDecalIllustrated` 与 `spriteVertex` mode 6 呼吸+尾摆、`spriteFragment` 时段着色，`SceneRenderer.swift` 插画模式编码顺序 sceneIllustrated→stageDecalIllustrated→猫 sprite→particles→overlay（**6 draw calls**、68 粒子、背景呈现仍 15fps），缺资源自动回退程序化矢量（`artMode`）；`scripts/build-app.sh` 打包 `Contents/Resources/Scenes`；保留 `aurora-night` 迁移与程序化场景 fallback，`sakura-dawn` 插画化列入后续。实测（虚拟显示器 displayID 50，3200×2000@1x）：`--wallpaper-selftest` `ok=true, artMode=illustrated, drawCalls=6, particles=68, sceneFps=15, GPU 1.923ms/p95 2.302ms, snapshotOk=true, windowLevel=-2147483622`；离屏快照午后 meanLuma 0.702/std 0.201、傍晚 0.518/0.194、夜晚 0.301/0.191；性能 GPU 插画 1.948/3.375ms 对同场程序化 2.356/3.858ms、占位角色 CPU 插画 5.47%（40s，3.85–6.58）对程序化 5.66%、真实角色插画 9.34%（30s，7.23–13.54），RSS 占位宿主峰值 129.9/总 229.1MB、真实角色 122.5/233.7MB，均不高于现状且未放宽预算；Swift 单测 **102 项 / 19 套件**全绿；实机整屏（真实默认 DeepSeek 鲸鱼娘）与设置外观页、旧新对比、时段/候选对比图在 `build/review-shots-art/`（不进 git）；[ADR-0015](adr/0015-illustrated-scene-art.md)、[迭代 3 报告](research/v0.3-iter3-illustrated-scene.md)、§13。
> **v0.3 迭代 2 已完成（含验收后收尾，2026-12-23，原生 Metal 单 pass 动态场景 + 温馨二次元生活场景）**：用户否定冷色「极夜 / 雪山 / 冰湖」方向后，按设计规范落地默认场景 **`sunlit-study`「暖阳书房 · 午后飘窗」**（原生 Metal 单 pass 直出 drawable，12 层语义、**16 张**程序化 1× 烘焙贴图、**21 draw calls**、68 粒子、无 blur、无第三方素材；收尾再升一档美术：奶油暖调+灰玫瑰压暗墙、天空/云/远山/三栋小屋炊烟/薄雾/三层樱林、木纹布艺地毯质感、圆润大眼猫+眨眼、窗台摆件与拍立得、粒子形变、傍晚暖调压暗；状态联动 work/waiting/done/levelUp/error/focus/break、18:00–06:00 傍晚变体、reduce motion 静帧、**背景呈现 15/12/8/0fps** 档位（角色/气泡/HUD 仍 30fps）与 10s 滞回自动降档）；旧 `aurora-night` 退役并通过 `legacyAliases` 自动迁移到 `sunlit-study`（旧 config/CLI 不报错），`sakura-dawn` 保留旧 Core Animation 实现为第二主题 / `--scene-engine ca` 对照回退；设置外观页主题卡改由主题元信息驱动。实测（虚拟显示器 displayID 48，3200×2000@1x）：自检 S0 GPU 均值 **2.998ms**、p95 **3.583ms**（≤4ms 达标；初版新美术 5.5/6.8ms 经优化降至 ≈3.0–3.6ms；主机 GPU 争用时 p95 7.1–7.8ms 触发自动降档 S1，预算未放宽）；`--wallpaper-selftest` `ok=true, sceneOK=true, snapshotOk=true`（真实角色 `deepseek-live`，sceneFps 15）；恢复/安全全过（像素差 0.000、Store md5/mtime 不变、无 TCP/UDP、无残留进程、鼠标未动）；**占位同口径 Metal 15fps 8.75–8.99%（同日 CA 8.03%、历史 CA 8.75%、旧 Metal 30fps 11.44%）达成 ≤9% 虚拟环境目标**；默认真实动态角色总量 11.72–13.70%（CA 11.72–12.01%），增量由角色 WebKit 层主导；遮挡 0.36%（真实角色）达标、锁屏占位 0.42%（真实角色模拟锁屏 7.07–8.07%，背景冻结但可见窗口动态 WebP 继续解码）、空闲 2.12%（受外部输入打断，多数时间冻结）、电池真实角色 10.71%；宿主 RSS 65–85MB；Swift 单测 **100 项 / 19 套件**全绿；实机截图使用**真实默认动态角色 DeepSeek 鲸鱼娘**与设置页「共 16 个 · 内置 2 · 本地 14 · 动态 3」；[ADR-0014](adr/0014-metal-single-pass-scene-rendering.md)、[迭代 2 报告](research/v0.3-iter2-cozy-scene.md)、[设计规范](design/wallpaper-engine-scenes.md)、§12。
> M0 技术预研已完成（2026-12-22）：实测报告 [docs/research/m0-macos-window.md](research/m0-macos-window.md)，ADR 见 [docs/adr/](adr/)。M0 结论：桌面层窗口策略通过；Electron 未满足性能硬预算（CPU 9.6%、内存 365 MB，空窗口下限 305 MB），原生 Swift + WKWebView 对比原型达标（CPU 7.75%、内存 122 MB）。
> **外壳已确认切换原生 Swift 舞台进程 + WKWebView**（2026-12-22 用户答复「接受切换原生」，[ADR-0002](adr/0002-shell-electron-vs-native-wkwebview.md) Accepted）。渲染兼容性 spike 已完成（[docs/research/wkwebview-render-spike.md](research/wkwebview-render-spike.md)）：WebGL2 + PixiJS 可用、内存达标；透明视频定为原生 `AVPlayerLayer` + HEVC with alpha（页内 `<video>` 需手势、VP9 alpha 不支持）；**WebGL 呈现链路 CPU 约 11–13%，列为 v0.1 首要优化项**。
> **v0.1 迭代 1 已完成（2026-12-22）**：原生 Swift 舞台宿主 + WKWebView 渲染层、原创占位角色包（分层 PNG 参数动画）、性能达标（默认 CSS 合成后端待机 30fps CPU 约 5.1%、内存 ~137–175 MB；PixiJS WebGL 12.2% / Canvas2D 8.26% 超预算 → [ADR-0003](adr/0003-renderer-backend-and-render-path.md) 改默认 CSS，未放宽预算），详见 [docs/research/v0.1-iter1-stage.md](research/v0.1-iter1-stage.md)。
> **v0.1 迭代 3 / MVP 收尾已完成（2026-12-22）**：Agent 连接器（`aijiang-agent` CLI + `ConnectorCore` 共享库 + 本机 AF_UNIX Socket `~/.aijiang/run/aijiang.sock` 0600/目录 0700 + `~/.aijiang/agents/*.json` 原子状态文件监听兜底 + Claude Code hooks 生成/预览/显式确认备份写入 + 状态→角色动作/气泡/好感度映射 + 多会话聚合 + TTL 回落；MCP 仅预留）、最小设置窗口（原生 AppKit 普通窗口 level 0，从菜单栏「设置…」打开：角色/渲染/帧率/气泡频率/台词覆盖/好感度查看与重置/连接器状态与复制 3 步接入指引/隐私与数据目录/关于；`config.json` schema v2 校验迁移；ADR-0005）、`docs/research/v0.1-mvp-acceptance.md` 逐条对照 §5 验收并完成新功能后性能复测（虚拟显示器默认桌面层；不移动系统光标/不注入系统级输入，界面交互经应用内 `--settings-selftest` 等钩子验证）。未放宽预算。
> **v0.1 迭代 2 已完成（2026-12-22）**：气泡说话（M1 雏形：桌面层窗口内 DOM、本地原创台词包、频率/冷却、点击/夜间/空闲/电池/升级选词、可自定义覆盖）+ 基础好感度（M2 雏形：点击/陪伴 XP、等级/升级台词、SQLite + .bak 备份与损坏恢复、0700/0600 权限、菜单栏摘要与重置）+ 透明视频（原生 `AVPlayerLayer` + `AVPlayerLooper` 播放 HEVC with alpha，角色包可选层/主体，失败/缺失/--no-video 回退 PNG，默认包保持纯 PNG，新增原创演示包）。默认桌面层与所有性能/截图均在虚拟显示器真实桌面层复测达标（待机 10 分钟均值 6.80% / RSS 129.2 MB；空闲 0.26%、遮挡 0.17%、模拟锁屏稳定段 0.34%、停用 0.05%、电池策略 15fps 5.29%；视频演示 160×200@8fps 5.71% / 191.5 MB），未放宽预算，详见 [docs/research/v0.1-iter2-bubble-affection-video.md](research/v0.1-iter2-bubble-affection-video.md) 与 [ADR-0004](adr/0004-bubble-affection-video.md)。`--level floating` 仅保留为显式测量/对照，不是默认形态。
> **v0.1 迭代 4 已完成（2026-12-22，壁纸形态修正）**：按用户反馈「要的是动态壁纸本身」（2026-12-22 原话：「你这不就是在现在的电脑桌面上铺了一层东西吗，我要的是壁纸动态壁纸」）新增 [ADR-0006](adr/0006-self-drawn-wallpaper-default.md)（Accepted，取代 [ADR-0001](adr/0001-macos-window-strategy.md) 决策 1/3）：默认改为**不透明整屏自绘壁纸层窗口**（窗口层级不变：系统壁纸之上、Finder 图标之下、普通窗口之下），原生 Core Animation 绘制整屏动态主题背景（原创主题 `aurora-night` 极光星夜 / `sakura-dawn` 樱色晨曦）+ 既有透明 WKWebView 渲染层（角色/气泡/Agent/透明视频）同窗合成；待机 30fps 背景动画，电池/空闲/锁屏/遮挡冻结背景，停用/退出/崩溃销毁窗口回原壁纸；设置窗口新增「壁纸主题与预览」、菜单栏新增「壁纸主题」子菜单、`config.json` schema v3（`wallpaperTheme`）；旧透明叠加保留为内部对照 `--wallpaper-mode overlay`。性能与恢复实测见 [docs/research/v0.1-iter4-self-drawn-wallpaper.md](research/v0.1-iter4-self-drawn-wallpaper.md)。
> **v0.2 迭代 9 已完成（2026-12-23，Agent 接入面扩展）**：Codex notify 适配器（`aijiang-agent emit --source codex --event agent-turn-complete '<JSON>'` 白名单解析 type/thread-id/turn-id/cwd/client，显式忽略 input-messages/last-assistant-message；`hooks codex` 默认打印片段/`--target` 预览 diff、`--confirm` 先备份 `.bak-<ts>` 0600 再原子写、冲突默认拒绝需 `--replace`、`--format hooks` 生成可选 `~/.codex/hooks.json` 6 事件）、stdio MCP Server（`aijiang-agent mcp` 逐行 JSON-RPC 2.0：initialize / ping / tools/list / tools/call，工具 `aijiang_report_status` 与 `aijiang_notify_done`，协议错误码 -32700/-32600/-32601/-32602、业务失败 `isError:true`，与 emit 共用 `AgentEventDispatcher` Socket 优先 + 状态文件兜底）、通用状态文件文档（`docs/agent-connector.md` v0.2 重写：选型表、Claude/Codex 3 步、MCP 工具与配置、schema + bash/Python 示例、隐私与 FAQ；实测 `codex` 来源双路径可用）、设置 Agent 联动页更新（Claude Code + Codex 两张 3 步卡 + 通用 MCP/CLI/状态文件卡，Night Glass，6 页/level 0 不变）；`aijiang-agent` 版本 **0.2.0**；单测 Swift **72 项 / 13 套件**（新增 `ConnectorV02Tests.swift` 6 项）、设置自检新增 `settings-selftest-copy-codex` / `settings-selftest-copy-mcp`；实测 HUD/气泡/状态文件/Codex 来源与截图（主仓 `build/review-shots-agent/`）；30s 待机 **CPU 8.36% / RSS 144.1 MB / fps 30.1**，与迭代 8 基线一致、无新增常驻进程/定时器。报告见 [docs/research/v0.2-iter9-codex-mcp.md](research/v0.2-iter9-codex-mcp.md)。
> **v0.2 迭代 10 已完成（2026-12-23，可选 LLM 对话增强 / M7）**：默认关闭且不联网；设置「陪伴」页新增「AI 对话（实验）」Night Glass 卡片（动态徽标、隐私与字段说明、Base URL/模型/API Key/人设/频率/温度、测试连接），6 页/920×620/最小 820×560/level 0 不变；API Key 只存 macOS Keychain（service `org.aijiang.wallpaper.llm` / account `openai-compatible-api-key`），不写 config/日志/诊断；渲染层 CSP `connect-src 'none'` 不变，触发仅限 occasional/click，宿主用 ephemeral URLSession 代发并回送 `llm-reply`/`llm-fallback`，失败/超时/限流/关闭自动回退本地台词；仅允许 https 或本机回环 http；聊天超时 5s、单飞、气泡冷却、每小时上限 20（1–120）、失败退避 30s；只发白名单字段（人设 prompt/时间/状态与活动/好感度等级/触发方式/最近话题分类/模型与温度/max_tokens/stream=false），不含 Agent 内容/路径/项目名/聊天记录；`config.json` schema **v5**（`llm` 字段，v4 自动迁移）；单测 Swift **85 项 / 17 套件**、渲染层 **62 项 / 9 文件**，设置自检新增 `settings-selftest-llm`，mock 端到端覆盖成功/超时/401/429/5xx/网络/退避/冷却回退，30s 待机 CPU 9.06% / RSS 142.5 MB / fps 30.1（环境基线波动）；报告见 [docs/research/v0.2-iter10-llm-chat.md](research/v0.2-iter10-llm-chat.md)。
> 目标平台：macOS（arm64，开发机 macOS 27）
> 仓库：https://github.com/Fangwenky/aijiang_wallpaper

---

## 1. 产品定位与目标用户

### 1.1 一句话定位

**把主流大模型的拟人化「AI 娘」变成常驻桌面的动态角色，用养成和陪伴让她「活」在你的桌面上，并把本机 Agent 工具的工作状态翻译成她的行为与台词。**

### 1.2 目标用户

- **重度 AI 用户 / 开发者**：每天在电脑前用 Claude Code、Codex 等 Agent 工具写代码、跑任务，希望在工作时获得轻量、不打断的进度感知。
- **桌宠与虚拟角色爱好者**：喜欢 Live2D、桌面宠物、虚拟主播风格角色，希望有一个可自定义、可养成的桌面伙伴。
- **想给桌面加点「陪伴感」的普通用户**：不一定要用 Agent 功能，单纯想换一个会说话、有情绪的 AI 娘壁纸。
- **同人创作者**：愿意提供或制作角色包素材，但需要引擎本身不侵犯第三方版权。

### 1.3 和「动态壁纸软件」的区别

| 维度 | 普通动态壁纸软件 | AI 酱壁纸引擎 |
| --- | --- | --- |
| 核心对象 | 背景画面/视频 | 拟人角色（有状态、有行为、有台词） |
| 交互 | 几乎没有 | 点击、拖拽、对话、喂食、陪伴 |
| 持续性 | 无状态循环播放 | 好感度、日程、记忆、解锁内容随时间变化 |
| 与工作流的关系 | 无关 | 连接本机 Agent 工具，壁纸即工作状态面板 |
| 扩展方式 | 换壁纸包 | 模块系统 + 角色包 + 连接器，配置驱动 |
| 内容生态 | 壁纸素材 | 角色包、台词/行为包、模块、连接器 |

**设计原则**：

1. **角色优先**：任何功能最终都要落到「角色在做什么、说什么」，而不是弹窗或通知条。
2. **不打扰**：工作时不抢焦点、不挡操作；Agent 状态展示是「余光可见」而非「必须处理」。
3. **本地优先与隐私默认**：Agent 工作状态只展示元数据，不默认上传；云端 LLM 对话必须用户显式开启并自备 Key。
4. **不内置侵权素材**：引擎与素材分离，默认角色为原创占位形象。
5. **可配置**：每个模块都能单独开关和调参，重度用户能改 JSON/配置文件。

---

## 2. 目标平台与可行性

### 2.1 本机环境

- macOS 27.0（darwin 27.0.0），arm64，Apple Silicon。
- 开发机已安装 git 2.54、gh 2.104（Fangwenky 账号已登录，含 repo scope）。

### 2.2 macOS 上「桌面级动态角色壁纸」的可行路径

> 关键事实：macOS **没有公开的「壁纸窗口」API**（Apple 不提供把自定义视图嵌入桌面背景层的公开接口）。市面上同类产品都是在窗口层级（window level）、Spaces / 全屏 / Stage Manager 的 `NSWindow.CollectionBehavior`、以及窗口激活策略（accessory / UIElement）上做文章。以下结论来自公开文档与社区实践，**必须在 M0 阶段用原型在 macOS 27 上逐项实测确认**。

#### 路径 A：桌面层无边框透明窗口（推荐默认）

- 做法：创建一个覆盖屏幕、无边框、背景透明的 `NSWindow`，把窗口层级设为桌面层（系统壁纸之上、桌面图标之下，常用 `kCGDesktopWindowLevel` / `NSWindow.Level(CGWindowLevelForKey(.desktopWindow))`），设置 `collectionBehavior` 使其加入所有 Space，并让鼠标事件穿透到桌面图标。
- 优点：不替换系统壁纸；用户原有壁纸照常可见；角色像「站在桌面上」；不抢焦点。
- 难点：
  - 窗口位于桌面图标之下，角色会被桌面图标遮挡（对「壁纸」语义可接受，但互动需要特殊处理）。
  - 鼠标穿透与角色点击的平衡：整窗穿透则无法点角色；需要「透明区域穿透、角色区域可点」的 alpha 命中测试（Electron 可用 `setIgnoreMouseEvents(true, { forward: true })` 配合光标轮询 / 命中测试切换，Tauri 需自己用 Rust 轮询并切换）。
  - 这是对系统窗口层级行为的依赖，属于**非公开契约**，系统升级可能改变行为（社区实践参考：ChillDesk 作者记录了 macOS 上用 `kCGDesktopWindowLevel` 把窗口放在壁纸之上、图标之下，并需注意用 `CGDisplayBounds` 对齐屏幕坐标系）。
- 交互方案：默认角色区域可点、其余穿透；或提供「交互模式」热键临时让整窗接收鼠标。

**2026-12-22 迭代 4 改定（[ADR-0006](adr/0006-self-drawn-wallpaper-default.md) Accepted）：路径 A（透明叠加）不再是默认形态，默认改为下方路径 B（自绘壁纸层）；路径 A 降为内部对照 `--wallpaper-mode overlay`。** 「原壁纸保障」底线继续完全有效，并适用于自绘壁纸层：应用不修改系统壁纸设置、不写壁纸文件；停用/退出/崩溃销毁舞台窗口后桌面立即回到系统原壁纸。以下为原路径 A 决策记录（已被取代）：

- **原壁纸保障**：角色不启动、被停用（暂停/停用开关）、退出或**异常崩溃**时，桌面必须就是本机原壁纸。应用**不修改系统壁纸设置**（不调用设置壁纸的 API / 不改 `com.apple.desktop` 等系统偏好），**不替换、不写入任何壁纸文件**；本机原壁纸始终由系统自己绘制，应用只是在其上叠加一层透明窗口。
- 停用 = 销毁舞台窗口（不只是隐藏），窗口销毁后桌面自然回到原壁纸；退出时同样清理窗口；崩溃时由系统回收进程窗口，不允许留下不透明/空白窗口遮住桌面。M0 必须验证正常退出、停用、强制终止（`kill -9`）三种路径。
- ~~路径 B（自绘壁纸层接管桌面背景）不采用为默认模式，也不作为回退默认；仅保留为 M0 可行性预研（P3）~~ **已被 ADR-0006 取代（2026-12-22 迭代 4）**：用户明确否定透明叠加形态（「这不是动态壁纸，只是桌面上铺了一层东西」），默认改为路径 B 自绘壁纸层；回退优先级为：自绘壁纸层（原生 CA 背景 + WKWebView 前景）> 透明叠加对照模式（`--wallpaper-mode overlay`，需用户明确同意）> 置顶浮窗（需用户明确同意改变默认模式）。

#### 路径 B：自绘壁纸窗口（替换壁纸层，Plash 模式）

- 做法：用应用自己的全屏窗口完全接管桌面背景层，自己绘制背景 + 角色（例如 Plash 把网页钉在桌面背景上，支持多显示器和「所有空间显示」）。
- 优点：完全掌控画面分层与动画，角色不会被 Finder 图标层级问题困扰，可做复杂场景。
- 缺点：
  - 需要接管/隐藏系统壁纸（用户原来的壁纸要由应用来绘制），与系统「桌面与台前调度」设置、多显示器、壁纸轮播、锁屏切换的配合更复杂。
  - 窗口要同时处理好桌面图标、Mission Control、Spaces 切换的层级问题；实现量明显大于路径 A。
- 结论：~~作为后备方案，如果 M0 发现路径 A 在 macOS 27 上不稳定，再评估。~~ **2026-12-22 迭代 4 起成为默认形态（[ADR-0006](adr/0006-self-drawn-wallpaper-default.md)）**：不透明整屏桌面层窗口（层级仍为 `desktop+1 = -2147483622`，系统壁纸之上、Finder 图标之下）+ 原生 Core Animation 整屏动态主题背景 + 既有 WKWebView 角色/气泡/Agent 前景；应用不修改系统壁纸设置、不写壁纸文件，停用/退出/崩溃销毁窗口后桌面回到系统原壁纸（原壁纸保障不变）。

#### 路径 C：置顶透明浮窗（桌宠模式，可作为可选模式）

- 做法：无边框、透明、置顶的浮动窗口（`NSPanel` 或 Electron `BrowserWindow({ transparent: true, frame: false, alwaysOnTop: true })`），角色浮在所有窗口之上。
- 优点：实现成熟、交互最直接、跨全屏应用可见（需设置 `setVisibleOnAllWorkspaces(true, { visibleOnFullScreen: true })` 或等价 `collectionBehavior` 的 `canJoinAllSpaces` + `fullScreenAuxiliary`）。
- 缺点：
  - 会遮挡其他窗口内容，与「壁纸」定位不符，适合作为「陪伴/专注模式」的可选项。
  - Electron 在 macOS 上实现「全屏应用之上可见」会把整个进程转换为 accessory（UIElement）应用（`TransformProcessType`），应用会从 Dock 和 Cmd+Tab 消失，需要配套菜单栏图标与设置窗口管理策略。
- 结论：**作为 v0.2 可选「浮窗陪伴模式」**，MVP 默认路径 A。

#### 路径 D：系统桌面小组件（WidgetKit）

- 桌面小组件受系统时间线刷新机制限制，无法做实时高帧动画与复杂交互，不适合作为角色舞台。**不采用。**

#### 多显示器、全屏应用与 Stage Manager

- **多显示器**：每个 `NSScreen` 创建一个舞台窗口，坐标用 `CGDisplayBounds` 等屏幕坐标系对齐；监听显示器增删、分辨率/缩放变化、主屏切换并重建/迁移窗口。（M0 实测）
- **全屏应用**：普通桌面层窗口会被全屏应用空间覆盖，这是预期行为（壁纸本来就不在全屏应用之上）。若用户在置顶浮窗模式希望角色可见，需要 `fullScreenAuxiliary` 类行为并实测。
- **Stage Manager**：Apple 文档说明 `NSWindow.CollectionBehavior` 的 `primary` / `auxiliary` / `canJoinAllApplications` 影响 Stage Manager 与全屏下的窗口归属，且同组内互斥。桌面层窗口在 Stage Manager 下的可见性和是否被「舞台」带走需要实测，必要时把舞台窗口标记为辅助窗口或加入所有应用。
- **Spaces / Mission Control**：桌面层窗口应出现在所有 Space；切换 Space、进入 Mission Control、触发「显示桌面」时的表现列入 M0 测试矩阵。

#### 权限需求

| 能力 | 是否需要系统权限 | 说明 |
| --- | --- | --- |
| 创建自己的透明/置顶/桌面层窗口 | 否 | 均为应用自身窗口 |
| 鼠标穿透与命中测试 | 否 | 自己窗口 + 光标位置 |
| 全局快捷键（呼出角色/切换交互模式） | 否（常规 Carbon/Electron globalShortcut） | 若改用需要辅助功能的方案才会触发权限 |
| 读取系统空闲时间 | 否 | Electron `powerMonitor.getSystemIdleTime()` |
| 感知「当前前台应用/窗口标题」 | 可能需要「屏幕录制」或「辅助功能」 | macOS 对窗口标题/其他应用信息限制严格，**MVP 不做**；如做必须显式请求并解释用途 |
| AppleScript 控制其他应用 | 需要「自动化」授权弹窗 | 非必要不用；例如自启动优先用 `SMAppService`/登录项 API |
| 联网（LLM 对话、更新） | 否（沙盒外），但需用户知情同意 | 默认关闭 |

#### 性能与省电

**性能是硬约束**（2026-12-22 用户明确要求「要优化性能」）：性能预算不是「尽力而为」的目标，而是 M0 选型与每个版本发布的验收门槛；不达标不得进入下一阶段，必须优化或切换外壳。

- 角色动画是持续 GPU/CPU 负载来源，必须设计成**按可见性分级渲染**：
  - 角色被其他窗口/全屏应用遮挡、锁屏、合盖/睡眠、用户空闲（可配置阈值，默认 60 s）时：降到 0–5 fps 或完全暂停；
  - 待机：默认 30 fps 上限（Live2D 可选 60 fps），不做无意义重绘，静态时零帧绘制；
  - 检测到电池供电、低电量（默认 ≤ 20%）或系统 Low Power Mode 时自动降帧（如 15 fps）并降低更新频率；插电恢复后回升。
- **性能预算（硬性，2026-12-22 强化；M0/v0.1/v1.0 均须实测）**：
  - **待机 CPU 平均 ≤ 8%**（Apple Silicon 整机 CPU 占用口径，30 fps、单显示器、单角色、桌面层窗口（迭代 4 起为自绘壁纸层），10 分钟以上稳定测量；目标值 ≤ 5%，超标即视为不达标）；
  - **稳定内存（全部应用进程 RSS 之和）≤ 300 MB**（Electron 基线须在 M0 实测；超出则必须优化，优化后仍超出即触发外壳切换评估）；
  - 持续 GPU 占用可控（目标 ≤ 15%，以 `powermetrics`/Activity Monitor 可测口径为准），电池供电时不得让系统进入高功耗状态；
  - 锁屏/合盖唤醒后无泄漏、无窗口错位；遮挡/锁屏/空闲时 CPU 应回落到 ≈ 0%（相对待机 ≥ 90% 降幅）；
  - 每次发布记录待机 / 工作 / 全屏遮挡 / 锁屏四种场景的 CPU、GPU、内存与能耗数据并对比基线。
  - **口径更新（2026-12-24，[ADR-0016](adr/0016-absolute-cpu-time-performance.md)）**：v0.3 迭代 4 起改以**绝对 CPU 时间（ms/s）**计量——渲染层 JS 工作预算 10 ms/s、场景渲染线程 18 ms/s、GPU p95 ≤ 4 ms、内存 ≤ 300 MB；锁屏/遮挡/空闲/电池供电时暂停动画至接近 0 ms/s（仅宿主 1Hz 心跳下限，电池不再保留 15fps 解码）；原「待机 CPU 平均 ≤ 8%」百分比口径作废，仅保留历史对照（ms/s ÷ 10 = 单核百分比）。
- **数据驱动选型**：M0 必须给出上述预算的实测数字。若 Electron 透明窗口实测明显不达标（即使用尽透明窗口与渲染层优化手段，CPU 或内存仍明显超出预算，或电池供电下耗电不可接受），M0 报告必须给出 **Tauri 2** 或 **原生 Swift 舞台进程 + Web 渲染（WKWebView）** 的对比原型（至少验证透明桌面层窗口、穿透/命中、30 fps 渲染的 CPU/内存）与切换建议，并写入 `docs/adr/`。若只有一项轻微超标且优化路径明确，可带整改项进入 v0.1，但必须记录。
- Electron 的透明窗口需要特别注意 `backgroundThrottling`，以及避免透明大面积重绘；优先用 WebGL/PixiJS 和透明 WebM/序列帧而不是 DOM 大量动画。Electron 本身有 Chromium 多进程内存开销，这是需要正视的代价。

### 2.3 建议路线

1. **MVP 默认模式＝路径 B 自绘壁纸层（不透明整屏动态壁纸窗口，2026-12-22 迭代 4 经 ADR-0006 改定）**；旧路径 A 透明叠加保留为内部对照；路径 C（置顶透明浮窗）作为可选的「陪伴模式」。
2. **M0 先做 3 个最小原型**在同一套渲染页面上跑：
   - P1：桌面层窗口 + 透明 + 鼠标穿透，验证 macOS 27 下层级、图标遮挡、Spaces、全屏、Stage Manager、多显示器与合盖唤醒，以及停用/退出/崩溃后原壁纸恢复。
   - P2：置顶透明浮窗 + 全屏可见，验证 accessory 激活策略与菜单栏/设置窗口共存。
   - P3：自绘壁纸层（路径 B）只做可行性验证，不投入完整实现。
3. M0 产出测试矩阵与结论后，再锁定窗口策略进入 MVP。~~若路径 A 在 macOS 27 上出现不可接受的闪烁、掉帧或被系统回收，不得改用路径 B 接管系统壁纸（违反原壁纸底线）~~ **该限制已被 ADR-0006 取代（2026-12-22）**：路径 B 自绘壁纸层现为默认，但仍须遵守原壁纸保障（不修改系统设置/文件，停用/退出/崩溃恢复原壁纸）；回退顺序为：自绘壁纸层 > 透明叠加对照模式（需用户确认）> 置顶浮窗（需用户确认改变默认模式）。
4. **外壳已于 2026-12-22 定为首选的原生 Swift 舞台进程 + WKWebView（ADR-0002 Accepted）**；Electron 原型作为对照与回退保留。

### 2.4 Windows 何时纳入

- **MVP 与 v0.2 只做 macOS**，把「窗口抽象层」接口预留好（舞台窗口、层级、点击穿透、显示器管理抽象为 platform adapter）。
- **v1.0 之后**再评估 Windows：Windows 上常见做法是把窗口挂到桌面工作区（`WorkerW` / `Progman` 的 `SetParent`，类似 Wallpaper Engine 的桌面层方案）或 layered window；需单独调研与实现，不在当前承诺范围内。
- 触发条件：macOS 版核心稳定、无严重性能问题、且有真实用户需求。

---

## 3. 技术选型与总体架构

### 3.1 客户端外壳：已定原生 Swift 舞台进程 + WKWebView（2026-12-22）

| 维度 | Electron | Tauri 2 |
| --- | --- | --- |
| 渲染引擎 | 内置 Chromium，版本统一 | 系统 WebView（macOS 为 WKWebView） |
| Live2D / WebGL / 透明视频兼容性 | 一致性最好，问题可复现 | 依赖系统 WebView 版本与特性，调试成本更高 |
| 透明、置顶、多窗口、忽略鼠标事件 | API 成熟（`transparent`、`setIgnoreMouseEvents`、`setVisibleOnAllWorkspaces`、`powerMonitor` 等） | 透明窗口可用，但历史上依赖 macOS 私有 API 开关，部分能力要自己写 Rust/原生代码 |
| 鼠标穿透「转发」 | 支持 `setIgnoreMouseEvents(true, { forward: true })` | 无直接等价，需要 Rust 轮询光标 + 切换 |
| 包体与内存 | 较大（Chromium 运行时） | 更小 |
| 生态与排错 | 最成熟，桌面宠物/透明悬浮窗案例多 | 较新，桌面宠物案例也有但少 |

**外壳已定（2026-12-22 用户确认，ADR-0002 Accepted）：原生 Swift 舞台进程 + WKWebView 渲染。**

- M0 实测：Electron 45 未满足性能硬预算（30fps 待机 CPU 9.60% > 8%、内存 365 MB > 300 MB；空透明窗口下限即 305 MB）；同渲染页的原生 Swift + WKWebView 原型达标（CPU 7.75%、内存 122 MB、29.9fps）。用户答复「接受切换原生」。
- 分工：Web 渲染层（TypeScript / PixiJS / 角色包 / 设置面板 Web 资产）保留；宿主（窗口、菜单栏、快捷键、存储、连接器 Host、生命周期）用 Swift 实现；两边通过同一 `window.m0` 桥接契约共享渲染层（原生侧用 `WKScriptMessageHandler` + 受限 `evaluateJavaScript`）。Electron 原型保留为对照与回退实现。
- 渲染兼容性 spike（`docs/research/wkwebview-render-spike.md`）：WebGL2 + PixiJS 可用、透明合成正确、内存 139–224 MB 达标；**WebGL 呈现链路 CPU 约 11–13%（裸最小页 11.19%）超 8% 预算 → v0.1 必须带真实角色运行时优化并复测，不得默认放宽预算**；WKWebView 页内 `<video>` 不能自动播放且 VP9 alpha WebM 不支持透明 → 透明视频由原生 `AVPlayerLayer` 承载 HEVC with alpha（`.mp4`/`hvc1`），无需手势，且比页内 `<video>` 更省（15.70% vs 20.18% CPU、170.3 vs 223.9 MB）。
- 参考：`docs/adr/0002-shell-electron-vs-native-wkwebview.md`、`docs/research/m0-macos-window.md`、`docs/research/wkwebview-render-spike.md`。

### 3.2 角色渲染与动画格式

- **渲染层**：自研轻量角色运行时 + 可插拔渲染后端。**v0.1 迭代 1 实测后默认改为 CSS 合成后端**（分层 `<img>` 仅更新动层 transform，见 ADR-0003）；PixiJS（WebGL 2D 渲染，MIT 许可）保留为可选后端（`--renderer pixi`，实测待机 CPU 12.2% 超 8% 预算），Canvas2D 为 `--renderer canvas`（实测 8.26%，略超）；**v0.1 迭代 2 已落地透明视频层**（Swift 宿主原生 `AVPlayerLayer` + `AVPlayerLooper`，位于同一桌面层窗口 WKWebView 之下，播放 HEVC with alpha，可选 `background` / `replace`，失败回退 PNG，默认包不启用）与**气泡 DOM**（同一窗口内 `pointer-events:none`，台词包由宿主注入，见 ADR-0004）。**v0.1 迭代 4（2026-12-22）新增壁纸背景层，v0.3 迭代 2 升级为 Metal 单 pass 动态场景**：同一桌面层窗口内 WKWebView 之下由 `WallpaperBackgroundView` 门面承载整屏动态主题背景——默认 `sunlit-study` 走原生 Metal 单 pass（`Scenes/{SceneState,SceneShaders,ProceduralSprites,SceneRenderer}.swift`，12 层语义/16 张程序化烘焙贴图/21 draw calls/68 粒子/状态与时段联动/S0–S3 档位与背景 15/12/8/0fps，ADR-0014），`sakura-dawn` 与 `--scene-engine ca` 保留旧 Core Animation 实现（`LegacyCoreAnimationBackground.swift`，ADR-0006）；窗口不透明；角色/气泡/Agent/透明视频渲染层与桥接契约不变。
- **默认开放格式「AI酱角色包」（Aijiang Character Pack）**：
  - `character.json`：角色元信息、默认尺寸、锚点、表情/动作表、声线/台词包引用；
  - 分层素材：身体、眼睛（睁/闭/半闭）、嘴型、头发、饰品等 PNG/WebP 分层图；
  - 动作：参数驱动（呼吸、摇摆、眨眼、视线跟随、点击反馈）+ 可选序列帧 / APNG；可选透明视频使用 **HEVC with alpha（`.mp4`/`hvc1`）**，由原生 `AVPlayerLayer` 承载（spike 实测：WKWebView 页内 `<video>` 不能自动播放，VP9 alpha WebM 的 alpha 通道不被支持，HEVC alpha 由 AVPlayerLayer 无需手势即可正确透明播放）；
  - 一个角色包 = 一个文件夹，可整体导入/导出/分享。
- **Live2D（已定，按建议执行；用户未单独答复此问）**：**不内置 Cubism SDK 与 Core**。Live2D 官方许可说明：正式发行使用 Cubism SDK 制作的内容需要取得 SDK 发行许可（个人/小规模发行商可能免除，但「可扩展性应用程序」需单独审查与合同）；本引擎允许用户加载任意模型，是否被认定为可扩展性应用需与 Live2D 确认。因此 Live2D 作为 v1.0 的**可选适配器**：由用户自行取得并放置 Cubism SDK for Web 运行时，引擎只加载用户提供的模型，不随仓库/安装包分发 SDK。适配器接口先预留。
- **Spine**：Spine Runtimes 需要 Spine 编辑器许可，同样**不内置**，仅预留适配器。
- **序列帧/视频**：作为最通用的兜底格式，适合 GIF/WebM/APNG 导出的低门槛角色包。
- 默认角色：由项目原创的简单占位形象（几何/剪影风格，自绘或程序绘制，明确可授权），保证仓库开箱可跑且无版权风险。

### 3.3 总体架构

```
┌──────────────────────────────────────────────────────────────┐
│ apps/desktop (原生 Swift 舞台宿主 + WKWebView 渲染)            │
│  ├─ StageManager   每显示器一个舞台窗口（桌面层/浮窗，AppKit）  │
│  ├─ VideoLayer     透明视频层（AVPlayerLayer，HEVC alpha）      │
│  ├─ SettingsWindow 设置面板（原生 AppKit 普通窗口，v0.1 MVP）   │
│  ├─ Tray / 菜单栏图标 / 全局快捷键                              │
│  ├─ Kernel         事件总线 · 模块宿主 · 生命周期 · 调度器       │
│  ├─ Storage        config.json · SQLite · 角色包目录            │
│  └─ ConnectorHost  Unix Socket 服务 · 状态文件监听              │
└───────────────┬──────────────────────────────┬───────────────┘
                │ window.m0 桥接               │ 本地只读/写入协议
                │ (WKScriptMessageHandler +    │
                │  受限 evaluateJavaScript)     │
┌───────────────▼──────────────┐   ┌───────────▼───────────────┐
│ 舞台 WKWebView（每窗口）        │   │ apps/agent-cli            │
│  PixiJS 角色运行时              │   │  aijiang-agent emit ...   │
│  状态机/动画/气泡/台词          │   │  aijiang-agent mcp        │
└───────────────┬──────────────┘   └───────────▲───────────────┘
                │ 事件                           │ Hook / MCP / CLI
┌───────────────▼──────────────┐   ┌───────────┴───────────────┐
│ packages/modules (内置模块)    │   │ 本机 Agent 工具            │
│ bubble · affection · schedule │   │ Claude Code / Codex / ...  │
│ agent-bridge · character      │   │ (Hook / notify / MCP / 日志)│
└──────────────────────────────┘   └───────────────────────────┘
```

**进程与边界**：

- **舞台宿主（Swift / AppKit）**：唯一拥有系统能力的进程；创建窗口、读存储、起 Unix Socket、调度模块、合成透明视频层；不直接渲染角色像素。
- **舞台 WKWebView（Web 渲染层）**：纯 UI/渲染，只加载本地打包内容；仅通过 `window.m0` 桥接（`WKScriptMessageHandler` 白名单消息 + 受限 `evaluateJavaScript`）与宿主通信；Web 内容运行在 WebKit 的沙箱化 WebContent 进程内，无原生能力（不暴露文件/命令执行）。Electron 对照组用等价 preload 桥接（`contextIsolation: true`、`nodeIntegration: false`、`sandbox: true`）。
- **透明视频层**：Swift 宿主的 `AVPlayerLayer`（HEVC with alpha mp4），与 WebView 分层合成，不经页内 `<video>`。
- **壁纸背景层（迭代 4 → v0.3 迭代 2）**：`WallpaperBackgroundView` 在舞台窗口最底层绘制整屏动态主题背景，窗口不透明；默认 `sunlit-study` 为原生 Metal 单 pass 场景（`Scenes/`，ADR-0014），`sakura-dawn` 保留旧 Core Animation 实现（ADR-0006）；主题经设置窗口/菜单栏/`--wallpaper-theme` 切换并持久化到 `config.json`（当前 schema v5），旧 `aurora-night` 由 `legacyAliases` 自动迁移到 `sunlit-study`；场景质量档位 `--scene-quality S0..S3` 与自动降档、`--scene-engine metal|ca`、`--scene-time`、`--simulate-hour`、`--scene-metrics`、`--wallpaper-snapshot` 为测试/对照钩子。
- **设置窗口**：v0.1 MVP 实现为原生 AppKit 普通窗口（level 0，不置顶、不常驻浮层；见 §3.7 与 ADR-0005），读写配置统一经宿主 `ConfigStore`（schema v2 校验/迁移）；原计划的 React/WKWebView 设置页推迟到 v0.2 按需演进。
- **`aijiang-agent` CLI**：随应用分发的独立 Swift 可执行文件（`dist/Aijiang.app/Contents/MacOS/aijiang-agent`），与宿主共享 `ConnectorCore` 校验/映射/安装器逻辑；被 Agent Hook 调用，把事件发到 Unix Socket 或原子写入状态文件；`hooks claude-code` 生成/预览/确认写入 hooks；`mcp` 子命令为 stdio MCP Server（v0.2 迭代 9 实现：`aijiang_report_status` / `aijiang_notify_done`）；`emit` 支持 Codex notify 载荷（`--source codex`），`hooks codex` 生成/预览/确认写入 `~/.codex/config.toml` 的 `notify`（可选 `--format hooks` 生成 `~/.codex/hooks.json`）。
- **不暴露公网端口**：所有连接器通信只走本机 Unix Domain Socket（权限 0600）或 `~/.aijiang/agents/` 状态文件。

### 3.4 状态机

- **角色状态机**：由一个 reducer 管理，输入为事件（点击、气泡触发、Agent 事件、时间、系统空闲/合盖等），输出为动画、表情、台词与属性变化。
- 状态示例与优先级（高 → 低）：
  1. `agent_attention`（Agent 等待确认 / 报错）
  2. `talking`（正在说气泡台词）
  3. `interactive`（被点击/拖拽/喂食）
  4. `agent_working`（Agent 正在思考/执行工具）
  5. `activity`（日程活动：喝茶、看书、番茄钟）
  6. `idle`（待机呼吸/眨眼/视线）
  7. `sleep`（深夜/空闲超时）
- 高优先级事件可打断低优先级状态；打断后按回退栈恢复。每个状态声明可用动作、表情、可触发的台词类别。
- 状态机是纯函数内核（`packages/core`），可单测，不依赖 Electron。
- **v0.1 已实现（迭代 3）**：Agent 连接器侧 6 状态 `thinking / running_tool / waiting_approval / done / error / idle` 经 `ConnectorCore.AgentAggregator` 聚合（优先级 `waiting_approval/error > running_tool > thinking > done > idle`，TTL 自动回落），宿主下发 `agentState/agentActiveCount/agentLabel/agentSummary/agentSeq`；渲染层以 `#stage-root.agent-*` CSS 合成层动作 + thinking 闭眼 + 小额气泡表现，不抢焦点、不新建窗口。完整角色状态机与模块系统仍为后续。

### 3.5 模块系统（配置驱动、插件式）

- **模块契约**：每个模块声明
  - `id` / `name` / `version` / `description`
  - `configSchema`（JSON Schema，用于自动生成设置 UI 与校验）
  - `defaultConfig`
  - 权限声明（如 `storage`、`character:animate`、`character:say`、`connector:register`、`network`）
  - 生命周期：`setup(ctx)`、`onEvent(event)`、`onConfigChange`、`dispose()`
- **MVP**：模块作为 monorepo 内编译进主进程/舞台的「内置模块」，但严格走同一套 `ModuleContext` 接口与事件总线，模块之间不直接互相引用。
- **v1.0**：支持第三方模块包（`module.json` + JS），在 Worker/受限环境运行，按权限声明放行能力。MVP 不开放任意第三方代码执行，避免安全与兼容成本。
- **配置驱动**：所有行为参数（说话频率、活动权重、好感度规则、连接器开关）都在配置里，设置面板根据 schema 自动渲染。

### 3.6 本地存储

- 配置：`~/Library/Application Support/Aijiang/config.json`（用户可编辑，带 schema 校验与迁移版本号）。
- 数据：`~/Library/Application Support/Aijiang/aijiang.db`（SQLite，Swift 侧用 SQLite3/GRDB 或独立本地支撑进程）存好感度、事件历史、日程完成记录、台词解锁状态。
- 角色包：`~/Library/Application Support/Aijiang/characters/<pack-id>/`（目录 0700、文件 0600；用户自备/获得授权的素材放这里，不进仓库）；**v0.1 迭代 5 已落地**：宿主启动扫描并做与渲染层一致的严格校验（拒绝符号链接/非法路径/非 PNG·WebP/尺寸或宽高比不符），与内置 `resources/characters/` 合并（内置在前、本地在后；同名本地覆盖内置，但内置默认 `aijiang-original-default` 受保护）；大图长边 >1600px 预缩放缓存到 `~/Library/Application Support/Aijiang/cache/characters/<pack-id>/`；显示规则统一为高度 ≤66% 屏高、宽度 ≤40% 屏宽、右下锚点（[ADR-0007](adr/0007-local-character-packs.md)）。
- 运行时连接器目录：`~/.aijiang/agents/*.json` 与 `~/.aijiang/run/aijiang.sock`。
- 密钥（LLM API Key 等）：只存 macOS Keychain（Swift Keychain API 或等价封装；Electron 对照组用 `safeStorage`/keytar），不写配置文件、不进日志。**v0.2 迭代 10 已落地**：`LLMKeychain` 使用 Security framework，默认 service `org.aijiang.wallpaper.llm` / account `openai-compatible-api-key`，测试可用 `--llm-keychain-service` 隔离（须 `org.aijiang.` 前缀）；默认关闭时不读取钥匙串。

### 3.7 设置面板

- 入口：菜单栏图标 →「设置…」（⌘,）；MVP 未做角色右键菜单。
- 页面：壁纸主题与预览（迭代 4 新增，迭代 2 改为主题卡由 `WallpaperTheme.uiAccentHex/uiAccentAltHex/isLight` 驱动：默认暖阳书房 + 樱色晨曦、程序化缩略图 + 实时预览）、角色与外观（角色包、渲染后端、待机帧率上限）、气泡说话（开关与最小/最大间隔/冷却）、台词包覆盖（显示/选择 JSON/清除）、好感度（等级/经验/互动与陪伴统计、确认重置）、Agent 连接器（监听状态与权限、当前聚合、socket 路径、状态文件目录、summary 开关、一键复制 Claude Code 3 步接入指引）、AI 对话（实验，迭代 10：默认关闭、隐私与字段说明、Base URL/模型/API Key 存钥匙串/人设/频率/温度、测试连接）、隐私与数据目录（数据/连接器目录入口）、关于/版本、保存反馈。角色大小/位置、清空/导出数据、更新检查仍留待后续。
- 技术（v0.1 MVP 已实现）：**原生 AppKit 普通窗口**（`SettingsWindowController`，level 0、`collectionBehavior=[.managed]`、不置顶、初始 620×900 且不超过屏幕可见区域、`NSScrollView` 可滚动，显式打开时居中到当前舞台屏），配置经宿主 `ConfigStore`（schema v5，迭代 4 新增 `wallpaperTheme`，迭代 8 新增 `schedule`，迭代 10 新增 `llm`）校验/迁移/原子写；见 ADR-0005、ADR-0006、ADR-0010、ADR-0012。原计划 React + TypeScript + Vite + `window.m0` 桥接的设置页推迟到 v0.2 按需演进（需重新做 CSP/桥接审查）。
- 测试入口：`--open-settings`（打开窗口）与 `--settings-selftest`（应用内控件/事件自检，不注入 OS 鼠标键盘）。

---

## 4. 模块清单与优先级

优先级：**P0 = MVP 必须**；**P1 = v0.2**；**P2 = v1.0 及以后**。

| 模块 | 优先级 | 输入 | 输出 | 依赖 |
| --- | --- | --- | --- | --- |
| M0 角色舞台与角色包 | P0 | 角色包目录、窗口/屏幕事件、用户配置 | 渲染中的角色、动画/表情状态、位置与尺寸 | Swift 舞台宿主 + WKWebView/PixiJS（+ AVPlayerLayer 透明视频）；窗口平台适配层；角色包 schema |
| M1 气泡对话 / 偶尔说话 | P0 | 状态事件、时间、空闲状态、台词模板、可选 LLM 响应 | 气泡文本、显示时长、触发动画/表情、写事件历史 | 状态机；本地台词包；可选 LLM 适配器 + Keychain |
| M2 好感度（基础） | P0 | 互动事件、陪伴时长、Agent 任务完成/失败事件 | 经验值、等级、解锁台词汇总、面板展示 | SQLite 存储；事件总线；M1 |
| M3 Agent 连接器 | P0（核心） | Agent Hook / CLI / MCP / 状态文件事件 | 角色工作状态（思考/执行/等待确认/完成/报错）、气泡提示、好感度事件 | ConnectorHost Unix Socket；agent-cli；各工具适配器；M0/M1/M2 |
| M4 设置面板与菜单栏 | P0 | 配置 schema、运行状态 | 配置读写、模块开关、连接器状态、一键接入指引 | 原生菜单栏/设置窗口、window.m0 桥接、React |
| M5 活动与日程 ✅（v0.2 迭代 8 完成） | P1 | 时间/日程配置、系统空闲时间、用户互动 | 角色活动动画与台词、番茄钟/提醒通知、日程完成记录 | M0 状态机；powerMonitor；M1 |
| M6 桌宠互动 | P1 | 鼠标点击/拖拽/悬停、喂食等操作 | 状态切换、台词、好感度增量、角色位置保存 | M0 命中测试；M2 |
| M7 LLM 对话增强 ✅（v0.2 迭代 10 完成） | P1 | 偶尔说话/点击、角色人设 prompt、本地白名单情境（时间/状态/活动/好感度等级/触发方式/最近话题分类） | 角色回应台词/气泡（成功显示 AI 气泡，失败/超时/限流回退本地台词） | 用户自备 OpenAI 兼容 API；Keychain；M1 |
| M8 多显示器与多角色 | P2 | 显示器布局、角色实例配置 | 每屏一个舞台、角色间独立状态 | M0；M2 |
| M9 第三方模块 SDK | P2 | 模块包 | 受限运行的扩展模块 | 模块契约；权限沙箱 |
| M10 Live2D 适配器 | P2（v1.0 可选） | 用户自备 Cubism SDK 运行时与模型 | Live2D 模型渲染与动作绑定 | 用户侧许可；M0 渲染层 |
| M11 生活小模块（天气、音乐、系统状态、成就/换装） | P2 | 系统/网络信息 | 台词与舞台小物件 | M1/M5 |

### 4.1 M3 Agent 连接器的接入方式（重点）

目标：**任何本机 Agent 工具都能用最低成本把工作状态送到壁纸**。分四层，从可靠到兜底：

1. **Hook / Notify（首选，事件驱动、最准确）**
   - **Claude Code**：在用户 `~/.claude/settings.json` 或项目配置中注册 hooks（如 `PreToolUse`、`PostToolUse`、`Notification`、`Stop` 等；事件名称与字段以官方 hooks 文档为准），每个 hook 调用 `aijiang-agent emit --source claude-code --event <EventName>`，事件 JSON 由 stdin 传入。
   - **Codex CLI**（v0.2 迭代 9 已实现）：`~/.codex/config.toml` 的 `notify` 配置为顶层 argv 数组，在回合结束时收到描述本次运行的 JSON；`aijiang-agent emit --source codex --event agent-turn-complete '<JSON>'` 白名单解析 type/thread-id/turn-id/cwd/client 并映射（`agent-turn-complete` → `done` 等，不读 input-messages/last-assistant-message）；`aijiang-agent hooks codex` 默认预览顶层 `notify` diff，`--confirm` 先备份再写、冲突需 `--replace`，`--format hooks` 生成可选 `~/.codex/hooks.json`（UserPromptSubmit/PreToolUse/PostToolUse/PermissionRequest/Stop/SessionEnd）。日常「正在执行」状态可结合可选 hooks、状态文件或 MCP 工具补充。
   - **其他工具**：凡支持 hook / 命令回调 / 完成通知的，都写一个薄适配器；设置面板提供「一键写入配置」（修改前备份并展示 diff，由用户确认）。
2. **MCP Server（让 Agent 主动上报）**
   - `aijiang-agent mcp`（v0.2 迭代 9 已实现）通过 stdio 逐行 JSON-RPC 2.0 提供 MCP 工具：`aijiang_report_status(state, tool_name?, project?, summary?)`、`aijiang_notify_done(summary?, project?)`；支持 initialize（协议版本协商）、ping、tools/list、tools/call，协议错误码 -32700/-32600/-32601/-32602、业务参数错误以 `isError:true` 返回，复用 `AgentEventDispatcher`（Socket 优先、状态文件兜底）。
   - 优点：标准协议、跨 Agent 通用；缺点：需要 Agent 主动调用，不能保证每个步骤都上报。适合需要「主动告诉 AI 娘我在干嘛」的场景。
3. **状态文件监听（通用低门槛）**
   - 约定 `~/.aijiang/agents/<source>-<session>.json`，schema：`{ v, source, session_id, state, project, tool_name, summary?, ts, ttl_sec }`（v0.2 迭代 9 已写入 [docs/agent-connector.md](agent-connector.md) 并实测 `codex` 来源可用）；
   - 外部脚本/其他工具只要写这个文件（建议原子写：临时文件 + rename），应用用 `fs.watch` 监听并按 `ts + ttl_sec` 过期清理（崩溃不会让角色永远停在「工作中」）。
4. **日志/进程监听（实验性兜底，默认关闭）**
   - 通过日志文件追加或进程存在性推断状态；容易误判、可能碰到敏感日志，MVP 不做，后续如做必须显式开启并只读取白名单路径。

**事件 Schema（内部统一）**：

```json
{
  "v": 1,
  "source": "claude-code",
  "session_id": "abc123",
  "state": "thinking | running_tool | waiting_approval | done | error | idle",
  "project": "aijiang_wallpaper",
  "tool_name": "Bash",
  "summary": "可选，默认不采集",
  "ts": 1766400000,
  "ttl_sec": 120
}
```

**隐私设计**：默认只传 `state`、`tool_name`、`project` 目录名、时间戳；**不采集** prompt 内容、文件路径全量、命令参数、输出文本；`summary` 需用户在设置中显式允许；所有数据仅本地存储。多条会话并存时，舞台取「最高优先级状态」或聚合显示（如「2 个任务进行中」）。

**状态 → 角色映射**（可配置）：

| Agent 状态 | 角色表现 |
| --- | --- |
| thinking | 托腮思考、头顶思考气泡 |
| running_tool | 敲键盘/忙碌动作，小气泡显示工具名（如 Bash、Edit） |
| waiting_approval | 举手/提醒动画 + 气泡（静音、不抢焦点） |
| done | 开心/比心 + 完成气泡，好感度 +N |
| error | 慌张/担心表情 + 报错气泡 |

**v0.1 实现落地（迭代 3，2026-12-22）**：

- **CLI / 协议**：`aijiang-agent emit` 支持直接参数与 Claude hook stdin（只提取 `session_id/cwd/tool_name/hook_event_name` 白名单字段）；事件 schema 严格校验（`v=1`、state 枚举、source/session 白名单、project 仅 basename、ts 不晚于当前、ttl 1..3600、单条 ≤16 KB）。默认 TTL：done 8 s、idle 5 s、error 20 s、其余 120 s；`--ttl-sec` 可覆盖。
- **本机通信**：默认 `~/.aijiang/`（0700），`run/aijiang.sock`（AF_UNIX，0600，同 uid 校验，不支持/不可用时降级状态文件），`agents/<source>-<session>.json`（0600 原子写 + 目录监听 + 500 ms TTL 扫描 + 拒绝符号链接 + 去重）；不监听任何 TCP/UDP。Host 未启动时 CLI 自动写状态文件兜底，hook 模式失败尽量 exit 0。
- **Claude Code hooks**：`aijiang-agent hooks claude-code` 输出 7 个事件的 hooks JSON；`--target <settings.json>` 默认仅预览 diff 不写文件，加 `--confirm` 才先备份 `.bak-<ts>`（0600）再原子合并写回，保留原配置；不自动修改 `~/.claude`。设置窗口只复制 3 步接入指引到剪贴板。
- **聚合与表现**：多会话按优先级聚合（等待确认/错误 > 执行工具/思考 > 完成/待机），标签与活跃会话数；TTL 过期或文件删除后回落 idle；done 事件加好感度（默认 +10 XP，`agent-done`）。渲染层 6 状态 CSS 合成层动作、thinking 闭眼、小额气泡（复用桌面层 DOM，不抢焦点）；视频 replace 模式人物动作限制见 ADR-0005。
- **隐私**：`summary` 默认丢弃，仅设置面板显式开启后本机内存/下发显示（日志仍只记 `hasSummary`）；不采集 prompt/命令参数/文件内容/完整路径；断网可用。文档见 [docs/agent-connector.md](agent-connector.md)，决策见 [ADR-0005](adr/0005-agent-connector-settings.md)。

---

## 5. 里程碑与 MVP 范围

### M0：技术预研（1–2 周，先于功能开发）

- 交付：一个最小 Electron 原型（`prototypes/m0-electron/`）+ 测试矩阵报告（`docs/research/m0-macos-window.md`）+ ADR（`docs/adr/`）。
- 验证项：
  1. 桌面层窗口：macOS 27 上是否稳定位于壁纸之上、图标之下；Spaces 切换、Mission Control、显示桌面；
  2. 点击穿透 + 角色区域命中测试；
  3. 多显示器（不同缩放、外接屏插拔）；
  4. 全屏应用、Stage Manager 下的表现；
  5. 合盖/睡眠唤醒、锁屏解锁后的窗口恢复；
  6. 性能基线：单角色 30fps 的 CPU/GPU/内存/耗电；遮挡与锁屏时暂停策略；与 2.2 硬性预算逐项对比；
  7. 原型对比置顶浮窗模式与自绘壁纸模式的可行性；
  8. **原壁纸恢复**：停用、正常退出、崩溃（`kill -9`）后桌面仍为本机原壁纸，系统壁纸设置与壁纸文件未被修改。
- 退出条件：选定默认窗口策略并记录 ADR；性能基线满足预算，或给出 Tauri 2 / 原生舞台进程 + Web 渲染的对比原型数据与切换建议；原壁纸恢复全部路径验证通过。

**M0 结果（2026-12-22，macOS 27 arm64，详见 `docs/research/m0-macos-window.md`）**

- 窗口策略（ADR-0001，Accepted）：桌面层透明窗口可行（Electron `type:'desktop'` 层级 -2147483624，在系统壁纸之上、Finder 桌面图标 -2147483603 之下）；图标与普通窗口在角色之上；全屏应用中桌面层不可见且自动暂停；置顶浮窗（层级 3）可在全屏应用之上显示；多显示器（虚拟屏 3200×2000@1x）建窗/移除正常；Mission Control 保持显示；Stage Manager、真实锁屏/睡眠唤醒、显示桌面未实测（列入剩余项）。
- 原壁纸恢复：停用、正常退出、`kill -9` 后截图与基线逐像素一致，壁纸 Store 文件 md5 未变；残留窗口 0、进程 0。
- 性能（外部 cputime / RSS 口径）：Electron 30fps CPU 9.60%、内存 365 MB（空窗口 305 MB）；空闲 1fps 0.98%、模拟锁屏 0.38%、全屏遮挡 0.06%；原生 Swift+WKWebView 30fps CPU 7.75%、内存 122 MB → **用户已确认切换外壳（ADR-0002 Accepted，原生 Swift 舞台进程 + WKWebView）**。
- 渲染兼容性 spike（`docs/research/wkwebview-render-spike.md`，2026-12-22）：WebGL2 + PixiJS 可用（Apple GPU、30fps、透明合成正确）；WebGPU adapter / WebCodecs / OffscreenCanvas / rVFC 可用；内存 139–224 MB（≤300 MB）。**WebGL 呈现链路 CPU 约 11–13%（裸 WebGL 最小页 11.19%）> 8% 预算 → 列为 v0.1 首要优化与复测项**。WKWebView 页内 `<video>` 自动播放被手势策略拦截（一次点击后可播）；VP9 alpha WebM 不支持透明；HEVC with alpha 由原生 `AVPlayerLayer` 无需手势正确透明播放（同场景 15.70% vs 页内 `<video>` 20.18% CPU、170.3 vs 223.9 MB）。
- 剩余待人工补测：真实锁屏/合盖睡眠唤醒、Stage Manager、显示桌面、真实鼠标点击、物理外接屏、GPU 隔离占用与电池功耗；v0.1 专项：真实 PixiJS 角色运行时的 CPU 优化复测、AVPlayerLayer 场景 VideoToolbox 辅助进程 CPU、10 分钟长测、Live2D/Spine 兼容性。

### v0.1 MVP（M0 之后，预计 3–4 个迭代）

**目标：macOS 上开箱可用、能感知 Claude Code 工作状态、有一个可养成角色的最小闭环。**

包含：
- 桌面层角色舞台（单显示器、单角色、默认原创占位角色包）；
- 角色包加载（自研格式：分层图 + 参数动画；至少支持一种序列帧/视频格式；透明视频格式为 HEVC with alpha mp4，由原生 AVPlayerLayer 承载）；
- 本地气泡说话（台词包 + 冷却与频率控制，不依赖任何在线服务）；
- 基础好感度（互动/陪伴/Agent 任务完成积累经验与升级，SQLite 持久化）；
- Agent 连接器：`aijiang-agent` CLI + Unix Socket + Claude Code hooks 适配器 + 通用状态文件监听 + 舞台状态映射与气泡；
- 设置面板与菜单栏图标（角色切换/大小/帧率、模块开关、连接器状态与一键接入指引、隐私说明）；
- 基础可见性省电策略（锁屏/遮挡/空闲降帧）。

**不包含**：LLM 对话、TTS、活动日程、多角色、多显示器完整支持、Live2D/Spine、第三方模块、Windows、签名公证分发（MVP 先本地构建运行，v0.2/v1.0 再处理分发）。

**MVP 验收标准**：
- 安装后 3 步内接入 Claude Code（复制 Hook 配置或一键写入），Agent 执行工具时壁纸角色在 1 秒内切换状态；
- 关闭 Agent 后状态在 TTL 内自动回落待机；
- 不抢焦点、不挡桌面图标点击、不因角色存在影响正常鼠标操作；
- 待机 CPU ≤ 8%、稳定内存 ≤ 300 MB（M0 设定预算，以真实角色运行时复测）；锁屏/遮挡/空闲时暂停渲染；spike 显示 WebGL 呈现链路当前约 11–13%，必须优化达标，若无法达标需提交用户决定调整帧率/预算或回退方案；
- 满足 7.4 全部「安全验收项」；
- 停用、退出、崩溃后桌面为本机原壁纸；
- 壁纸本身是动态画面（迭代 4 起：整屏自绘动态壁纸层，背景与角色同窗合成；系统原壁纸设置/文件零触碰）；
- 断网可用（全部 MVP 功能本地运行）。

**v0.1 迭代 1 进展（2026-12-22，已完成）**

- 完成「舞台外壳 + 角色舞台 + 性能过关」：原生 Swift 桌面层舞台宿主（每屏一窗、alpha 命中与鼠标穿透、遮挡/锁屏/空闲/电池降帧、多显示器增删与几何校正、菜单栏图标 + 全局快捷键 ⌥⌘D/⌥⌘P、停用销毁窗口、正常/异常退出清理）+ WKWebView 共享渲染层（TS + Vite；CSS 合成默认 / PixiJS WebGL / Canvas2D 三后端）+ 原创占位角色包（`resources/characters/aijiang-original-default/`，9 张程序绘制分层 PNG，CC0-1.0，格式 v1 见 `docs/character-pack-format.md`）。
- 性能过关（外部 cputime 口径，主屏 1512×982@2x，单角色）：待机 30fps CSS 60 s CPU 5.09%（max 5.57%）/ RSS 137.0 MB / fps 30.6，10 分钟长测 CPU 4.96% / RSS 127.3 MB / fps 30.6；空闲 0fps 0.34%；遮挡 0.23%；模拟锁屏 0.24%；停用 0%；电池 15fps 4.27%。PixiJS WebGL 12.20%、Canvas2D 8.26% 均未作为默认，未放宽预算（ADR-0003）。
- 原壁纸恢复实测通过（停用 / 正常退出 / `kill -9`：无 AI 酱窗口、无残留进程、壁纸 Store md5 一致）；远程导航拦截、无网络端口、依赖审计 0 漏洞；S1–S9 本轮范围内核对见报告。
- 未完成/推迟：透明视频 HEVC alpha 原生 `AVPlayerLayer` 播放（下一迭代，格式字段已定义并校验）；真实锁屏/睡眠唤醒、Stage Manager、显示桌面、物理外接屏、GPU 隔离占用与电池功耗（待人工/后续补测）；气泡台词、好感度、Agent 连接器、设置面板属后续迭代。
- 报告：[docs/research/v0.1-iter1-stage.md](research/v0.1-iter1-stage.md)；决策：[docs/adr/0003-renderer-backend-and-render-path.md](adr/0003-renderer-backend-and-render-path.md)。

**v0.1 迭代 2 进展（2026-12-22，已完成）**

- 完成「气泡说话 + 基础好感度 + 透明视频（AVPlayerLayer）」：气泡为桌面层窗口内 `pointer-events:none` DOM（无独立置顶窗、不拦截鼠标、不抢焦点；原创台词包 21 条，默认 28–70 s 间隔 + 6 s 冷却 + 4.2 s 显示，支持点击/夜间/空闲/电池/升级选词、`config.json bubble`/CLI 调参、`--dialogue` 或 `~/Library/Application Support/Aijiang/dialogue.json` 覆盖、`--no-bubble` 关闭）；好感度 SQLite（`affection.sqlite`，点击默认 +2 XP、陪伴每 60 s +5 XP，`xpNeeded=60+(lv-1)*40`，每次写入刷新 `.bak`，启动校验/损坏恢复，目录 0700/文件 0600，菜单栏摘要与确认重置、`--reset-affection`）；透明视频原生 `AVPlayerLayer`（`AVQueuePlayer+AVPlayerLooper`，HEVC with alpha，非 standby 暂停，缺失/失败/`--no-video` 回退 PNG，新增原创演示包 `aijiang-original-video-demo` 160×200@8fps CC0-1.0，默认包保持纯 PNG）。
- 性能硬预算（虚拟显示器 3200×2000@1x、默认桌面层、CSS + 气泡 + 好感度、外部 cputime 口径含 VTDecoderXPCService）：待机 60 s CPU 均值 7.25% / RSS 143.8 MB / fps 30.1；10 分钟长测 CPU 均值 6.80%（单点峰 8.54%）/ RSS 129.2 MB；空闲 0.26%、遮挡 0.17%、模拟锁屏稳定段 0.34%、停用稳定段 0.05%、电池策略 15fps 5.29%；透明视频演示包（320×400@15 10.21% → 240×300@10 8.08% → 160×200@8 5.71% / 191.5 MB）达标；未放宽预算。虚拟屏口径与迭代 1 主屏浮层不可直接横比。
- 默认启动即桌面层（`-2147483622`）；`--level floating` 仅显式测量/对照并写 warning；Swift 单测断言默认 desktop、低于图标层与普通窗口。原壁纸保障与 S1–S9 保持通过（白名单仅新增受限 `bubble`；无网络端口；依赖审计 0 漏洞；退出后无残留窗口/进程、壁纸 Store md5 不变）。
- 未完成/推迟：Agent 连接器（CLI/Unix Socket/Hook/状态文件）、完整设置面板与首次运行引导留待迭代 3；真实锁屏/睡眠唤醒、Stage Manager、物理外接屏、GPU 隔离占用与真实电池功耗仍待人工/后续补测；高分辨率/帧率自备透明视频素材需按同口径复测。
- 报告：[docs/research/v0.1-iter2-bubble-affection-video.md](research/v0.1-iter2-bubble-affection-video.md)；决策：[docs/adr/0004-bubble-affection-video.md](adr/0004-bubble-affection-video.md)；台词包格式：[docs/dialogue-pack-format.md](dialogue-pack-format.md)。

**v0.1 迭代 3 进展（2026-12-22，已完成 · MVP 收尾）**

- 完成「Agent 连接器 + 最小设置面板 + MVP 验收」：`ConnectorCore` 共享库、`aijiang-agent` CLI（emit / hooks claude-code / mcp 预留）、本机 AF_UNIX Socket（0600，目录 0700，同 uid 校验，无 TCP/UDP）、通用状态文件监听兜底（原子写/0600/去重/拒绝符号链接/TTL 清理）、Claude Code hooks 生成器与安全安装器（默认预览 diff，显式 `--confirm` 备份合并，不自动改用户 `~/.claude`）、状态→角色动作/表情/小额气泡映射、done +10 XP 好感度、多会话聚合与 TTL 回落；`summary` 默认丢弃、需设置显式开启；日志脱敏。
- 设置窗口：原生 AppKit 普通窗口（level 0、不置顶、可滚动、居中到当前舞台屏），从菜单栏「设置…」或 `--open-settings` 打开；可改角色包/渲染后端/待机帧率、气泡开关与频率（最小/最大/冷却+应用）、台词包覆盖选择/清除、好感度查看与确认重置、连接器状态与 `summary` 开关、一键复制 Claude Code 3 步接入指引（剪贴板）、隐私说明、数据/连接器目录、关于/版本；配置 schema v2 校验迁移/0600/0700；ADR-0005。
- 测试口径（用户硬约束，2026-12-22 起生效）：**不得移动系统光标或注入系统级鼠标/键盘事件**（禁止 `CGWarpMouseCursorPosition`、`CGEventPost`、cliclick、AppleScript 模拟点击等）；交互测试使用虚拟显示器 + 应用内测试钩子（`--simclick`、`--simulate-battery`、`--simulate-lock`、`--settings-selftest`、内部 `NSApp.sendAction`）或单测；必须真实界面操作时使用 Computer Use 受控方式。详见 §6.2。
- 验收：逐条对照 §5 MVP 验收标准与 §7.4.1 S1–S9 实测（虚拟显示器 3200×2000@1x、默认桌面层、未使用 `--level floating`），新功能后性能复测达标（数值见验收报告与 README）；停用/正常退出/`kill -9` 后截图区域像素差 0.000、壁纸 Store md5 不变；离线 sandbox 断网运行通过；菜单栏/设置交互与重置确认经应用内自检钩子验证（未注入 OS 输入；真实文件选择面板/物理点击留待 Computer Use/人工）。
- 报告：[docs/research/v0.1-mvp-acceptance.md](research/v0.1-mvp-acceptance.md)；连接器文档：[docs/agent-connector.md](agent-connector.md)；决策：[docs/adr/0005-agent-connector-settings.md](adr/0005-agent-connector-settings.md)。
- 仍未完成/后续：更多连接器适配器（Codex `notify` 与 MCP Server 已在 v0.2 迭代 9 完成，见 [ADR-0011](adr/0011-codex-notify-mcp-server.md)）；真实锁屏/睡眠唤醒、Stage Manager、物理外接屏、真实电池功耗、GPU 隔离占用；NSOpenPanel 实际文件选择/物理菜单点击/真实确认弹窗可由 Computer Use 或人工补测；视频 replace 模式下视频层动作适配；设置页 React/WKWebView 演进。

**v0.1 迭代 4 进展（2026-12-22，已完成 · 壁纸形态修正）**

- 完成「默认形态改为自绘壁纸层动态壁纸」（用户否定透明叠加层形态后由 [ADR-0006](adr/0006-self-drawn-wallpaper-default.md) 改定，取代 [ADR-0001](adr/0001-macos-window-strategy.md) 决策 1/3）：不透明整屏桌面层窗口（层级保持 `-2147483622`：系统壁纸之上、Finder 图标之下、普通窗口之下）+ 原生 Core Animation 整屏动态背景 `WallpaperBackgroundView`（两套原创程序绘制主题：`aurora-night` 极光星夜、`sakura-dawn` 樱色晨曦，不引入第三方素材）+ 既有透明 WKWebView 渲染层（角色/气泡/Agent/透明视频）同窗合成；不改渲染层业务代码、不改桥接/CSP/本地 scheme。
- 状态联动：待机 30fps 背景运行（root layer speed=1）；电池 15fps 与空闲/锁屏/遮挡/暂停时背景冻结（speed=0 + timeOffset 保持画面与时间连续）；停用/退出/`kill -9` 销毁窗口回到系统原壁纸。`--wallpaper-selftest` 与截图两帧对比验证冻结/恢复；`--settings-selftest` 新增 `settings-selftest-wallpaper`（主题切换后舞台不透明/背景一致/预览/持久化/恢复）；`config.json` schema v3 新增 `wallpaperTheme`（v2→v3 迁移单测覆盖）；Swift 单测 26 项通过。
- 设置窗口新增「壁纸主题与预览」分区（主题下拉 + 动画预览 + 当前角色分层缩略），菜单栏新增「壁纸主题」子菜单；`--wallpaper-theme <id>` 可选覆盖，`--wallpaper-mode overlay` 保留旧透明叠加为内部对照（启动 warning、不在设置暴露）。
- 性能硬预算（虚拟显示器 3200×2000@1x、默认自绘壁纸层、CSS + 气泡 + 好感度 + 连接器、外部 cputime 口径）：待机 60 s CPU 均值 6.78% / RSS 峰 120.4 MB / fps 30.1，10 分钟长测 **CPU 均值 6.63%（单点峰 8.51%）/ RSS 峰 113.9 MB / fps 30.0**，空闲 0.61%、遮挡 0.30%、模拟锁屏 0.42%、停用 0.16%、电池策略 6.19%（15 fps，背景冻结），详见 [v0.1 迭代 4 报告](research/v0.1-iter4-self-drawn-wallpaper.md)；均满足 ≤8% / ≤300 MB 硬预算，未放宽预算。WindowServer 合成器侧额外开销已在 ADR-0006 与报告中诚实披露（不计入应用进程口径，列为后续优化/人工补测项）。
- 原壁纸保障复核：停用/正常退出/`kill -9` 后整屏（除菜单栏）与基线逐像素一致（meanAbsDiff 0.000）、应用窗口与进程为 0、系统壁纸 Store md5 不变；普通 level 0 窗口完全盖住壁纸；Finder 图标窗口层级（`winlist` 实测）仍高于壁纸窗口。
- 证据限制如实记录：macOS 仅主显示器绘制桌面图标，虚拟显示器无法拍桌面图标叠加截图；按「不在主屏弹窗/测试用虚拟显示器」约束未在主屏建窗，以 `winlist` 层级 + 应用内层级自检 + M0 同类 P3 证据交叉证明；OS 级真实鼠标点击角色/图标、真实锁屏/睡眠唤醒、Stage Manager、物理外接屏、真实电池整机功耗留待人工/受控补测。
- 报告：[docs/research/v0.1-iter4-self-drawn-wallpaper.md](research/v0.1-iter4-self-drawn-wallpaper.md)；决策：[docs/adr/0006-self-drawn-wallpaper-default.md](adr/0006-self-drawn-wallpaper-default.md)。

**v0.1 迭代 5 进展（2026-12-22，已完成 · 用户本地角色包）**

- 完成「用户本地角色包目录 + 选定同人角色自绘壁纸实测」（[ADR-0007](adr/0007-local-character-packs.md)）：`~/Library/Application Support/Aijiang/characters/<pack-id>/`（目录 0700、文件 0600）启动扫描，`CharacterPackValidator` 沿用渲染层 `validateCharacterPack` 字段规则并额外校验相对路径、逐段 `lstat` 拒绝符号链接、PNG/WebP 真实 UTI、文件大小、像素尺寸与 canvas 宽高比；坏包记录 `character-pack-rejected` 跳过不影响启动。内置包 + 本地包合并（内置在前、本地在后；同名本地覆盖内置；内置默认 id `aijiang-original-default` 受保护），设置窗口角色下拉与菜单栏「角色」子菜单均可选择并持久化到 `config.json`（schema v3 不变）。
- 本地资源经只读 scheme `aijiang://stage/local-characters/<pack-id>/...` 提供（与扫描器共用路径/符号链接校验，仅 PNG/WebP/JSON）；选中本地包时按需把长边 >1600px 层图预缩放缓存到 `~/Library/Application Support/Aijiang/cache/characters/`（0600/0700，指纹=清单+源文件大小/mtime+maxEdge，不修改原包），命中掩码与设置预览改用低分辨率缩略解码。
- 显示规则统一（`packages/renderer/src/layout.ts`）：角色高度 ≤66% 屏高、宽度 ≤40% 屏宽同时约束，锚点位于屏幕横向 78% 与地面线 `H−min(150, 7.5%H)`，按包内 anchor 换算并夹在安全边距；3200×2000 下竖版大立绘 1320px 高、4096 宽设定板 1280px 宽、Q 版三视图 1280×853，不撑爆不拉伸；设置预览按真实 canvas 比例绘制。
- 已在本机应用数据目录安装用户确认的 15 个角色包（DeepSeek 女仆三张、Claude/GPT/Qwen 大图+Q版+GPT 三视图+Qwen 官方参考两张、MiniMax 章鱼娘 M4），Kimi 四个待确认包未安装（用户放入即可自动识别）；**仓库不含任何同人/第三方图片**。
- 实测（虚拟显示器 3200×2000@1x，自绘壁纸层，不移动系统光标/不注入 OS 键鼠）：截图验证 deepseek-maid-stand、claude-stand、gpt-chibi、qwen-stand、minimax-octopus-m4 及 claude-sheet、deepseek-maid-chibi、gpt-turnaround；真实大图 claude-stand（2286×4096，源图 10.6 MB）待机 60 s **CPU 均值 7.50%（峰 9.49%）/ RSS 均值 114.9 MB（峰 154.2 MB）/ fps 30.0**，满足 ≤8% / ≤300 MB 硬预算，未放宽预算；无缓存对照 30 s 6.80%/120.8 MB，默认原创包回归 30 s 7.01%/72.2 MB。
- 回归与单测：渲染层 31 项、Swift 34 项（新增 `LocalCharacterPacksTests` 8 项）全部通过；`--settings-selftest` 全部 ok（新增 `settings-selftest-local-character` 验证下拉选择/持久化/舞台切换/菜单切回），默认角色保持原创占位包。
- 报告：[docs/research/v0.1-iter5-local-character-packs.md](research/v0.1-iter5-local-character-packs.md)；决策：[docs/adr/0007-local-character-packs.md](adr/0007-local-character-packs.md)。
- 遗留：本地包透明视频层未用真实素材实测；10 分钟长测/真机主屏功耗未复测；设置面板暂无「重新扫描/导入」按钮（放包后重启生效）；缓存目录清理策略与按包手工布局微调留待后续。

**v0.1 迭代 6 进展（2026-12-23，已完成 · 产品表达层 / 夜航玻璃）**

- 完成「设置窗口 + 首次启动引导 + 菜单栏信息架构 + 统一反馈与可访问性」（[ADR-0008](adr/0008-settings-swiftui-night-glass.md)），应用版本升至 `0.2.0-dev`（StageInfo / Info.plist / 根 package.json）；**不动渲染层**（`packages/renderer` 无 diff，气泡/HUD/升级卡等渲染层改版留待后续）。
- 设置窗口：SwiftUI 内嵌原 `NSWindow`（`NSHostingController` + `sizingOptions = []`；本机 CLT 缺 SwiftUIMacros，禁用 `@State`，状态放 `ObservableObject` 视图模型/hoverModel/AppKit 脉冲视图）；920×620 / 最小 820×560、普通 level 0、不置顶、标题「AI 酱 · 设置」；深色玻璃背景 + 设计 token（`DS`）+ 主题联动强调色（极光青/樱粉）；侧栏 5 页：
  - 外观：16:10 实时预览、2 列主题卡（程序绘制缩略图 + 选中描边/勾选）、角色卡网格（多图层合成缩略图、内置/本地徽标、短名）、无本地包空态卡、被拒绝包中文原因折叠、高级折叠（渲染方式/待机流畅度/空闲暂停）。
  - 陪伴：气泡开关/频率分段（少/适中/多）/显示时长滑杆/自定义折叠（即时校验）、台词来源文件名 + 选择/恢复默认/内联错误、好感度等级环/进度条/统计/重置确认。
  - Agent 联动：人话状态卡（脉冲点 + 最近更新 + 降级 Banner）、5 状态图例、Claude Code 三步接入 + 命令框 + 复制命令、summary 开关、连接器详情折叠。
  - 隐私与数据：三句结论卡、数据位置（打开目录）、完整说明折叠；关于：程序绘制图标、`StageInfo.version`、项目地址/许可证/素材说明、重新查看引导。
- 首次引导：`OnboardingWindowController` 880×560 普通 level 0 窗口（可关闭不可缩放、居中、不置顶），5 步（欢迎/主题/角色与无本地包空态/Agent 提示/快捷键与停用还原），左侧复用实时预览、右上跳过、底部步骤点；完成或跳过写独立 `ui-state.json`（0700/0600，`onboardingVersion=1`，`config.json` schema v3 不变），二次启动不自动出现，设置/参数可重看。
- 菜单栏重组：顶部两行摘要（运行中/已暂停/已停用；停用时「桌面已恢复原壁纸」；主题 · 角色短名 · 好感度 Lv.N[ · Agent]）；设置… ⌘, / 暂停动画·继续动画（⌥⌘P、带勾）/ 停用壁纸（恢复原壁纸）·启用壁纸（⌥⌘D、带勾）/ 壁纸主题 ▸ / 角色 ▸（内置本地分隔、短名、打开角色文件夹…、重新扫描角色）/ 好感度 ▸（详情/统计/重置好感度…）/ 退出 AI 酱 ⌘Q。
- 统一反馈/可访问性/性能：窗口底部 Toast（高 34、2.4s 自动消失、同屏一条）；主题切换 300ms 交叉淡入（预览与壁纸背景）；切页/关闭停止预览动画；Reduce Motion（去位移/循环脉冲）、Reduce Transparency（玻璃底降级纯色）；无新增置顶窗口/常驻定时器。图片缩略图 `CharacterThumbnailLoader` 按 z 轴合成全部静态图层（修复内置占位角色只取顶层的问题）。
- 验证（虚拟显示器 displayID 37，3200×2000@1x；不移动真实光标/不注入 OS 键鼠/不在主屏弹窗）：`--settings-selftest`（含 redesign/主题/角色/本地角色/渲染/帧率/气泡/台词/复制/重置/Toast 全部 ok，窗口 920×620 最小 820×560 level 0 断言通过）、`--onboarding-selftest`（完成/重开/跳过、0600/0700、version 1）、`--menu-selftest`（顺序/摘要/勾选/热键/子菜单）、`--wallpaper-selftest` 回归全 ok；截图（设置 5 页、空态、樱色强调色、引导 5 步与本地角色版、加高窗口长内容视图）存 `build/review-shots-ui/`（不进 git）；Swift 单测 **45 项 / 7 套件**（新增 `UIStateStoreTests` 5 + `SettingsLogicTests` 6），渲染层 typecheck + 31 项通过。未改渲染层，本轮未复测性能（设置预览停止已自检）。
- 证据限制：虚拟显示器非 `NSScreen.main`，`--show-menu` 安全阀记 `menu-shot-skipped`，菜单栏弹出截图需真机主屏人工复核；折叠以下内容以临时加高窗口核对（调试钩子已移除）。
- 报告：[docs/research/v0.1-iter6-ui-redesign.md](research/v0.1-iter6-ui-redesign.md)；决策：[docs/adr/0008-settings-swiftui-night-glass.md](adr/0008-settings-swiftui-night-glass.md)。
- 遗留：渲染层气泡/HUD 设计未做；真机主屏菜单弹出目视复核、真实 Finder 打开与滚动/悬停手感留待人工；设置仅深色（P2 浅色适配）。

**v0.1 迭代 7 进展（2026-12-23，已完成 · 壁纸渲染层视觉升级 / 夜航玻璃）**

- 完成「壁纸画面内视觉表达升级」（[ADR-0009](adr/0009-wallpaper-visual-night-glass.md)）：气泡改为深色玻璃（`rgba(12,17,36,0.86)` + `backdrop-filter: blur(18px) saturate(1.35)`、1px 白 16% 描边、柔和阴影、圆角 16、max-width 300；agent 变体 260/圆角 14/2 行；长文本 3 行截断；圆点与描边随主题强调色极光 `#6EE7D3` / 樱色 `#FF9FB8` 联动；进 180ms / 出 140ms；隐藏态 `display:none`；`pointer-events:none`；调度/冷却/台词逻辑未改）。
- Agent 状态 HUD：右上角状态胶囊（高 30、`rgba(10,15,34,0.78)` + blur 20、`top: 36px` 避让菜单栏），状态点脉冲（thinking/running 1.6s、waiting 1.2s + 琥珀边框）+ 中文文案「在思考 / 正在执行 Bash（或 正在执行工具）/ 等你确认 / 完成了 / 出错了」+ 多会话「· N 个任务」+ 来源（Claude Code / Codex / Cursor / Gemini CLI / Qwen Code）；仅活跃时出现；`done` 2.4s、`error` 5.0s 自动收起；idle 淡出隐藏；仅在桌面层 WKWebView DOM 内。
- 好感度与点击反馈：点击 3 颗错峰 80ms 的 20px 主题色原创 SVG 爱心（700ms、400ms 后淡出）；`affection-gain` 的 `+N` 浮字改深色玻璃小胶囊（600ms、上浮 24px）；升级卡「好感度 Lv.N」+ 主题渐变进度条 + 「40 / 100 XP」（进 240ms / 停留 2.8s / 出 200ms，不做常驻大面板）；升级卡期间气泡自动上移避让、升级台词延迟 1.2s + 120ms。
- 可访问性：`prefers-reduced-motion` 去位移/脉冲/进度过渡只留透明度与静态色；`prefers-reduced-transparency` 玻璃降级纯色（0.94/0.94/0.95）；正文对比度约 13:1；状态不单靠颜色。
- 数据与钩子：渲染层收到 `agentTool/agentSource/agentSessionCount/themeAccent`；`level-up` 事件带 `xpInLevel/xpNeeded/totalXP`；新增 `affection-gain` 事件；Swift 新增 `--simulate-agent <state>`（delay/label/source/count/sessions）与 `--simulate-bubble <category>`（delay）测试钩子；渲染层新增 `simulate-bubble` host 事件；真实连接器 `aijiang-agent emit` 路径同时验证。
- 验证（虚拟显示器 displayID 38，3200×2000@1x；不移动真实光标/不注入 OS 键鼠/不在主屏弹窗）：HUD thinking/done/error/idle、升级卡 240/2800ms 与台词延迟 1207ms、点击爱心、真实连接器多会话、长文本 3 行截断均验证；截图 18 张整屏 + 14 张特写（主仓 `build/review-shots-visual/`，不进 git）逐张目检；渲染层单测 **45 项 / 7 文件**（新增 hud 7 + visual 7）与 Swift **45 项 / 7 套件**通过。
- 性能复测（外部 cputime 口径，极光星夜，CSS 后端，`--ignore-battery --idle-sec 100000`）：本地大立绘 `claude-stand` 待机 60s **CPU 7.84% / RSS 135.1 MB（峰 151.3） / fps 30.1**（达标）；内置角色待机 60s **8.17%**（同环境迭代 6 基线 8.13%，差 +0.04pp 噪声内）→ 超 ≤8% 预算 0.17pp，归因环境基线漂移，已做气泡 blur A/B（稳态无成本）与根层 `will-change`（无收益，已回退）排查，**未自行放宽预算**，提交数据与处置选项；Agent 活跃 30s 8.83% / RSS 189.6 MB；空闲 0.57%、模拟锁屏 0.35%、遮挡 0.28%（降载 ≥93% 未回归）；RSS 全部 ≤190 MB（≤300 MB）。
- 报告：[docs/research/v0.1-iter7-wallpaper-visual.md](research/v0.1-iter7-wallpaper-visual.md)；决策：[docs/adr/0009-wallpaper-visual-night-glass.md](adr/0009-wallpaper-visual-night-glass.md)。
- 遗留：内置角色待机 CPU 8.17% 当前环境略超 ≤8%（待用户选择：保持现状安静环境复测 / 待机 24fps / 玻璃降级纯色）；HUD 来源只显示 topSource（混合来源未做多标签）；真实显示器/多显示器/真实鼠标点击人工目检留待后续；既有渲染循环每帧样式/合成重算未重构。

**v0.2 迭代 8 进展（2026-12-23，已完成 · 活动与日程）**

- 完成 §4 M5「活动与日程」（[ADR-0010](adr/0010-schedule-activities.md)）：待机活动（发呆/看书/喝茶/夜间打瞌睡，权重 0–10 可配、切换间隔默认 240–480s、夜间 22:00–6:00 自动打瞌睡、空闲复用既有 `idle-sec` 自动休息闭眼；程序绘制原创 SVG 道具 + 仅 HTML 容器动画；可总开关；温和切换不抢焦点）、番茄钟（默认关闭，专注 25 / 休息 5 分钟可配、自动下一轮；专注态 + 左上角 Night Glass HUD「专注中/休息中 mm:ss 第 N 轮 + 进度条」；阶段结束气泡 + 可选系统通知；菜单栏状态项）、定时提醒（每日/一次性，时间 + 一句话，1 分钟窗口 + `lastFiredKey` 去重，一次性触发后自动停用；最多 50 条/120 字；日志不记文案）、系统通知 `SystemNotifier`（默认全局关闭，仅首次开启时请求授权，拒绝/不可用不影响气泡；本地即时通知、不联网）。
- 配置：`config.json` schema **v4** 新增 `schedule`（activities/pomodoro/reminders/systemNotifications），`ScheduleConfigNormalizer` 归一化校验，v3 自动迁移回写；宿主 `StageController+Schedule.swift` 复用既有 1s `stateTick/idleTick`，**不新增周期定时器**，仅日程签名变化才 pushState；`updateUserConfig(rebuild:false)` 不重建 WKWebView。
- 渲染层：`packages/renderer/src/schedule/activity.ts`（原创 SVG 道具 + `ActivityView`）、`pomodoro.ts`（纯函数 + `PomodoroHudView`）；气泡变体扩展 `activity/pomodoro/reminder`；全部在现有桌面层 WKWebView DOM 内（`pointer-events:none`，不新建窗口/进程/WebView、不进命中掩码）；`prefers-reduced-motion` / `prefers-reduced-transparency` 降级。
- 设置窗口新增「日程」页（SwiftUI 夜航玻璃三张 `GlassCard`：待机活动 / 番茄钟 / 定时提醒含空态与添加表单 + 系统通知；侧栏 6 页；仍 level 0、920×620 / 最小 820×560、不置顶、不动鼠标）。
- 测试与钩子：新增 `--simulate-activity` / `--simulate-pomodoro` / `--simulate-reminder`（各带 delay）、`--schedule-selftest`、`--settings-window-height`（截图辅助）；设置自检新增 `settings-selftest-schedule` 并断言 6 页；单测 Swift **66 项 / 11 套件**（新增 `ScheduleTests.swift` 21 项）、渲染层 **53 项 / 8 文件**（新增 `schedule.test.ts` 8 项）；`--schedule-selftest` 全部子项 true、`--settings-selftest` 全部 ok。
- 验证（虚拟显示器 displayID 39，3200×2000@1x；不移动真实光标/不注入 OS 键鼠/不在主屏弹窗）：活动/番茄钟/提醒场景日志与 13 张截图（主仓 `build/review-shots-schedule/`，不进 git）逐张目检；配置 v4 落盘与恢复经自检确认。
- 性能复测（外部 cputime 口径，极光星夜，CSS 后端，`--ignore-battery --idle-sec 100000`）：关键优化——活动 SVG 内部循环动画 30s 16.31%（早期含滤镜 60s 18.7%）→ 仅 HTML 容器动画 30s **7.81%**；番茄钟静态环 + 进度条无过渡 + 去 HUD `backdrop-filter` 9.81% → **9.39%**（60s）；最终 60s 待机（活动开）**8.95%**（RSS 148.8 MB / 峰 157.8）、同环境活动关闭对照 **8.91%**（30s 8.11%）→ 活动增量≈0；番茄钟专注 60s **9.39%**（RSS 156.5 MB / 峰 191.7、fps 30.1）、RSS 全部 ≤192 MB（≤300 MB）。当前环境基线偏高（load 2.9–4.1 / WindowServer ~44%），绝对 CPU 超 ≤8% 预算约 0.9–1.4pp，**未自行放宽预算**，处置选项见报告。
- 报告：[docs/research/v0.2-iter8-schedule-activities.md](research/v0.2-iter8-schedule-activities.md)；决策：[docs/adr/0010-schedule-activities.md](adr/0010-schedule-activities.md)。
- 遗留：性能绝对数待安静环境复测或用户选择处置；系统通知真实横幅人工目检；提醒不补发/不后台、无历史统计；提醒不支持原地编辑；樱色主题未逐张重拍；`--wallpaper-selftest` 未随本轮重跑。

**v0.2 迭代 9 进展（2026-12-23，已完成 · Codex notify 与 MCP Server）**

- 完成 `4.1 的 Codex 与 MCP 路径（[ADR-0011](adr/0011-codex-notify-mcp-server.md)）：
  - Codex notify 适配器（`CodexAdapter.swift`）：`CodexNotifyPayload` 白名单解析 `type/thread-id/turn-id/cwd/client`（兼容 `thread_id`；显式忽略 `input-messages`/`last-assistant-message`、不落盘不记日志）、`CodexNotifyMapper` 事件映射（`agent-turn-complete`→done、`approval-requested`→waiting_approval、`session-end`/`turn-aborted`→idle、`turn-start`→thinking、`error`→error，未知保守 thinking）；`emit --source codex` 支持 argv 末尾 JSON / `--payload` / stdin；
  - 配置生成器 `hooks codex`（`CodexConfigInstaller`）：片段打印、`--target` 预览 diff、`--confirm` 备份 `.bak-<ts>`（0600）+ 原子写（0600）、已有不同顶层 notify 冲突默认 exit 1 不改文件（`--replace` 才替换）、相同内容幂等、`--format hooks` 生成可选 `~/.codex/hooks.json`（6 事件，SessionEnd timeout 3s）；
  - stdio MCP Server（`MCPServer.swift` + `AgentCLI.runMCP`）：逐行 JSON-RPC 2.0，stdout 仅协议消息；initialize（版本协商 2025-06-18 / 2025-03-26 / 2024-11-05）、notifications/initialized、ping、tools/list、tools/call；工具 `aijiang_report_status`（state 必填枚举六态）与 `aijiang_notify_done`；协议错误码 -32700/-32600/-32601/-32602、业务错误 `isError:true`；参数清洗 tool_name ≤64 / project basename / summary ≤200；
  - 共享分发（`ConnectorHost.swift`）：新增 `AgentEventDispatcher.send`（Socket 优先、失败原子写状态文件 0600）供 emit 与 MCP 共用，默认 `--source mcp` / `--session-id mcp-<pid>`；
  - 通用状态文件：`docs/agent-connector.md` 重写为 v0.2（选型表、Claude/Codex 3 步、MCP 配置、schema + bash 一行 + Python 原子写示例、CLI 0.2.0 用法、Socket/文件协议、映射聚合、隐私、FAQ、变更记录），实测 `codex` 来源经文件与 Socket 双路径接收；
  - 设置 Agent 联动页（Night Glass）：Claude Code（Hooks）与 Codex CLI（notify）两张 3 步接入卡（命令框 + 复制）+ 通用卡（MCP/CLI/状态文件能力标签 + MCP 配置 JSON + 复制 MCP 配置 + CLI 示例）；保留 summary 开关与连接器详情；6 页、920×620、level 0 不变；`SettingsViewModel` 新增 codex/mcp 复制指引与反馈（原 Claude 文案不变）。
- 测试与验证：`aijiang-agent` 版本 **0.2.0**；新增 `ConnectorV02Tests.swift`（6 项 / 2 套件），Swift 单测 **72 项 / 13 套件**全绿；设置自检新增 `settings-selftest-copy-codex` / `settings-selftest-copy-mcp` 全部 ok；虚拟显示器 displayID 40（不移动光标/不注入 OS 键鼠）实测 MCP 上报 → HUD「正在执行 Bash · mcp」、MCP 完成 → HUD「完成了」+ 气泡 + XP +10、外部状态文件 waiting_approval → HUD「等你确认 · 2 个任务 · Codex」、Codex notify 模拟 → HUD「完成了 · Codex」+ XP +10；无 TCP/UDP 监听、无残留进程、临时目录 700/600、stats 无敏感词泄漏；截图 6 张（主仓 `build/review-shots-agent/`，不进 git）。
- 性能（30s 待机，`build/perf/iter9/standby-30.json`）：CPU 均值 **8.36%**（7.85–8.95）、RSS 均值 144.1 MB（峰 173.5）、fps 30.1，与迭代 8 基线一致；无新增常驻进程/定时器，渲染层未改。
- 报告：[docs/research/v0.2-iter9-codex-mcp.md](research/v0.2-iter9-codex-mcp.md)；决策：[docs/adr/0011-codex-notify-mcp-server.md](adr/0011-codex-notify-mcp-server.md)。
- 遗留：真实 Codex 客户端真机首次跑通（notify 实际调用、`/hooks` 信任、MCP 客户端粘贴配置）；Codex notify 仅官方 `agent-turn-complete`，日常执行态靠可选 hooks / MCP / 状态文件；MCP 仅 stdio 与两个工具；默认设置窗口高度下 Agent 页需滚动看完整通用卡。

### v0.2

- 活动与日程模块（待机活动、番茄钟、定时提醒、空闲感知）：✅ 已在 v0.2 迭代 8 完成（[迭代 8 报告](research/v0.2-iter8-schedule-activities.md)、[ADR-0010](adr/0010-schedule-activities.md)）；
- 更多 Agent 连接器：✅ Codex `notify` 适配器与 stdio MCP Server（`aijiang-agent mcp`）已在 v0.2 迭代 9 完成（[迭代 9 报告](research/v0.2-iter9-codex-mcp.md)、[ADR-0011](adr/0011-codex-notify-mcp-server.md)）；其他工具薄适配器与示例脚本继续按 [docs/agent-connector.md](agent-connector.md) 的通用状态文件/CLI 接入；
- LLM 对话增强：✅ 已在 v0.2 迭代 10 完成（用户自备 OpenAI 兼容接口 + Keychain 存 Key + 人设 prompt；默认关闭、宿主代发请求与本地回退、设置「AI 对话（实验）」卡片、schema v5；[迭代 10 报告](research/v0.2-iter10-llm-chat.md)、[ADR-0012](adr/0012-llm-chat-enhancement.md)）；
- ✅ v0.2 收尾验收完成（2026-12-23）：全量回归、性能复测、原壁纸恢复与安全项、仓库整理、早间截图包、验收文档全部完成，详见 [docs/research/v0.2-acceptance.md](research/v0.2-acceptance.md)；以下条目**留待 v0.2 之后**：
- 桌宠互动（点击、拖拽、喂食）与「置顶浮窗陪伴模式」；
- 多显示器支持（每屏舞台、主屏/指定屏）；
- 角色包导入/导出与角色包管理器雏形（v0.1 迭代 5 已完成本地角色包目录加载/校验/设置与菜单选择/大图预缩放缓存，[ADR-0007](adr/0007-local-character-packs.md)；v0.1 迭代 6 已补「打开角色文件夹」「重新扫描角色」与空态/被拒绝包说明；导入导出 UI 与拖拽安装留待 v0.2）。

### v1.0

- macOS 正式分发：Developer ID 签名、Hardened Runtime、公证、DMG 打包、自动更新（Sparkle 或 Electron autoUpdater，需签名校验）；
- 模块 SDK 与受限第三方模块；
- 可选 Live2D 适配器（用户自备运行时；如确认可取得授权也可评估官方集成）；
- 多角色与角色间互动、成就/换装；
- 性能与稳定性达标（长时间运行无泄漏）；
- 视情况启动 Windows 可行性调研。

---

## 6. 仓库目录结构建议与开发约定

### 6.1 目录结构（目标形态）

```
aijiang_wallpaper/
├─ README.md                  # 项目简介、功能列表、当前状态、路线图
├─ docs/
│  ├─ PLAN.md                 # 本规划文档
│  ├─ adr/                    # 架构决策记录（M0 窗口策略、外壳选型等）
│  └─ research/               # M0 测试矩阵与调研报告
├─ prototypes/                # M0 预研原型（不属于产品代码）
│  ├─ m0-electron/            # Electron 桌面层/浮窗/自绘壁纸原型 + 测量工具
│  ├─ m0-native-wkwebview/    # 原生 Swift + WKWebView 对比原型
│  └─ m0-wkwebview-spike/     # WKWebView 渲染兼容性 spike（PixiJS WebGL + 透明视频）
├─ apps/
│  ├─ desktop/                # 桌面外壳（原生 Swift 舞台进程 + WKWebView；ADR-0002 Accepted）
│  └─ agent-cli/              # aijiang-agent：emit / mcp / 状态文件工具
├─ packages/
│  ├─ core/                   # 内核：事件总线、状态机、调度、模块契约
│  ├─ renderer/               # PixiJS 角色运行时（角色包解析、动画、命中测试）
│  ├─ connector-protocol/     # 连接器事件 schema 与校验
│  ├─ modules/                # 内置模块（bubble / affection / schedule / agent-bridge ...）
│  └─ shared/                 # 类型、工具、常量
├─ resources/
│  ├─ characters/             # 仅放原创占位角色包；不提交任何第三方素材
│  └─ icons/
├─ scripts/                   # 构建、打包、验证脚本
├─ tests/                     # 集成/E2E 测试
└─ .gitignore
```

> 当前仓库处于 v0.1 迭代 2 完成阶段：在迭代 1 基础上，`apps/desktop/` 新增 `Affection.swift`、`StageVideo.swift` 与 Swift Testing 单测 `Tests/AijiangStageTests/`；`packages/renderer/` 新增 `src/bubble/{dialogue,scheduler,ui}.ts` 与 `tests/bubble.test.ts`；`resources/characters/` 新增默认包 `dialogue.json` 与原创透明视频演示包 `aijiang-original-video-demo/`；`scripts/` 新增视频素材生成脚本 `generate-video-demo.swift/.sh`，`perf/measure.py` 纳入 `VTDecoderXPCService`；`docs/` 新增 `dialogue-pack-format.md`、`adr/0004-bubble-affection-video.md` 与 `research/v0.1-iter2-bubble-affection-video.md`。`packages/core/`、`apps/agent-cli/`、`packages/connector-protocol/`、`packages/modules/`、`packages/shared/` 等目录在后续迭代创建，不提前占位。**v0.1 迭代 4（2026-12-22）**：`apps/desktop/` 新增 `WallpaperTheme.swift`、`WallpaperBackgroundView.swift`、`WallpaperPreviewView.swift` 与单测 `WallpaperThemeTests.swift`，修改 `StageWindow/StageView/StageController/SettingsWindowController/ConfigStore/Options` 支持自绘壁纸层与主题；`docs/` 新增 `adr/0006-self-drawn-wallpaper-default.md` 与 `research/v0.1-iter4-self-drawn-wallpaper.md`。**v0.1 迭代 5（2026-12-22）**：`apps/desktop/` 新增 `LocalCharacterPacks.swift` 与单测 `LocalCharacterPacksTests.swift`，修改 `StageController/StageSchemeHandler/StageView/HitMaskBuilder/WallpaperPreviewView/SettingsWindowController/ConfigStore/Options` 支持本地角色包扫描/校验/只读映射/预缩放缓存/权限；`packages/renderer/` 修改 `layout.ts` 与 `tests/layout.test.ts`；`docs/` 新增 `adr/0007-local-character-packs.md`、`research/v0.1-iter5-local-character-packs.md` 及 `research/evidence/v01-iter5-*` 截图/性能证据。**v0.1 迭代 6（2026-12-23，产品表达层）**：`apps/desktop/` 新增 `UIStateStore.swift`、`SettingsLogic.swift`、`DesignSystem.swift`、`CharacterThumbnailLoader.swift`、`SettingsViewModel.swift`、`SettingsRootView.swift`、`SettingsComponents.swift`、`SettingsPages.swift`、`OnboardingWindowController.swift`、`OnboardingView.swift` 与单测 `UIStateAndSettingsTests.swift`，重写 `SettingsWindowController.swift`，修改 `StageController/StageView/WallpaperPreviewView/Options/StageInfo`（菜单重组、引导调度、主题 300ms 交叉淡入、版本 0.2.0-dev）；`docs/` 新增 `adr/0008-settings-swiftui-night-glass.md` 与 `research/v0.1-iter6-ui-redesign.md`；渲染层无改动（截图存本地 `build/review-shots-ui/`，不进 git）。**v0.1 迭代 7（2026-12-23，壁纸渲染层视觉升级）**：`packages/renderer/` 新增 `src/agent/hud.ts`、`src/visual/theme.ts`、`src/visual/feedback.ts`、`tests/hud.test.ts`、`tests/visual.test.ts`，重写 `src/bubble/ui.ts`、`src/styles.css`，修改 `src/main.ts`、`src/types.ts`；`apps/desktop/` 修改 `Options.swift`、`StageController.swift`、`StageView.swift`（Agent 数据字段、`themeAccent`、升级/点击事件字段与 `--simulate-agent*` / `--simulate-bubble*` 测试钩子）；`docs/` 新增 `adr/0009-wallpaper-visual-night-glass.md` 与 `research/v0.1-iter7-wallpaper-visual.md`（截图存本地 `build/review-shots-visual/`，不进 git）。**v0.2 迭代 8（2026-12-23，活动与日程）**：`apps/desktop/` 新增 `Schedule.swift`、`StageController+Schedule.swift`、`SystemNotifier.swift`、`SchedulePage.swift` 与单测 `ScheduleTests.swift`，修改 `Package.swift`、`ConfigStore.swift`、`Options.swift`、`StageController.swift`、`SettingsViewModel.swift`、`SettingsRootView.swift`、`SettingsWindowController.swift`；`packages/renderer/` 新增 `src/schedule/activity.ts`、`src/schedule/pomodoro.ts`、`tests/schedule.test.ts`，修改 `src/main.ts`、`src/types.ts`、`src/bubble/ui.ts`、`src/styles.css`；`docs/` 新增 `adr/0010-schedule-activities.md` 与 `research/v0.2-iter8-schedule-activities.md`（截图存本地 `build/review-shots-schedule/`，不进 git）。**v0.2 迭代 9（2026-12-23，Codex notify 与 MCP Server）**：`apps/desktop/Sources/ConnectorCore/` 新增 `CodexAdapter.swift`、`MCPServer.swift`，修改 `AgentCLI.swift`（版本 0.2.0：`emit --source codex`、`hooks codex`、`mcp`）、`ConnectorHost.swift`（`AgentEventDispatcher`）、`HookGenerator.swift`（`codexEvents` / `codexHooksConfig`）；`apps/desktop/Sources/AijiangStage/` 修改 `SettingsPages.swift`、`SettingsViewModel.swift`、`SettingsWindowController.swift`（Agent 联动页：Claude Code / Codex CLI / 通用卡，自检新增 copy-codex / copy-mcp）；`apps/desktop/Tests/AijiangStageTests/ConnectorV02Tests.swift`（新，6 项）；`docs/` 新增 `adr/0011-codex-notify-mcp-server.md`、`research/v0.2-iter9-codex-mcp.md` 并重写 `agent-connector.md`；渲染层无改动（截图存本地 `build/review-shots-agent/`，不进 git）。**v0.2 迭代 10（2026-12-23，可选 LLM 对话增强）**：`apps/desktop/Sources/AijiangStage/` 新增 `LLMChat.swift`、`StageController+LLM.swift`、`LLMChatCard.swift`，修改 `StageController.swift`、`StageView.swift`、`StageInfo.swift`、`ConfigStore.swift`（schema v5）、`Options.swift`、`SettingsPages.swift`、`SettingsViewModel.swift`、`SettingsWindowController.swift`（`settings-selftest-llm`）、`Package.swift`（链接 Security）；`apps/desktop/Tests/AijiangStageTests/LLMChatTests.swift`（新，13 项 / 4 套件），更新 ConnectorTests / ScheduleTests / WallpaperThemeTests / UIStateAndSettingsTests 的 schema 5 断言；`packages/renderer/` 新增 `src/bubble/llm.ts`、`tests/llm.test.ts`（9 项），修改 `src/main.ts`、`src/bridge.ts`、`src/types.ts`、`src/bubble/ui.ts`、`src/styles.css`；`docs/` 新增 `adr/0012-llm-chat-enhancement.md`、`research/v0.2-iter10-llm-chat.md`（截图存本地 `build/review-shots-llm/`，不进 git）。

### 6.2 开发约定

- **语言与工具链**：Swift（舞台宿主，AppKit/WKWebView/AVFoundation）+ TypeScript（strict，Web 渲染层与模块）+ pnpm workspace + Vite；格式与 lint 在初始化实现时确定（建议 swift-format + ESLint + Prettier）。
- **测试**：`packages/core` 状态机与模块逻辑用 Vitest 单测；舞台窗口与连接器用集成测试；性能用固定场景脚本测量并记录。
- **测试环境硬约束（2026-12-22 用户要求，自迭代 3 起生效）**：
  - **测试时不得移动用户的鼠标**：禁止使用任何会移动真实系统光标或注入系统级鼠标/键盘事件的手段，包括但不限于 `CGWarpMouseCursorPosition`、`CGEventPost`、cliclick、AppleScript/System Events 模拟点击、`osascript` 按键等。
  - 点击/交互行为用**应用内测试钩子**（如 `--simclick`、`--simulate-battery`、`--simulate-lock`、`--open-settings`、`--settings-selftest`、进程内 `NSApp.sendAction`）或单测/逻辑测试验证，不碰 OS 光标。
  - 需要真实界面操作（点菜单栏、点设置面板、点确认弹窗、文件选择面板）时，用宿主提供的 **Computer Use** 受控方式，或用应用内受控动作验证 wiring + 逻辑；不要在命令行脚本里挪鼠标。
  - 界面/性能/截图测试优先使用**虚拟显示器 + 默认桌面层**（`build/tools/bin/vdisplay`，不传 `--level floating`、不在主屏弹浮窗）；结束前清理测试进程、窗口与虚拟显示器。
  - 本轮验证记录中若在约束生效前使用过合成输入/探索脚本，必须在报告如实说明并移除脚本；最终验收证据不得依赖这些手段。
- **提交规范**：Conventional Commits（`feat:`、`fix:`、`docs:`、`chore:`、`refactor:` 等）；默认分支 `main`；功能分支合并前自检。
- **文档**：架构与关键取舍写 ADR 放 `docs/adr/`；调研与实测数据放 `docs/research/`；README 保持「简介 / 功能 / 当前状态 / 路线图」四段及时更新。
- **安全边界**：舞台 WebView 只加载本地打包内容，禁止远程页面/iframe；原生侧桥接用 `WKScriptMessageHandler` 白名单 + 受限 `evaluateJavaScript`，Web 内容无原生能力（Electron 对照组用 `contextIsolation: true`、`nodeIntegration: false`、`sandbox: true`）；连接器仅本地通信；密钥只进 Keychain；日志脱敏。
- **素材纪律**：仓库内禁止提交任何受版权保护的角色素材、模型、字体、音频；默认占位角色由项目原创；`resources/characters/` 仅保留原创内容。
- **决策留痕**：窗口层级、渲染格式、外壳选型等高风险决策必须有 M0 实测数据支撑，不凭经验断言。

---

## 7. 风险与合规

### 7.1 知识产权与角色形象（最高优先级风险）

- **不内置任何受版权保护的素材**：主流大模型拟人化形象（含同人图、官方吉祥物、二创 Live2D 模型等）的著作权和商标权归各自权利人所有。本仓库**不包含**任何此类素材，默认角色为项目原创占位形象。用户审核选定的同人/第三方角色包只存放在用户本机 `~/Library/Application Support/Aijiang/characters/`（v0.1 迭代 5），不进仓库、不随安装包分发；`docs/research/evidence/v01-iter5-*.jpg` 仅为本地验收截图证据，形象版权仍归原作者/官方所有。
- **素材由用户自备或使用可授权资源**：角色包格式与引擎分离；用户导入自己拥有权利或获得授权的素材；社区角色包由上传者承担权利责任，项目提供举报/下架流程。
- **品牌与商标**：项目不使用模型厂商的官方 Logo、名称做误导性背书；如角色包引用模型名称（如「Claude 娘」「GPT 娘」等粉丝称谓），需标注为非官方同人创作，不暗示厂商认可或合作；对明确禁止同人/二创的厂商内容不提供支持。
- **技术授权**：
  - Live2D Cubism SDK：官方许可说明正式发行需 SDK 发行许可，个人/小规模发行商可能被免除但「可扩展性应用程序」需单独审查合同；引擎默认不集成，仅提供用户自备运行时的适配器，正式集成前咨询 Live2D 并取得许可。
  - Spine：运行时有独立许可，默认不集成。
  - 字体、音效、UI 素材：只用明确开源/可商用许可的资源，并在 `NOTICE`/文档中记录来源与许可。
- **引擎许可证：MIT**（已定，2026-12-22）。见仓库根 `LICENSE`（Copyright (c) 2026 Fangwenky）。MIT 仅覆盖引擎代码；角色素材、模型、字体、音频不在许可范围内（见本节与 README 合规声明）。

### 7.2 macOS 签名与分发

- 自 macOS 10.15 起，App Store 之外分发的应用需要 Developer ID 签名并经 Apple 公证才能在默认 Gatekeeper 设置下运行（Apple 官方说明）。因此 v1.0 正式分发前需要：
  - Apple Developer Program（Developer ID 证书）；
  - Hardened Runtime + 正确 entitlements；
  - 公证（notarytool）与装订票据；
  - 自动更新必须校验签名。
- MVP 阶段以本地构建/未公证 DMG 内测；提前在 v0.2 打通签名构建流程，避免发布前卡壳。
- **分发渠道已定：只走 GitHub Releases + DMG，不规划 Mac App Store**（2026-12-22 用户拍板）。原因：App Store 沙盒限制与桌面层窗口、本地 Unix Socket、Hook 配置写入等能力冲突。首发版本需 Apple Developer Program（Developer ID）完成签名、Hardened Runtime、公证与 DMG 打包；MVP 阶段本地构建/未公证 DMG 内测。
- 需要处理 macOS 27 上新的权限/隐私提示（若后续做前台应用感知、自动化控制等），坚持「最小权限、用途明示、可拒绝不影响核心功能」。

### 7.3 性能与耗电

- 风险：透明窗口 + 持续动画导致 GPU/CPU 常驻耗电，笔记本续航下降、风扇转动；Electron 内存基线高。
- **性能为硬约束**（用户明确要求优化性能）：预算数字见 2.2（绝对 CPU 时间口径：渲染层 10 ms/s、场景 18 ms/s、GPU p95 ≤ 4 ms、稳定内存 ≤ 300 MB；遮挡/锁屏/空闲/电池供电时暂停至接近 0 ms/s；旧百分比口径已由 ADR-0016 更新并保留历史对照）。
- 缓解：可见性分级渲染（遮挡/锁屏/空闲/电池/低电量/低电量模式自动降帧或暂停）、帧率上限、避免无意义 DOM 动画、优先 WebGL 批处理、定期性能回归；若 Electron 方案无法达到预算，M0 即给出 Tauri 2 或原生舞台进程 + 子进程渲染的对比原型与切换建议并记录 ADR（不是等到 v1.0）。
- 验收：M0 起每次发布记录待机/工作/全屏遮挡/锁屏四种场景的 CPU、GPU、内存与能耗数据；任一项超出预算需在发布说明中给出原因与整改项，不得静默回归。

### 7.4 隐私与安全

- **Agent 工作状态可能包含敏感内容**：项目名、工具名、命令、文件路径、模型对话摘要都可能泄露商业或个人信息。
  - 默认最小采集：只传状态枚举、工具名、项目目录名、时间戳；不采集 prompt、命令参数、文件内容、完整路径；
  - `summary` 与项目名展示默认关闭或需显式开启，提供脱敏规则（路径截断、关键词过滤）；
  - 连接器仅监听本机 Unix Socket（0600）和用户目录状态文件，不开放网络端口；
  - 所有数据本地存储，默认无遥测、无上报；LLM 对话默认关闭，开启时明确告知会把哪些内容发送到用户配置的服务商，API Key 只存 Keychain；
  - 设置面板提供「查看已采集字段」「清空本地数据」；日志默认脱敏且不落盘敏感内容。
- **供应链**：第三方模块（v1.0）需要权限声明、沙箱与审核策略；依赖锁定版本（提交 lockfile）并定期审计（`npm audit` / Dependabot 类检查）。

#### 7.4.1 安全验收项（已定为验收项，2026-12-22 用户要求「要做好安全性保障」）

以下每项都是可检查的验收条件，M0 原型须先满足基础项，v0.1 MVP 起逐项核对，发布检查（release checklist）必须逐条打勾：

| # | 验收项 | 检查方式 |
| --- | --- | --- |
| S1 | 舞台渲染进程隔离：原生方案下 Web 内容仅运行在 WKWebView 的沙箱化 WebContent 进程，只加载本地打包内容（file:// 或内置本地 scheme），禁止远程导航/远程 `iframe`，CSP 仅允许本地资源；Electron 对照组要求 `contextIsolation: true`、`sandbox: true`、`nodeIntegration: false` | 检查 WKWebView 配置/导航委托（或 `BrowserWindow` 选项）、CSP 与资源加载清单；开发期断言 + 代码评审清单 |
| S2 | 渲染进程只能通过最小 typed 桥接与宿主通信：原生方案用 `window.m0`（`WKScriptMessageHandler` 白名单消息 + 受限 `evaluateJavaScript`），不暴露任意文件/命令执行能力；Electron 对照组用 preload `contextBridge`，不暴露 `ipcRenderer` 原始对象 | 审查桥接导出/消息白名单；原型自带最小 API |
| S3 | 连接器只走本机 Unix Domain Socket（文件权限 0600，位于用户目录 `~/.aijiang/run/`）和用户目录状态文件（`~/.aijiang/agents/`，目录权限 0700）；**不开放任何网络端口**（不监听 TCP/UDP），不连接外部地址（更新检查除外，且默认关闭/需用户操作） | 启动后用 `lsof -i -P | grep -i aijiang` / `netstat` 确认无监听端口；检查 socket 文件权限 |
| S4 | LLM API Key 等密钥只存 macOS Keychain（`safeStorage` 加密后存 Keychain / 系统钥匙串），不写配置文件、不进日志、不出现在崩溃报告中 | 代码检查 + 全盘搜索配置目录确认无明文 Key |
| S5 | 默认无遥测、无崩溃上报、无网络请求；最小采集（只采集状态枚举、工具名、项目目录名、时间戳），`summary`/完整路径默认关闭；日志脱敏 | 断网运行全功能可用；抓包/检查网络代码；审阅字段白名单 |
| S6 | 依赖锁定（提交 `package-lock.json`/`pnpm-lock.yaml`），CI 或发布前执行依赖审计并处理高危项；不引入来源不明的二进制 | 锁文件存在 + `npm audit` 结果记录 |
| S7 | 更新包必须校验签名（Ed25519/Apple Developer ID 代码签名校验），校验失败拒绝安装；MVP 阶段不启用自动更新 | ADR/代码检查；v1.0 启用前实测拒绝篡改包 |
| S8 | 最小系统权限：不请求「屏幕录制」「辅助功能」「自动化」等权限；只使用创建自身窗口、全局快捷键、`powerMonitor` 等无需授权的能力；若未来新增权限必须显式说明用途且可拒绝 | 检查 `Info.plist` 权限描述与 TCC 提示；用户可见的权限说明 |
| S9 | 停用/退出/崩溃后不留后台进程与残留窗口，不改变系统壁纸设置与文件 | M0 实测记录 |

失败的任一项视为发布阻断问题（release blocker）。

### 7.5 技术风险

| 风险 | 影响 | 应对 |
| --- | --- | --- |
| 桌面层窗口依赖系统窗口层级行为，macOS 升级可能失效 | 角色/壁纸不可见或层级错误 | M0 在 macOS 27 实测；平台适配层隔离；`--wallpaper-selftest` 回归层级自检；准备回退（透明叠加对照模式 `--wallpaper-mode overlay` / 置顶浮窗，需用户确认） |
| Stage Manager / 全屏 / Spaces 行为不确定 | 角色在某些场景消失或错位 | M0 测试矩阵覆盖；提供模式切换 |
| WKWebView WebGL 呈现链路 CPU 偏高（spike 约 11–13%，裸最小页 11.19%） | 待机 CPU 超 8% 预算 | **v0.1 迭代 1 已处置**：真实角色运行时复测 PixiJS WebGL 12.20%、Canvas2D 8.26%、CSS 合成后端 5.02–5.16% → 默认改为 CSS 合成后端并保留 PixiJS 可选，未放宽预算（ADR-0003）。若后续为特效/Live2D 回到 WebGL，需重新做性能验收。 |
| Agent 工具接口变动 | 连接器失效 | 适配器隔离 + 通用状态文件/CLI 兜底 + 版本检测 |
| 版权/授权争议 | 下架或法律风险 | 不内置素材；用户自备；Live2D 仅适配器；举报下架机制 |
| WKWebView 媒体兼容性（页内 `<video>` 手势限制、VP9 alpha 不支持） | 透明视频无法按原方案播放 | spike 已定：透明视频由原生 AVPlayerLayer 承载 HEVC alpha（`.mp4`/`hvc1`）；分层 PNG + 参数动画为必选默认格式 |

---

## 8. 已定事项（2026-12-22 用户拍板）

原第 8 节五个待定问题已关闭，用户原话：「使用 MIT，要优化性能，以桌面动态壁纸形式，要做好安全性保障，便于用户停用或者没有启动的时候可以显示本机原壁纸，分发走 github」。逐项落定如下：

1. **代码许可证：MIT（已定）**
   - 仓库根新增 `LICENSE`：MIT License，Copyright (c) 2026 Fangwenky。
   - README「许可证」一节同步为 MIT；素材不包含声明保持不变（MIT 仅覆盖引擎代码，仓库不内置任何第三方版权素材，见 7.1）。

2. **外壳路线：MVP 用 Electron，但以 M0 实测数据决定是否切换（已定 + 硬约束）**
   - 性能优先是用户的明确要求：保留并强化 2.2 的性能预算（待机 CPU 平均 ≤ 8%、稳定内存 ≤ 300 MB、遮挡/锁屏/空闲/电池供电时降帧或暂停），并把 7.3 改为硬约束。
   - M0 必须用实测数据驱动选型：在 macOS 27（arm64）上测 Electron 透明桌面层窗口的单角色 30 fps CPU/GPU/内存/耗电。
   - 若 Electron 透明窗口实测明显不达标（优化后仍超出预算，或电池耗电不可接受）：M0 报告必须给出 **Tauri 2** 或 **原生 Swift 舞台进程 + Web 渲染** 的对比原型与切换建议，并写入 ADR（`docs/adr/`）。达标则锁定 Electron 并记录结论。
  - **2026-12-22 用户确认切换**：基于上述 M0 实测，用户答复「接受切换原生」→ ADR-0002 改为 Accepted，默认实现路径为原生 Swift 舞台进程 + WKWebView；Electron 保留为对照与回退。渲染兼容性 spike 见 `docs/research/wkwebview-render-spike.md`（WebGL/PixiJS 可用；透明视频走原生 AVPlayerLayer + HEVC alpha；WebGL CPU 待 v0.1 优化）。

3. **默认显示模式：桌面动态壁纸（2026-12-22 迭代 4 经 ADR-0006 改定：自绘壁纸层——不透明整屏动态壁纸窗口）**
   - 2026-12-22 用户否定「透明叠加层」形态（原话：「我要的是动态壁纸你懂吗，你做的这个不是动态壁纸，什么叫壁纸你告诉我？你这不就是在现在的电脑桌面上铺了一层东西吗，我要的是壁纸动态壁纸」）→ 默认改为自绘壁纸层：应用自己绘制整屏动态主题背景 + 角色/气泡/Agent 同窗合成；旧路径 A 透明叠加仅保留为内部对照 `--wallpaper-mode overlay`；置顶透明浮窗仍为 v0.2 可选「陪伴模式」。
   - **硬性要求（继续有效）：角色不启动、被停用、退出或崩溃时，桌面必须就是本机原壁纸**。应用不修改系统壁纸设置、不替换/写入壁纸文件；提供「暂停/停用」开关（停用即销毁舞台窗口）；退出即清理窗口；异常退出后系统自动恢复原壁纸。M0/迭代 1–4 已验证停用、正常退出、`kill -9` 崩溃三条路径（见 5、`docs/research/m0-macos-window.md`、`docs/research/v0.1-iter4-self-drawn-wallpaper.md`）。

4. **Live2D 与角色格式优先级：按原建议执行（用户未单独答复此问）**
   - 先做自研开放角色包格式「AI酱角色包（Aijiang Character Pack）」；Live2D / Spine 只作为**用户自备运行时**的可选适配器放在 v1.0，不随仓库或安装包分发 Cubism SDK / Spine Runtimes。
   - 此条为「按建议执行，用户未单独答复」的假设；M0 报告与本节均按此记录，若用户日后明确优先 Live2D，再单独评估许可与排期。

5. **分发方式：只走 GitHub Releases + DMG（已定）**
   - 不规划 Mac App Store，不为 App Store 沙盒裁剪桌面层窗口、本地 Socket、Hook 配置写入等能力。
   - v1.0 起 GitHub Releases 发布 Developer ID 签名、Hardened Runtime、公证的 DMG，自动更新需校验签名（见 7.2、7.4.1 S7）；MVP 阶段本地构建/未公证 DMG 内测。

**补充约束（同一轮拍板）**：

- **安全性保障**：7.4.1「安全验收项」S1–S9 提升为明确验收项，M0 原型满足基础项（contextIsolation + sandbox、禁用 nodeIntegration、仅本机 Unix Socket 0600 与用户目录状态文件、不开放网络端口、Keychain 存 Key、默认无遥测/最小采集、依赖锁定与审计、更新签名校验、最小系统权限），v0.1 MVP 起逐项核对。
- 以上决定为 M0 与后续实现的输入；任何偏离需写 ADR 并说明理由。

---

## 9. 参考资料

- Apple Developer Documentation — NSWindow.CollectionBehavior（Mission Control / Spaces / Stage Manager）: https://developer.apple.com/documentation/appkit/nswindow/collectionbehavior-swift.struct
- Apple Support — App code signing process in macOS（Developer ID 签名与公证要求）: https://support.apple.com/guide/security/sec3ad8e6e53/web
- Electron — BrowserWindow API（transparent、setIgnoreMouseEvents、setVisibleOnAllWorkspaces 等）: https://www.electronjs.org/docs/latest/api/browser-window
- Tauri v2 — Window Customization: https://v2.tauri.app/learn/window-customization/
- Live2D — SDK 发行许可（出版许可协议）: https://www.live2d.com/zh-CHS/sdk/license/
- Claude Code Docs — Hooks reference: https://docs.anthropic.com/en/docs/claude-code/hooks
- DEV Community — A live wallpaper that draws 0 frames when nothing moves（macOS 桌面层窗口社区实践记录）: https://dev.to/nothink_5df5c6106cd93acbd/a-live-wallpaper-that-draws-0-frames-when-nothing-moves-building-one-in-rust-and-wgpu-1ca9
- MacPlus — Mac desktop widget apps, compared（桌面层/置顶/壁纸层产品形态对比）: https://macplus.pro/mac-desktop-widget-apps-compared.html
- Backgrind — Codex CLI notifications: how the notify hook actually works: https://backgrind.com/blog/codex-cli-notifications
- GitHub — Hikari docs/research/01-shell-prior-art.md（Tauri 2 + NSPanel 桌面宠物社区调研笔记，二手资料，仅作线索）: https://github.com/JayDev-27/Hikari/blob/main/docs/research/01-shell-prior-art.md
- GitHub — shabhui/PI-Desktop ADR 0086（Electron visibleOnFullScreen 触发 UIElement 激活策略的案例）: https://github.com/shabhui/PI-Desktop/blob/main/docs/adr/0086-macos-regular-activation-policy.md

---

## 10. v0.2 收尾验收索引（2026-12-23）

- 验收报告：[docs/research/v0.2-acceptance.md](research/v0.2-acceptance.md)；数据汇总：[docs/research/evidence/v02-acceptance-summary.json](research/evidence/v02-acceptance-summary.json)；早间验收截图包（不进 git）：`build/morning-review/`（24 张 JPEG + `INDEX.md`）。
- 本轮回归：Swift 单测 85 项 / 17 套件、渲染层 62 项 / 9 文件、typecheck、`bash scripts/build-all.sh`（`dist/Aijiang.app` 含 `aijiang-agent 0.2.0`）；应用内自检 `settings / onboarding / schedule / wallpaper / menu` 全 `ok:true`（唯一 `ok:false` 为 LLM 无效 Key 负向用例）。
- 性能（当前环境非空闲：load 2.7–2.9、WindowServer ~40–45%）：默认角色待机 30 s/60 s **8.91% / 8.86%**、本地大立绘 7.83% / 8.24%、内置视频演示包 11.04% / 10.86%；RSS ≤224.5 MB；fps 30.1；空闲 0.43%、模拟锁屏 0.42%、遮挡 0.28%、电池 15 fps 7.61%；overlay 对照 9.04% / 8.82% 与自绘一致、15/30/60 fps 为 7.81% / 8.91% / 10.45%。**预算仍为待机 CPU ≤8% / 内存 ≤300 MB，未放宽**；待机 CPU 略超判定为环境基线漂移 + WebKit 渲染基础负载，非迭代 5–10 功能回归。
- 原壁纸保障与安全：停用/重新启用/`SIGTERM`/`kill -9` 恢复路径像素差 0.000、壁纸 Store md5/mtime 不变、无 TCP/UDP 监听、目录 0700/文件 0600、配置无密钥、日志密钥扫描 0、无残留进程。
- 仓库整理：移除 `.worktrees/` 6 个已合并工作树、删除 7 个本地分支、`git worktree prune`；仅剩主目录与 `main` 分支，工作区干净，push 后 `HEAD == origin/main`。
- 待用户拍板：① 公开仓库 `docs/research/evidence/v01-iter5-*.jpg` 中 8 张第三方角色形象图是否移除并清理历史（本轮只报告未删）；② 待机 CPU 处置（安静环境复测 / 可选省电档 / 渲染循环优化）；③ 隐私页文案「不保存密钥/不联网」与 LLM Keychain 能力不一致的修正；④ 默认角色形象与本地角色包推荐方式；⑤ 内置视频演示包高功耗处置。
- ADR 索引（0001–0012，全部 Accepted，详见 [docs/adr/README.md](adr/README.md)）：[0001 窗口策略](adr/0001-macos-window-strategy.md)、[0002 外壳选型](adr/0002-shell-electron-vs-native-wkwebview.md)、[0003 渲染后端与路径](adr/0003-renderer-backend-and-render-path.md)、[0004 气泡·好感度·透明视频](adr/0004-bubble-affection-video.md)、[0005 Agent 连接器与设置](adr/0005-agent-connector-settings.md)、[0006 自绘壁纸默认形态](adr/0006-self-drawn-wallpaper-default.md)、[0007 本地角色包](adr/0007-local-character-packs.md)、[0008 设置夜航玻璃](adr/0008-settings-swiftui-night-glass.md)、[0009 壁纸视觉夜航玻璃](adr/0009-wallpaper-visual-night-glass.md)、[0010 日程与活动](adr/0010-schedule-activities.md)、[0011 Codex notify 与 MCP Server](adr/0011-codex-notify-mcp-server.md)、[0012 可选 LLM 对话增强](adr/0012-llm-chat-enhancement.md)。

---

## 11. v0.3 迭代 1 完成（2026-12-23）：动态角色引擎 + 本地 AI 娘默认展示

- 目标来源：早上验收反馈——静态占位观感差、要开源可控动态形象（Live2D 等）、要默认展示 AI 娘（不再保留原创占位）。
- 交付：
  - 协议 **formatVersion 2**（v1 兼容）：图层 `opacity/pivot/spring`、`dynamic.expressions`（≤32）、`dynamic.clips`（image 动态 WebP / sheet 精灵表 ≤24）、`dynamic.states`（14 状态）、`thumb`、`priority`、`blinkExpression/defaultExpression`；TS 与 Swift 双端校验。
  - 运行时：状态解析（click > agent > activity > pomodoro > idle）、表情/眨眼/睡眠闭眼、弹簧物理（发丝/头花）、点击反应、动态片段切换（隐藏静态层）；无新增进程/WebGL/网络。
  - 默认选择：存在本地包时忽略未显式选择的内置占位，自动选本地动态包（priority 降序）→ 本地其它 → 内置占位；不写回 config；`characterPackExplicit` 保留用户显式选回内置占位的选择。
  - 动态角色包（本机，不进仓库）：`deepseek-live`（Live2D 离线烘焙动态 WebP，CC BY-NC-SA 4.0，priority 100）、`claude-live`（PSD 分层 + 弹簧，CC BY-NC-SA 4.0，priority 90）、`kimi-live`（精灵表，CC BY-NC 4.0，priority 80）；GPT/Qwen/MiniMax 无清晰授权动态素材，保留 v1 静态包。
  - UI：设置外观页与引导页「动态」徽章、动态计数与优先排序；缩略图与预览支持 `dynamic.thumb`。
- 验收：渲染层 76 项 / 10 文件、Swift 91 项 / 18 套件全绿；应用自检全通过（settings 唯一 `ok:false` 为预期 LLM 无效 Key 负向用例）；默认启动自动选 `deepseek-live`；待机 `deepseek-live` 30s 7.35% / 60s 7.30%（同日静态 5.58%/3.87%，预算 ≤8%/≤300 MB 未放宽）；截图 `build/review-shots-alive/`（不进 git）。
- 文档：[ADR-0013](adr/0013-dynamic-character-runtime.md)、[动态形象来源调研](research/v0.3-dynamic-character-sources.md)、[迭代报告](research/v0.3-iter1-alive-characters.md)、[角色包格式 v1/v2](character-pack-format.md)、[角色来源与许可](character-sources.md)。
- 待后续：真机 GPU 性能与更长时长稳定性补测；GPT/Qwen/MiniMax 动态素材；动态包体积优化（当前 deepseek-live ≈15 MB）。

---

## 12. v0.3 迭代 2 完成（2026-12-23）：原生 Metal 单 pass 动态场景 + 暖阳书房

- 目标来源与方向修订：按设计规范实现 Wallpaper Engine 级多层动态场景；初版冷色「极夜 / 雪山 / 冰湖」方向被用户否定后改为**温馨可爱的二次元生活场景**（暖光、生活物件与小动物、奶油白/蜜桃粉/薰衣草紫/暖黄灯光），默认 `sunlit-study`「暖阳书房 · 午后飘窗」。
- 交付：
  - 渲染架构：原生 Metal **单 pass** 直出 `CAMetalLayer` drawable（renderScale 渲染尺寸如 2263×1414 由 CoreAnimation `.resize` 合成到 3200×2000），取消离屏纹理与 post pass；调色内联到场景/精灵着色器；末段 `overlayStudy` 乘法叠加 scrim/暗角/颗粒/dither；3 槽 uniform ring、`maximumDrawableCount=3`、`displaySyncEnabled=false`；completion handler 计时（窗口 `max(30, fps×3)` 帧）+ `tick()` 排空；**21 draw calls**。
  - 场景内容：12 层语义（天空/太阳/云/远山/三栋小屋炊烟/薄雾/三层樱林、窗框、双窗帘、风铃、书架+拍立得、落地灯/彩灯、木地板、茶几、盆栽、圆润大眼猫+眨眼+尾巴、窗台摆件、光池/阴影/倒影与前景藤蔓）、**16 张**确定性 1× 烘焙贴图（`ProceduralSprites`：新增 `cat-blink`/`sill-ornaments`/`wall-postcards`）、68 粒子（圆点浮尘 42 / 带尖缺口花瓣 14 / 四角星光点 12）、新 `StudyPalette` 色板；全程序化原创，无第三方素材、无 blur。
  - 联动：work（速度 ×1.12/灯与光池 +4%/浮尘 ×1.08）、waiting 光池脉冲、done 光点脉冲、levelUp 光点 + 地毯波纹、error 暗化与恢复、focus/break 调制、18:00–06:00 傍晚变体（含 `gradeScene` 暖调压暗）、reduce motion 冻结 t=10 并隐藏粒子/前景；**背景呈现 S0/S1/S2/S3 = 15/12/8/0fps**（角色/HUD 仍 30fps，预览 24fps）与 10s 滞回自动降档（>4ms 一档、>6ms 直接 S2）、battery/idle/lock/occluded/paused 冻结。
  - 主题：默认 `sunlit-study`；`sakura-dawn` 保留旧 CA 为第二主题 / `--scene-engine ca` 回退；`aurora-night` 经 `legacyAliases` 自动迁移（CLI 日志 `wallpaper-theme-migrated`），config schema 仍为 v5；设置外观页主题卡与强调色改读主题元信息。
  - CLI：`--wallpaper-theme`、`--scene-engine metal|ca|auto`、`--scene-quality S0..S3`、`--scene-time`、`--simulate-hour`、`--scene-metrics`、`--wallpaper-snapshot`、`--simulate-reduce-motion`、`--wallpaper-selftest` 扩字段。
- 验收后收尾（2026-12-23）：① 截图角色回退排查为验收脚本空 `--characters-dir`（且 `--config-dir` 重定位角色目录）所致，非产品回归——改用真实角色包隔离副本重拍实机整屏（真实动态 DeepSeek 鲸鱼娘）与设置页（共 16 · 内置 2 · 本地 14 · 动态 3）；② 美术再升级（色板/天空/樱林/炊烟/薄雾/木纹布艺地毯/大眼猫眨眼/窗台摆件/拍立得/粒子形变/傍晚暖调；16 贴图、21 draw calls）；③ 背景呈现降至 15/12/8fps（角色/气泡/HUD 30fps 不变）+ GPU 等预算优化（初版 5.5/6.8ms → ≈3.0–3.6ms，未降分辨率/未放宽预算）。
- 验收（收尾最终）：Swift 单测 **100 项 / 19 套件**全绿；`--wallpaper-selftest` `ok=true, sceneOK=true, snapshotOk=true`（层级 -2147483622，sceneFps 15，drawCalls 21，particles 68，pack deepseek-live）；GPU S0 自检 2.998ms / p95 3.583ms（≤4ms 达标；主机 GPU 争用时 3.55–3.93/7.1–7.8ms 并自动降档 S1）；恢复/安全全过（像素差 0.000、md5/mtime 不变、无 TCP/UDP、无残留、鼠标未动）；占位同口径 Metal 15fps 8.75–8.99%（同日 CA 8.03%、历史 CA 8.75%、旧 Metal 30fps 11.44%）→ ≤9% 虚拟环境目标达成；默认真实动态角色 11.72–13.70%（CA 11.72–12.01%），角色 WebKit 层主导；遮挡 0.36%、锁屏占位 0.42%（真实角色模拟锁屏 7.07–8.07%，背景冻结/动态 WebP 仍解码）、空闲 2.12%（外部输入打断）、电池真实角色 10.71%；宿主 RSS 65–85MB；截图在 `build/review-shots-scenes/`（不进 git），含黄金帧（mean 0.799/std 0.137）、多时刻 t0/t14/t25、傍晚、focus、眨眼、真实默认角色实机整屏/傍晚/HUD/reduce motion/battery/idle/lock、旧 CA 樱色晨曦对照、设置外观页、自检 JSON、恢复摘要与性能 JSON。
- 文档：[ADR-0014](adr/0014-metal-single-pass-scene-rendering.md)、[迭代 2 报告](research/v0.3-iter2-cozy-scene.md)、[场景设计规范](design/wallpaper-engine-scenes.md)（§5 重写为 4 个温馨生活场景并更新收尾数据）、README。
- 待后续：真机/安静环境复测 CPU/GPU 口径与长期处置；动态角色模拟锁屏/降帧策略；`sakura-dawn` Metal 化；`cozy-lamp` / `seaside-dusk` 场景实现；场景 JSON 加载器（当前 Swift 常量 + 内联 MSL）；贴图 1× 与 1.25–1.5× 的观感/RSS 权衡。

---

## 13. v0.3 迭代 4 完成（2026-12-24）：绝对 CPU 时间口径性能优化（ms/s）

- 目标来源：用户要求以**绝对 CPU 时间（ms/s）**为口径做系统性性能优化与复测（旧「待机 CPU ≤8%」百分比口径作废，历史保留对照）：建立绝对口径 → 剖析默认配置 CPU 去向 → 优化（真正暂停、自适应帧率、无变化不重绘、合并定时器、降低片段解码频率）→ 复测并与优化前对照。
- 口径定义：`cpuMsPerSec`（进程树每秒 CPU 毫秒，1000 = 1 核）、`cpuMsPerFrame`（÷ 有效呈现帧率）、`cpuSecPerHour`（×3.6）、`wakeupsPerSec`、powermetrics `energyPowerMean`、渲染层 `effectiveFps/level/workMs/clipDecode/driver`、场景线程 `cpuMsPerFrame/cpuMsPerSec`（`CLOCK_THREAD_CPUTIME_ID`）、`rssMaxMB`；`scripts/perf/measure.py` 输出这些字段并修复末尾 <1s 短窗口 `ps` 量化伪峰值、stats 派生路径与 powermetrics 解析。
- 基线拆解（默认 `deepseek-live` + `sunlit-study`，82.0 ms/s）：WebContent 42.9（52%，ImageDecoder/ImageIO 解码 480×560·12fps 动画 WebP + 主线程 30fps rAF 样式/布局/绘制 + 每秒上报 + 常驻 setInterval）；AijiangStage 30.2（37%，4Hz hit + 1Hz state + 1Hz idle 定时器、场景线程 1.1–2.1 ms/s、WebKit IPC/CA 合成）；WebKit GPU 9.0（11%）；Metal 场景 GPU 约 1.9–2.0 ms/帧（≤4ms 预算）。痛点：锁屏 59.9 ms/s（背景冻结但可见窗口 WebP 仍解码）、电池 82.9 ms/s（15fps 仍解码）、默认 16.99 wakeups/s。
- 交付：
  - **挂起/暂停真正停掉**：锁屏/遮挡/空闲/电池/暂停/停用统一 `targetFps=0` → `isSuspendedState`/`setSuspended` 释放片段 `<img src>` 只保留静态 poster、隐藏 clip、停 rAF/定时器、仅上报一次 0fps；恢复按需重建，`onload` 后才隐藏 poster 防闪烁；电池从 `min(15, base)` 改为 0fps 完全暂停（文案「电池供电（已暂停）」，设置说明更新）。
  - **需求驱动动态 WebP**：`type=image` 片段自播放且非点击/状态切换时停 rAF、`driver=clip-self`、`effectiveFps=0`，仅 1Hz 心跳上报/偶尔说话；点击/状态变化/恢复短暂起 rAF；sheet 精灵表/v1 角色保持 rAF。
  - **自适应帧率（绝对预算）**：渲染层 `AdaptiveFrameBudget`（`packages/renderer/src/performance/budget.ts`）L0 30 / L1 24 / L2 20 / L3 15（片段）/ L4 15fps 关片段解码，JS 工作预算 **10 ms/s**、2s 窗口，超 ×1.15 或慢帧比例 >0.3（帧间隔 >1.5×期望+6ms）降级（3s 间隔），<0.5× 稳定 12s 升级；场景 `SceneQualityPolicy.backgroundCPUBudgetMsPerSec = 18 ms/s` + GPU 4/6ms、10s 滞回、>1.8× 直接 S2；新增 `cpuMsPerFrame/cpuMsPerSec` 实测并写入 `--scene-metrics`/自检；场景定时器 leeway 保持 1ms（4ms 实验已回退）。
  - **减少唤醒与每帧工作**：渲染层移除常驻 setInterval，fps 上报合并进帧循环（1s 一次）；宿主 4Hz hit + 1Hz state + 1Hz idle 合并为单 1Hz `housekeepingTick`（`tolerance=0.15`，命中仍由全局鼠标事件驱动）；仅激活片段挂载源、clipActive 时跳过隐藏静态层逐帧样式、`.suspended` 关闭 will-change/transition、`dt` 上限 100ms。
  - **测试钩子**：新增 `--simulate-idle`（确定性空闲 0fps 测量；真实空闲受主机 HID 输入打断）。
  - **单测**：渲染层 `tests/performance.test.ts`（预算/慢帧/升级迟滞 8 项断言，共 84 项 / 11 文件）；Swift `WallpaperSceneTests` 绝对 CPU 预算降档断言（共 102 项 / 19 套件）。
- 复测（虚拟显示器 displayID 53，3200×2000@1x，真实角色 17 包隔离副本，CSS + `sunlit-study` metal，预热 5s/40s/3s，主机 load 5–7 噪声大，同场配对）：
  - 默认真实动态角色 **82.0 → 62.1 ms/s（−24.3%）**（WebContent 42.9→30.3、宿主 30.2→22.5、GPU 9.0→9.3；`clip-self`、level 0）；重复配对 114.4→66.3（−42.0%）、127.1→70.6（−44.5%），三轮均值 107.8→66.3（−38.5%）。
  - 仅背景（空角色目录→内置占位 v1，`driver=raf` 30fps）：69.5→74.1（+6.6%），四轮交叉配对均值 66.95→69.2（+3.4%，噪声内持平）。
  - 锁屏 `--simulate-lock`：**59.9 → 1.2 ms/s（−98.0%）**；电池 `--simulate-battery`：**82.9 → 1.2（−98.6%）**（f3 稳定复测）；遮挡：3.4 → 1.2（−64.7%）；空闲 `--simulate-idle`：**1.2 ms/s**（基线 app 无钩子，取同 `targetFps=0` 模拟锁屏 59.9 → −98.0%）。
  - 每小时 CPU 秒：默认 295→224、锁屏 216→4、电池 298→4、遮挡 12→4、空闲 4；唤醒：默认 16.99→13.29/s、锁屏 13.78→0.25/s、电池 10.29→0.41/s、遮挡 1.45→0.20/s、空闲 0.59/s；POWER：默认 3.6→2.9，暂停态均 0。RSS 峰值全部 ≤300MB（优化后最高 271.4MB）。
  - GPU 8 轮 `--scene-metrics`（S0 15fps、2263×1414、6 draw calls/68 粒子）：基线均值 1.939 / p95 均值 2.256ms（中位 2.115），优化 2.039 / 2.766ms（中位 2.615）；全部 ≤4ms 预算，p95 高约 0.5ms 判为主机 GPU 争用噪声、无结构改动；场景线程 CPU 0.105 ms/帧、1.60 ms/s（0.070–0.142 / 1.10–2.10）。
  - 锁屏→解锁时间线（55s，`--timeline "15:USR2,35:USR2"`）：整体 48.9 ms/s；待机 ~56–69 → 锁定 ~6.6–9.8（多数 6.6）→ 解锁 95→79→66→56；driver `clip-self ↔ suspended`；截图 `build/review-shots-iter4/recovery-{before,locked,after}.png` 与 `base-default.png` / `opt-default.png` 目检无退化。
  - 验证：`pnpm --dir packages/renderer typecheck` 通过、渲染层 84 项 / 11 文件、Swift 102 项 / 19 套件、`build-renderer.sh` / `build-app.sh` 通过，最终 app 由最终源码构建。
- 文档：[ADR-0016](adr/0016-absolute-cpu-time-performance.md)、[迭代 4 报告](research/v0.3-iter4-absolute-performance.md)、[数据汇总](research/evidence/v03-iter4-summary.json)、README 同步（口径/钩子/单测计数/路线图/文档列表）；ADR-0013/0014/0015 引用补 ADR-0016。
- 遗留：仅背景内置占位 v1 仍 rAF 30fps（后续可 CSS 驱动/降帧）；默认动态角色剩余 ~62 ms/s 主要来自 WebKit ImageIO 解码与合成（后续可降片段分辨率/帧率或减少合成层）；物理屏/2× 缩放/长时间续航/安静主机 GPU 复测待补；观感细查后续可补短视频对比。

