# M0 原型 · Electron 桌面层透明窗口（P1 / P2 / P3）

> 仅用于 M0 技术预研与实测，不是产品实现。完整结论见 [docs/research/m0-macos-window.md](../../docs/research/m0-macos-window.md) 与 [docs/adr/](../../docs/adr/)。

## 这是什么

最小 Electron + TypeScript 原型：在一个透明窗口里用 Canvas2D 绘制**程序生成的原创占位角色**（不加载任何第三方素材），并按 `window.m0` 最小 API 与主进程通信。支持三种窗口形态：

- `--mode=desktop`（P1，默认）：桌面层透明窗口（`type: 'desktop'`，层级 -2147483624，壁纸之上、桌面图标之下），整窗鼠标穿透 + 角色 alpha 区域命中；托盘菜单/全局快捷键 `Cmd+Alt+P` 提供「停用（恢复本机原壁纸）/启用」，退出即销毁窗口。
- `--mode=floating`（P2）：置顶透明浮窗（`panel` + `floating` 层级 3 + `visibleOnFullScreen`），验证全屏应用之上可见与 accessory 激活策略。
- `--mode=wallpaper`（P3）：自绘不透明壁纸层可行性验证（不修改系统壁纸设置/文件）。

原型**不修改系统壁纸设置，不写壁纸文件**；停用 = 销毁舞台窗口；退出/崩溃由系统回收窗口。

## 安全基线（对应 PLAN 7.4.1）

- 渲染进程：`contextIsolation: true`、`sandbox: true`、`nodeIntegration: false`；CSP `default-src 'self'; connect-src 'none'`。
- preload 只通过 `contextBridge` 暴露 7 个最小方法（`getConfig / cursor / setHit / reportFps / reportClick / log / onState`）。
- 主进程无任何网络代码；运行中 `lsof -a -p <pid> -i` 无 TCP/UDP socket。
- 不请求屏幕录制/辅助功能/自动化权限。

## 运行

```bash
# 安装依赖（Electron 二进制从 GitHub 下载慢时可用镜像）
ELECTRON_MIRROR="https://npmmirror.com/mirrors/electron/" npm install
[ -f node_modules/electron/path.txt ] || node node_modules/electron/install.js
npm run build

# 编译测试辅助工具（Swift/ObjC：窗口层级、像素对比、光标、Space、虚拟屏、应用隐藏/恢复）
./scripts/build-tools.sh

# 三种模式
./node_modules/electron/dist/Electron.app/Contents/MacOS/Electron . --mode=desktop   --stats=artifacts/desktop.jsonl   --idle-sec=600
./node_modules/electron/dist/Electron.app/Contents/MacOS/Electron . --mode=floating  --stats=artifacts/floating.jsonl  --idle-sec=600
./node_modules/electron/dist/Electron.app/Contents/MacOS/Electron . --mode=wallpaper --stats=artifacts/wallpaper.jsonl --idle-sec=600
```

或 `npm run start:desktop` / `start:floating` / `start:wallpaper`（等价）。

## 命令行参数

| 参数 | 说明 |
| --- | --- |
| `--mode=desktop|floating|wallpaper` | 窗口形态（默认 desktop） |
| `--fps=30` | 待机帧率上限 |
| `--idle-sec=60` | 系统空闲超过多少秒降到 1fps |
| `--stats=<path>` | 每 5s 写入一行 JSONL：状态、目标帧率、进程 CPU/内存、窗口 bounds/fps/hidden、事件 |
| `--label=<name>` | 写入 stats 的标签 |
| `--activation=accessory|regular` | 激活策略（默认 accessory） |
| `--float-level=floating` / `--always-on-top=1` / `--visible-on-fullscreen=1` | P2 浮窗参数 |
| `--layout=topright` | 测试用：把角色放到右上角桌面图标区域下方 |
| `--ignore-hit=1` | 关闭命中轮询（测 CPU 差异） |
| `--simulate-battery=1` | 模拟电池供电（15fps） |
| `--start-disabled=1` / `--no-tray` | 启动即停用 / 不创建托盘 |

测试钩子（自动化无法点托盘/合成按键时用）：

- `SIGUSR1`：切换停用/启用（与托盘菜单「停用角色（恢复本机原壁纸）」同一路径 `setDisabled()`）。
- `SIGUSR2`：模拟 `lock-screen / unlock-screen`（自动化不能真锁屏）。
- `SIGTERM / SIGINT`：优雅退出（`app.quit()` → before-quit 销毁全部窗口）。

## 测量与验证工具（`tools/`，编译到 `tools/bin/`）

| 工具 | 用途 |
| --- | --- |
| `sampler.py` | 按进程树统计 CPU%（cputime 差分，Activity Monitor 口径）与 RSS，输出 JSONL；`--extra` 可附带非子进程（如 WKWebView XPC） |
| `winlist.swift` | `CGWindowListCopyWindowInfo` 输出窗口层级/owner/bounds（核对层级、全屏遮挡） |
| `imgdiff.swift` | 对比两张截图指定区域的像素差（核对停用/退出/崩溃后恢复原壁纸） |
| `mouse.swift` | 移动真实光标（`CGWarpMouseCursorPosition`）测命中；`click` 需辅助功能权限（无权限会被系统丢弃） |
| `apps.swift` | 临时隐藏/恢复用户应用（截图用） |
| `spaces.swift` | 用 SkyLight 私有 API 列出/切换 Space（测试用，注意副作用） |
| `vdisplay.m` | `CGVirtualDisplay` 创建虚拟显示器（多显示器测试） |
| `minimal-app.js` | 最小透明空窗口（测 Electron 固定内存下限） |
| `fullscreen-app.js` | 普通 Electron 全屏应用（测全屏覆盖） |

## 目录

```
src/main.ts         主进程：窗口/平台事件/托盘/快捷键/stats/IPC
src/preload.ts      contextBridge 最小 API
src/stage/          stage.html / stage.css / stage.js（原创占位角色 Canvas2D + alpha 命中 + 帧调度）
tools/              测试辅助源码与 sampler.py
scripts/            build-tools.sh / smoke.mjs
artifacts/          运行产物（git 忽略）：stats JSONL、日志、pid
```

## 已知的 macOS 27 平台注意点（实测）

1. 不要调用 `win.setAlwaysOnTop(false)`：会把 `type:'desktop'` 的层级重置为 0。
2. 桌面层窗口创建会触发一次伪 `display-metrics-changed`：必须按显示器签名去抖，否则无限重建。
3. 首次显示偶发 (3,2,1506,978) 内缩：`ready-to-show` 后 `setBounds(display.bounds)` 修正。
4. 全屏应用覆盖桌面层窗口时 Chromium 会置 `document.hidden = true` 并停 rAF；可用作遮挡暂停信号。
5. 空闲低帧率不要用 rAF 空转：2 fps 以下改 `setTimeout`（CPU 3.55% → 0.98%）。
6. 透明窗口直接命中测试不做 alpha 判定时，应整窗 `setIgnoreMouseEvents(true, {forward:true})`。
