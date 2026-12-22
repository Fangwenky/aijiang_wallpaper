# M0 技术预研报告 · macOS 桌面层窗口与外壳性能实测

> 日期：2026-12-22
> 环境：macOS 27.0 (Build 26A428)，arm64，Apple M5 Pro，内建 Liquid Retina XDR 3024×1964（逻辑 1512×982，scale 2），单物理显示器
> 原型：`prototypes/m0-electron`（Electron 45.8.2 / Chromium 156.0.8078.159 / Node 24.24.0 / TS 7.1.2，Canvas2D 原创占位角色）
> 对比原型：`prototypes/m0-native-wkwebview`（原生 Swift AppKit + WKWebView，同一套舞台渲染页）
> 汇总数据：[evidence/m0-metrics-summary.json](evidence/m0-metrics-summary.json)　证据截图：[evidence/](evidence/)

---

## 1. 结论摘要

| 问题 | 结论 | 依据 |
| --- | --- | --- |
| 桌面层透明窗口能否落在「系统壁纸之上、桌面图标之下」 | **能**。Electron `type: 'desktop'` 窗口层级 = `-2147483624`，与系统壁纸窗口同级且排在其上；Finder 桌面图标窗口在 `-2147483603`（高 21 层），图标实测绘制在角色**之上**；普通应用窗口（层级 0）在角色**之上** | §3.1、[图 1–3](evidence/) |
| 透明区域鼠标穿透、角色区域可点 | **命中逻辑实测通过**：真实光标移到角色 alpha 区域 → 窗口 `ignoreMouseEvents=false`；移到透明桌面 → `true`。**OS 级合成点击未能自动化**（无辅助功能权限），点击的实际分发未直接验证 | §3.1.3 |
| 多显示器 / 不同缩放 | **通过（虚拟显示器实测）**：新增 3200×2000@1x 虚拟屏后自动为每屏建窗、bounds 精确、缩放独立；移除后自动清理重建 | §3.1.6 |
| 全屏应用 | **桌面层窗口不可见（符合预期）**：全屏应用所在 Space 中角色被 Fullscreen Backdrop 覆盖；Chromium 同时标记 `hidden=true`，rAF 停止、CPU 降到 ~0。置顶浮窗（`visibleOnFullScreen: true`）**可见于全屏应用之上** | §3.1.4、§3.2 |
| Mission Control / Spaces | Mission Control：窗口不进入窗口缩略图，桌面背景上的角色保持原位可见。Spaces：桌面层窗口属于所有 Space（`canJoinAllSpaces`），切换到全屏 Space 时被全屏应用覆盖、切回后原位恢复 | §3.1.5 |
| Stage Manager | **未实测**（见 §5）。自动化无法真正打开 Stage Manager（`defaults write com.apple.WindowManager GloballyEnabled` + 重启 Dock/WindowManager 未出现舞台条/分组窗口行为），列入待人工验证 | §5 |
| 合盖/睡眠/锁屏 | **未实测**（会锁住自动化会话且无密码可解锁；`pmset displaysleepnow` 被 caffeinate 阻止）。用测试钩子模拟 `lock-screen` 验证了暂停逻辑（帧率 0、CPU ~0.4%，恢复后回到 1fps）；真实 `lock-screen/unlock-screen/suspend/resume` 事件与唤醒后几何校正是推测 | §5 |
| 停用/退出/崩溃后是否还原本机原壁纸 | **通过**：正常退出、停用开关（SIGUSR1 等价托盘菜单）、`kill -9` 三条路径后截图与基线像素差 **0.000**、残留窗口 0、残留进程 0；系统壁纸 Store Index.plist md5 前后一致（`35af534bdf21ea2bd40ed4800ed77dc3`），未写任何壁纸文件 | §3.4 |
| 性能：Electron 是否满足硬预算（CPU ≤8%、内存 ≤300MB） | **不满足**。30fps 待机：CPU 9.60%（Activity Monitor 口径，超 19%）、内存 365MB（超 22%）；**空透明窗口下限即 305MB**，已超 300MB 预算。CPU 9.6% 中命中轮询约 1%；空闲 1fps 0.98%、遮挡/暂停 0.06%（应用指标口径） | §3.5 |
| 性能：原生 Swift + WKWebView 对比原型 | **满足**：同一渲染页 30fps：CPU 7.75%（≤8%，余量小）、内存 122MB（远低于 300MB），实测帧率 29.9fps | §3.6 |
| 外壳是否需要切换 | **已确认切换**（2026-12-22）为「原生 Swift 舞台进程 + WKWebView 渲染」（ADR-0002 Accepted）。Electron 在内存硬约束下不可达；后续渲染 spike（[wkwebview-render-spike.md](wkwebview-render-spike.md)）确认 WebGL/PixiJS 可用、透明视频改走原生 AVPlayerLayer + HEVC alpha、WebGL CPU 待 v0.1 优化 | [ADR-0002](../adr/0002-shell-electron-vs-native-wkwebview.md) |
| P3 自绘壁纸层 | 可行（桌面层不透明窗口可覆盖系统壁纸且图标仍在其上），但按已定决定**不采用为默认/回退** | §3.3 |

---

## 2. 测试环境与方法

### 2.1 环境

- 硬件/系统：Apple M5 Pro（16 GPU 核），macOS 27.0 (26A428)，arm64；唯一物理屏：内建 Liquid Retina XDR，3024×1964 物理像素 / 1512×982 逻辑点 / scale 2；测试时 Dock 常驻、菜单栏 33pt。
- 运行时：Electron 45.8.2（Chromium 156.0.8078.159，Node 24.24.0）；swiftc 6.4 / Apple Swift 6.4；clang（CommandLineTools）。
- 附件与原型的构建方式见 [prototypes/m0-electron/README.md](../../prototypes/m0-electron/README.md) 与 [prototypes/m0-native-wkwebview/README.md](../../prototypes/m0-native-wkwebview/README.md)。原型不包含任何第三方素材；角色是 `stage.js` 中用 Canvas2D 程序绘制的原创简单形象。

### 2.2 测量口径（重要）

- **CPU**：报告以「应用进程树 CPU 时间增量 / 墙钟时间」为准（`tools/sampler.py`，等价 Activity Monitor 的 %CPU，100% = 1 个核心）。Electron 的 `app.getAppMetrics().cpu.percentCPUUsage` 在 Electron 45 上数值约为外部口径的 1/15（疑似按整机核数归一），本报告同时记录 `appMetricCpu` 仅用于对照；**预算判定用外部口径**。
- **内存**：进程树 RSS 之和（`ps` 的 RSS，含共享页重复计数），与 PLAN「稳定内存 ≤ 300 MB」口径一致（Activity Monitor「内存」列的量级）。采样间隔 3–5 s。
- **帧率**：渲染进程每秒上报实际 `draw()` 次数，5 s 采样一次。
- **平滑**：每次测量跳过前 2 个采样点（启动预热）。
- **GPU / 能耗**：无法获得隔离到本应用的 GPU% 与功耗（`powermetrics` 需要 root；`top` 的 POWER 列与 %CPU 相同；测试机接电源且无法拔电）。仅记录 `ioreg IOAccelerator` 的整机 Device Utilization（受其他应用干扰，不单独归因本应用）；**电池功耗与能耗数字未实测**（§5）。
- **测量干扰**：测试过程中用户桌面有其他应用在跑（Gemini 等占用 CPU 10–77% 不等）；本报告的所有 CPU 均为应用自身进程树口径，不受其影响；GPU/系统级数据受影响仅作参考。

### 2.3 测试环境的两个操作约束

1. 测试机开启了「立即要求密码」锁屏，而自动化会话没有密码，**不能真实锁屏或让整机睡眠**（否则无人解锁）。显示保持唤醒使用 `caffeinate -d -u`。锁屏相关只验证了模拟状态，见 §5。
2. 桌面层窗口在正常层级下会被用户前台窗口遮挡，而测试期间用户前台窗口（Chrome 等）覆盖桌面。因此：视觉与层级验证在短暂隐藏前台应用后截图完成；**长时 30fps 性能基线在「置顶浮层」（layer 3）下测**——渲染页、画布尺寸、DPR、透明窗口、合成器均与桌面层相同，仅窗口层级不同（桌面层短时可见样本的 CPU 指标与浮层一致，见 §3.5）。Chrome 被测试工具隐藏后残留为可见窗口（macOS/Chrome 的隐藏全屏窗口怪癖），不参与任何判定。

---

## 3. 实测结果

### 3.1 P1 桌面层透明窗口（Electron `type: 'desktop'`）

#### 3.1.1 窗口层级

`CGWindowListCopyWindowInfo`（`tools/winlist`）实测层级（数值越大越靠前）：

| 窗口 | 所有者 | 层级 |
| --- | --- | --- |
| Menubar / Dock | Window Server / Dock | 24 / 20 |
| 普通应用窗口 | 各 App | 0 |
| **置顶浮窗（P2）** | Electron（`setAlwaysOnTop(true, 'floating')`） | **3** |
| Window Server underbelly | Window Server | -2147483602 |
| **Finder 桌面（图标层）** | 访达 | **-2147483603** |
| **舞台窗口（P1 桌面层）** | Electron | **-2147483624** |
| WindowManager Wallpaper | WindowManager | -2147483624 |
| 墙纸 Offscreen Wallpaper Window | 墙纸 | -2147483625 |
| Display Backstop | Window Server | -2147483626 |

- 结论：Electron `type: 'desktop'` 把窗口放到 `-2147483624`：**在系统壁纸窗口之上、Finder 桌面图标之下（低 21 层）、普通窗口之下**，满足「桌面动态壁纸」语义。
- 实测发现 1（坑）：**不要调用 `win.setAlwaysOnTop(false)`**。它会把 `type:'desktop'` 设好的层级重置为 0（普通窗口），窗口立刻盖住桌面图标且被其他窗口同级排序。原型最初因此落到了 layer 0，移除该调用后恢复 -2147483624（见 `src/main.ts` 注释）。
- 实测发现 2：窗口首次显示时系统曾把它内缩为 (3,2,1506,978)，在 `ready-to-show` 后调用 `setBounds(display.bounds)` 即精确对齐 (0,0,1512,982)。统计里 `actualBounds` 每次都是精确值。
- 实测发现 3：**创建桌面层窗口本身会触发 `display-metrics-changed`**（屏幕几何未变），不做去抖会无限重建窗口。原型用「显示器签名比较」忽略伪事件（`display-change-ignored`），真实增删屏仍会重建。
- 原生对照：`CGWindowLevelForKey(.desktopWindow) = -2147483623`，`CGWindowLevelForKey(.desktopIconWindow) = -2147483603`。原生实现可取 `desktopWindow` 或 `desktopWindow - 1`（对应 Electron 的 -2147483624），仍位于壁纸与图标之间。
- 证据：[01-desktop-layer-icon-over-character.jpg](evidence/01-desktop-layer-icon-over-character.jpg)（桌面右上角放测试文件夹并把角色移到其下方，图标与名称绘制在角色之上）、[02-icon-above-character-crop.jpg](evidence/02-icon-above-character-crop.jpg)（放大）、[03-normal-window-above-desktop-layer.jpg](evidence/03-normal-window-above-desktop-layer.jpg)（Finder 窗口 820,120,920×436 盖住角色，只有头顶露出 → 普通窗口在角色之上）。

#### 3.1.2 透明与混合

- 窗口 `transparent: true`、`frame: false`、`hasShadow: false`、`backgroundColor: '#00000000'`、`roundedCorners: false`。透明区域完全透出系统壁纸（截图中壁纸即为本机默认动态壁纸），角色边缘抗锯齿正常。
- 优化：把整屏 canvas 改为**只覆盖角色包围盒的小 canvas**（1512×982 屏上约 480×611 CSS 点），透明区域不再有 canvas 像素参与合成。功能正常（截图与命中测试均正常）。

#### 3.1.3 鼠标穿透与命中

- 窗口默认 `setIgnoreMouseEvents(true, { forward: true })`；渲染进程每 50 ms（空闲 1fps 时 250 ms）读光标位置，对**离屏命中画布**做 RGB(A) 读取：角色轮廓 alpha > 24 视为命中。
- 实测（真实光标用 `CGWarpMouseCursorPosition` 移动到指定点）：
  - 光标 (1330,200) / (1330,230)（角色头部区域）→ `mouse-mode {ignore:false, hit:true}`；
  - 光标 (300,400)（透明桌面）→ `{ignore:true, hit:false}`；
  - 光标 (1200,60)（角色包围盒内但透明）→ `{ignore:true, hit:false}`。
- 即：透明区域不拦截鼠标，角色 alpha 区域切换为可接收鼠标。**点击事件的 OS 级分发未能自动化验证**：`CGPreflightPostEventAccess() = false`（未授予辅助功能权限），`CGEventPost` 被系统丢弃，渲染进程未收到合成点击；点击路径仅验证到「`ignoreMouseEvents` 状态正确切换 + 渲染层 `mousedown` 处理器已挂载」。**列为待人工验证项**（点击角色应有弹跳与扩散圈反馈）。
- 性能开销：命中轮询（20 Hz IPC + getImageData）在 30fps 下约占 1% CPU（9.60% → 关闭轮询 8.55%）。

#### 3.1.4 全屏应用

- 启动一个普通 Electron 全屏应用（`tools/fullscreen-app.js`，`setFullScreen(true)` 进入 macOS 原生全屏 Space）。实测：
  - 切换到全屏 Space 后，全屏应用窗口与 `WindowManager Fullscreen Backdrop`（-2147483622）覆盖舞台窗口（-2147483624），**角色不可见**（[图 5](evidence/05-fullscreen-desktop-layer-hidden.jpg)，画面只有全屏测试应用）；CGWindowList 中舞台窗口仍存在且 bounds 不变。
  - 渲染进程收到 `visibilitychange hidden=true`；Chromium 自动停止 rAF：占用样本中 `fps=0`、应用指标 CPU 0.01–0.08%（修正后统计为 0.06%）。
  - 关闭全屏应用/切回桌面 Space 后角色恢复原位（证据 [5] 为全屏覆盖时、[1] 为切回桌面后），无需重建窗口。
- 结论：桌面层窗口不覆盖全屏应用，符合「壁纸本来就不在全屏之上」的预期；且全屏遮挡可被自动检测并暂停渲染。

#### 3.1.5 Mission Control 与 Spaces

- **Mission Control**：`open -a "Mission Control"` 后截图（[04-mission-control.jpg](evidence/04-mission-control.jpg)）：屏幕顶部出现 Spaces 条与窗口缩略图，角色仍以完整尺寸显示在桌面背景上（不缩成窗口缩略图、不消失、位置不变）。层级表里 `ExposeShieldWindow`(19)、`Notification Center`(21) 在舞台窗口之上，属正常遮挡。
- **Spaces**：`setVisibleOnAllWorkspaces(true, { visibleOnFullScreen: false, skipTransformProcessType: true })`。
  - 用 SkyLight 私有 API（`tools/spaces`，等价用户 Cmd+→ 切换 Space）切换到用户已有的全屏 Space 再切回：舞台窗口在 CGWindowList（`--all`）中仍隶属桌面层且 bounds 不变；在全屏 Space 中不可见（被全屏内容/Backdrop 覆盖）；渲染进程 hidden=true；切回桌面 Space 后窗口与角色仍在。
  - 局限：测试机只有 1 个普通桌面 Space（另一个是用户的全屏 Space），常规桌面之间的切换未覆盖。且测试工具的私有 Space 切换导致用户 Chrome 退出全屏（测试工具副作用，非本应用行为）。
- **显示桌面**：无法在无辅助功能权限下合成 F11/手势，**未实测**。从层级看舞台窗口在 Finder 桌面之下，系统「显示桌面」移动的是普通应用窗口，预计不受影响（推测）。

#### 3.1.6 多显示器与不同缩放

- 用 `CGVirtualDisplay` 私有 API 创建虚拟显示器（`tools/vdisplay`）：3200×2000 逻辑点 @1x，CG 坐标 (1512,0)，与主屏（1512×982@2x）缩放不同。
- 实测：
  - `display-added` → 重建：为 id=22 创建窗口，`window-shown actualBounds {x:1512,y:0,w:3200,h:2000}` 与 Electron `screen` 报告的 bounds 完全一致；同时主屏窗口也重建；两窗口层级均为 -2147483624。
  - 虚拟屏截图（[09-multidisplay-virtual-display.jpg](evidence/09-multidisplay-virtual-display.jpg)，`screencapture -D 2`）：角色按 3200×2000 屏正确布局（基准高度按 `min(w,h)/900` 缩放并封顶 1.15，dpr=1 时清晰），壁纸与角色绘制正常。
  - `display-removed`（结束虚拟屏进程）→ 重建为仅主屏窗口；无残留错误窗口。
  - 坐标系：Electron 的 display.bounds 使用「主屏左上为原点、y 向下」的屏幕坐标；NSScreen(CGDisplay) 为左下原点，二者在实测中一致换算（虚拟屏 NSScreen y=-1018 → Electron y=0）。
- 局限：未用物理外接屏验证热插拔/合盖双屏/主屏切换；虚拟屏只能证明 API 路径、坐标与缩放逻辑。

#### 3.1.7 锁屏 / 睡眠唤醒

- **未实测**（见 §2.3、§5）。已验证的相关逻辑：
  - 空闲检测：`powerMonitor.getSystemIdleTime()` 正常，空闲 → 1fps（§3.5）；
  - 模拟锁屏钩子（SIGUSR2 等价 `lock-screen/unlock-screen`）：目标帧率 0 → fps 0、CPU 0.38%（外部口径）、恢复后回到 1fps；
  - 遮挡（全屏应用）自动 hidden 暂停已实测（§3.1.4）；
  - `resume` 处理器实现了屏幕几何核对（不一致则 `setBounds`）与重建；`display-metrics-changed` 实现在真机缩放变化时会触发重建（§3.1.6 的增删屏路径已实测）。

### 3.2 置顶透明浮窗（P2 对照原型）

- 配置：`type: 'panel'`、`alwaysOnTop(true, 'floating')`、`setVisibleOnAllWorkspaces(true, { visibleOnFullScreen: true, skipTransformProcessType: true })`、`focusable: false`、accessory 激活策略。
- 实测：
  - 窗口层级 = **3**（floating），位于普通窗口（0）之上：Finder 窗口移到角色位置时角色绘制在 Finder 窗口之上（[06-floating-above-normal-window.jpg](evidence/06-floating-above-normal-window.jpg)）。
  - 激活策略 accessory：`System Events` 的前台应用列表不含本应用（不在 Dock / Cmd+Tab 出现）。
  - 全屏应用之上可见：启动全屏测试应用后，浮窗仍在最前（层级 3 > 全屏窗口 0 > Backdrop -2147483622），角色显示在全屏应用画面之上（[07-floating-above-fullscreen.jpg](evidence/07-floating-above-fullscreen.jpg)）；渲染进程 `hidden=false`。
  - 结论：P2 适合 v0.2「浮窗陪伴模式」；全屏可见需要 `visibleOnFullScreen` + accessory（与规划一致）。

### 3.3 自绘壁纸层（P3 可行性）

- 配置：`type: 'desktop'`、不透明（`transparent: false`）、整屏 canvas 自绘渐变夜空与地面。
- 实测：自绘背景完全覆盖系统壁纸（[08-wallpaper-mode-p3.jpg](evidence/08-wallpaper-mode-p3.jpg)），图标与 Dock 仍在其上；系统壁纸 Store Index.plist 的 md5 未变（未修改系统壁纸设置或文件）。
- 结论：技术上可行；但按 2026-12-22 决定**不采用为默认或回退方案**（违反「不启动即本机原壁纸」底线）。

### 3.4 原壁纸恢复验证（停用 / 退出 / 崩溃）

方法：桌面干净、无本应用时截基线（`restore-baseline.png`，4 s 后复拍确认该区域像素完全静止：meanAbsDiff 0.000）。对比区域为截图坐标 (x=1920,y=220,w=600,h=1500)（默认布局下角色所在区域，避开菜单栏与通知横幅）。壁纸状态以 `~/Library/Application Support/com.apple.wallpaper/Store/Index.plist` 的 md5 与文件 mtime 核对。

| 步骤 | 操作 | meanAbsDiff | changedFrac | 残留窗口 | 残留进程 |
| --- | --- | --- | --- | --- | --- |
| 0 | 基线 vs 4 s 后基线 | 0.000 | 0.0000 | 0 | 0 |
| 1 | 启动桌面层角色（可见） | 38.781 | 0.4643 | 2（窗口条目） | 4 |
| 2 | **正常退出**（SIGTERM → `app.quit()` → before-quit 销毁窗口） | **0.000** | **0.0000** | **0** | **0** |
| 3 | **停用开关**（SIGUSR1 等价托盘菜单勾选；销毁舞台窗口、进程驻留） | **0.000** | **0.0000** | **0** | 1（托盘进程，无窗口） |
| 4 | 重新启用 | 38.452 | 0.4632 | 2 | 4 |
| 5 | **崩溃 `kill -9` 主进程** | **0.000** | **0.0000** | **0** | **0** |

- 证据：[10-desktop-baseline-clean.jpg](evidence/10-desktop-baseline-clean.jpg) → [11-desktop-with-character.jpg](evidence/11-desktop-with-character.jpg) → [12-after-disable-restored.jpg](evidence/12-after-disable-restored.jpg) / [13-after-kill9-restored.jpg](evidence/13-after-kill9-restored.jpg)（与基线逐像素一致）。
- 壁纸设置/文件：`Index.plist` md5 在全部测试前后均为 `35af534bdf21ea2bd40ed4800ed77dc3`，mtime 仍为 2026-11-15 11:43；Store 目录只有该文件。原型代码不调用任何壁纸设置 API、不写壁纸文件（也无文件写权限需求）。
- 说明：停用开关在原型中提供托盘菜单项与全局快捷键 `Cmd+Alt+P`（注册成功）；自动化因无法点击托盘/合成按键，用等价的 SIGUSR1 钩子触发同一 `setDisabled()` 路径。**原生窗口阶段（非 Electron）需单独复验 kill -9 后无残留**——由 OS 回收进程窗口的原理相同，但按「实测/推测」纪律列为待验证。
- `kill -9` 后 Electron Helper 子进程随主进程一并退出（实测残留 0）。

### 3.5 性能基线（Electron 45，同一舞台页）

以下均在**置顶浮层可见、1512×982@2x、单角色 Canvas2D 占位、target 30fps、光标静止**条件下采集（§2.3）。原始数据见 [evidence/m0-metrics-summary.json](evidence/m0-metrics-summary.json)。

| 场景 | 时长 | fps（实测） | CPU 外部口径（均值 / 峰） | 内存 RSS（均值 [min–max]） | 结论 |
| --- | --- | --- | --- | --- | --- |
| 30fps 待机基线 | 120 s | 28.3（27–29） | **9.60%** / 10.49% | **364.9 MB** [357.2–369.7] | CPU 超 8%，内存超 300MB |
| 30fps，关闭命中轮询（`--ignore-hit`） | 60 s | 28.2（27–29） | 8.55% / 8.91% | 348–351 MB | 命中轮询 ≈1% CPU；仍超 8% |
| 模拟电池供电（target 15fps） | 40 s | 14.6（14–15） | 7.59% / 7.88% | 354.7 MB | 降帧生效（CPU −21%） |
| 空闲 1fps（idleSec=12，空闲已优化为定时器驱动） | 57 s | 1（采样点 1,1,1,1,1,1,0,1…） | 0.98%（优化前 3.55%） | 346.4 MB | 降帧生效 |
| 模拟锁屏（target 0fps） | 18 s | 0 | 0.38%（≤0.01s/3s 量化） | ~350 MB | 暂停生效 |
| 全屏遮挡（桌面层 hidden=true） | 20 s | 0 | 0.06%（应用指标） | 336.6 MB | Chromium 自动停 rAF |
| **空透明窗口下限**（无渲染内容） | 15 s | — | 0%（无动画） | **305.3 MB**（Browser 135.3 + GPU 60.6 + Utility 40.8 + Renderer 68.6） | **已超 300MB** |

30fps 基线进程分解（均值）：Browser 0.66% / 134.9 MB；**GPU Helper 5.24% / 68.2 MB**；Utility 0% / 40.6 MB；**Renderer 4.59% / 105.3 MB**。

要点：

1. **CPU**：Electron 30fps 外部口径 ~9.6%，其中渲染进程 4.6%、GPU 进程 5.2%。占位渲染是 Canvas2D 软光栅（每帧重绘 ~10 个矢量形状 + 透明窗口合成）。没有命中轮询时 8.55%，仍略超 8%。空闲/锁屏/遮挡状态均能显著降载（0.98% / 0.38% / 0.06%）。
2. **内存**：365 MB，且 342–408 MB 之间波动；**空透明窗口即 305 MB**，说明 Chromium 多进程固定开销本身就在预算之外，靠削减渲染内容无法达标。
3. 桌面层短时可见样本（`stats-desktop-small.jsonl`，30 s，0.65% 应用指标、fps 30、内存 393 MB）与浮层口径一致；长测因用户窗口遮挡在浮层完成。
4. 空闲优化前后对比：1fps 原先仍用 rAF 每帧空转（60 次/秒回调），CPU 3.55%；改为 2 fps 以下使用 `setTimeout` 后 0.98%。这是将来实现必须保留的优化。

### 3.6 对比原型：原生 Swift 舞台进程 + WKWebView

- 实现：`NSWindow`（borderless / 透明 / 非激活 / `canJoinAllSpaces + stationary` / `level = desktopWindow(+1)`，可切换 `floating` 做同条件对比）+ 全窗口 `WKWebView`（关闭 drawsBackground）+ 同一套 `stage.html/stage.js`，用注入的 `window.m0` 桥接 shim 提供与原 preload 相同的接口（关闭命中测试）。
- 同条件测量（主屏 1512×982@2x、浮层 layer 3、target 30fps、90 s）：
  - fps：**29.9**（稳定段 29–31；首帧与个别秒级 tick 为 0，系消息时序）；
  - CPU（外部口径）：**7.75%**（max 8.2%）= m0-native 1.96% + WebKit.GPU 3.27% + WebKit.WebContent 2.29% + WebKit.Networking 0%；
  - 内存 RSS：**122.3 MB** [120.9–124.2]（m0-native 60.0 + WebKit.GPU 22.7 + WebContent 26.9 + Networking 12.4）。
- 结论：同渲染页下 WKWebView 方案内存 −67%（122 vs 365 MB）、CPU −19%（7.75 vs 9.60%），两项均满足硬预算（CPU 余量仅 0.25 个百分点）。**注意**：原型未实现命中测试/停用/托盘/快捷键；WKWebView 的 WebGL/WebGPU/透明视频/Live2D 兼容性未测（§5）。
- 截图：[14-native-wkwebview-floating.jpg](evidence/14-native-wkwebview-floating.jpg)。
- Tauri 2 未单独建原型：本机有 Rust 工具链（cargo/rustc），但 Tauri 同样使用 WKWebView，内存应与原生原型同量级（宿主换成 Rust/Tauri 进程，窗口层仍需原生/插件代码）；在已验证原生路径的前提下未重复投入。**Tauri 2 的实际数字是推测，不是实测**。

### 3.7 安全验收项（PLAN 7.4.1）在原型中的状态

| # | 验收项 | 原型状态 | 证据 |
| --- | --- | --- | --- |
| S1 | contextIsolation + sandbox + 禁用 nodeIntegration；无远程内容；CSP 限制本地 | ✅ Electron 设置 `contextIsolation:true, sandbox:true, nodeIntegration:false`；渲染页 CSP `default-src 'self'; connect-src 'none'`；渲染进程探针：`typeof require=undefined, typeof process=undefined, typeof module=undefined` | `src/main.ts`、`src/stage/stage.html`、`security.log` |
| S2 | 只通过 preload contextBridge 暴露最小 typed API | ✅ 仅 7 个方法（getConfig/cursor/setHit/reportFps/reportClick/log/onState），无文件/命令/任意 IPC | `src/preload.ts` |
| S3 | 只走本机 Unix Socket(0600) 与用户目录状态文件，不开放网络端口 | ✅ 原型无网络代码；运行中 `lsof -a -p <主进程及子进程> -i` 无任何 TCP/UDP socket；`~/.aijiang` 未创建（连接器尚未实现） | 终端实测 |
| S4 | API Key 只存 Keychain | n/a（原型无 Key/LLM） | — |
| S5 | 默认无遥测、无网络请求、最小采集 | ✅ 无网络请求代码；CSP `connect-src 'none'`；原型不采集任何字段 | `stage.html` |
| S6 | 依赖锁定 + 审计 | ✅ `package-lock.json` 已提交；`npm audit --omit=dev` = 0 vulnerabilities | `prototypes/m0-electron/package-lock.json` |
| S7 | 更新需签名校验 | n/a（MVP 无更新器）；ADR 已记录约束 | PLAN 7.4.1 |
| S8 | 最小系统权限 | ✅ 仅创建自身窗口 + `globalShortcut` + `powerMonitor`；未请求屏幕录制/辅助功能/自动化；无 entitlements | 运行无 TCC 弹窗 |
| S9 | 停用/退出/崩溃后无残留、不改系统壁纸 | ✅ 见 §3.4 | 证据 [10–13] |

---

## 4. 性能预算逐项结论

| 预算项（PLAN 2.2） | 预算 | Electron 45 实测 | 判定 | 原生 Swift+WKWebView 实测 | 判定 |
| --- | --- | --- | --- | --- | --- |
| 待机 CPU 平均（30fps，单屏单角色） | ≤ 8%（目标 ≤5%） | **9.60%**（关轮询 8.55%） | ❌ | **7.75%** | ✅（余量小） |
| 稳定内存（全部进程 RSS 之和） | ≤ 300 MB | **365 MB**；空窗口下限 305 MB | ❌ | **122 MB** | ✅ |
| GPU 占用可控 | 目标 ≤ 15% | 未隔离测量（整机 Device Util 参考值 20–50%，受其他应用影响） | 未验证 | 未隔离测量 | 未验证 |
| 遮挡/锁屏/空闲回落到 ≈0% | 相对待机 ≥90% 降幅 | 空闲 0.98%（−90%）、锁屏 0.38%、遮挡 0.06% | ✅（锁屏为模拟） | 未实现状态机 | 未验证 |
| 电池供电降帧 | 15fps | 已实现，`--simulate-battery` 下降至 14.6fps / 7.59% | ✅（逻辑） | 未实现 | — |
| 唤醒后无泄漏/错位 | — | 未实测（§5） | 未验证 | 未实测 | 未验证 |

**总结**：Electron 45 在当前占位渲染下 CPU 超 19%、内存超 22%，且内存失败是结构性的（空窗口即 305 MB），按 PLAN「不达标不得进入下一阶段」的原则触发外壳切换评估；原生 + WKWebView 对比原型两项均达标。

---

## 5. 哪些是实测、哪些仍是推测 / 未验证

**已实测（本机 macOS 27 arm64，有数据或截图为证）**

- 桌面层窗口层级（-2147483624，壁纸之上、图标之下、普通窗口之下）、图标遮挡关系、普通窗口遮挡关系。
- 透明区域穿透 / 角色 alpha 区命中切换（真实光标位置驱动）；命中轮询约 1% CPU。
- 全屏应用 Space 中桌面层窗口不可见且渲染自动 hidden 停止；置顶浮窗在全屏之上可见；accessory 激活策略不在前台应用列表。
- Mission Control 中桌面角色保持显示；切换 Space（全屏 Space 往返）窗口仍属所有 Space。
- 虚拟第二显示器（3200×2000@1x）热添加/移除的窗口创建、bounds、缩放与清理。
- 停用 / 正常退出 / `kill -9` 后截图与基线像素差 0、无残留窗口与进程；系统壁纸 Store 文件 md5 与 mtime 未变。
- 性能：30fps/15fps/空闲 1fps/模拟锁屏/遮挡的 CPU、内存、帧率；空窗口内存下限；原生 WKWebView 同条件对比。
- 安全探针：渲染进程无 Node 全局对象、bridge 存在、无监听端口、依赖审计 0 漏洞。

**未实测 / 推测（不得当作结论使用）**

- **真实锁屏 / 合盖 / 整机睡眠唤醒**：受「立即锁屏 + 无密码」限制无法自动测试；`lock-screen/unlock-screen/suspend/resume` 事件接线、唤醒后窗口恢复与无泄漏、锁屏期间实际功耗均为推测。需人工实测。
- **Stage Manager**：自动化未能真正打开（仅写入首选项未观察到舞台行为），窗口在 Stage Manager 下的可见性/是否被分组带走为推测。需人工在系统设置开启后验证。
- **显示桌面（F11/手势）**：未触发；预计桌面层窗口不受影响。
- **多显示器**：仅虚拟显示器，非物理外接屏；镜像模式、主屏变更、合盖外接、外接屏不同刷新率/缩放 UI 组合未测。
- **GPU 隔离占用与电池功耗/续航**：无 root、无法拔电；只有整机 `ioreg` Device Utilization 噪声值。PLAN 的「GPU ≤ 15%」与「耗电」需在后续用 `powermetrics`/Instruments 实测。
- **OS 级鼠标点击分发**：无辅助功能权限，仅验证 `ignoreMouseEvents` 状态切换与渲染层 handler 存在。
- **托盘菜单实际点击 / 全局快捷键实际按键**：注册成功、代码路径由 SIGUSR1 等价触发验证；真实 UI 交互未点。
- **WKWebView 渲染兼容性（后续 spike 已覆盖一部分，2026-12-22）**：WebGL2 + PixiJS 可用、HEVC with alpha 由原生 AVPlayerLayer 透明播放、WKWebView 页内 `<video>` 需用户手势且不支持 VP9 alpha WebM（详见 `docs/research/wkwebview-render-spike.md`）。仍未验证：WebGPU 渲染、真实 PixiJS 角色运行时性能、音频实际出声、Live2D/Spine 运行时、10 分钟长测；原生原型的命中测试、停用、托盘未实现。
- **Tauri 2 性能数字**：未建原型，属于推测（与 WKWebView 同引擎，预计与原生同量级）。
- **macOS 系统行为契约**：依赖 `kCGDesktopWindowLevel` 邻域层级与非公开窗口行为（Spaces/Mission Control/全屏），系统升级可能改变。

---

## 6. 风险与后续

1. **外壳切换风险（已确认切换并完成 spike）**：原生 + WKWebView 满足内存预算，但 WebGL 呈现链路 CPU 偏高（spike 约 11–13%，裸最小页 11.19%）且页内 `<video>` 不能自动播放、VP9 alpha 不支持；应对：透明视频改原生 AVPlayerLayer + HEVC alpha，WebGL CPU 作为 v0.1 首要优化项复测。若优化后仍无法满足 ≤8%，回退 Electron 需用户决定是否放宽内存预算（建议 ≥450 MB）或接受 CPU 约 9.6%。详见 `docs/research/wkwebview-render-spike.md`。
2. **CPU 预算余量**：两种外壳在 Canvas2D 占位下都接近 8%；正式渲染器应使用 WebGL（PixiJS）+ 静态零重绘 + 遮挡/锁屏/空闲彻底停 rAF（原型已验证空闲 1fps 用定时器可降至 0.98%）。
3. **锁屏/睡眠/Stage Manager** 需人工按 §5 清单补测并记入 v0.1 验收。
4. **显示变化去抖**与 **`setAlwaysOnTop(false)` 重置层级** 两个平台坑必须写进平台适配层实现与测试。
5. 空闲时仍约 1% CPU（外部口径）；正式实现可考虑空闲 0fps（仅保留每日一次缓慢眨眼）进一步降低。
6. 窗口显示后的 3 px 内缩、桌面层窗口在 CG 坐标与 Electron 坐标的换算需在实现里固定校正。

---

## 7. 复现

```bash
# 1) 安装依赖（中国大陆可用镜像下载 Electron 二进制）
cd prototypes/m0-electron
ELECTRON_MIRROR="https://npmmirror.com/mirrors/electron/" npm install
[ -f node_modules/electron/path.txt ] || node node_modules/electron/install.js
npm run build

# 2) 编译测试辅助工具（Swift/ObjC：窗口层级、像素对比、光标、Space、虚拟屏、应用隐藏）
./scripts/build-tools.sh

# 3) 运行（三种窗口模式）
./node_modules/electron/dist/Electron.app/Contents/MacOS/Electron . --mode=desktop  --stats=artifacts/desktop.jsonl --idle-sec=600
./node_modules/electron/dist/Electron.app/Contents/MacOS/Electron . --mode=floating --stats=artifacts/floating.jsonl --idle-sec=600
./node_modules/electron/dist/Electron.app/Contents/MacOS/Electron . --mode=wallpaper --stats=artifacts/wallpaper.jsonl

# 4) 采样：外部 CPU/RSS（进程树 cputime 差分）
python3 tools/sampler.py --root <electron 主进程 pid> --out artifacts/ext.jsonl --interval 3 --duration 120

# 5) 原生对比原型
cd ../m0-native-wkwebview
swiftc -O StageApp.swift -o m0-native -framework Cocoa -framework WebKit
./m0-native --level floating --frame 0,0,1512,982 --stage ../m0-electron/src/stage --stats ../m0-electron/artifacts/native.jsonl
```

测试钩子：`SIGUSR1` = 托盘「停用/启用」；`SIGUSR2` = 模拟 lock-screen/unlock-screen；`--simulate-battery` = 模拟电池供电降帧；`--layout=topright` = 把角色移到右上角图标区域；`--ignore-hit` = 关闭命中轮询。

---

## 8. 证据索引（docs/research/evidence/）

| 文件 | 内容 |
| --- | --- |
| 01 / 02 | 桌面层角色 + 桌面图标在角色之上（全屏 / 放大裁切） |
| 03 | Finder 窗口覆盖在桌面层角色之上 |
| 04 | Mission Control 中角色保持显示 |
| 05 | 全屏应用覆盖桌面层（角色不可见） |
| 06 / 07 | 置顶浮窗在普通窗口之上 / 在全屏应用之上 |
| 08 | P3 自绘壁纸层可行性 |
| 09 | 虚拟第二显示器上的角色（3200×2000@1x） |
| 10–13 | 基线 / 有角色 / 停用后 / kill -9 后（后两者与基线逐像素一致） |
| 14 | 原生 WKWebView 对比原型 |
| m0-metrics-summary.json | 所有性能与恢复测试的聚合数字（由 artifacts 统计生成） |
