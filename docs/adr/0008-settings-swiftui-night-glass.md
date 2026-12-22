# ADR-0008：设置窗口/首次引导改为 SwiftUI 夜航玻璃风格，菜单栏重组与 UI 偏好独立存储（v0.1 迭代 6）

- 状态：**Accepted**（2026-12-23，基于 v0.1 迭代 6 实测）
- 相关：[ADR-0005](0005-agent-connector-settings.md)、[ADR-0006](0006-self-drawn-wallpaper-default.md)、[ADR-0007](0007-local-character-packs.md)、[v0.1 迭代 6 报告](../research/v0.1-iter6-ui-redesign.md)、[PRD 体验审视](../product/prd-review.md)、[UI/UX 改版设计规范](../design/ui-redesign.md)、[PLAN](../PLAN.md)、[README](../../README.md)

## 背景

- 迭代 1–5 把功能（舞台/气泡/好感度/Agent 连接器/自绘壁纸/本地角色包）做齐了，但设置窗口还是 AppKit 表单堆叠、菜单栏信息架构混乱（把运行状态、主题、角色、暂停/停用混在一起，首屏看不到「现在是否在运行」），首次启动没有引导、没有空状态说明，术语（渲染后端/帧率等）直接暴露给普通用户。`docs/product/prd-review.md` 与 `docs/design/ui-redesign.md` 给出 P0 改版方案：设置窗口、首次引导、菜单栏重组、统一反馈与可访问性。
- 设计规范 §10.1 推荐设置窗口用 SwiftUI 内嵌现有 `NSWindow`（`NSHostingController`）：不新增进程/WebView/安全面，内存更低，原生玻璃材质与系统控件一致。原有窗口层级与「不置顶、普通 level 0、不改系统壁纸」等硬约束保持不变（ADR-0005 / ADR-0006）。
- 本机环境只有 Xcode Command Line Tools（macOS 27 SDK / Swift 6.4），`/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins` 中只有 Observation/Swift 宏与 Testing 宏，**缺少 `SwiftUIMacros` 插件**：SwiftUI 的 `@State` 等声明宏编译失败（`external macro implementation type 'SwiftUIMacros.StateMacro' could not be found`）。这直接约束了 SwiftUI 的写法。

## 决策

### 1. 设置窗口：SwiftUI + NSHostingController，固定在原 `NSWindow` 内

- 窗口：920×620、最小 820×560、可缩放，`styleMask` 含 `.fullSizeContentView` + 隐藏标题 + 透明标题栏（保留红绿灯与拖动），标题 **「AI 酱 · 设置」**（PRD/任务要求；设计稿 ASCII 示例写「AI 酱壁纸 · 设置」，取产品要求为准），`level = .normal`（rawValue 0）、`collectionBehavior = [.managed]`、`hidesOnDeactivate = false`、`.darkAqua`；不置顶、不新建独立浮层。
- 内容：`NSHostingController(rootView: SettingsRootView(vm:))).**`sizingOptions = []`**：NSHostingController 默认会按 SwiftUI 理想尺寸改窗口大小（实测会被收拢到 820×560，引导窗口甚至变成 586×1534），关闭后由宿主显式给窗口定尺寸并重新设置 `minSize`。`show()` 定位到 `preferredWindowScreen()` 并居中。
- **不使用 `@State`（及任何依赖 SwiftUIMacros 的宏）**：所有界面状态放进 `ObservableObject` 视图模型（`SettingsViewModel` / `OnboardingViewModel`）；纯局部交互（hover 上浮、按下反馈）用 `HoverModel: ObservableObject` + `@ObservedObject` 默认实例；状态点脉冲用 AppKit `CALayer` 代表视图（`PulsingDotRepresentable`，1.6s 呼吸，Reduce Motion 时静止）。后续新增 SwiftUI 视图同样遵守。
- 设计 token 集中在 `DesignSystem.swift`（`DS`）：画布 `#070B1A`、玻璃底 `#090E20@0.72`（`NSVisualEffectView .underWindowBackground` + 色调层 + 右上淡蓝径向高光）、卡片 `rgba(255,255,255,0.045)` / hover 0.075 / 输入框 0.06、描边 0.08/0.16、文字 `#F4F7FF / #B8C2E0 / #7E89AD`、状态色（思考/执行/等待/完成/出错/待机）、字号（display 28 / title 22 / section 15 / body 13 / label 12.5 / caption 11.5 / mono 11.5）、圆角（卡片 16 / 预览 20 / 按钮 pill）、动效 ≤300ms。**「降低透明度」开启时玻璃底降级为纯色 `#0C1228`；「降低动态效果」时位移/循环动画关闭，只保留透明度与静态颜色。**
- 侧栏固定 196px，5 页：外观 / 陪伴 / Agent 联动 / 隐私与数据 / 关于；底部状态点 + 「壁纸运行中/已暂停/已停用」+ `StageInfo.version`。内容区标题 22 + 副标题 12.5，页面切换 180ms 淡入 + 6px 上移。
- 主题联动强调色：`WallpaperTheme.uiAccentHex`（极光 `#6EE7D3` / 樱粉 `#FF9FB8`），选中态、气泡、进度条、按钮、状态点同源；切主题后 300ms 交叉淡入（`WallpaperPreviewView` 与 `StageView.applyTheme` 保留旧背景、新背景 alpha 0→1；冻结/Reduce Motion 直接替换），渲染层未改。
- 预览生命周期：`WallpaperPreviewRepresentable` 的 `dismantleNSView` 与页面切换都会调用 `stopPreview()`；仅当窗口可见且当前在「外观」页时运行预览动画，切到其它页/关闭窗口立即 `stop()`。
- 组件：`ThemeThumbnailView` / `ThemeCard`（16:10 程序绘制缩略图 + 选中 2px accent 描边与外发光 + 20px 圆勾选）、`CharacterCardView`（缩略图/首字占位、16px 高内置/本地徽标、选中态、切换中转圈、tooltip 全名）、`EmptyStateCard`（虚线描边）、`InlineErrorView`、`AppIconView`（64px 原创程序绘制）、`PillSegmented`、`DisclosureRow`、`BannerView`、`ToastView`。
- 角色缩略图 `CharacterThumbnailLoader`：串行队列 + `NSCache`（96），ImageIO `kCGImageSourceThumbnailMaxPixelSize = 192`；**按 z 轴从底到顶合成全部静态图层**（内置占位角色是 8 张整画布分层 PNG，只取单层会只剩光环；跳过视频层，取 `defaultVariant`），优先读预缩放缓存。
- 被拒绝的本地角色包：`StageController.rejectedLocalPacks` 记录扫描时被拒绝的 dir/reason，`RejectedPackReason.human` 映射成中文说明，外观页折叠展示（不改磁盘格式）。

### 2. UI 偏好独立存储：`ui-state.json`

- `UIStateStore`：`~/Library/Application Support/Aijiang/ui-state.json`（目录 0700、文件 0600、原子写），仅含 `onboardingVersion`（当前 1）、`completedAt`、`skipped`；支持 `--config-dir` 重定向到临时目录（测试隔离）。
- 首次启动判定：`onboardingVersion < 1` 才自动弹引导；完成或跳过都会写入（跳过 `skipped = true`）。**`config.json` schema v3 完全不变**，不混入 UI 偏好。
- 关于页「重新查看引导」/ `--show-onboarding` 可强制重看（`force: true`，不改变已写入状态）。
- 可访问性：`--no-onboarding`、`--onboarding-step <0..4>`、`--onboarding-selftest` 用于截图/自检；引导完成后自动闪烁即不重复弹出。

### 3. 首次引导：5 步、普通 level 0 窗口

- `OnboardingWindowController`：880×560、`.titled + .closable + .fullSizeContentView`（不可缩放）、透明标题栏、`.darkAqua`、居中到 `preferredWindowScreen()`、可关闭（关闭等同跳过并写 ui-state）、不置顶；`sizingOptions = []`。
- 5 步（覆盖任务要求的 5 个要点，设计稿原本将完成态合并为 3 步，这里按 PRD/任务拆为 5 步更清晰）：① 欢迎与三条定位卖点（动态壁纸/角色陪伴/ Agent 状态）② 选主题（两张主题卡，即时切换预览与配置）③ 选角色（角色卡横向滚动；无本地包时显示空状态卡「现在先用内置的原创角色『小酱』」+「打开角色文件夹」/「重新扫描」；不显示第三方示例图）④ 接入 Agent（可选，3 步说明 + 命令框 + 复制命令，不改 `~/.claude`）⑤ 快捷键与停用还原（菜单栏 ✦ / `⌥⌘D` 停用回原壁纸 / `⌥⌘P` 暂停）。
- 左侧 380px 视觉区复用 `WallpaperPreviewView` 实时预览（16:10、圆角 20、左下「主题 · 角色」胶囊、底部品牌），右侧内容区 240ms 步骤过渡 + 底部 5 个步骤点 + 上一步/主按钮；右上角「跳过」。

### 4. 菜单栏信息架构重组

- 顶部两行禁用摘要：`AI 酱壁纸 · 正在运行/已暂停/已停用` + `主题 · 角色短名 · 好感度 Lv.N( · Agent 状态)`；停用时第二行变为「桌面已恢复原壁纸 · 好感度 Lv.N」。
- 顺序：摘要 → 分隔 → `设置…`（⌘,）→ 分隔 → `暂停动画/继续动画`（带勾、⌥⌘P）→ `停用壁纸（恢复原壁纸）/启用壁纸`（带勾、⌥⌘D）→ 分隔 → `壁纸主题 ▸` → `角色 ▸`（内置/本地分隔、短名、勾选、tooltip 全名、末尾「打开角色文件夹…」「重新扫描角色」）→ `好感度 ▸`（详情/统计/重置好感度…）→ 分隔 → `退出 AI 酱`（⌘Q）。保留既有 selector 与属性名（`settingsItem`、`resetAffectionItem`、`pauseItem`、`disableItem` 等），避免自检依赖失效。
- 菜单栏弹出截图安全阀：`--show-menu` 仅当 `preferredWindowScreen() == NSScreen.main` 时才 `popUp`，否则记 `menu-shot-skipped` 并退出（禁止在用户主屏弹窗）。

### 5. 统一反馈与空/错误态

- Toast：窗口底部居中、高 34、距底 20、2.4s 自动消失（进 200ms / 出 160ms，同屏仅一条），用于主题切换、角色切换、气泡设置、台词选择、重置、复制命令等。
- 切换即时生效：主题/角色点击即写 config → 舞台与预览更新 → 选中态与 Toast；角色切换中显示小转圈。
- 错误态统一：台词文件校验失败/气泡自定义间隔非法用 `InlineErrorView`（红字 + 图标，不弹模态框）；被拒绝角色包折叠展示原因；连接器降级用告警色 `BannerView`。

### 6. 测试与验收钩子

- `--settings-selftest`（含 `--settings-selftest-redesign` 别名）：窗口属性与 5 页切换、预览随页面停止/恢复、主题/角色（内置+本地）/渲染/帧率/气泡（预设/滑杆/非法内联/恢复）/summary/台词（合法+非法内联+清除）/复制命令（剪贴板暂存恢复）/重置好感度（override 检查确认框，不弹真实模态）空角色目录（空态、准备目录、坏包中文原因）与 Toast 自动消失。
- `--onboarding-selftest`：步骤切换、主题/角色选择、完成写 ui-state（0600/version/skipped）、重开可见、跳过路径（独立临时 store）；退出后再次启动不再自动弹（由 `ui-state.json` 保证，`--no-onboarding` 仅用于截图隔离）。
- `--menu-selftest`：摘要文案、项目顺序、设置 ⌘,、暂停/停用勾选与动态文案、热键、主题/角色子菜单（含打开角色文件夹），实际 togglePause/toggleDisabled 再还原。
- `--wallpaper-selftest` 回归通过，确认窗口层级/不透明/命中/冻结未变。

## 依据（实测）

- 虚拟显示器 `vdisplay 1600 1000 7200` → displayID 37（3200×2000@1x），不移动真实光标、不注入 OS 键鼠、不在主屏弹窗；应用 0.2.0-dev 构建成功（`bash scripts/build-app.sh`）。
- 自检全部通过：`settings-selftest-window` ok（920×620、min 820×560、level 0、.managed、dark、5 页、连接器）、`settings-selftest-pages`/`-redesign`/`-wallpaper`/`-character`/`-local-character`/`-renderer`/`-fps`/`-bubble`/`-summary`/`-dialogue`/`-copy`/`-reset`/`-toast` 全部 ok；`onboarding-selftest` ok（完成/重开/跳过/0600/version 1）；`menu-selftest` ok（顺序/摘要/勾选/热键/子菜单）；`wallpaper-selftest` ok。
- 单测：Swift 45 项 / 7 套件通过（新增 `UIStateStoreTests` 5 项 + `SettingsLogicTests` 6 项）；渲染层 31 项通过、typecheck 通过（渲染层未改）。
- 截图：设置 5 页、外观空态、樱色主题强调色、引导 5 步（含本地角色/空态两版）、加高窗口长内容视图（核对主题卡/角色网格/高级折叠/连接器折叠）全部在 `build/review-shots-ui/`（不进 git，见报告）。
- 未改渲染层（`packages/renderer` 无 diff），本轮未复测性能；设置窗口切页/关闭停止预览，避免额外待机开销。

## 后果

- 正面：界面风格统一、信息架构清晰；无新进程/新 WebView/新网络面；普通 level 0 窗口与桌面层硬约束不变；`config.json` schema v3 与既有数据完全兼容；SwiftUI 与 `StageController` 通过薄 ViewModel 桥接，自检可调用动作而不依赖控件类型，也不注入 OS 输入。
- 约束/代价：
  - 因 CLT 缺 SwiftUIMacros，**代码中禁止 `@State` 等 SwiftUI 声明宏**（本机无法编译）；局部状态用 `ObservableObject` 或 AppKit 桥接。若以后换完整 Xcode 工具链可再评估，但当前已全部按无宏方案落地。
  - `NSHostingController` 必须设置 `sizingOptions = []` 并由宿主显式设置窗口尺寸，否则窗口会被 SwiftUI 理想尺寸改写。
  - 设置窗口固定深色，不跟随系统浅色（设计取舍，浅色适配 P2）。
  - 菜单弹出截图依赖 `NSScreen.main`，虚拟显示器不是主屏时只能通过 `--menu-selftest` 与应用内结构断言验证；真机主屏视觉复核留待人工。
  - 本轮只做 P0 表达层（设置/引导/菜单/反馈）；设计稿中壁纸气泡、Agent HUD、升级卡等渲染层改造不在本轮范围，渲染层保持原样。
  - 窗口加高截图（核对折叠以下内容）使用过临时本地调试钩子，提交前已移除；正常窗口内容可滚动访问。
- 修订记录：2026-12-23 初版（依据迭代 6 实测与自检/单测/截图）。

## 备选（未采用）

- **继续纯 AppKit 手写控件**：可控但 UI 迭代慢、玻璃材质与布局代码冗长，难以在合理时间内达到设计稿效果；且设计规范明确推荐 SwiftUI。
- **WKWebView 设置页（React/HTML）**：会引入新的 Web 内容/桥接/安全面与内存开销，违背「不新增进程/安全面」原则；设计规范 §10.1 已否决为 P0。
- **把 UI 偏好塞进 config.json**：会改动 schema v3 并让用户配置与 UI 状态耦合，无法独立重看引导，故拆出 `ui-state.json`。
- **`@State` + 完整 Xcode 工具链**：本机仅 CLT，缺少 SwiftUIMacros；不为此引入重型工具链或第三方 UI 库，改用 `ObservableObject` 无宏方案。
- **引导 3 步合并**：设计稿为减少点击合并完成态，但任务明确 5 个要点（欢迎/主题/角色与空态/Agent 提示/快捷键与停用还原），拆成 5 步信息更清楚且自检映射一一对应。
