# ADR-0001：macOS 舞台窗口策略

- 状态：Accepted（2026-12-22，基于 M0 实测）
- 相关：`docs/research/m0-macos-window.md`、`docs/PLAN.md` §2.2 / §8
- 影响范围：舞台窗口平台适配层、停用/退出/崩溃清理逻辑、v0.2 浮窗模式

## 背景

用户拍板：默认形态是**桌面动态壁纸**，且「角色不启动、被停用、退出或崩溃时，桌面必须就是本机原壁纸」——应用不修改系统壁纸设置、不替换或写入壁纸文件。macOS 没有公开的壁纸窗口 API，需要选定可实现的窗口层级与生命周期策略，并用 M0 实测确认。

## 决策

1. **默认模式：桌面层透明窗口（路径 A）**，每显示器一个窗口，铺满该屏、无边框、透明、无阴影、不抢焦点：
   - 原生层：`NSWindow.level = kCGDesktopWindowLevel`（`-2147483623`）或其下一级 `-2147483624`，必须满足「高于系统壁纸窗口（-2147483625/-2147483624），低于 Finder 桌面图标窗口（-2147483603）」；
   - Electron 实现：`new BrowserWindow({ type: 'desktop', transparent: true, frame: false, hasShadow: false, focusable: false, skipTaskbar: true })`，实测层级 `-2147483624`；
   - `collectionBehavior` / `setVisibleOnAllWorkspaces(true, { visibleOnFullScreen: false, skipTransformProcessType: true })`：加入所有 Space，但不浮于全屏应用之上；
   - 激活策略 accessory（无 Dock 图标、不参与 Cmd+Tab）。
2. **鼠标**：整窗默认忽略鼠标（穿透）；渲染进程按光标位置做 **alpha 命中测试**，仅光标进入角色 alpha 区域时让窗口接收鼠标。空闲/低帧率时降低命中轮询频率。
3. **原壁纸底线（硬性实现约束）**：
   - 绝不调用系统壁纸设置 API、不写任何壁纸文件、不修改 `com.apple.wallpaper`/`com.apple.desktop`；
   - 「暂停/停用」= 销毁舞台窗口（不是隐藏/置空画面），由托盘菜单与全局快捷键提供；
   - 退出时销毁全部舞台窗口并注销快捷键；崩溃路径依赖两种机制：进程退出后系统回收其窗口，且不透明覆盖层不存在；
   - 不采用「自绘壁纸层接管桌面」（路径 B）作为默认或回退，它只能作为非默认的独立实验模式。
4. **置顶浮窗（路径 B/C 中的 P2）**：保留为 v0.2 可选「陪伴模式」：`type: 'panel'`、`setAlwaysOnTop(true, 'floating')`（层级 3）、`setVisibleOnAllWorkspaces(true, { visibleOnFullScreen: true })`、accessory、`focusable: false`。
5. **平台适配层必须固化以下实测坑**：
   - Electron：**不能调用 `setAlwaysOnTop(false)`**（会把 desktop 层级重置为 0）；显示后显式 `setBounds(screen.bounds)`（否则偶发 (3,2,1506,978) 内缩）；
   - 创建桌面层窗口会误触发 `display-metrics-changed`：必须按「显示器签名」去抖，仅在显示器几何/缩放真正变化时重建；
   - 渲染进程 `visibilitychange hidden` 可作为「被全屏应用/其他窗口完全遮挡」的暂停信号（Chromium 会自动停止 rAF）；原生实现需用 `NSWindow.occlusionState` 或等效检测。

## 依据（M0 实测，macOS 27 arm64）

- 层级实测：舞台窗口 -2147483624；系统壁纸 -2147483624/-2147483625；Finder 桌面图标 -2147483603；普通窗口 0；浮窗 3（详见报告 §3.1.1）。
- 图标绘制在角色之上、普通窗口在角色之上（证据 01–03）；置顶浮窗在普通窗口与全屏应用之上（证据 06–07）；全屏应用中桌面层不可见且自动暂停（证据 05）。
- 停用、正常退出、`kill -9` 后桌面与基线逐像素一致，壁纸 Store 文件 md5 不变（证据 10–13）。
- 多显示器：虚拟第二屏（3200×2000@1x）自动建窗、bounds 精确、移除即清理（证据 09）。
- Mission Control / Space 切换：角色保留在桌面背景，不进入窗口缩略图。

## 后果

- 「桌面动态壁纸」语义成立：角色像站在桌面背景上，桌面图标（图标层更高）会盖住角色，普通窗口与全屏应用正常盖住角色。
- 角色点击仅在其 alpha 区域生效；命中轮询在 Electron 下约占 1% CPU（外部口径），实现时需优化（事件驱动或更低频率）。
- 全屏应用下角色不可见是**预期行为**，不视为缺陷；若用户要全屏可见，使用 v0.2 浮窗模式。
- 桌面层窗口依赖非公开的窗口层级行为，macOS 升级可能变化；平台适配层隔离并保留回归测试矩阵（M0 报告 §7 复现步骤）。
- 桌面层窗口不能接收键盘焦点，设置面板与右键菜单需独立普通窗口/Panel 实现。

## 备选与放弃理由

| 备选 | 结论 | 理由 |
| --- | --- | --- |
| 路径 B 自绘壁纸层为默认 | 放弃（仅保留 P3 可行性） | 违反「不启动即本机原壁纸」底线，复杂度高 |
| 置顶浮窗为默认 | 放弃（v0.2 可选） | 遮挡工作窗口，不符合「壁纸」定位 |
| WidgetKit 桌面小组件 | 放弃 | 无法实时高帧动画与交互 |
| 全屏应用上仍显示角色（visibleOnFullScreen） | 不用于桌面模式 | 会打扰全屏工作，且桌面层加该行为不可靠 |
