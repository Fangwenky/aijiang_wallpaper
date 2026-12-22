# ADR-0010：活动与日程——待机活动、番茄钟、定时提醒与空闲休息（v0.2 迭代 8）

- 状态：**Accepted**（2026-12-23，基于 v0.2 迭代 8 实测）
- 相关：[ADR-0004](0004-bubble-affection-video.md)、[ADR-0008](0008-settings-swiftui-night-glass.md)、[ADR-0009](0009-wallpaper-visual-night-glass.md)、[v0.2 迭代 8 报告](../research/v0.2-iter8-schedule-activities.md)、[PLAN](../PLAN.md)、[README](../../README.md)

## 背景

- PLAN §4 的 M5「活动与日程」（P1 / v0.2）一直未落地：角色在桌面待机时只有立绘与偶尔气泡，没有「自己找点小事做」的活动层；没有番茄钟；没有定时提醒；空闲只降帧、不表现休息。
- 本次迭代目标：
  - **待机活动**：按权重/时段在「发呆 / 看书 / 喝茶 / 夜里打瞌睡」间温和切换，用现有渲染层表情、动作、气泡与**程序绘制原创道具**（不引入第三方素材）；可在设置里开关、按活动调权重，夜间（22:00–6:00）自动打瞌睡，系统空闲时自动休息（复用既有 `idle-sec`）；
  - **番茄钟**：可选专注/休息循环（默认 25/5 可配，**默认关闭**），专注时角色进入专注态 + 桌面左上角 HUD 显示剩余时间与轮次（Night Glass），阶段结束气泡提醒 + 可选系统通知；
  - **定时提醒**：设置里添加每日/一次性提醒（时间 + 一句话文案），到点气泡说话 + 可选系统通知；本地存储、可增删启停；
  - **设置窗口**新增「日程」页（夜航玻璃），仍为 level 0 普通窗口、不动鼠标、应用内自检可验证；
  - **硬约束**：只复用现有桌面层 WKWebView DOM/渲染层，不新建置顶窗/进程/WebView、不进入命中掩码、不联网（系统通知除外）；待机 30fps CPU ≤8%、RSS ≤300 MB；原壁纸保障与 S1–S9 不变；不引入第三方素材/字体/音频。

## 决策

### 1. 配置 schema 升至 v4：日程统一并入 `config.json`

- `UserConfig.currentVersion = 4`，新增可选字段 `schedule: ScheduleUserConfig?`：
  - `activities { enabled, weights: {daze, reading, tea, nap}, restAtNight, restWhenIdle, switchMinSec, switchMaxSec }`
  - `pomodoro { enabled, focusMin, breakMin, autoCycle }`
  - `reminders [ { id, text, time, repeatRule(daily|once), date, enabled, notify, lastFiredKey } ]`
  - `systemNotifications`（全局系统通知总开关，默认 `false`）
- `ConfigStore.normalize` 调用 `ScheduleConfigNormalizer.normalize`：权重 clamp 0–10（0=不参与，仅接受 `daze/reading/tea/nap` 四个白名单键）、活动切换间隔 `switchMinSec` 30–1800s / `switchMaxSec` 30–3600s 且 max≥min（默认 240–480s）、专注 5–120 分钟、休息 1–60 分钟、时间 `HH:mm` / 日期 `YYYY-MM-DD` 校验、文案压缩空白并 trim 且 1–120 字、提醒上限 50 条、非法条目丢弃、`id` 缺失/重复补发、`lastFiredKey` 校验格式。`enabled` 缺省按启用处理。
- **v3 → v4 自动迁移**：旧字段原样保留，`schedule` 缺省时按默认值归一化并在下次保存时回写；持久化仍走 0700/0600 与原子写。未采用独立 `reminders.json`（见备选）。

### 2. 宿主引擎：纯逻辑可测 + 复用现有 1s 周期，不新增定时器

- `Schedule.swift` 内含可单测的纯逻辑：
  - `ActivityEngine`：`isNight(hour)`（22:00–6:00）、`effectiveWeights`（时段修正只放大原权重 >0 的活动，权重 0 不因时段复活）、`pickWeighted`（确定性可注入 rng）、`nextSwitchDelay(min,max)`（默认 240–480s，前缀保护 `activityPrefixSec`）、`resolvedId(env:hour:idle:pomodoroPhase:currentAmbient:)`。
  - **视觉优先级**：空闲（`restWhenIdle`）→ `sleep`；番茄钟 focus/rest → `focus` / `break`；夜间（`restAtNight`）→ `nap`；其余按权重待机活动；`activities.enabled=false` 时只保留番茄钟态与空闲 `sleep`，待机回到 `idle`。
  - `PomodoroEngine`：`off/focus/rest` 三态，`start/stop/skip/advance(seconds)`，跨阶段一次推进（长 tick 不丢阶段），事件 `focusFinished(nextRestSec)` / `breakFinished(nextFocusSec,round)` / `cycleCompleted` / `stopped`；`autoCycle=false` 完成一轮即停止。
  - `ReminderEngine`：每日在 `[fire, fire+60s)` 一分钟窗口内判定到期，`lastFiredKey`（`daily:<id>:<date>:<time>` / `once:<id>:<date>:<time>`）去重；一次性提醒触发后写回 `enabled=false`；`nextFireDate` 计算用于设置页展示。
  - `SchedulePresentation` / `ActivityCatalog`：中文标题、活动台词、剩余时间 `mm:ss` 格式化等展示逻辑集中可测。
- 宿主（`StageController+Schedule.swift`）把 `tickSchedule(now:)` 挂在**既有** 1s `stateTick` / `idleTick` 上，**不新增 `Timer`/`DispatchSourceTimer`**；只在日程签名变化时 `pushState`，并在 `currentStateDict()` 新增 `activityId/activitySeq/pomodoroPhase/pomodoroRemainingSec/pomodoroTotalSec/pomodoroRound`。
- 配置更新走 `updateUserConfig(rebuild: false)`：日程变更只推状态、不重建 WKWebView、不销毁舞台窗口。
- 空闲：`resolvedId` 直接由宿主既有 `idle` 状态驱动为 `sleep`，复用 `--idle-sec` 与现有降帧路径（本轮未改空闲降载路径），不额外增加探测/轮询。

### 3. 渲染层：活动道具 + 番茄钟 HUD 全在现有 WKWebView DOM 内

- `packages/renderer/src/schedule/activity.ts`：`ActivityView` 挂在 `#stage-root` 内的 `.activity-layer`（`pointer-events:none`、`contain: layout style`）；各活动道具为**程序绘制原创 SVG**（茶杯/书/书页/月牙 zzz/专注环/休息杯等），`data-activity` 驱动 `.activity-art` 的 `opacity` + `translateY/scale` 容器动画；`nap/sleep` 给角色施加闭眼表情；`activities 关闭` 或 `idle` 时 `.empty { display: none }`，待机零常驻合成层。
- `packages/renderer/src/schedule/pomodoro.ts`：`PomodoroHudView` 位于左上角 `.schedule-hud-layer`（`.schedule-hud`，`rgba(10,15,34,0.88)` + 细描边 + 柔和阴影，**不使用 `backdrop-filter`**）：阶段标签（专注中/休息中）+ `mm:ss`（等宽数字）+ 第 N 轮 + 线性进度条；off 时 `display:none`。
- 气泡：`BubbleVariant` 扩展为 `agent | activity | pomodoro | reminder`，schedule 相关气泡加 `.schedule` 与 `data-variant`，沿用现有深色玻璃、3 行截断、进出场与冷却；由宿主 `schedule-say` 事件触发（容忍 `bubble.enabled=false`：气泡关闭时不显示，但 HUD/状态仍工作）。
- **性能经验固化**：活动道具的循环动画**只允许作用在 HTML 容器的 `transform/opacity`**；禁止对 SVG 内部子元素做循环 CSS 动画（实测每帧 SVG 重绘使待机 CPU 从 ~8% 升到 16–19%）；常显 HUD 的专注环保持静态、进度条不做 transition、不使用 `backdrop-filter`；道具不使用 CSS `drop-shadow` 滤镜。
- 可访问性：`prefers-reduced-motion` 下去掉活动容器位移与 HUD 过渡，只保留透明度/静态状态；`prefers-reduced-transparency` 下 HUD/气泡降级纯色；`role="status" aria-live="polite"`。

### 4. 系统通知：默认关闭，仅显式开启时请求授权

- 新增 `SystemNotifier`（`UserNotifications`，`Package.swift` 链接）：`configure()` 只读取当前授权状态，**不请求**；`requestAuthorization()` 仅在设置页打开「系统通知」开关时调用一次；`notify(title:body:)` 仅在已授权时发本地即时通知（`.banner + .sound`，前台 delegate 显示）。
- 未授权、被拒绝或非 `.app` 运行（无 bundle id）时静默跳过，**不影响气泡提醒与番茄钟**；`notifierStatus` 写入启动/更新日志（仅状态枚举）。不发远程推送、不联网、不注册后台任务。
- 番茄钟阶段结束与提醒到点：先气泡（壁纸内），再按 `systemNotifications` 总开关与条目的 `notify` 决定是否发系统通知；日志只记 variant/长度/计数，不记录提醒文案内容。

### 5. 设置窗口「日程」页（SwiftUI 夜航玻璃）

- `SettingsPage` 新增 `.schedule`（侧栏顺序：外观 / 陪伴 / 日程 / Agent 联动 / 隐私与数据 / 关于，自检断言 6 页）；`SchedulePage.swift` 三张 `GlassCard`：
  1. **待机活动**：总开关、当前活动实时显示、4 个活动权重滑杆（0–10，step 1，0=不参与）、夜间自动休息 / 空闲自动休息开关（总开关关闭时禁用并降透明度）、说明文案。
  2. **番茄钟**：总开关（默认关）、专注（5–120 分钟）/ 休息（1–60 分钟）步进器、自动开始下一轮开关、实时阶段/剩余时间/轮次展示与进度条。
  3. **定时提醒**：条数、提醒列表（时间 + 文案 + 每天/仅一次 + 下一次 + 启停开关 + 删除；一次性与禁用态有视觉区分）、空态卡、添加表单（时间选择、文案输入与即时校验、每天/一次分段、日期、添加按钮）、系统通知总开关与状态说明（未开启/已授权/被拒绝/不可用）。
- 仍为 level 0、920×620 / 最小 820×560、不置顶、不抢焦点、不移动鼠标；`SettingsViewModel` 全部 `@Published` + 方法落盘，符合本机 CLT 缺 SwiftUIMacros 不使用 `@State` 的约束。
- 菜单栏新增禁用的「番茄钟：未开启 / 专注中 / 休息中」状态项（不改变既有菜单项顺序与自检断言）。

### 6. 测试钩子（仅显式参数触发）

- `--simulate-activity <id>`（`--simulate-activity-delay`）、`--simulate-pomodoro <focus|break|focus-end|break-end>`（`--simulate-pomodoro-delay`）、`--simulate-reminder <text>`（`--simulate-reminder-delay`）；
- `--schedule-selftest`：应用内走真实配置/设置/引擎路径验证 6 页与日程页、活动开关与权重落盘、夜间开关、活动注入、番茄钟启动/专注 HUD/休息/下一轮/停止、提醒添加/合法性校验/一次性校验/启停/删除/到点触发、系统通知默认关闭、结束后恢复配置；
- `--settings-selftest` 增 `settings-selftest-schedule`（开活动/改权重/夜间/番茄钟启动与 HUD 文本/提醒增删/通知默认关/恢复）；
- `--settings-window-height <px>`：仅截图辅助钩子（显式传参临时加高设置窗口以拍下完整长页，默认尺寸/自检不变）。

## 依据（实测）

- 环境：macOS 27.0 arm64 Apple M5 Pro；虚拟显示器 `build/tools/bin/vdisplay 1600 1000 7200` → displayID 39（NSScreen 3200×2000@1x）；默认自绘壁纸层（层级 -2147483622），CSS 后端，极光星夜主题；应用版本 `0.2.0-dev`。
- 应用内自检（最终构建）：
  - `--schedule-selftest`：`ok:true`，全部子项 true（`pageOK/level 0/actOff/actOffIdle/actOn/weightSaved/nightSaved/activitySimOK/pomoStartOK/focusHudOK/pomoBreakOK/pomoNextOK/pomoStopOK/addOK/addedPersisted/badOK/badOnceOK/toggleOK/removeOK/reminderFireOK/notifyOffByDefaultOK/restored`），日志 `build/iter8/final-schedule-selftest.jsonl`（工作树，不进 git）。
  - `--settings-selftest`（不加 `--no-tray`）：menu / window（`minOK:true`、6 页含「日程」）/ wallpaper / character / renderer / fps / bubble / schedule（`hudText:"25:00"`、`ok:true`、`notifyDefault:true`）/ summary / done 全部 `ok:true`，日志 `build/iter8/final-settings-selftest.jsonl`。
  - 行为日志：夜间 02:xx 自动进入 `nap`（`schedule-activity source=auto id=nap`）；空闲 `idle:true` 时 `schedule-activity id=sleep`；`--simulate-pomodoro focus-end` 后 HUD 为「休息中 05:00 第 1 轮」，`break-end` 后为「专注中 24:59 第 2 轮」；提醒到点触发气泡 `variant=reminder`、日志仅记长度。
- 单测：渲染层 `typecheck` 通过、`vitest` **53 项 / 8 文件**（新增 `tests/schedule.test.ts` 8 项）；Swift `swift test` **66 项 / 11 套件**（新增 `ScheduleTests.swift` 21 项）；`bash scripts/build-renderer.sh` 与 `bash scripts/build-app.sh` 成功。
- 截图：最终样式重拍 13 张（3200×2000，`screencapture -x -D 2`），存主仓 `build/review-shots-schedule/`（不进 git）：4 个活动、番茄钟专注/休息/结束切换、提醒气泡、设置日程页（默认 620 高 / 加高完整长页 / 空态与番茄钟关闭）、空闲 sleep；逐张目检通过。
- 性能（`scripts/perf/measure.py`，外部 ps cputime 差分，计入进程树 + 新产生 WebKit XPC；虚拟显示器 39，极光主题，内置角色，`--ignore-battery --idle-sec 100000`，预热 5s、3s 采样；数据在 worktree `build/perf/iter8/*.json`）：

| 场景 | 时长 | CPU 均值（谷–峰） | RSS 均值（峰） | fps | 结论 |
| --- | --- | --- | --- | --- | --- |
| 迭代 8 待机（活动开启，夜间 nap；`standby-60.json`） | 60s / 20 点 | **8.95%**（7.88–9.83） | 148.8 MB（157.8） | 30.1 | 超 ≤8% 预算 0.95pp（环境基线原因，见下） |
| 同环境对照：活动关闭（`activities-off-30.json` / `off-60-30`→`off-60-now.json`） | 30s / 10 点；60s / 20 点 | **8.11%**（7.54–8.50）；**8.91%**（6.54–18.1，含 1 离群） | 147.3 MB / 149.3 MB | 30.1 / 30.0 | 环境基线本身 ~8.1–8.9%；活动增量≈0（噪声内） |
| 番茄钟专注（静态环、无 HUD blur、进度条无过渡；`pomodoro-staticring-60.json`） | 60s / 20 点 | **9.39%**（8.13–9.84） | 156.5 MB（191.7） | 30.1 | 相对同环境待机 +~0.4pp；RSS 达标 |
| 番茄钟专注初版（环动画 + 进度条过渡；`pomodoro-60.json`） | 60s / 20 点 | 9.81%（8.84–10.50） | 144.7 MB（154.2） | 30.1 | 优化后 9.39%（−0.42pp） |
| 优化 A/B：SVG 内部循环动画（`nap-nofilter-30.json`；更早含滤镜 60s 达 18.7%） | 30s / 10 点 | 16.31%（14.70–17.35） | 138.9 MB（160.6） | 30.1 | 淘汰：每帧 SVG 重绘代价大 |
| 优化 A/B：仅 HTML 容器动画（`nap-wrapper-30.json`） | 30s / 10 点 | **7.81%**（7.37–9.17） | 140.1 MB（176.8） | 30.1 | 采纳 |
| 优化 A/B：无任何道具动画静态对照（`nap-static-30.json`） | 30s / 10 点 | 8.42%（7.86–8.84） | 154.8 MB（178.5） | 30.1 | 容器动画无可见成本 |
| 番茄钟无 HUD blur 复核（`pomodoro-noblur-30.json`） | 30s / 10 点 | 9.52%（9.17–9.83） | 159.1 MB（163.6） | 30.1 | 与 60s 10.0 级持平；保留无 blur 方案 |

- **环境说明与未达标处置（未自行放宽预算）**：测量时段系统负载偏高（load 2.9–4.1、WindowServer ~44% CPU、多个其他应用/助手进程运行）；同环境 `activities.enabled=false` 对照 30s 为 **8.11%**、60s 为 **8.91%**（稳态 9.2–9.5%，含 1 个 18.1% 离群），迭代 8 开启活动 60s 为 **8.95%**，即**活动系统增量≈0**；番茄钟专注增量约 +0.4pp。当前绝对 CPU 高于迭代 4/5（6.8–7.5%）与迭代 7（8.1–8.2%）属于环境基线漂移；RSS 全部 ≤192 MB（≤300 MB）、fps 30.1、空闲/锁屏/遮挡降载路径未改动。预算仍写 **≤8% / ≤300 MB 不放宽**；已做关键优化（SVG→容器动画、静态环、去 HUD blur/滤镜）并留证，处置选项见报告 §6。

## 后果

- 正面：M5 活动与日程落地（待机活动 / 番茄钟 / 定时提醒 / 空闲休息），日程配置统一进 `config.json` schema v4（v3 自动迁移）；设置新增「日程」页（6 页，仍 level 0、夜航玻璃）；全部壁纸元素仍在桌面层 WKWebView DOM 内，不新建窗口/进程/WebView、不进入命中掩码、不抢焦点；不引入第三方素材/字体/音频；系统通知默认关闭且授权失败不影响任何功能；Swift 66 项 / 渲染层 53 项单测全绿，应用内自检全 true。
- 约束/代价：
  - 活动视觉为程序绘制原创道具（SVG 容器动画），表现力克制；切换间隔 240–480s，不能手动立即切换（除模拟钩子）；
  - 提醒到点判定粒度为 1 分钟窗口（宿主 1s tick），应用未运行时不会补发过期提醒（未注册系统级定时器/后台任务）；系统通知为本地即时通知，仅 `.app` 运行且有授权时可见；
  - 番茄钟专注/休息只影响角色态、HUD 与提醒，不做统计报表（日程完成记录留待后续）；
  - 性能绝对数当前环境 8.9–9.5% 略高于 ≤8% 预算（同环境基线 ~8.4–8.9%），未放宽预算，等待用户选择处置（保持现状安静环境复测 / 待机 24fps / 接受 HUD 无模糊等；见报告 §6.4）；
  - 真实显示器/真实鼠标点击/系统通知真实横幅人工目检留待后续（按测试口径只用虚拟显示器与应用内钩子/单测）。
- 修订记录：2026-12-23 初版（依据迭代 8 实测、截图、单测与性能数据）。

## 备选（未采用）

- **提醒单独存 `reminders.json`**：多一份需要迁移/权限/备份的文件，与会话配置割裂；统一并入 `config.json` schema v4 并复用 `ConfigStore` 原子写与归一化。
- **新增多个 `Timer`/`DispatchSourceTimer` 分别驱动活动、番茄钟、提醒**：常驻定时器增加唤醒与 CPU 噪声；复用既有 1s `stateTick/idleTick` 足够，且日程签名变化才推状态。
- **用系统通知默认开启/启动即请求授权**：会在用户未主动使用提醒时弹授权框打扰；改为默认关、仅首次开启时请求，拒绝不影响气泡。
- **对 SVG 内部元素做 CSS 循环动画**：实测使待机 CPU 从 ~8% 飙到 16–19%（WKWebView 每帧重绘整组 SVG）；只对 HTML 容器做 `transform/opacity` 动画。
- **番茄钟 HUD 使用 `backdrop-filter` / 常驻旋转专注环 / 进度条 transition**：初版 60s 9.81%，改静态环 + 无过渡 + 无 blur 后 9.39%；大尺寸常显 blur 与每帧动画收益为负，放弃。
- **为活动/番茄钟新建浮窗或独立 WebView**：违背「只复用现有桌面层 WKWebView DOM、不新建置顶窗、不进命中掩码」；全部在现有 `#stage-root` 内以 DOM 层实现。
- **引入第三方图标/插画/音频素材**：与素材合规约束冲突；道具全部程序绘制原创 SVG，不使用外部图片/字体/音频。
- **把番茄钟默认打开或做强制专注/系统勿扰**：打扰用户、跨出陪伴定位；默认关闭，开启后也只通过气泡 + HUD + 可选通知提醒。
