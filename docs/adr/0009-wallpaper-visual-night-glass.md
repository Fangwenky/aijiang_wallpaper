# ADR-0009：壁纸渲染层视觉升级——深色玻璃气泡、Agent 状态 HUD 与好感度反馈（v0.1 迭代 7）

- 状态：**Accepted**（2026-12-23，基于 v0.1 迭代 7 实测）
- 相关：[ADR-0004](0004-bubble-affection-video.md)、[ADR-0006](0006-self-drawn-wallpaper-default.md)、[ADR-0008](0008-settings-swiftui-night-glass.md)、[UI/UX 改版设计规范](../design/ui-redesign.md)、[v0.1 迭代 7 报告](../research/v0.1-iter7-wallpaper-visual.md)、[PLAN](../PLAN.md)、[README](../../README.md)

## 背景

- 迭代 6 完成了设置窗口 / 首次引导 / 菜单栏 / 统一反馈（夜航玻璃），但**壁纸画面内的气泡、Agent 状态提示、好感度与点击反馈仍是迭代 2/3 的朴素样式**：气泡是浅色半透明矩形、无圆角/无主题联动/无柔和阴影；Agent 状态只有角色动作 + 小额气泡，没有余光可读的状态胶囊；点击只有一颗上浮爱心（无主题色）；升级只有台词、没有进度卡；没有 Reduce Motion / Reduce Transparency 降级；设计规范 §6 与 §7 里的深色玻璃、HUD、升级卡、点击反馈均未落地。
- 本次迭代目标：按 `docs/design/ui-redesign.md` §2 / §6 / §7 把壁纸画面做到「极度舒适大气美观」，同时守住全部硬约束：
  - 壁纸元素全部在**桌面层窗口（层级 -2147483622）内的 WKWebView DOM**，不新建窗口/进程/WebView，不进入命中掩码、不抢焦点、`pointer-events:none`；
  - 不改系统壁纸设置/文件，不引入第三方图片/字体/音频/依赖，`config.json` schema v3 不变；
  - 动画只用 `transform` / `opacity`；`backdrop-filter` 仅气泡 / HUD / 升级卡小面积；待机不新增常驻层/定时器；
  - 待机 30fps CPU 均值 ≤ 8%、RSS ≤ 300 MB，空闲/遮挡/锁屏降载不回归。

## 决策

### 1. 气泡：深色玻璃（Night Glass）+ 主题联动

- 结构：`.bubble-layer`（固定到底、`pointer-events:none`、`contain: layout style`）内 `.speech-bubble`（`role="status" aria-live="polite"`）由 `.bubble-dot` + `.bubble-text` 组成；尾巴用纯 CSS 伪元素（10×10 旋转 45° 同色底 + 右下描边），不引入图片。
- 样式（普通气泡）：`rgba(12,17,36,0.86)` + `backdrop-filter: blur(18px) saturate(1.35)`、1px `rgba(255,255,255,0.16)` 描边、`0 10px 28px rgba(0,0,0,0.38)` 阴影、圆角 16、`max-width: 300px`、padding 10/14/11、正文 14px/1.5 色 `#F4F7FF`；圆点为**主题强调色**（`--accent`）+ 柔和光晕。
- agent 小额气泡：`max-width: 260px`、圆角 14、padding 7px 12px 8px、13px/1.4、2 行截断、主题描边 `--accent-border`、圆点按状态色（thinking `#6EE7D3` / running_tool `#7FB4FF` / waiting_approval `#FFC66D` / done `#5BE49B` / error `#FF7A8A`）。
- 长文本：`-webkit-line-clamp: 3`（agent 2 行）、`word-break: break-word`、`overflow-wrap: anywhere`，不撑爆也不遮挡角色主体（气泡以角色包围盒顶部上方 12px 为锚点，并向视口左右夹在 `[16, vw-16]`）。
- 动效：进 180ms / 出 140ms，`opacity + translateY + scale(0.96→1)`，`will-change` 仅在 `.show` 时启用；隐藏后 160ms 加 `.stowed { display: none }`，待机零常驻合成层。升级卡可见时气泡自动再抬高 `升级卡高 + 10px`，避免上下堆叠重叠。
- **保持原调度/冷却/台词逻辑**：`bubble/scheduler.ts`、`bubble/dialogue.ts`、`agent/status.ts` 未改；`BubbleView.show` 改为可延迟（`delayMs`），宿主 `level-up` 台词延迟 1.2s + 120ms 出现。

### 2. 主题联动强调色：CSS 变量 + 数据属性

- 新增 `packages/renderer/src/visual/theme.ts`：`parseHexColor` / `accentSpec` / `applyThemeAccent`；极光 `#6EE7D3`（渐变 `linear-gradient(135deg,#58E6C8 0%,#6FA8FF 100%)`）与樱色 `#FF9FB8`（渐变 `linear-gradient(135deg,#FF9FB8 0%,#FFD6A5 100%)`）使用固定渐变，自定义 hex 派生 soft/glow/border/渐变；写入 `:root` CSS 变量与 `data-theme-accent`。
- 启动时用 `cfg.themeAccent`（Swift `WallpaperTheme.uiAccentHex`）应用；之后随 host `state.themeAccent` 更新，CSS 过渡 200ms。
- 联动范围：气泡圆点/描边、agent 气泡描边与圆点、升级卡边框/进度条/心形、点击爱心与 `+N` 胶囊；**状态色固定按设计 token**（保证「思考/执行/等待/完成/出错」语义一致，不随主题变化）。

### 3. Agent 状态 HUD：右上角状态胶囊（仅活跃时出现）

- 新增 `packages/renderer/src/agent/hud.ts`：`hudPresentation()` 为纯函数（可测）+ `HudView`（`.hud-layer` 固定右上 `top: 36px / right: 20px / max-width: 320px`，避让菜单栏；`.agent-hud` 高 30 胶囊 `rgba(10,15,34,0.78)` + `blur(20px) saturate(1.3)`、1px 白色 14% 描边、`role="status" aria-live="polite"`）。
- 内容：状态点（脉冲 1.6s / waiting 琥珀边框 + 1.2s 脉冲；Reduce Motion 关闭）+ 中文文案 + 多会话计数（`· N 个任务`，activeCount/sessionCount ≥ 2）+ 右侧次级来源（`Claude Code` / `Codex` / `Cursor` / `Gemini CLI` / `Qwen Code`，以竖线分隔）。
- **文案以任务要求为准**：`thinking`「在思考」、`running_tool` 有工具名「正在执行 Bash」否则「正在执行工具」、`waiting_approval`「等你确认」、`done`「完成了」、`error`「出错了」；多会话「· N 个任务」。（设计稿写「思考中 / 执行工具 / · 2 个会话」，这里按任务要求取更口语的文案。）
- 展示规则：只在 Agent 活跃（非 idle）时出现；`done` 停留 2.4s、`error` 停留 5.0s 后自动收起（`log hud hidden ... reason=done-timeout/error-timeout`）；收到 idle 立即淡出并移除 `.visible`（回到 `display:none`）；同一状态更新只更新文案不闪动；HUD 先更新，Agent 小额气泡延迟 120ms 出现，避免两处同时跳动。
- 工具名取舍：`hudToolName()` 优先真实工具名，过滤聚合器计数与通用 label；来源只显示 `topSource` 的友好名（混合来源不做多来源标签，记录为局限）。
- 仍完全在桌面层 WKWebView DOM 内，不新建窗口/进程、`pointer-events:none`、不进入命中掩码、不抢焦点。

### 4. 好感度与互动反馈

- 新增 `packages/renderer/src/visual/feedback.ts`：
  - **点击爱心**：每次点击 3 颗错峰 80ms、20px、主题强调色、700ms（上浮 48px、400ms 后淡出至消失）的原创 SVG 心形（原创 path，无第三方素材）；WAAPI 整体 easing 用 `linear`、把 ease 放在关键帧分段上（修复整体 cubic-bezier 将上浮挤在前段导致几乎不可见的时序问题）；`prefers-reduced-motion` 下只保留透明度。
  - **`+N` 浮字**：改为深色玻璃小胶囊（工作区/浅色主题下对比度足够），600ms 上浮 24px、淡出；由宿主 `affection-gain` 事件触发（携带 gained/level/xpInLevel/xpNeeded/x/y）。
  - **升级卡**（`.levelup-card`，挂在 bubble layer 内，`pointer-events:none`）：232px、`rgba(12,17,36,0.88)` + `blur(18px) saturate(1.35)`、主题色 glow 描边、圆角 14；标题「好感度 Lv.N」（带主题色心形）+ 主题渐变进度条（`transform: scaleX`，进度在升级卡中体现，不做常驻大面板）+「40 / 100 XP」；进 240ms / 停留 2.8s / 出 200ms；显示期间通过 `onVisibilityChange` 让气泡上移避让，结束后恢复。
- 宿主（Swift）相应补数据：`level-up` 事件带 `xpInLevel/xpNeeded/totalXP`；新增 `affection-gain` 事件；`currentStateDict()` / boot 配置新增 `agentTool/agentSource/agentSessionCount/themeAccent`；`updateWallpaperTheme` 切主题后推送新状态。

### 5. 可访问性

- `@media (prefers-reduced-motion: reduce)`：去掉位移、脉冲与进度条过渡，仅保留透明度/静态颜色；HUD 脉冲 `animation: none`；爱心与 `+N` 只做透明度变化。
- `@media (prefers-reduced-transparency: reduce)`：气泡/HUD/升级卡 `backdrop-filter: none` 并降级为高不透明度纯色（0.94 / 0.94 / 0.95）。
- 对比度：正文 `#F4F7FF` 在 `rgba(12,17,36,0.86)` 上约 13:1；状态不只靠颜色，HUD 同时有中文文案、气泡有圆点 + 文本、role/aria 标注。

### 6. 性能策略与降级路径

- 只用 `transform`/`opacity` 动画；隐藏态 `display:none`；`will-change` 仅显示时启用；`backdrop-filter` 仅小面积气泡/HUD/升级卡；新增仅事件驱动的一次性定时器（HUD done/error 自动收起、升级卡停留、延迟展示），无新增周期定时器/窗口/进程/WebView。
- 设计规范 §6.1 规定：若 `backdrop-filter` 导致待机复测 CPU 均值 > 8%，气泡改为 `rgba(12,17,36,0.92)` 纯色。**实测（见依据）气泡玻璃常显稳态 CPU 与无气泡无差异**，因此不启用纯色降级；保留 `prefers-reduced-transparency` 降级样式与 §6.1/§6.2 的回退值（气泡 0.92、HUD 0.9）作为后续设备实测超预算时的现成降级路径。

### 7. 测试钩子（仅显式参数触发，不影响正常路径）

- Swift `Options` / `StageController`：`--simulate-agent <state>`（`--simulate-agent-delay` / `-label` / `-source` / `-count` / `-sessions`）直接注入 `AggregatedAgentState` 并走 `handleAgentAggregate`；`--simulate-bubble <category>`（`--simulate-bubble-delay`）发 host 事件取指定分类首句。
- 渲染层：`simulate-bubble` host 事件（仅显式触发）+ 沿用 `--simclick`；不移动真实鼠标、不注入系统级键鼠事件、不在主屏弹窗。
- 真实路径同样验证：`aijiang-agent emit --source claude-code --state running_tool --tool-name Bash`（真实 Unix Socket）→ HUD「正在执行 Bash」、第二会话计数、idle 自动收起。

## 依据（实测）

- 环境：macOS 27.0 arm64 Apple M5 Pro；虚拟显示器 `build/tools/bin/vdisplay 1600 1000 7200` → displayID 38（NSScreen 3200×2000@1x）；默认自绘壁纸层（层级 -2147483622），CSS 后端，极光星夜主题；应用版本 `0.2.0-dev`。
- 功能验证：
  - HUD thinking：`hud shown state=thinking stay=0 text=在思考`；done 自动收起间隔 **2402ms**；error 自动收起间隔 **5000ms**；发 idle 后 `hud hidden state=thinking reason=idle`。
  - 升级：`--reset-affection --click-xp 100 --simclick 4.0` → `affection-xp gained=100 level=2 xpInLevel=40 xpNeeded=100 leveledUp=true`；`levelup shown level=2 xp=40/100` → `bubble-shown levelup` 晚 **1207ms** → `levelup hidden reason=timeout` 晚 **2800ms**；点击气泡 3ms 内出现。
  - 真实连接器：`aijiang-agent emit --home /tmp/aijiang-iter7-real-agent --source claude-code --session-id s1 --state running_tool --tool-name Bash --project demo` → HUD「正在执行 Bash」；第二会话 s2 thinking → 多会话计数；发 idle 后隐藏。
  - 长文本（`--dialogue /tmp/iter7-long-dialogue.json` + `--simulate-bubble standby/night`）3 行截断正常，不遮挡角色。
  - 截图 18 张整屏（3200×2000）+ 14 张特写逐张目检通过：深色玻璃/尾巴/圆点/阴影、HUD 状态色与文案/多会话/来源、升级卡与点击气泡上下堆叠不重叠、樱色主题对比度、本地大立绘（`claude-stand`、`deepseek-stand`）不被遮挡、done 收起后干净待机。截图存主仓 `build/review-shots-visual/`（不进 git）。
- 测试：渲染层 `typecheck` 通过、`vitest` **45 项 / 7 文件**（新增 `tests/hud.test.ts` 7 项、`tests/visual.test.ts` 7 项）；Swift `swift test` **45 项 / 7 套件**（加 `-Xswiftc -plugin-path ...`）；`bash scripts/build-renderer.sh` / `bash scripts/build-app.sh` 成功。
- 性能（`scripts/perf/measure.py`，外部 ps cputime 差分口径，计入进程树 + 新产生 WebKit XPC + 解码辅助进程；预热 5s、3s 采样）：
  - 迭代 7 内置角色待机 60s：CPU 均值 **8.17%**（峰 9.19 / 谷 7.54）、RSS 均值 142.8 MB（峰 169.7）、fps 30.1。
  - 迭代 6 同环境同参数待机 60s（公平对照）：CPU 均值 **8.13%**（峰 9.17 / 谷 7.52）、RSS 均值 135.9 MB、fps 30.1 → 迭代 7 与迭代 6 差异 **+0.04pp（噪声内）**。
  - 迭代 7 本地大立绘 `claude-stand` 待机 60s：CPU 均值 **7.84%**（峰 9.19 / 谷 7.23）、RSS 均值 135.1 MB（峰 151.3）、fps 30.1（达标）。
  - 迭代 7 Agent 活跃 30s（HUD 脉冲常显 + 气泡玻璃常显）：CPU 均值 **8.83%**（峰 9.51 / 谷 8.19）、RSS 均值 189.6 MB（峰 190.2）、fps 30.1。
  - 迭代 7 空闲 0fps（`--idle-sec 2`，14s）：CPU 均值 **0.57%**、RSS 185.2 MB、fps 0（较待机 −93%）；模拟锁屏 0fps（14s）：**0.35%** / 174.2 MB / fps 0（−96%）；遮挡 0fps（cover 覆盖 display 38，14s）：**0.28%** / 157.4 MB / fps 0（−97%），visible=false、state=occluded。降载未回归。
  - 气泡玻璃 blur A/B（30s，无气泡 vs 气泡常显）：CPU 均值 8.18% vs 稳态（样本 1–9，仅本应用 4 进程）8.10%；首样本 43.29% 为同时段并发的其他 WebKit XPC 进程被计入，不代表气泡成本 → blur 稳态成本可忽略。
  - 优化试验：`.character-root { will-change: transform }`（30s 无气泡）8.32% vs 8.18%，无收益，已回退。
  - 环境说明：测量时段系统负载偏高（load avg 2.3–3.2、WindowServer ~42% CPU、Spotlight 索引运行）；同环境迭代 6 基线也达 8.13%（迭代 2 无气泡 8.12%），而历史迭代 1–5 记录为 5.0–7.5%。因此**内置角色待机 CPU 8.17% 超 ≤8% 预算 0.17pp，归因环境基线漂移，不是本轮回归**（迭代 7 vs 迭代 6 +0.04pp）；本地大立绘 7.84% 达标；RSS 全部 ≤190 MB（≤300 MB）。
  - **未达标处置（未自行放宽预算）**：已按「不达标先优化」做两项低风险排查（气泡 blur A/B、根层合成提示），均无收益/非原因；预算仍写 ≤8%。提交用户决策的选项：① 保持现状（推荐：实测玻璃非成本来源，维持产品质感），在安静环境/空闲时段复测；② 待机帧率 30→24fps（粗略可省 15–20%，但改变「待机 30fps」规格）；③ 气泡/HUD/升级卡降级纯色（实测收益 ≤0.1pp，降低质感，不推荐）。

## 后果

- 正面：壁纸画面质感统一到夜航玻璃（深色玻璃 + 细描边 + 柔和阴影 + 克制圆角 + 主题色点缀）；Agent 状态余光可读、中文直白、多会话可辨；好感度反馈链路完整（点击爱心 + `+N` + 升级卡 + 台词）；主题强调色与设置窗口同源；Reduce Motion / Transparency 降级；不新开窗口/进程/WebView、不进入命中掩码/不抢焦点；不新增第三方素材/依赖；`config.json` schema v3 不变；渲染层单测 45 项、Swift 单测 45 项全绿。
- 约束/代价：
  - 状态色固定不随主题变化（语义一致性优先）。
  - HUD 来源只显示 topSource（混合来源不显示多来源标签）；`--simulate-agent*` / `--simulate-bubble` 为显式测试钩子，生产默认不触发。
  - 气泡最多 3 行（agent 2 行）截断；气泡与升级卡相对角色包围盒顶部定位并在视口左右夹边距，极窄窗口/贴边角色会向中间收拢；HUD 固定在右上 `top: 36px`（窗口含菜单栏区域）。
  - 内置角色待机 60s CPU 均值 8.17% 在当前环境略超 ≤8%（见依据与环境说明），未自行放宽预算，等待用户选择处置选项。
  - 本轮未做真实显示器/多显示器/真实鼠标点击人工目检（按测试口径只用虚拟显示器与应用内钩子）。
- 修订记录：2026-12-23 初版（依据迭代 7 实测、截图、单测与性能数据）。

## 备选（未采用）

- **气泡保留迭代 2 的浅色半透明样式**：在极光/樱色背景上对比与统一感不足，不满足「大气美观」，放弃。
- **为 HUD/气泡新建独立 `NSPanel`**：违背不新开窗口/进程、会进入命中掩码或抢焦点，放弃。
- **HUD 常驻显示「待机」或每状态都自动收起**：常驻增加视觉噪音；thinking/running/waiting 由 Agent 状态驱动显隐，仅 done/error 定时收起，符合「仅活跃时出现」。
- **好感度做常驻大面板/独立窗口**：遮挡角色、过重；改为 2.8s 轻升级卡 + 进度条 + 台词。
- **点击爱心整体用 `cubic-bezier`**：实测 0.4s 前已完成大部分上浮与淡出，改为 `linear` + 分段 easing。
- **`+N` 直接用 accent 文字**：樱色壁纸浅底对比不足，改深色玻璃胶囊。
- **为省 CPU 把气泡玻璃降级纯色**：A/B 实测 blur 稳态无可见成本，降级只损失质感；保留 reduced-transparency 降级与按需回退值。
- **气泡内用第三方心形图标/图片**：不引入第三方素材，心形用原创 SVG path + 纯 CSS 绘制。
