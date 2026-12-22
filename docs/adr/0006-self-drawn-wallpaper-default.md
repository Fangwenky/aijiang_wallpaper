# ADR-0006：默认壁纸形态改为自绘壁纸层（动态壁纸本身）

- 状态：**Accepted**（2026-12-22，由用户反馈驱动；**取代 [ADR-0001](0001-macos-window-strategy.md) 决策 1「默认桌面层透明窗口」与决策 3「不采用自绘壁纸层为默认」**；ADR-0001 的窗口层级、原壁纸保障、生命周期约束继续有效）
- 相关：[ADR-0001](0001-macos-window-strategy.md)、[ADR-0002](0002-shell-electron-vs-native-wkwebview.md)、[ADR-0003](0003-renderer-backend-and-render-path.md)、[ADR-0004](0004-bubble-affection-video.md)、[ADR-0005](0005-agent-connector-settings.md)、[v0.1 迭代 4 报告](../research/v0.1-iter4-self-drawn-wallpaper.md)、[PLAN](../PLAN.md) §2.2 / §3 / §8、[README](../../README.md)

## 背景

v0.1 MVP（迭代 1–3）按 ADR-0001 的默认决策实现了「桌面层透明窗口」：窗口只画一个透明背景的角色，系统壁纸照常透出。2026-12-22 用户明确否定该形态：

> 我要的是动态壁纸你懂吗，你做的这个不是动态壁纸，什么叫壁纸你告诉我？你这不就是在现在的电脑桌面上铺了一层东西吗，我要的是壁纸动态壁纸

用户要的是**整张壁纸本身是动态画面**（整个背景在动，角色是其中一部分），而不是透出系统原壁纸再叠一个角色。该反馈改变的是「默认壁纸形态」这一产品决策，因此需要新 ADR 记录，并回写 ADR-0001 的默认决策标注被取代。

## 决策

### 1. 默认形态：铺满每块屏幕的不透明自绘壁纸层

- 每个 `NSScreen` 一个无边框整屏 `NSWindow`，`isOpaque = true`、`backgroundColor = 主题底色`、无阴影、不抢焦点（`canBecomeKey/Main = false`）、`isMovable = false`。
- 窗口层级沿用已验证的桌面层思路：`CGWindowLevelForKey(.desktopWindow) + 1 = -2147483622`，位于系统壁纸（-2147483624/-2147483625）之上、Finder 桌面图标（-2147483603）之下、普通应用窗口（0）之下；`collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]`；激活策略 accessory（无 Dock 图标）。
- 本机实测（虚拟显示器 3200×2000@1x，见报告 §4）：应用窗口 layer `-2147483622`（与 `wallpaper-selftest` 及 `winlist` 一致），Finder 桌面窗口 `-2147483603`，系统壁纸/WindowManager `-2147483624`；普通窗口（level 0）盖住壁纸；Finder 桌面图标窗口位于壁纸之上。

### 2. 窗口内合成：原生 Core Animation 动态主题背景 + 现有 WKWebView 渲染层

- **背景层**：`WallpaperBackgroundView`（`WallpaperTheme.swift` / `WallpaperBackgroundView.swift`），用原生 Core Animation 在应用窗口内绘制整屏动画背景，位于 `WKWebView` 之下。动画运行在系统渲染服务端，应用进程只做一次性图层/动画提交，不逐帧参与绘制。
  - 两套**原创程序绘制主题**（不引入任何第三方素材）：
    - `aurora-night`（极光星夜）：流动极光光带、双层星群闪烁与缓慢漂移、流星、月晕、远山剪影与灯火、夜空色温缓慢漂移；
    - `sakura-dawn`（樱色晨曦）：晨霞渐变、太阳光晕脉冲、缓慢流动的云海、旋转晨光、远山/湖面波光、摇曳飘落的自转花瓣。
  - 主题由 `WallpaperTheme.all` 注册，设置窗口/菜单栏/CLI 可切换，主题 id 写入 `config.json`（schema v3 的 `wallpaperTheme`）。
- **前景层**：现有 `WKWebView` 保持透明（`drawsBackground = false`），继续承载角色包（分层 PNG / CSS 合成后端、可选 HEVC alpha 原生 `AVPlayerLayer` 透明视频）、气泡、点击爱心、Agent 状态动作。CSP、`window.m0` 桥接白名单、本地 scheme、导航拦截均不变。
- **整窗不透明**：窗口底色填充主题底色；不再依赖透出系统壁纸像素，也不再需要透明窗口的大面积合成。
- **内部对照开关**：旧的透明叠加形态保留为 `--wallpaper-mode overlay`（仅内部对照/回归，启动写 warning，不出现在设置窗口，不作为默认）；`--level floating` 仍仅作显式测量/对照，不用于日常使用。

### 3. 可见性/功耗状态 → 背景与角色联动

| 状态 | 角色渲染（既有） | 背景动画（本轮新增） |
| --- | --- | --- |
| 待机 standby（30fps） | 30 fps | 正常运行（root layer speed = 1） |
| 电池供电 battery（15fps） | 15 fps | **冻结为静态帧**（只保留角色局部运动） |
| 空闲 idle / 锁屏 locked / 遮挡 occluded / 暂停 paused | 0 fps | **冻结为静态帧**（保留当前画面，不黑屏） |
| 停用 disabled / 退出 / 崩溃 | 销毁窗口 | 销毁窗口，桌面回到系统原壁纸 |

- 冻结通过 `rootLayer.speed = 0` + `timeOffset` 计算实现（保持时间连续，恢复后不跳帧）；`applyWallpaperPlayback(reason:targetFps:)` 在每次状态下发时调用。点击/光标进入角色区域的短暂 boost（回到 standby）会同时恢复背景动画。
- 应用内自检 `--wallpaper-selftest` 验证冻结/恢复速度切换（0 ↔ 1）；截图两帧对比验证：待机背景变化、锁屏/空闲冻结后整屏两帧逐像素一致、电池模式背景冻结而角色区域继续变化、恢复后背景继续变化（见报告 §5）。

### 4. 原壁纸保障（不变，继续作为硬约束）

- 应用**不调用任何系统壁纸设置 API、不修改 `com.apple.wallpaper` 偏好、不写入/替换任何壁纸文件或 Store**。
- 应用未启动、被停用（销毁舞台窗口）、正常退出或 `kill -9` 后，壁纸窗口从 WindowServer 消失，桌面立即回到本机原壁纸。
- 实测（虚拟显示器，报告 §6）：停用、SIGTERM 正常退出、`kill -9` 后整屏（除菜单栏）截图与基线 `meanAbsDiff = 0.000 / changedFrac = 0`；系统壁纸 Store `Index.plist` md5 与会话前一致（`35af534bdf21ea2bd40ed4800ed77dc3`，mtime 仍为 2026-11-15 11:43）。

### 5. 桌面可用性与鼠标

- 壁纸窗口默认 `ignoresMouseEvents = true`（整窗鼠标穿透）；窗口位于 Finder 桌面图标窗口之下，空白桌面区域的右键、框选、拖动/点击图标由位于其上的 Finder 桌面窗口照常处理，普通应用窗口（level 0）盖住壁纸，不抢焦点。
- 仅当光标进入角色 alpha 掩码区域（`HitMaskBuilder` / `HitMask`）时切换 `ignoresMouseEvents = false`；静止光标不轮询、状态 0fps 时强制穿透。命中逻辑复用 v0.1 实现，本轮 `wallpaper-selftest` 验证：角色中心命中、桌面空白角落不命中、角色包围盒透明角落不命中、启动默认穿透。
- 说明：按用户测试约束（不移动真实鼠标/不注入系统级键鼠事件），角色区域的 OS 级点击与桌面图标点击未用合成输入自动化验证；已用窗口层级（Finder 图标窗口在壁纸之上）+ 应用内命中自检 + 应用内点击钩子（`--simclick`）验证对应逻辑，真实鼠标交互留待人工/受控实测。

### 6. 设置窗口与配置

- `config.json` 升级到 schema v3：新增可选 `wallpaperTheme`（白名单校验，非法值清除）；v2 → v3 自动迁移回写，保留原有字段（单测覆盖）。
- 设置窗口（原生 AppKit level 0 普通窗口）新增「壁纸主题与预览」分区：壁纸形态说明 + 主题下拉选择（选择即热切换全部舞台背景，不重建窗口/WebView，不中断角色/连接器状态）+ 实时预览（同一 `WallpaperBackgroundView` 缩略 + 当前角色包分层 PNG 合成）。保留全部既有设置项（角色、渲染后端、帧率、气泡、台词包、好感度、Agent 连接器、隐私、关于）。
- 菜单栏新增「壁纸主题」子菜单（与设置同步）；`--wallpaper-theme <id>` CLI 覆盖；`--wallpaper-mode overlay` 仅内部对照。
- 自检 `--settings-selftest` 扩展 `settings-selftest-wallpaper`：主题数量、切换后舞台窗口不透明/背景主题一致、持久化、预览主题与角色图层、切回恢复。

### 7. 性能实测与口径

- 沿用既有口径：外部 `ps` cputime 差分 / 墙钟（100% = 1 核），统计 `AijiangStage` 进程树 + 本次新产生的 WebKit XPC（GPU/WebContent/Networking）+ `VTDecoderXPCService`；RSS 为进程之和；虚拟显示器 3200×2000@1x、默认桌面层（不置顶、不主屏弹窗）、预热 5 s、AC 电源（电池场景用 `--simulate-battery`）。
- 实测（详见报告 §5 与 `docs/research/evidence/v01-iter4-summary.json`）：待机 60 s **CPU 均值 6.78% / RSS 峰值 120.4 MB**、10 分钟长测 **CPU 均值 6.63%（单点峰 8.51%）/ RSS 峰值 113.9 MB / fps 30.0**；空闲 0.61%、遮挡 0.30%、模拟锁屏 0.42%、停用 0.16%、电池策略 6.19%（15 fps，背景冻结）；均满足 CPU 均值 ≤ 8%、内存 ≤ 300 MB 硬预算，**未放宽预算**。
- 诚实披露：背景动画由系统 WindowServer/渲染服务端完成，不计入上述应用进程树口径；在本机虚拟显示器上采样 WindowServer 额外 CPU 约 +16–28 个百分点（随模式/是否动画而变化，且虚拟显示器合成路径与真实 GPU 扫描输出不同）。应用进程自身预算按既有口径达标；合成器侧开销与真实电池整机功耗列为后续优化/人工补测项，不以此口径改动预算。
- 10 分钟长测均值 6.63% 达标，未做额外优化；若后续在个人机器或更多主题下明显偏高，按遗留项优化（降低背景动画更新范围/帧率、减少全屏渐变重绘或对静止图层做栅格缓存）并重新验收，不自行放宽预算。

## 依据（2026-12-22 迭代 4 实测，macOS 27.0 arm64，Apple M5 Pro）

- 窗口层级：`wallpaper-selftest`（`ok:true`，`windowLevel=-2147483622`、`observedOwnLayer=-2147483622`、`finderIconLevel=-2147483603`、`wallpaperLevel=-2147483623`、`levelOrderOK:true`），`winlist` 同屏核对：访达 `-2147483603` > AI 酱壁纸 `-2147483622` > WindowManager Wallpaper `-2147483624`，普通窗口 `0` 在最上。
- 视觉：整屏动态背景 + 角色截图（极光星夜 / 樱色晨曦）与两帧对比：极光背景区域 1500×900 `meanAbsDiff=9.150 / changedFrac=0.7693`（3 s 间隔）；樱色晨曦 `meanAbsDiff=2.918 / changedFrac=0.1405`。
- 冻结/恢复：锁屏状态整屏（除菜单栏）两帧 `meanAbsDiff=0.000 / changedFrac=0.0000`（含角色区域）；解锁后背景两帧 `meanAbsDiff=4.583 / changedFrac=0.3040`。电池模式背景区域 `0.000`、角色区域 `meanAbsDiff=5.797 / changedFrac=0.0931`。
- 普通窗口覆盖：level 0 测试窗口完全盖住壁纸与角色。
- 原壁纸保障：停用/退出/`kill -9` 后整屏（除菜单栏）与基线逐像素一致（`meanAbsDiff=0.000 / maxDiff=0 / changedFrac=0`），应用窗口与进程为 0，壁纸 Store md5 不变。
- 设置自检：`settings-selftest-wallpaper ok:true`（mode self-drawn、2 主题、切换后舞台/预览/持久化一致、恢复）；全部既有设置自检仍为 `ok:true`。
- 单测：Swift 26 项（含新增 WallpaperThemeTests：主题注册/默认窗口层级/配置 v3 迁移与主题校验）；渲染层 28 项未变。

## 后果

正面：
- 产品形态回到用户定义的「动态壁纸」：整张壁纸是自绘动态画面，背景与角色都是应用画面的一部分；不再被理解为「桌面上铺一层透明东西」。
- 底层不透明整窗绘制，无需透出系统壁纸，角色/气泡/Agent 能力与既有渲染层完全复用；Apple 壁纸设置与文件零触碰，原壁纸保障继续成立。
- 背景动画不占应用进程 CPU（Core Animation 渲染服务端执行），应用进程性能仍在硬预算内；两套原创主题可切换、可实时预览。

负面/约束：
- 依赖同一套非公开桌面层窗口层级（系统壁纸之上、Finder 图标之下），macOS 升级可能变化；已加 `--wallpaper-selftest` 回归钩子。
- 背景动画由 WindowServer 承担，合成器/GPU 侧仍有整屏动画成本（见 §7 诚实披露）；真实电池整机功耗、真实锁屏/睡眠唤醒、Stage Manager、物理外接屏/多屏仍需人工补测。
- 透明叠加模式只作内部对照（`--wallpaper-mode overlay`），不再作为产品默认；后续若保留代码需持续回归或择机删除。
- OS 级鼠标点击（角色 alpha 区域与桌面图标）受测试约束未用合成输入自动化验证，已由层级 + 命中单测/自检覆盖，保留人工验证项。
- 桌面图标叠加截图的证据限制：macOS 只在主显示器绘制桌面图标，虚拟显示器上无桌面图标可拍；按「不在主屏弹窗/测试用虚拟显示器」约束未在主屏放置壁纸或创建桌面文件，改以 `winlist` 层级 + 应用内层级自检 + M0 同类 P3 证据交叉证明。

## 备选与放弃理由

| 备选 | 结论 | 理由 |
| --- | --- | --- |
| 继续透明叠加（ADR-0001 决策 1）为默认 | 放弃（降为内部对照 `--wallpaper-mode overlay`） | 用户明确否定：这不是动态壁纸，只是桌面上的叠加层 |
| 在 WKWebView 内用 CSS/WebGL 绘制整屏背景 | 未采用 | 整屏逐帧动画会把 WebContent/GPU 进程 CPU 推高（WebGL 基线已 11–13%，ADR-0003），难满足应用进程 ≤8% 预算 |
| 背景用 AVPlayerLayer 播放视频 | 未采用（保留为将来主题扩展） | 需生成/分发视频素材与解码开销（VTDecoder），原创主题用 CA 即可程序绘制且可参数化切换 |
| 自绘壁纸窗口抬到 Finder 图标之上方便点角色 | 放弃 | 会遮挡桌面图标、破坏「壁纸在图标之下」的桌面语义与系统桌面操作 |
| 主屏短时显示壁纸以拍摄桌面图标叠加证据 | 放弃 | 违反用户测试约束（不在主屏弹窗/测试用虚拟显示器），改以窗口层级 + 自检 + 既有 P3 证据交叉证明 |
