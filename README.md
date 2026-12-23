# AI 酱壁纸引擎（aijiang_wallpaper）

把主流大模型的拟人化「AI 娘」放到电脑桌面上，做成活的动态壁纸：她会在桌面上活动、偶尔说说话、和你培养好感度，还能在你用本机 Agent 工具干活时，直接在壁纸上展示工作状态。

> **v0.3 迭代 2 完成（含验收后美术/帧率收尾）：原生 Metal 单 pass 动态场景 + 温馨二次元生活场景「暖阳书房」（2026-12-23，[ADR-0014](docs/adr/0014-metal-single-pass-scene-rendering.md) Accepted）**：用户否定冷色「极夜 / 雪山 / 冰湖」方向后，本轮把默认壁纸背景换成按设计规范实现的**温馨可爱二次元生活场景** `sunlit-study`「暖阳书房 · 午后飘窗」——原生 Metal **单 pass** 直出 drawable（取消离屏纹理与 post pass，调色内联到场景/精灵着色器，末段 `overlayStudy` 乘法叠加 scrim/暗角/颗粒/dither），12 层语义、**16 张**程序化 1× 烘焙贴图（含新增猫眨眼 `cat-blink`、窗台兔子/仙人掌/迷你书堆 `sill-ornaments`、墙面两张拍立得 `wall-postcards`）、68 粒子（浮尘 42 圆点 / 花瓣 14 带尖缺口圆润花瓣 / 光点 12 四角星）、**21 draw calls**；收尾把美术整体再提一档：奶油暖调 + 灰玫瑰右墙压暗、冷蓝→青→奶油地平线天空、卷云/两层慢云/双层远山/三栋亮窗小屋与炊烟/薄雾/三层樱林、木纹与布艺/地毯/书本质感、圆润大眼橘猫带高光/腮红/肉垫/爱心与每 4.6s 眨眼、更自然藤蔓叶片与透光纱帘、傍晚整体暖调压暗；全程序原创绘制不含第三方素材、禁止 blur。状态联动 thinking/running_tool → work（速度 ×1.12、灯/光池 +4%、浮尘 ×1.08）、waiting_approval → 光池 1.2s 脉冲 `#FFC66D`、done → 12 光点脉冲 1.2s、levelUp → 光点 + 地毯波纹 1.2s、error → 0.90 暗化 0.8s + 1.2s 恢复、focus → 速度 ×0.62/亮度 0.90/粒子 ×0.55/饱和 −0.06、break → +6%/+0.04、18:00–06:00 傍晚变体、reduce motion → t=10 静帧并隐藏粒子/前景；S0–S3 档位（**背景呈现 15/12/8/0fps**，3.2MP/2.4MP/1.2MP；角色/气泡/HUD 仍 30fps，预览 24fps）与 10s 滞回自动降档（3s 均值 >4ms 降一档、>6ms 直接 S2），battery/idle/lock/occluded/paused 冻结；旧 `aurora-night` 退役并由 `legacyAliases` 自动迁移到 `sunlit-study`（旧 config/命令行不报错，CLI 日志 `wallpaper-theme-migrated`），`sakura-dawn` 保留旧 Core Animation 实现为第二主题 / `--scene-engine ca` 对照回退，设置外观页主题卡改由主题元信息驱动。实测（虚拟显示器 displayID 48，3200×2000@1x）：S0 renderScale 0.7072 / 2263×1414，21 draw calls、68 粒子，自检 GPU 均值 **2.998ms**、p95 **3.583ms**（≤4ms 达标；初版新美术 5.5/6.8ms 经噪声/bbox 等预算优化降至 ≈3.0–3.6ms；主机 GPU 争用时 p95 7.1–7.8ms 会触发自动降档 S1）；`--wallpaper-selftest` `ok=true, sceneOK=true, snapshotOk=true`（窗口层级 -2147483622，真实角色 `deepseek-live`，sceneFps 15）；恢复/安全全过（停用/重新启用/SIGTERM/kill -9 整屏像素差 0.000，壁纸 Store md5/mtime 不变，无 TCP/UDP 监听，鼠标未动，无残留进程）；**占位角色同口径对照 Metal S0 15fps 8.75–8.99%（同日 CA 8.03%、历史旧 CA 8.75%、上一轮 Metal 30fps 11.44%）→ 达成 ≤9% 虚拟环境目标**；默认真实动态角色总量 11.72–13.70%（CA 11.72–12.01%），增量来自角色 WebKit 层（WebContent≈7% + GPU≈1.7%）；遮挡 0.36%（真实角色）达标、锁屏占位 0.42%（真实角色模拟锁屏 7.07–8.07%，背景已冻结但可见窗口动态 WebP 继续解码）、空闲 2.12%（受主机输入打断，多数时间冻结）、电池真实角色 10.71%；宿主 RSS 65–85MB、总 RSS ≤202MB；预算未放宽、噪声与偏差如实记录；单测 Swift **100 项 / 19 套件**全绿；截图在 `build/review-shots-scenes/`（不进 git，实机整屏为**真实默认动态角色 DeepSeek 鲸鱼娘**，设置外观页「角色 共 16 个 · 内置 2 · 本地 14 · 动态 3」）；场景规范 [docs/design/wallpaper-engine-scenes.md](docs/design/wallpaper-engine-scenes.md)、迭代报告 [docs/research/v0.3-iter2-cozy-scene.md](docs/research/v0.3-iter2-cozy-scene.md)。
> **v0.3 迭代 1 完成：动态角色引擎 + 开源可控形象 + 默认展示本地 AI 娘（2026-12-23，[ADR-0013](docs/adr/0013-dynamic-character-runtime.md) Accepted）**：用户早上验收否定静态占位后，本轮重做角色呈现——角色包协议升级 **formatVersion 2**（分层图层 opacity/pivot/spring 弹簧物理、最多 32 组表情、image 动态 WebP 与 sheet 精灵表片段、14 个视觉状态映射，v1 完全兼容）；渲染层（CSS 合成，不引入 WebGL/Cubism Core）新增呼吸/摆动/眨眼/表情切换/点击反应/发丝与头花弹簧、Agent 与日程状态联动（点击 > Agent > 活动 > 番茄钟 > 待机）；宿主选择规则改为「存在本地角色包时默认自动展示本地动态 AI 娘（priority 降序），仅无本地包时回退内置原创占位」，自动选择不写回 config；用户显式选回内置占位则写入 `characterPackExplicit` 并持续尊重；设置角色卡与首次引导显示「动态」徽章并优先排序，副标题/引导显示「本地 N 个 · 动态 M 个」。三套本机动态角色包（不进仓库/不进安装包，位于 `~/Library/Application Support/Aijiang/characters/`）：`deepseek-live`（Andersen216/dsh-whale-girl-live2d，美术 CC BY-NC-SA 4.0，Live2D idle+12 表情离线烘焙为 12 个 480×560 透明动态 WebP 片段，12fps/48 帧无缝循环，priority 100）、`claude-live`（deanzhang2026-max/claude-chan-desktop-pet，CC BY-NC-SA 4.0，26 图层/15 表情/发丝弹簧，1424×1424 透明留白+边缘柔化，priority 90）、`kimi-live`（Momoyeyu/kimi-chan-pet，素材 CC BY-NC 4.0，2048×2592 精灵表 8×9 按行播放，priority 80）。全量回归：渲染层 **76 项 / 10 文件**、Swift **91 项 / 18 套件**全绿；应用自检 settings/onboarding/menu/schedule/wallpaper 通过（唯一 `ok:false` 为预期 LLM 无效 Key 负向用例）；默认启动（沿用旧 config）实测 `character-auto-selected deepseek-live priority=100` 且不改写 config；待机性能 `deepseek-live` 30s **7.35%** / 60s **7.30%**、RSS ≤194.6 MB、fps 30.5（同日静态 `deepseek-stand` 5.58%/3.87%，动态增量 +1.8/+3.4pp，仍满足 ≤8%/≤300 MB 预算）。截图在 `build/review-shots-alive/`（不进 git）；调研报告 [docs/research/v0.3-dynamic-character-sources.md](docs/research/v0.3-dynamic-character-sources.md)、迭代报告 [docs/research/v0.3-iter1-alive-characters.md](docs/research/v0.3-iter1-alive-characters.md)、格式 [docs/character-pack-format.md](docs/character-pack-format.md)、来源 [docs/character-sources.md](docs/character-sources.md)。GPT/Qwen/MiniMax 暂无清晰授权动态素材，保留 v1 静态包。
> **v0.2 收尾验收完成（2026-12-23，基线 `main` `1e3e229`）**：全量回归通过——Swift 单测 **85 项 / 17 套件**、渲染层 **62 项 / 9 文件**、typecheck、`bash scripts/build-all.sh`（`dist/Aijiang.app` 含 `AijiangStage` 与 `aijiang-agent 0.2.0`）；应用内自检 `--settings-selftest`（6 页 + LLM 等 23 条 `ok:true`，唯一 `ok:false` 为预期 LLM 无效 Key 负向用例）/ `--onboarding-selftest` / `--schedule-selftest` / `--wallpaper-selftest` / `--menu-selftest` 全部通过。原壁纸保障复核：停用/重新启用/`SIGTERM`/`kill -9` 后停用与退出整屏（除菜单栏）与基线逐像素差 **0.000**、壁纸 Store md5 与 mtime 前后不变（`35af534bdf21ea2bd40ed4800ed77dc3`）、运行中无 TCP/UDP 监听（仅本机 Unix Socket）、目录 0700/文件 0600、配置无密钥字段、日志密钥扫描 0 命中、无残留进程。性能复测（虚拟显示器 3200×2000@1x；当前主机 load avg 2.7–2.9、WindowServer ~40–45%）：默认角色待机 30 s / 60 s **CPU 8.91% / 8.86%**、本地大立绘 7.83% / 8.24%、内置视频演示包 11.04% / 10.86%，RSS 全部 ≤224.5 MB、fps 30.1；空闲 0.43%、模拟锁屏 0.42%、遮挡 0.28%、电池 15 fps 7.61% 均达标；overlay 对照 9.04% / 8.82% 与自绘一致、15/30/60 fps 为 7.81% / 8.91% / 10.45%，判定待机 CPU 略超 ≤8%（+0.9pp）为环境基线漂移 + WebKit 每帧渲染基础负载、非功能回归，**预算未放宽**（处置选项见验收报告 §3.4/§7）。仓库已清理 6 个已合并工作树与 7 个本地分支（仅剩 `main`，工作区干净，push 后与 origin/main 一致）；早间验收截图包（24 张 JPEG + `INDEX.md`）在 `build/morning-review/`（不进 git）。详见 [v0.2 收尾验收报告](docs/research/v0.2-acceptance.md)。
> **当前状态：v0.2 迭代 10 完成（2026-12-23，应用版本 `0.2.0-dev`，`aijiang-agent 0.2.0`）：可选 LLM 对话增强（默认关闭且不联网）——设置「陪伴」页新增「AI 对话（实验）」卡片（Night Glass，6 页/920×620/最小 820×560/level 0 不变）；API Key 只存 macOS 钥匙串（service `org.aijiang.wallpaper.llm` / account `openai-compatible-api-key`），不写 config.json/日志/诊断；仅「偶尔说话 / 点击互动」可交给用户自备的 OpenAI 兼容端点生成台词（levelup/agent/schedule/simulate 仍本地），失败/超时/限流/关闭自动回退本地台词；渲染层 CSP `connect-src 'none'` 不变，由宿主 ephemeral URLSession 代发请求，只发送白名单字段（人设 prompt、当前时间、状态与活动、好感度等级、触发方式、最近话题分类、模型名/温度/max_tokens/stream=false），不含 Agent 内容/文件路径/项目名/聊天记录；仅允许 https 或本机回环 http，聊天超时 5s、单飞、气泡冷却、每小时上限默认 20（1–120）、失败退避 30s；config schema v5（`llm` 字段，v4 自动迁移）；Swift 单测 **85 项 / 17 套件**、渲染层 **62 项 / 9 文件**全绿，设置自检新增 `settings-selftest-llm`；mock 端到端验证点击/偶尔说话/超时/401/429/5xx/网络/退避回退，30s 待机 CPU 9.06% / RSS 142.5 MB / fps 30.1（环境基线波动，未放宽 ≤8% 预算）。此前迭代 9 完成（2026-12-23）：扩展 Agent 接入面——Codex CLI `notify` 适配器与配置生成器（`aijiang-agent hooks codex`，默认只打印/预览 diff、`--confirm` 先备份 `.bak-<ts>` 0600 再原子写、已有不同顶层 notify 冲突默认拒绝需 `--replace`、可选 `--format hooks` 生成 `~/.codex/hooks.json`）、stdio MCP Server（`aijiang-agent mcp`：JSON-RPC 2.0 逐行协议，initialize / ping / tools/list / tools/call，工具 `aijiang_report_status` 与 `aijiang_notify_done`，协议错误码 + 业务 `isError:true`，与 emit 共用 Socket 优先/状态文件兜底分发）、通用状态文件协议整理进 `docs/agent-connector.md`（选型表、3 步接入、MCP 配置、schema + bash/Python 示例，实测 `codex` 来源可用）、设置「Agent 联动」页更新为 Claude Code + Codex 两张 3 步卡 + 通用 MCP/CLI/状态文件卡（Night Glass，6 页/level 0 不变）；Codex 载荷只读白名单字段 type/thread-id/turn-id/cwd/client（不读 input-messages/last-assistant-message），不自动改用户 `~/.codex`/`~/.claude`、不新增常驻进程/定时器、不监听网络端口；Swift 单测 72 项 / 13 套件全绿，30s 待机 CPU 8.36% / RSS 144.1 MB / fps 30.1 与迭代 8 基线一致。此前迭代 8 完成（2026-12-23，应用版本 `0.2.0-dev`）：把 PLAN 的 M5「活动与日程」落地——待机活动（发呆/看书/喝茶/夜间打瞌睡 + 空闲自动休息；程序绘制原创道具、权重/时段配置、温和切换不抢焦点）、番茄钟（默认关闭，25/5 可配，专注态 + 左上角 Night Glass HUD + 阶段结束气泡与可选系统通知）、定时提醒（每日/一次性，到点气泡 + 可选系统通知，本地存储可增删启停）、设置窗口新增「日程」页（夜航玻璃，侧栏 6 页）；全部壁纸元素仍在桌面层 WKWebView DOM 内（不新开窗口/进程/WebView、不抢焦点、pointer-events:none），`config.json` schema v4（v3 自动迁移）；系统通知默认关闭、仅显式开启时请求授权。此前迭代 7 完成壁纸画面夜航玻璃视觉升级（气泡/Agent HUD/升级卡），迭代 6 完成设置窗口/首次引导/菜单栏/统一反馈改版，迭代 5 支持本地角色包目录，默认壁纸形态保持自绘壁纸层动态壁纸（整屏动态背景 + 角色同窗合成）**
> **迭代 6 产品表达层（2026-12-23，[ADR-0008](docs/adr/0008-settings-swiftui-night-glass.md) Accepted）**：设置窗口改用 SwiftUI 内嵌原 `NSWindow`（普通 level 0、不置顶、920×620 / 最小 820×560、标题「AI 酱 · 设置」），深色玻璃背景 + 设计 token（颜色/字号/圆角/动效）集中管理，强调色随壁纸主题在极光青 `#6EE7D3` / 樱粉 `#FF9FB8` 间联动；外观页 16:10 实时预览、2 列主题卡（程序绘制缩略图 + 选中描边/勾选）、角色卡网格（多图层合成缩略图、内置/本地徽标、短名）、无本地包空态卡、被拒绝包中文原因折叠、高级折叠；陪伴页气泡频率分段/显示时长滑杆/自定义即时校验、台词文件内联校验、好感度等级环/进度条/统计/重置；Agent 页人话状态卡 + 5 状态图例 + 三步接入/复制命令 + summary 开关 + 连接器详情折叠；隐私三句结论 + 数据位置 + 折叠说明；关于页版本来自 `StageInfo.version`。首次启动 5 步引导（欢迎/主题/角色与空态/Agent 提示/快捷键与停用还原，880×560 普通窗口，可跳过/重看），完成或跳过写独立 `~/Library/Application Support/Aijiang/ui-state.json`（0700/0600，`config.json` schema v3 不变）；菜单栏顶部两行状态摘要 + 设置… ⌘, / 暂停（⌥⌘P）/ 停用（⌥⌘D）/ 壁纸主题 ▸ / 角色 ▸（内置本地分隔、打开角色文件夹…、重新扫描角色）/ 好感度 ▸ / 退出 ⌘Q；窗口底部 Toast（2.4s）、切主题 300ms 交叉淡入、切页/关闭停止预览、Reduce Motion / Reduce Transparency 降级；应用内自检与单测全绿（Swift 45 项 / 渲染层 31 项，渲染层未改未复测性能）。详见 [迭代 6 报告](docs/research/v0.1-iter6-ui-redesign.md)。
> **迭代 7 壁纸渲染层视觉升级（2026-12-23，[ADR-0009](docs/adr/0009-wallpaper-visual-night-glass.md) Accepted）**：气泡改为深色玻璃（`rgba(12,17,36,0.86)` + blur 18、细描边、柔和阴影、圆角 16、max-width 300；agent 气泡 260/圆角 14/2 行；长文本 3 行截断；圆点/描边随主题强调色极光 `#6EE7D3` / 樱色 `#FF9FB8` 联动；隐藏态 display:none）；右上角 Agent 状态 HUD（高 30 胶囊、顶部 36px 避让菜单栏、状态色 thinking/running/waiting/done/error、脉冲 1.6s/1.2s、文案「在思考 / 正在执行 Bash|正在执行工具 / 等你确认 / 完成了 / 出错了」、多会话「· N 个任务」、来源 Claude Code/Codex 等；仅活跃时出现，done 2.4s、error 5.0s 收起）；点击 3 颗 20px 主题色爱心 700ms（400ms 后淡出）+ `+N` 深色玻璃胶囊 600ms；升级卡「好感度 Lv.N」+ 主题渐变进度条 + XP 文本（进 240ms/停留 2.8s/出 200ms），升级卡显示时气泡自动上移避让、升级台词延迟 1.2s；Reduce Motion 去位移/脉冲保留透明度、Reduce Transparency 降级纯色；不新开窗口/进程/WebView、不进入命中掩码；新增渲染层单测 14 项（共 45 项 / 7 文件，Swift 45 项 / 7 套件）与测试钩子 `--simulate-agent*`、`--simulate-bubble*`；性能：本地大立绘待机 60s CPU 7.84% / RSS 135 MB（达标），内置角色待机 60s 8.17% 与同环境迭代 6 基线 8.13% 差 +0.04pp（环境基线漂移，未自行放宽 ≤8% 预算，处置选项见报告），空闲 0.57% / 锁屏 0.35% / 遮挡 0.28%。详见 [迭代 7 报告](docs/research/v0.1-iter7-wallpaper-visual.md)。
> **迭代 8 活动与日程（2026-12-23，[ADR-0010](docs/adr/0010-schedule-activities.md) Accepted）**：待机活动（发呆/看书/喝茶/夜间打瞌睡，权重 0–10 可配、切换间隔默认 240–480s、夜间 22:00–6:00 自动打瞌睡、空闲复用 `idle-sec` 自动睡觉闭眼；原创程序绘制 SVG 道具 + 仅 HTML 容器动画）、番茄钟（默认关闭，专注 25 / 休息 5 分钟可配、自动下一轮；专注态 + 左上角 HUD「专注中/休息中 mm:ss 第 N 轮 + 进度条」，阶段结束气泡 + 可选系统通知）、定时提醒（每日/一次性，时间 + 一句话；1 分钟窗口 + `lastFiredKey` 去重，一次性触发后自动停用；最多 50 条/120 字；日志不记文案）、系统通知 `SystemNotifier`（默认全局关闭，仅首次开启时请求授权，拒绝不影响气泡）、设置「日程」页三张卡片（待机活动 / 番茄钟 / 定时提醒增删启停 + 添加表单 + 系统通知）、`config.json` schema v4（`schedule` 字段统一并入、v3 自动迁移、0700/0600 原子写）、宿主复用既有 1s tick 不新增周期定时器；单测 Swift 66 项 / 渲染层 53 项全绿，`--schedule-selftest` 与 `--settings-selftest`（6 页）全 true；性能：活动 SVG 内部动画 16–19% → 仅容器动画后 30s 待机 7.81%，最终 60s 待机 8.95% 与同环境活动关闭对照 8.91%（30s 8.11%）基本相同（增量≈0），番茄钟专注 9.39%（+0.4pp），RSS 全部 ≤192 MB；环境基线偏高（未自行放宽 ≤8% 预算，处置选项见报告）。详见 [迭代 8 报告](docs/research/v0.2-iter8-schedule-activities.md)。
> **迭代 9 Codex notify 与 MCP Server（2026-12-23，[ADR-0011](docs/adr/0011-codex-notify-mcp-server.md) Accepted）**：补齐 PLAN `4.1 的两条 Agent 接入路径——① **Codex notify 适配器**：`aijiang-agent emit --source codex --event agent-turn-complete '<payload JSON>'`（支持 argv 末尾 JSON / `--payload` / stdin；白名单解析 `type`/`thread-id`（兼容 `thread_id`）/`turn-id`/`cwd`/`client`，显式忽略 `input-messages`/`last-assistant-message` 不读不存不记日志；`agent-turn-complete` → `done`，兼容 `approval-requested`→waiting_approval、`session-end`/`turn-aborted`→idle、`turn-start`→thinking、`error`→error）；`aijiang-agent hooks codex` 默认打印可复制 TOML 片段，`--target ~/.codex/config.toml` 只预览 diff 不写文件，`--confirm` 备份 `.bak-<ts>`（0600）并原子写（0600），冲突默认 exit 1 不改文件（`--replace` 才替换并仍备份），相同内容幂等；`--format hooks` 生成可选 `~/.codex/hooks.json`（6 事件，SessionEnd timeout 3s，需在 Codex `/hooks` 信任）。② **stdio MCP Server**：`aijiang-agent mcp` 逐行 JSON-RPC 2.0，stdout 只输出协议消息；`initialize` 协议版本协商（2025-06-18 / 2025-03-26 / 2024-11-05）、`notifications/initialized`、`ping`、`tools/list`、`tools/call`；工具 `aijiang_report_status(state, tool_name?, project?, summary?)`、`aijiang_notify_done(summary?, project?)`；协议错误码 -32700/-32600/-32601/-32602，业务参数错误返回 `isError:true`；默认 `--source mcp` / `--session-id mcp-<pid>`；与 emit 共用 `AgentEventDispatcher`（Socket 优先、失败原子写 `~/.aijiang/agents/*.json` 0600）。③ **通用状态文件**：`docs/agent-connector.md` 重写为 v0.2（选型表、Claude/Codex 3 步、MCP 工具与配置、schema + bash 一行 + Python 原子写示例、CLI 0.2.0、隐私、FAQ、变更记录），确认 `codex` 来源经文件与 Socket 双路径接收。④ **设置 Agent 联动页**：Claude Code（Hooks）与 Codex CLI（notify）两张 3 步接入卡 + 通用 MCP/CLI/状态文件卡（3 个能力标签 + MCP 配置 JSON + 复制 MCP 配置 + CLI 示例），保留状态卡/图例/summary/连接器详情，Night Glass 风格、6 页、920×620、level 0 不变；新增自检 `settings-selftest-copy-codex` / `settings-selftest-copy-mcp`。验证：`aijiang-agent 0.2.0`、Swift **72 项 / 13 套件**（新增 `ConnectorV02Tests.swift` 6 项 / 2 套件）、`--settings-selftest` 全 ok；虚拟显示器 displayID 40 实测 MCP 上报 → HUD「正在执行 Bash · mcp」、MCP 完成 → HUD「完成了」+ 气泡 + XP +10、外部状态文件 → HUD「等你确认 · 2 个任务 · Codex」、Codex notify 模拟 → HUD「完成了 · Codex」+ XP +10；无 TCP/UDP 监听、无残留进程、目录 700/文件 600、stats 无敏感内容；30s 待机 **CPU 8.36% / RSS 144.1 MB / fps 30.1**（与迭代 8 基线一致，无新增常驻进程/定时器）；截图存主仓 `build/review-shots-agent/`（不进 git）。详见 [迭代 9 报告](docs/research/v0.2-iter9-codex-mcp.md)。
> **迭代 5 本地角色包（2026-12-22，[ADR-0007](docs/adr/0007-local-character-packs.md) Accepted）**：宿主启动扫描 `~/Library/Application Support/Aijiang/characters/<pack-id>/`（目录 0700、文件 0600），沿用与渲染层一致的严格校验（字段范围、相对路径、逐段拒绝符号链接、PNG/WebP 真实类型、尺寸与 canvas 宽高比），坏包记录日志跳过；与内置 `resources/characters/` 合并为角色列表（内置在前、本地在后；同名本地覆盖内置，但内置默认 `aijiang-original-default` 受保护不被覆盖）。本地包通过只读 scheme `aijiang://stage/local-characters/<pack-id>/...` 提供，并在启动/切换时把长边 >1600px 的层图预缩放缓存到 `~/Library/Application Support/Aijiang/cache/characters/`（不修改原包）。自绘壁纸显示规则统一为高度 ≤66% 屏高、宽度 ≤40% 屏宽同时约束、锚点位于屏幕横向 78% 与地面线附近（竖版大立绘 1320px 高、4096 宽设定板 1280px 宽不撑爆画面）。实测真实大图本地角色（claude-stand，2286×4096）待机 30fps 60 s：**CPU 均值 7.5%、RSS 均值 114.9 MB / 峰 154.2 MB、fps 30.0**，满足 ≤8% / ≤300 MB 硬预算，未放宽。详见 [迭代 5 报告](docs/research/v0.1-iter5-local-character-packs.md)。
> **壁纸形态已改定（迭代 4，[ADR-0006](docs/adr/0006-self-drawn-wallpaper-default.md) Accepted，取代 ADR-0001 决策 1/3）**：按用户反馈「要的是动态壁纸本身」（原话：「你这不就是在现在的电脑桌面上铺了一层东西吗，我要的是壁纸动态壁纸」），默认改为**不透明整屏自绘壁纸层窗口**（层级不变 `-2147483622`：系统壁纸之上、Finder 图标之下、普通窗口之下）：原生 Core Animation 绘制整屏动态主题背景（两套原创程序绘制主题 `aurora-night` 极光星夜 / `sakura-dawn` 樱色晨曦，不引入第三方素材）+ 既有透明 WKWebView 渲染层（角色/气泡/Agent/透明视频）同窗合成；待机 30fps 背景动画，电池 15fps 与空闲/锁屏/遮挡时背景冻结为静态帧，停用/退出/`kill -9` 销毁窗口回到系统原壁纸（原壁纸保障不变：不改系统壁纸设置、不写壁纸文件）。设置窗口新增「壁纸主题与预览」分区（主题下拉 + 动画实时预览 + 当前角色缩略），菜单栏新增「壁纸主题」子菜单，`config.json` schema v3 新增 `wallpaperTheme`；旧透明叠加保留为内部对照 `--wallpaper-mode overlay`（启动 warning、不在设置暴露）。详见 [迭代 4 报告](docs/research/v0.1-iter4-self-drawn-wallpaper.md)。
> 在迭代 1（原生 Swift 桌面层舞台宿主 + WKWebView 渲染、默认 CSS 后端）与迭代 2（气泡/好感度/透明视频）基础上，迭代 3 落地：① **Agent 连接器**：`aijiang-agent` CLI（emit / hooks claude-code / mcp 预留）+ 本机 AF_UNIX Socket（`~/.aijiang/run/aijiang.sock`，目录 0700 / socket 0600，同 uid 校验，无任何 TCP/UDP）+ 通用状态文件监听兜底（`~/.aijiang/agents/*.json`，0600 原子写、TTL 清理、去重、拒绝符号链接）+ Claude Code hooks 配置生成/预览 diff/显式 `--confirm` 备份合并（不自动改用户 `~/.claude`）+ 状态→角色动作/表情/小额气泡映射（1 秒内切换、TTL 自动回落、多会话聚合）+ done 加好感度经验；`summary` 默认丢弃，需设置窗口显式开启。② **最小设置窗口**（原生 AppKit 普通窗口 level 0、不置顶、可滚动，从菜单栏「设置…」打开）：角色包/渲染后端/待机帧率、气泡开关与频率、台词包覆盖、好感度查看与确认重置、连接器状态与 summary 开关、一键复制 Claude Code 3 步接入指引、隐私与数据目录、关于/版本；`config.json` schema v2 校验迁移/0700/0600（ADR-0005）。③ **MVP 验收**：逐条对照 PLAN §5 与 S1–S9 实测（详见 [docs/research/v0.1-mvp-acceptance.md](docs/research/v0.1-mvp-acceptance.md)）。
> **默认启动（`bash scripts/run-stage.sh` 无参数）是自绘壁纸层动态壁纸形态**：不透明整屏桌面层窗口（层级 `-2147483622`：系统壁纸之上、Finder 图标之下、普通窗口之下），原生 Core Animation 整屏动态背景 + 角色/气泡/Agent/透明视频同窗合成，不抢焦点、不挡窗口；设置窗口仅在显式打开时出现且为普通 level 0 窗口；气泡、Agent 小额提示与视频都附着在桌面层窗口，没有独立置顶窗。`--wallpaper-mode overlay`（旧透明叠加，启动写 warning、不在设置暴露）与 `--level floating` 仅保留为内部对照/测量开关，**不是默认形态，不要日常使用**。
> 性能实测（macOS 27 arm64 Apple M5 Pro，虚拟显示器 3200×2000@1x，默认自绘壁纸层（极光星夜背景，整屏不透明），CSS + 气泡 + 好感度 + Agent 连接器，外部 cputime 口径）：待机 30fps 60 s **CPU 均值 6.78%、内存 62.1 MB（峰 120.4）、fps 30.1**；待机 10 分钟长测 **CPU 均值 6.63%（单点峰 8.51%）、RSS 均值 57.4 MB（峰 113.9）、fps 30.0**；樱色晨曦主题 40 s **6.84%**；空闲 0fps **0.61%**、遮挡 **0.30%**、模拟锁屏 **0.42%**、停用 **0.16%（RSS 36.2 MB）**、电池策略 15fps（背景冻结）**6.19% / RSS 171.3 MB**。待机满足 CPU ≤8% / 内存 ≤300 MB 硬预算，未放宽预算（详见 [v0.1 迭代 4 报告](docs/research/v0.1-iter4-self-drawn-wallpaper.md)；背景动画在 WindowServer/合成器侧的额外开销已在 ADR-0006 与报告中诚实披露，不计入应用进程口径）。迭代 3 旧口径性能见 [v0.1 MVP 验收报告](docs/research/v0.1-mvp-acceptance.md)。
> 安全与恢复：连接器不开放网络端口（`lsof` 无 TCP/UDP）、默认无遥测/无网络（`sandbox-exec` 禁网实测可运行）、`summary` 默认关闭且日志脱敏；迭代 4 复测：停用/正常退出/`kill -9` 后自绘壁纸窗口销毁，整屏（除菜单栏）截图与基线逐像素一致（meanAbsDiff 0.000）、应用窗口与进程 0、壁纸 Store md5 不变；普通 level 0 窗口完全盖住壁纸；桌面图标窗口层级经 `winlist` 实测高于壁纸窗口（虚拟显示器不绘制桌面图标，图标叠加截图以层级+应用内自检+M0 P3 证据交叉证明）。真实锁屏/睡眠唤醒、Stage Manager、物理外接屏、真实电池功耗、OS 级真实鼠标点击、真实 Codex 客户端首次跑通（notify 实际调用 / `/hooks` 信任 / MCP 客户端配置粘贴）、Physical 文件选择面板点击留待后续/人工。
> **测试口径硬约束（2026-12-22）**：测试不得移动用户真实鼠标或注入系统级鼠标/键盘事件（禁止 `CGWarpMouseCursorPosition`、`CGEventPost`、cliclick、AppleScript 模拟点击等）；交互测试使用虚拟显示器默认桌面层 + 应用内测试钩子（`--simclick`、`--settings-selftest` 等）或单测；需要真实界面操作时使用宿主 Computer Use 受控方式，测试后清理进程/窗口/虚拟显示器。
> M0 实测与原型保留在 `prototypes/`，报告见 [docs/research/](docs/research/)、决策见 [docs/adr/](docs/adr/)、规划见 [docs/PLAN.md](docs/PLAN.md)、Agent 接入见 [docs/agent-connector.md](docs/agent-connector.md)。

## 快速开始（本机构建与运行）

环境：macOS 13+（开发机 macOS 27 arm64）、Xcode Command Line Tools（Swift 5.9+）、Node.js + pnpm 12。

```bash
pnpm install
bash scripts/build-all.sh      # 渲染层 typecheck + 单测 + Vite 构建 + Swift release 编译 + 组装 dist/Aijiang.app（含 aijiang-agent）
bash scripts/run-stage.sh      # 启动舞台（菜单栏「AI」图标；默认自绘壁纸层动态壁纸：整屏动态背景 + 角色，层级 -2147483622：系统壁纸之上、Finder 图标之下、普通窗口之下）
```

> **默认启动就是自绘壁纸层动态壁纸**（层级 `-2147483622`，不透明整屏），不抢焦点、不挡普通窗口，整屏动态背景与角色、气泡、Agent 提示、视频都在该桌面层窗口内合成；`--wallpaper-mode overlay`（旧透明叠加，启动写 warning、设置不暴露）与 `--level floating`（层级 3）**仅用于内部对照/显式测量**，不是默认形态，不要日常使用。

接入 Agent 与打开设置（Claude Code / Codex CLI 各 3 步、MCP 配置与通用状态文件示例详见 [docs/agent-connector.md](docs/agent-connector.md)）：

```bash
# 1) 打开设置窗口（或点菜单栏「AI」图标 →「设置…」）。深色玻璃 6 页：外观（实时预览/主题卡/角色卡/高级折叠）、
#    陪伴（气泡频率与时长/台词/好感度）、日程（待机活动开关与权重/番茄钟/定时提醒/系统通知）、
#    Agent 联动（状态卡/5 状态图例/Claude Code 与 Codex 3 步接入卡/通用 MCP·CLI·状态文件卡/summary/连接器详情）、
#    隐私与数据（三句结论/数据位置/完整说明）、关于（版本/项目地址/许可证/重新查看引导）。
./dist/Aijiang.app/Contents/MacOS/AijiangStage --open-settings
#    首次启动会自动出现 5 步引导；重看引导：--show-onboarding（或用设置「关于 → 重新查看引导」）。

# 2) 预览 / 安全写入 Claude Code hooks（默认只展示 diff；--confirm 才先备份 .bak-<ts> 再合并写入）
AG='./dist/Aijiang.app/Contents/MacOS/aijiang-agent'
$AG hooks claude-code --target ~/.claude/settings.json            # 预览，不写文件
$AG hooks claude-code --target ~/.claude/settings.json --confirm  # 确认后备份并写入

# 3) Codex CLI：notify 适配（默认只打印片段/预览 diff；--confirm 才备份并写入 ~/.codex/config.toml）
$AG hooks codex                                                   # 打印可复制的 notify TOML 片段
$AG hooks codex --target ~/.codex/config.toml                     # 预览 diff，不写文件
$AG hooks codex --target ~/.codex/config.toml --confirm           # 备份 .bak-<ts> 后写入（已有不同 notify 需加 --replace）
$AG hooks codex --format hooks --target ~/.codex/hooks.json       # 可选：生成 Codex hooks.json（6 事件，需在 Codex /hooks 信任）
$AG emit --source codex --event agent-turn-complete '{"type":"agent-turn-complete","thread-id":"t1","cwd":"/tmp/demo"}'  # 手动模拟

# 4) MCP Server（让 Agent 通过 stdio MCP 主动上报；工具 aijiang_report_status / aijiang_notify_done）
$AG mcp                                                           # 逐行 JSON-RPC 2.0，stdout 仅协议消息
# 客户端配置示例：{"mcpServers":{"aijiang":{"command":"$PWD/dist/Aijiang.app/Contents/MacOS/aijiang-agent","args":["mcp"]}}}

# 5) 手动上报测试（Host 未启动时自动写 ~/.aijiang/agents/*.json 兜底）
$AG emit --source claude-code --session-id demo --state running_tool --tool-name Bash --project demo
$AG hooks claude-code            # 查看可复制的 hooks JSON
```

常用参数（完整列表见 `apps/desktop/Sources/AijiangStage/Options.swift`）：

- `--character <pack-id>`：切换角色包（内置 `resources/characters/` 或用户本地 `~/Library/Application Support/Aijiang/characters/`；也可用菜单栏「角色」子菜单与设置窗口角色下拉；默认 `aijiang-original-default` 原创占位包；视频演示包 `aijiang-original-video-demo`）
- 本地角色包：`--characters-dir <dir>`（覆盖本地角色包目录，默认 `~/Library/Application Support/Aijiang/characters`，也可用环境变量 `AIJIANG_CHARACTERS_DIR`）、`--characters-cache-dir <dir>`（覆盖大图预缩放缓存目录，默认 `~/Library/Application Support/Aijiang/cache/characters`）、`--pack-cache-edge <px>`（预缩放长边上限，默认 1600）
- `--wallpaper-theme <sunlit-study|sakura-dawn>`：壁纸背景主题（默认 `sunlit-study` 暖阳书房，Metal 单 pass 生活场景；可选 `sakura-dawn` 樱色晨曦，保留旧 Core Animation 实现；旧值 `aurora-night` 自动迁移到 `sunlit-study` 不报错；设置窗口/菜单栏「壁纸主题」同步并可持久化）
- 场景渲染（v0.3 迭代 2）：`--scene-engine metal|ca|auto`（默认 auto：`sunlit-study` 走 Metal 单 pass，`sakura-dawn` 或显式 `ca` 走旧 Core Animation 对照/回退）、`--scene-quality S0|S1|S2|S3`（强制档位：背景呈现 15/12/8/0fps，3.2MP/2.4MP/1.2MP/冻结；角色与 HUD 仍 30fps）、`--scene-time <sec>`（固定场景时间）、`--simulate-hour <0..23>`（时段变体）、`--scene-metrics <path.json>`（输出引擎/档位/renderScale/drawCalls/粒子/GPU 均值与 p95/帧数）、`--wallpaper-snapshot <path.png>`（离屏快照）、`--simulate-reduce-motion`；实机验收请显式传 `--characters-dir "$HOME/Library/Application Support/Aijiang/characters"`（`--config-dir` 会把默认角色目录重定位到该配置目录下）
- `--wallpaper-mode self-drawn|overlay`：壁纸形态（默认 `self-drawn` 自绘壁纸层；`overlay` 为旧透明叠加内部对照，启动写 warning，设置不暴露）
- `--renderer auto|css|pixi|canvas`：渲染后端（`auto` 默认 → `css`）
- `--fps 30`、`--idle-sec 60`、`--level desktop|floating`（floating 仅测量/对照）、`--display main|<id>`、`--stats <path.jsonl>`、`--duration <sec>`、`--start-disabled`
- 气泡：`--bubble-min <sec>`、`--bubble-max <sec>`、`--bubble-cooldown <sec>`、`--bubble-duration <ms>`、`--bubble-click-cooldown <sec>`、`--no-bubble`、`--dialogue <path.json>`
- 好感度：`--affection-db <path>`、`--reset-affection`、`--click-xp <n>`、`--companion-interval <sec>`、`--companion-xp <n>`
- 视频：`--no-video`（回退分层 PNG）
- Agent 连接器 / 设置：`--agent-home <dir>`（覆盖连接器目录，默认 `~/.aijiang`，测试用短路径）、`--open-settings`（打开设置窗口，测试钩子）、`--settings-page <appearance|companion|schedule|agent|privacy|about>`（启动时直达设置页）、`--settings-selftest`（应用内设置自检，不注入 OS 输入；`--settings-selftest-redesign` 为同义别名）
- 引导与 UI 偏好：`--config-dir <dir>`（覆盖应用数据目录，测试隔离）、`--no-onboarding`（不自动弹引导）、`--show-onboarding`、`--onboarding-step <0..4>`、`--onboarding-selftest`（应用内引导自检；完成/重开/跳过路径，临时目录验证）
- 菜单栏自检：`--menu-selftest`（结构/摘要/勾选/热键/子菜单断言）、`--show-menu`（仅当虚拟屏是 `NSScreen.main` 时弹出截图，否则记 `menu-shot-skipped`）
- 日程：`--simulate-activity <id>`（`--simulate-activity-delay`）、`--simulate-pomodoro <focus|break|focus-end|break-end>`（`--simulate-pomodoro-delay`）、`--simulate-reminder <text>`（`--simulate-reminder-delay`）、`--schedule-selftest`（应用内日程自检）、`--settings-window-height <px>`（截图辅助：显式传参临时加高设置窗口，默认仍 920×620）、`--settings-expand-privacy`（截图辅助：启动时展开隐私页「查看完整说明」，默认仍折叠）
- LLM 对话（迭代 10，默认关闭）：`--llm-keychain-service <org.aijiang.…>`（测试隔离钥匙串 service；非 `org.aijiang.` 前缀回退默认 `org.aijiang.wallpaper.llm`）；开关/端点/模型/人设/温度/频率在设置窗口「陪伴 → AI 对话（实验）」配置，Key 仅经设置页写入钥匙串
- 测试钩子：`--wallpaper-selftest`（应用内验证窗口层级/不透明/命中/背景图层与冻结恢复）、`--simclick <delay>`、`--simclick-count <n>`、`--simclick-interval <sec>`、`--test-remote-nav <delay>`、`--ignore-battery`、`--ignore-occlusion`、`--simulate-battery`、`--simulate-lock`、`--no-tray`、`--no-hotkeys`、`--verbose`

控制方式：

- 菜单栏「AI」图标：顶部两行状态摘要（`AI 酱壁纸 · 正在运行/已暂停/已停用`；`主题 · 角色短名 · 好感度 Lv.N`[ · Agent]，停用时第二行显示「桌面已恢复原壁纸」），其下为 **设置…（⌘,）**、暂停动画/继续动画（带勾、⌥⌘P）、停用壁纸（恢复原壁纸）/启用壁纸（带勾、⌥⌘D）、**壁纸主题 ▸**、**角色 ▸**（内置/本地分隔、短名、打开角色文件夹…、重新扫描角色）、**好感度 ▸**（详情/统计/重置好感度…）、退出 AI 酱（⌘Q）。
- 全局快捷键（Carbon `RegisterEventHotKey`，无需辅助功能权限）：`⌥⌘D` 停用/启用（停用即销毁舞台窗口），`⌥⌘P` 暂停/继续。
- 停用、正常退出（菜单/`SIGTERM`/`SIGINT`）与异常退出（`kill -9`）后自绘壁纸窗口被销毁、桌面即本机原壁纸；应用不调用系统壁纸 API、不写壁纸文件（原壁纸保障不变）。
- 配置文件：`~/Library/Application Support/Aijiang/config.json`（schema v5，目录 0700、文件 0600；壁纸主题 `wallpaperTheme`/角色/渲染后端/帧率/空闲阈值/气泡频率 `bubble`/台词覆盖 `dialoguePath`/连接器 `agentConnector.captureSummary`/日程 `schedule`（`activities` 开关·权重·夜间·空闲·切换间隔、`pomodoro` 开关·专注/休息分钟·自动下一轮、`reminders` 提醒列表、`systemNotifications`）/AI 对话 `llm`（`enabled` 默认 false、`baseURL`、`model`、`persona`、`temperature`、`maxCallsPerHour`），无任何密钥字段；旧版自动迁移回写，损坏文件保留现场并记录错误）；台词覆盖优先级：`--dialogue` > 设置窗口选择 > `~/Library/Application Support/Aijiang/dialogue.json`。UI 偏好单独存 `~/Library/Application Support/Aijiang/ui-state.json`（0700/0600，仅 `onboardingVersion`/`completedAt`/`skipped`，不改变 config schema）。
- Agent 连接器目录：`~/.aijiang/run/aijiang.sock`（AF_UNIX，0600，目录 0700）与 `~/.aijiang/agents/*.json`（0600 原子写，目录 0700）；默认只采集状态枚举/工具名/项目目录名/时间戳，`summary` 默认丢弃；不监听网络端口。
- 好感度数据：`~/Library/Application Support/Aijiang/affection.sqlite`（0600；自动维护 `.bak`，损坏自动恢复/重建；菜单栏或 `--reset-affection` 重置）。
- 透明视频：`--character aijiang-original-video-demo` 体验原创 HEVC with alpha 演示（160×200@8fps，默认包仍纯 PNG）；视频不可用自动回退分层 PNG；素材生成 `bash scripts/generate-video-demo.sh`（需 ffmpeg，仅开发期）。
- 开发测试：`pnpm --dir packages/renderer typecheck`、`pnpm --dir packages/renderer test`（62 项 / 9 文件）、`swift test --package-path apps/desktop`（100 项 / 19 套件；仅装 Command Line Tools 的环境若报 Swift Testing 宏缺失，追加 `-Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing`）、`bash scripts/build-all.sh`；性能采样器 `scripts/perf/measure.py`（复现命令见 [v0.1 MVP 验收报告](docs/research/v0.1-mvp-acceptance.md)、[迭代 5 报告](docs/research/v0.1-iter5-local-character-packs.md) 与 [迭代 6 报告](docs/research/v0.1-iter6-ui-redesign.md)、[迭代 7 报告](docs/research/v0.1-iter7-wallpaper-visual.md)、[迭代 8 报告](docs/research/v0.2-iter8-schedule-activities.md)、[迭代 9 报告](docs/research/v0.2-iter9-codex-mcp.md)、[迭代 10 报告](docs/research/v0.2-iter10-llm-chat.md)）。测试不得移动/注入真实鼠标键盘（见下）。
- **测试口径硬约束**：测试禁止移动用户系统光标或注入系统级鼠标/键盘事件（`CGWarpMouseCursorPosition`、`CGEventPost`、cliclick、AppleScript 模拟点击等）；交互行为用应用内测试钩子（`--simclick`、`--settings-selftest`、进程内 action 分发）或单测验证；必须真实界面操作时用宿主的 Computer Use 受控方式；性能/截图优先在虚拟显示器 + 默认桌面层，禁止在用户主屏弹浮窗，结束清理测试进程/窗口/虚拟显示器。

## 导入本地角色包

应用支持把用户自备（或获得授权）的角色包放在本机应用数据目录，不进仓库、不随仓库分发：

```text
~/Library/Application Support/Aijiang/characters/
└── <pack-id>/                 # 目录名必须等于 character.json 的 id（小写字母/数字/连字符），目录 0700
    ├── character.json         # 角色包格式 v1（见 docs/character-pack-format.md），文件 0600
    └── layers/main.png        # 分层 PNG/WebP 素材，文件 0600（也支持 layers/ 下多张分层或变体）
```

1. 把角色包文件夹放到 `~/Library/Application Support/Aijiang/characters/<pack-id>/`，目录 0700、文件 0600（示例：`chmod 700` 目录、`chmod 600` 文件）。
2. 重启应用（或在已运行时重启舞台）：启动日志会记录 `characters-scan`（已接受/拒绝数量）；坏包会记录 `character-pack-rejected`（原因）并跳过，不影响启动。
3. 设置窗口「角色与外观 → 角色包」下拉或菜单栏「AI」图标 →「角色」子菜单中即可选到本地角色（内置角色在前、本地角色在后，中间有分隔线）；选择会持久化到 `config.json` 的 `characterPack`。默认仍是原创占位角色 `aijiang-original-default`。
4. 本地包需通过严格校验：字段范围（canvas 64–4096、anchor 0–1、layers/motions 等与渲染层 `validateCharacterPack` 一致）、素材只能是包内相对路径的 PNG/WebP（拒绝绝对路径、`..`、URL、符号链接）、图片真实类型为 PNG/WebP、尺寸 ≤8192 且宽高比与 canvas 误差 ≤3%；同名时本地覆盖内置，但内置默认 id `aijiang-original-default` 受保护不可覆盖。
5. 大图（长边 >1600px）会在启动/切换时自动预缩放到 `~/Library/Application Support/Aijiang/cache/characters/<pack-id>/`（不修改原包；指纹变化自动重建）；也可用 `--characters-dir <dir>`、`--pack-cache-edge <px>` 调整。
6. **版权提醒**：仓库只内置项目原创角色包（CC0-1.0）；第三方/同人角色包仅供你本地使用，版权归原作者/官方所有，请勿提交进仓库或公开分发。当前仓库与本机数据目录中已安装的审核素材情况见 [迭代 5 报告](docs/research/v0.1-iter5-local-character-packs.md)；角色形象来源、作者、许可与署名见 [角色形象来源与许可](docs/character-sources.md)。

## 这是什么

和普通「动态壁纸软件」不同，AI 酱壁纸引擎不只是一个会动的背景：

- **拟人角色**：角色是舞台的主角，有表情、动作、待机行为和性格。
- **养成与陪伴**：好感度、对话气泡、日程与活动，让角色随着相处发生变化。
- **Agent 工作状态层**：连接电脑上的主流 Agent 工具（Claude Code、Codex 等），在壁纸上实时显示「她在干活 / 在思考 / 等你确认 / 完成了」。

## 已定的产品原则

- **桌面动态壁纸是默认形态**：应用以不透明整屏自绘壁纸层窗口（桌面层级：系统壁纸之上、桌面图标之下、普通窗口之下）绘制整屏动态主题背景，并同窗合成角色、气泡与 Agent 状态；应用不修改、不替换系统壁纸设置（停用/退出/崩溃即回到系统原壁纸）。
- **原壁纸保障**：角色不启动、被停用（暂停/停用开关）、退出或异常崩溃时，桌面就是本机原壁纸——应用不修改系统壁纸设置、不替换或写入壁纸文件。
- **性能优先（硬约束）**：待机 CPU 平均 ≤ 8%、稳定内存 ≤ 300 MB，遮挡/锁屏/空闲/电池供电时自动降帧或暂停；性能预算不达标不得进入下一阶段。
- **安全与隐私默认**：Web 内容仅在 WKWebView 沙箱化 WebContent 进程加载本地打包内容（自定义只读 scheme + 严格 CSP、禁止远程导航/iframe），桥接只暴露白名单消息；连接器只走本机 Unix Socket（0600）与用户目录状态文件、不开放网络端口；API Key 只存 Keychain；默认无遥测、最小采集；依赖锁定与审计；更新需签名校验；最小系统权限。
- **仅 GitHub Releases + DMG 分发**（不规划 Mac App Store）。

## 规划中的功能

- 🎭 **角色舞台**：默认不透明整屏自绘壁纸层窗口（整屏动态壁纸主题背景 + 角色/气泡/Agent 同窗合成），可选置顶浮窗陪伴模式，支持多显示器
- 💬 **气泡对话**：偶尔说话、点击互动、可选的 LLM 对话（用户自备 API Key）
- 📅 **活动与日程**：待机活动、番茄钟、定时提醒、空闲状态感知
- 💗 **好感度培养**：互动、陪伴与 Agent 任务积累经验，解锁等级与台词
- 🔌 **Agent 连接器**：通过 CLI / Hook / MCP / 状态文件监听本机 Agent 工具的工作状态
- 🧩 **模块系统**：配置驱动的插件式模块，可开关、可扩展

## 路线图

| 阶段 | 目标 |
| --- | --- |
| M0 技术预研 ✅ | 已完成：桌面层窗口/穿透命中/多显示器/全屏/Mission Control 实测通过；原壁纸恢复（停用/退出/崩溃）逐像素验证通过；性能对比后用户确认切换原生 Swift + WKWebView（ADR-0002 Accepted）；渲染兼容性 spike 完成（WebGL/PixiJS 可用、CPU 待优化；透明视频走原生 AVPlayerLayer + HEVC alpha；VP9 alpha WebM 不支持）；Stage Manager、真实锁屏/睡眠唤醒待人工补测 |
| v0.1 MVP ✅ | macOS 单角色：角色舞台 + 本地气泡 + 基础好感度 + Claude Code Hook / 通用 CLI 状态展示 + 设置面板与菜单栏（含暂停/停用开关）。**迭代 1 完成（2026-12-22）**：原生 Swift 舞台外壳 + 角色舞台（角色包 v1 + 分层 PNG 参数动画）+ 性能过关（[报告](docs/research/v0.1-iter1-stage.md)）。**迭代 2 完成（2026-12-22）**：气泡说话 + 基础好感度 + 透明视频（原生 AVPlayerLayer HEVC alpha、回退 PNG、原创演示包，[报告](docs/research/v0.1-iter2-bubble-affection-video.md)）。**迭代 3 完成（2026-12-22，MVP 收尾）**：Agent 连接器（`aijiang-agent` CLI、本机 Unix Socket、状态文件监听、Claude Code hooks 生成/预览/确认写入、状态映射/多会话聚合/TTL、done 经验）+ 原生 AppKit 最小设置窗口（菜单栏打开）+ 逐条对照 PLAN §5 验收与性能复测（[验收报告](docs/research/v0.1-mvp-acceptance.md)、[连接器文档](docs/agent-connector.md)、[ADR-0005](docs/adr/0005-agent-connector-settings.md)）。**迭代 4 完成（2026-12-22，壁纸形态修正）**：默认改为不透明整屏自绘壁纸层动态壁纸（原生 Core Animation 整屏动态主题背景 `aurora-night` / `sakura-dawn` + 既有 WKWebView 角色/气泡/Agent/视频同窗合成）；设置窗口新增壁纸主题与实时预览、菜单栏壁纸主题子菜单、`config.json` schema v3（`wallpaperTheme`）；电池/空闲/锁屏/遮挡冻结背景、停用/退出/崩溃销毁窗口回原壁纸；性能与恢复实测见 [迭代 4 报告](docs/research/v0.1-iter4-self-drawn-wallpaper.md)、[ADR-0006](docs/adr/0006-self-drawn-wallpaper-default.md)。**迭代 5 完成（2026-12-22，本地角色包）**：支持 `~/Library/Application Support/Aijiang/characters/` 用户本地角色包（0700/0600、同套严格校验、坏包跳过、与内置合并、设置/菜单可选并持久化）、大图预缩放缓存、自绘壁纸显示规则统一；实测 5+ 个审核选定同人角色（不进仓库）显示与性能达标（CPU 7.5% / 114.9 MB），见 [迭代 5 报告](docs/research/v0.1-iter5-local-character-packs.md)、[ADR-0007](docs/adr/0007-local-character-packs.md)。**迭代 6 完成（2026-12-23，产品表达层）**：设置窗口/首次引导/菜单栏/统一反馈按 PRD 与设计规范重做为「夜航玻璃」风格（版本 `0.2.0-dev`，不动渲染层），见 [迭代 6 报告](docs/research/v0.1-iter6-ui-redesign.md)、[ADR-0008](docs/adr/0008-settings-swiftui-night-glass.md)。**迭代 7 完成（2026-12-23，壁纸视觉升级）**：深色玻璃气泡 / Agent 状态 HUD / 点击与升级反馈 / 主题强调色联动 / 可访问性与性能复测，见 [迭代 7 报告](docs/research/v0.1-iter7-wallpaper-visual.md)、[ADR-0009](docs/adr/0009-wallpaper-visual-night-glass.md)。**迭代 8 完成（2026-12-23，活动与日程 / v0.2 首个迭代）**：待机活动 / 番茄钟 / 定时提醒 / 空闲休息 / 设置「日程」页 / config schema v4，见 [迭代 8 报告](docs/research/v0.2-iter8-schedule-activities.md)、[ADR-0010](docs/adr/0010-schedule-activities.md) |
| v0.3 | **迭代 1 完成（2026-12-23）**：动态角色引擎（角色包 v2、分层表情/弹簧物理/动态 WebP 与精灵表、默认本地 AI 娘）[ADR-0013](docs/adr/0013-dynamic-character-runtime.md)。**迭代 2 完成（2026-12-23）**：原生 Metal 单 pass 动态场景 + 默认温馨生活场景「暖阳书房」、界面/美术再升级（16 贴图/21 draw calls/大眼猫眨眼/新点缀）、背景 15/12/8fps、状态/傍晚联动、S0–S3 降级、旧主题迁移 [ADR-0014](docs/adr/0014-metal-single-pass-scene-rendering.md)、[场景规范](docs/design/wallpaper-engine-scenes.md)、[报告](docs/research/v0.3-iter2-cozy-scene.md)；后续：`sakura-dawn` Metal 化、`cozy-lamp` / `seaside-dusk` 场景、真机 CPU 复测与动态角色锁屏/降载 |
| v0.2 | 更多 Agent 连接器（Codex notify 与 MCP Server 已在迭代 9 完成）、LLM 对话增强（已在迭代 10 完成，默认关闭、用户自备 OpenAI 兼容端点 + Keychain 存 Key）、桌宠互动、置顶浮窗陪伴模式、多显示器（活动与日程已在迭代 8 完成） |
| v1.0 | GitHub Releases + DMG 签名公证分发、角色包管理、模块 SDK、可选 Live2D 适配器、多角色 |

## 技术路线（已定，基于 M0 实测与渲染 spike）

- **客户端外壳**：**原生 Swift 舞台进程（AppKit 桌面层透明窗口） + WKWebView 渲染**（2026-12-22 用户确认，[ADR-0002](docs/adr/0002-shell-electron-vs-native-wkwebview.md) Accepted）。依据：Electron 未满足性能硬预算（CPU 9.6%、内存 365 MB，空窗口下限 305 MB）；同渲染页原生原型达标（CPU 7.75%、内存 122 MB、29.9fps）。Web 渲染层（TS/PixiJS/角色包）保留；Electron 原型保留为对照与回退
- **角色渲染**：自研轻量角色运行时 + 可插拔后端——**默认 CSS 合成后端**（`<img>` 分层仅更新动层 transform，ADR-0003）；PixiJS WebGL 保留为可选（`--renderer pixi`，实测 12.2% 超预算）；Canvas2D 可选（8.26%）；开放角色包格式 v1（分层 PNG/WebP + 参数动画；可选透明视频 HEVC with alpha 已由原生 `AVPlayerLayer` + `AVPlayerLooper` 承载，v0.1 迭代 2 落地）；**壁纸背景层**（v0.1 迭代 4 新增，v0.3 迭代 2 升级）：`WallpaperBackgroundView` 门面——默认 `sunlit-study` 走原生 Metal 单 pass 动态场景（`Scenes/{SceneState,SceneShaders,ProceduralSprites,SceneRenderer}.swift`，12 层语义、16 张程序化烘焙贴图、21 draw calls、68 粒子、背景呈现 15/12/8/0fps、状态/傍晚/reduce motion 联动、S0–S3 档位与自动降档，ADR-0014），`sakura-dawn` 与 `--scene-engine ca` 保留旧 Core Animation 实现（`LegacyCoreAnimationBackground.swift`，ADR-0006）；原创程序绘制不引入第三方素材，位于同一不透明桌面层窗口 WKWebView 之下，状态联动冻结/恢复；气泡为桌面层窗口内 DOM，台词包格式 v1 由宿主注入；好感度为本地 SQLite（备份/损坏恢复）；Live2D / Spine 作为不内置的可选适配器（v1.0）
- **Agent 接入**：本地 `aijiang-agent` CLI（0.2.0）+ AF_UNIX Socket（0600，目录 0700，同 uid 校验）+ 状态文件兜底监听 + Claude Code hooks 与 Codex `notify` 适配器/生成器（Codex 可选 `~/.codex/hooks.json`）+ stdio MCP Server（`aijiang-agent mcp`：`aijiang_report_status` / `aijiang_notify_done`）+ 角色状态映射/多会话聚合/TTL 回落（v0.1 完成底座，v0.2 迭代 9 补齐 Codex 与 MCP）；其他工具适配器按通用状态文件/CLI 接入；不开放网络端口
- **设置窗口**：v0.1 采用原生 AppKit 普通窗口（level 0，不置顶，`ConfigStore` schema v5 校验迁移；迭代 4 新增壁纸主题与实时预览分区，迭代 8 新增日程 `schedule`，迭代 10 新增 AI 对话 `llm` 与「陪伴」页卡片）；迭代 6 改为 SwiftUI 内嵌原 `NSWindow` 的夜航玻璃风格界面（迭代 8 起 6 页，新增「日程」页）（`NSHostingController` + `sizingOptions = []`，因本机 CLT 缺 SwiftUIMacros 不使用 `@State`），首次引导为 SwiftUI 普通窗口，UI 偏好独立存 `ui-state.json`（[ADR-0005](docs/adr/0005-agent-connector-settings.md)、[ADR-0006](docs/adr/0006-self-drawn-wallpaper-default.md)、[ADR-0008](docs/adr/0008-settings-swiftui-night-glass.md)）；React/WKWebView 设置页仍不作默认，留待 v0.2 按需评估
- **平台顺序**：macOS（arm64）优先，Windows 在 v1.0 之后评估
- **分发**：GitHub Releases + DMG（Developer ID 签名、公证；自动更新需签名校验）

## 文档

- [产品需求审视（docs/product/prd-review.md）](docs/product/prd-review.md)：目标用户与核心场景、现有界面/流程体验审计表（现状/问题/严重度/P0–P2）、易用性缺口与按优先级排序的改版路线
- [UI/UX 改版设计规范（docs/design/ui-redesign.md）](docs/design/ui-redesign.md)：设计语言 token（颜色/字体/圆角/间距/材质/动效）、设置窗口、首次引导与空状态、菜单栏、壁纸气泡/Agent 状态 HUD/好感度反馈、主题切换与统一反馈组件的可执行方案及技术选型建议
- [项目规划（docs/PLAN.md）](docs/PLAN.md)：产品定位、平台可行性、技术选型与架构、模块清单、里程碑、目录结构、风险与合规、已定事项
- [M0 技术预研报告（docs/research/m0-macos-window.md）](docs/research/m0-macos-window.md)：macOS 27 上的窗口层级、穿透/命中、多显示器、全屏/Stage Manager、睡眠唤醒与性能实测
- [WKWebView 渲染兼容性 spike 报告（docs/research/wkwebview-render-spike.md）](docs/research/wkwebview-render-spike.md)：WebGL/PixiJS、透明视频（HEVC alpha vs VP9 alpha）、自动播放策略、性能与实现约束
- [架构决策记录（docs/adr/）](docs/adr/)：[ADR-0001 窗口策略](docs/adr/0001-macos-window-strategy.md)（Accepted）、[ADR-0002 外壳选型](docs/adr/0002-shell-electron-vs-native-wkwebview.md)（Accepted，原生 Swift + WKWebView）、[ADR-0006 默认壁纸形态改为自绘壁纸层](docs/adr/0006-self-drawn-wallpaper-default.md)（Accepted，取代 ADR-0001 决策 1/3）
- [v0.1 迭代 1 报告（docs/research/v0.1-iter1-stage.md）](docs/research/v0.1-iter1-stage.md)：实现清单、多状态性能实测、原壁纸恢复、S1–S9 安全核对与遗留项；[角色包格式 v1（docs/character-pack-format.md）](docs/character-pack-format.md)
- [v0.1 迭代 2 报告（docs/research/v0.1-iter2-bubble-affection-video.md）](docs/research/v0.1-iter2-bubble-affection-video.md)：气泡/好感度/透明视频实现要点、虚拟屏桌面层性能实测、视频素材优化过程、S1–S9 与复现命令；[台词包格式 v1（docs/dialogue-pack-format.md）](docs/dialogue-pack-format.md)
- [ADR-0003 渲染后端与渲染路径](docs/adr/0003-renderer-backend-and-render-path.md)：默认 CSS 合成后端的实测依据与备选；[ADR-0004 气泡/好感度/透明视频与桌面层测试口径](docs/adr/0004-bubble-affection-video.md)；[ADR-0005 Agent 连接器与原生 AppKit 设置面板](docs/adr/0005-agent-connector-settings.md)
- [v0.1 MVP 验收报告（docs/research/v0.1-mvp-acceptance.md）](docs/research/v0.1-mvp-acceptance.md)：逐条对照 PLAN §5 与 S1–S9 的实测结果、性能复测表、设置面板自检、遗留项与 v0.2 建议
- [v0.1 迭代 4 报告（docs/research/v0.1-iter4-self-drawn-wallpaper.md）](docs/research/v0.1-iter4-self-drawn-wallpaper.md)：自绘壁纸层实现要点、主题与状态联动、窗口层级/动态/冻结/原壁纸恢复实测、性能表与复现命令、遗留项
- [ADR-0007 用户本地角色包目录、严格校验与显示规则](docs/adr/0007-local-character-packs.md)
- [v0.1 迭代 5 报告（docs/research/v0.1-iter5-local-character-packs.md）](docs/research/v0.1-iter5-local-character-packs.md)：本地角色包加载/校验/合并优先级、15 个本地包安装与权限、5+ 角色自绘壁纸截图实测、大图性能复测（CPU 7.5% / 114.9 MB）、版权说明与遗留项
- [ADR-0008 设置窗口/首次引导 SwiftUI 夜航玻璃风格与 UI 偏好独立存储（docs/adr/0008-settings-swiftui-night-glass.md）](docs/adr/0008-settings-swiftui-night-glass.md)
- [v0.1 迭代 6 报告（docs/research/v0.1-iter6-ui-redesign.md）](docs/research/v0.1-iter6-ui-redesign.md)：设置 5 页/首次引导 5 步/菜单栏重组/统一反馈与可访问性改版要点、自检日志与单测、截图清单、遗留问题与复现命令
- [ADR-0009 壁纸渲染层视觉升级：深色玻璃气泡、Agent 状态 HUD 与好感度反馈（docs/adr/0009-wallpaper-visual-night-glass.md）](docs/adr/0009-wallpaper-visual-night-glass.md)
- [v0.1 迭代 7 报告（docs/research/v0.1-iter7-wallpaper-visual.md）](docs/research/v0.1-iter7-wallpaper-visual.md)：气泡/HUD/升级卡/点击反馈/主题联动改版要点、行为验证、截图清单、性能复测数据与遗留问题、复现命令
- [ADR-0010 活动与日程：待机活动、番茄钟、定时提醒与空闲休息（docs/adr/0010-schedule-activities.md）](docs/adr/0010-schedule-activities.md)
- [v0.2 迭代 8 报告（docs/research/v0.2-iter8-schedule-activities.md）](docs/research/v0.2-iter8-schedule-activities.md)：待机活动/番茄钟/定时提醒/空闲休息与设置「日程」页实现要点、行为验证、截图清单、性能复测（含 SVG 动画教训）与遗留问题、复现命令
- [ADR-0011 Codex notify 适配器与 stdio MCP Server（docs/adr/0011-codex-notify-mcp-server.md）](docs/adr/0011-codex-notify-mcp-server.md)
- [v0.2 迭代 9 报告（docs/research/v0.2-iter9-codex-mcp.md）](docs/research/v0.2-iter9-codex-mcp.md)：Codex notify 适配器/配置生成器、stdio MCP Server、通用状态文件文档与设置 Agent 联动页更新要点、CLI/MCP/桌面实测、截图清单、性能复测与遗留问题、复现命令
- [ADR-0012 可选 LLM 对话增强（docs/adr/0012-llm-chat-enhancement.md）](docs/adr/0012-llm-chat-enhancement.md)
- [v0.2 迭代 10 报告（docs/research/v0.2-iter10-llm-chat.md）](docs/research/v0.2-iter10-llm-chat.md)：默认关闭的可选 LLM 对话（OpenAI 兼容端点、Keychain 存 Key、宿主代发与本地回退）、设置 AI 对话卡片与 config schema v5 实现要点、mock 端到端行为验证、截图清单、性能复测与遗留问题、复现命令
- [v0.2 收尾验收报告（docs/research/v0.2-acceptance.md）](docs/research/v0.2-acceptance.md)：全量单测/typecheck/build-all 与全部应用内自检结果、性能复测与待机 CPU 成因数据（30 s/60 s、默认/内置/本地大立绘、空闲/锁屏/遮挡/电池）、原壁纸恢复像素差与安全项、仓库整理记录、早间验收截图包索引（build/morning-review/）、未测项/待用户拍板事项与 v0.2 之后建议
- [架构决策记录索引（docs/adr/README.md）](docs/adr/README.md)：ADR-0001–0014 全部 Accepted（0001 窗口策略 / 0002 外壳选型 / 0003 渲染后端与路径 / 0004 气泡·好感度·视频 / 0005 连接器与设置 / 0006 自绘壁纸形态 / 0007 本地角色包 / 0008 设置夜航玻璃 / 0009 壁纸视觉 / 0010 日程活动 / 0011 Codex·MCP / 0012 LLM 对话 / 0013 动态角色运行时 / 0014 Metal 单 pass 动态场景）
- [v0.3 迭代 2 报告（docs/research/v0.3-iter2-cozy-scene.md）](docs/research/v0.3-iter2-cozy-scene.md)：温馨场景方向修订、Metal 单 pass 实现结构、12 层/16 贴图/68 粒子设计还原、验收后美术升级与真实默认角色重拍、背景 15/12/8fps 帧率与占位/真实角色 CPU 对照、GPU 调优与自动降档说明、恢复/自检证据、预算偏差与遗留；[场景设计规范（docs/design/wallpaper-engine-scenes.md）](docs/design/wallpaper-engine-scenes.md)：4 个温馨生活场景规范与验收；[ADR-0014 原生 Metal 单 pass 动态场景渲染](docs/adr/0014-metal-single-pass-scene-rendering.md)
- [Agent 连接器文档（docs/agent-connector.md）](docs/agent-connector.md)：接入方式选型、Claude Code / Codex CLI 3 步接入、MCP Server 工具与配置、通用状态文件 schema 与 bash/Python 示例、CLI 0.2.0 用法、Socket/状态文件协议、状态映射与聚合、隐私默认与常见问题
- [M0 实测数据汇总（JSON）](docs/research/evidence/m0-metrics-summary.json)、[spike 数据汇总（JSON）](docs/research/evidence/wkwebview-spike-summary.json)、[迭代 1 数据汇总（JSON）](docs/research/evidence/v01-iter1-summary.json)、[迭代 2 数据汇总（JSON）](docs/research/evidence/v01-iter2-summary.json)、[迭代 3 / MVP 数据汇总（JSON）](docs/research/evidence/v01-iter3-summary.json)、[迭代 4 数据汇总（JSON）](docs/research/evidence/v01-iter4-summary.json) 与 [证据截图](docs/research/evidence/)
- 原型：[Electron 原型说明](prototypes/m0-electron/README.md)、[原生 WKWebView 对比原型说明](prototypes/m0-native-wkwebview/README.md)、[WKWebView 渲染 spike 原型说明](prototypes/m0-wkwebview-spike/README.md)

## 素材与合规声明

- 本项目**不内置任何受版权保护的模型形象、同人素材、字体或音频**；仓库内置角色包只有项目原创占位角色与原创视频演示包，M0 原型中的占位角色也是程序绘制的原创简单形象。用户审核选定的同人/第三方角色包**只存放在本机** `~/Library/Application Support/Aijiang/characters/`，不进公开仓库、不随安装包分发（版权归原作者/官方所有）。
- 角色包素材由用户自备，或使用明确可授权的资源；角色包与引擎本体分离分发。`docs/research/evidence/v01-iter5-*.jpg` 为本地验收截图证据（非素材原文件），其中角色形象版权仍归原作者所有。当前本机已安装的干净角色包（11 个）的来源仓库、作者、许可与署名逐项记录在 [docs/character-sources.md](docs/character-sources.md)（纯文字，不含图片、不随仓库分发）。
- 涉及第三方模型品牌、Live2D / Spine 等技术与素材授权时，遵守相应许可协议，详见规划文档「风险与合规」章节。
- 应用不修改系统壁纸设置、不替换或写入壁纸文件；停用、退出或崩溃后桌面恢复为本机原壁纸。壁纸动态背景主题（暖阳书房 / 樱色晨曦）由程序原创绘制，不含任何第三方图片/视频素材。
- 默认无遥测、无网络请求、最小采集；所有用户数据仅本地存储。

## 许可证

引擎代码采用 [MIT 许可证](LICENSE)（Copyright (c) 2026 Fangwenky）。MIT 仅覆盖引擎代码；角色素材、模型、字体、音频不在本许可证范围内。
