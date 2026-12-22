# ADR-0004：气泡、好感度、透明视频与桌面层测试口径（v0.1 迭代 2）

> 状态：Accepted（2026-12-22，基于 v0.1 迭代 2 实测）
> 相关：ADR-0001（窗口策略）、ADR-0002（外壳选型）、ADR-0003（渲染后端）、[v0.1 迭代 2 报告](../research/v0.1-iter2-bubble-affection-video.md)、[角色包格式](../character-pack-format.md)、[台词包格式](../dialogue-pack-format.md)

## 背景

- 迭代 2 要落地三块功能：气泡说话（M1 雏形）、基础好感度（M2 雏形）、透明视频播放（ADR-0002 / spike 指定的 HEVC with alpha + 原生 `AVPlayerLayer`），且不做 Agent 连接器与完整设置面板。
- 硬约束不变：待机 CPU 平均 ≤8%、稳定内存 ≤300 MB、默认 CSS 后端、默认形态是桌面层壁纸窗口（壁纸之上、桌面图标之下、普通窗口之下）；原壁纸保障与 S1–S9 必须继续成立。
- 上一轮测试曾用 `--level floating` 把窗口置顶到用户主屏造成干扰。本轮明确：**默认产品形态必须是桌面层**；性能与截图验证改在虚拟显示器（`build/tools/bin/vdisplay`，displayID 29，3200×2000@1x）的真实桌面层完成，不在主屏长时间/反复使用 `--level floating`。
- 约束：渲染页 CSP `connect-src 'none'`，Web 层不能 `fetch` 本地台词/角色 JSON；WKWebView 页内 `<video>` 受手势策略限制且不支持 VP9 alpha；透明视频只能由原生层承载。

## 决策

### 1. 气泡附着在桌面层窗口内的 DOM，不新建窗口

- 气泡是每个舞台 `WKWebView` 内绝对定位的 `.bubble-layer` / `.speech-bubble`（`pointer-events: none`），根据角色布局矩形放在头顶附近并夹在视口内；不改变窗口层级、不创建额外窗口/置顶覆盖层、不参与原生命中掩码、不抢焦点，不拦截鼠标。
- 调度器（`packages/renderer/src/bubble/scheduler.ts`）为纯逻辑：偶尔说话间隔 `min/max`（默认 28–70 s）+ 全局冷却（6 s）+ 时长（4.2 s）+ 点击独立冷却（1.5 s）；仅在 `standby` / `battery` 且 `targetFps > 0` 时主动说话；进入 `idle` 时说一次 `idle` 台词；夜间 22:00–05:59 优先 `night`；升级台词无视冷却并替换 `{level}`。
- 每帧只检查 `maybeOccasional`，0fps 状态不调度任何额外定时器；气泡不新增网络/存储/权限。
- 宿主 → 渲染层通过已有 `level-up` 宿主事件触发升级台词；渲染层 → 宿主白名单只新增 `bubble`（`category`、`trigger` 截断 ≤24 字符、`lineIndex`），仅用于诊断日志。

### 2. 台词包由宿主读取并注入，不走 Web fetch

- 加载优先级：独立覆盖（`--dialogue <path>` 或 `~/Library/Application Support/Aijiang/dialogue.json`）> 角色包 `dialogue` 字段所指 JSON > 内置中文台词。
- 因 CSP `connect-src 'none'`，宿主在启动时读取并严格校验 JSON（路径限制在舞台目录内），通过 boot config 的 `dialoguePack` / `dialogueOverride` 注入；校验失败记录日志并回退，不影响舞台启动。
- 频率/冷却优先级：内置默认 < 台词包 `options` < `config.json` `bubble` / CLI。

### 3. 好感度用单文件 SQLite（备份 + 损坏恢复 + 权限收紧）

- 路径：`~/Library/Application Support/Aijiang/affection.sqlite`（可用 `--affection-db` 覆盖测试路径）；目录 0700、数据库/备份/损坏文件 0600。
- 引擎：系统 `SQLite3`（不引第三方库），`PRAGMA journal_mode=DELETE; synchronous=FULL`；单表 `affection(id=1, total_xp, clicks, companion_seconds, updated_at)`。
- 每次写入后用 `sqlite3_backup` 原子刷新 `.bak`；启动先 `integrity_check`：损坏则把原文件移为 `.corrupt-<ts>`（0600），优先从 `.bak` 恢复，无备份则重建新库；全部操作记录诊断事件（`affection-corrupt/recovered/recreated/opened/reset`）。
- 规则：累计 `totalXP` 单一事实来源推导等级（`xpNeeded(level) = 60 + (level-1)*40`，`maxLevel=99`）；点击默认 +2 XP；陪伴计时仅在可见、未暂停/停用/锁屏/空闲且 `targetFps > 0` 的 `standby`/`battery` 状态累计，默认每 60 s +5 XP；规则可由 CLI 覆盖用于测试。
- 呈现：菜单栏摘要项显示「好感度 Lv.N · x/need XP（累计 total）」，子菜单显示点击/陪伴分钟与「重置好感度…」（确认弹窗后 `reset` 写盘并刷新备份）；CLI `--reset-affection` 提供无 UI 重置入口。

### 4. 透明视频：原生 `AVPlayerLayer` 放置在 WKWebView 之下

- 宿主解析 `character.json` 的 `video` 字段（严格校验相对路径 `.mp4/.mov`、mode/loop/fps/anchor/scale/opacity、文件存在）；在同一 `StageWindow` 中把 `NSView` + `AVPlayerLayer` 插入 `WKWebView` 下方（`mode: background` 位于 PNG 后；`mode: replace` 时宿主发送 `video-status active=true`，渲染层隐藏 PNG 主体）。
- `loop: true` 用 `AVQueuePlayer` + `AVPlayerLooper`，否则 `AVPlayer` 播完暂停；`isMuted=true`；`automaticallyWaitsToMinimizeStalling=false`；KVO 观察 item 状态上报 `video-ready`（含时长/轨道数）或失败。
- 仅 `reason == standby && targetFps > 0` 时播放；空闲/遮挡/锁屏/暂停/停用/电池等状态暂停解码。`--no-video`、文件缺失、解析/解码失败均记录 `video-fallback` 并回退分层 PNG（`mode: replace` 恢复 PNG 主体）。
- 默认角色包不启用视频（守住默认性能预算）；新增原创演示包 `aijiang-original-video-demo`（opt-in，`--character aijiang-original-video-demo`），视频素材为 CoreGraphics 逐帧绘制 + ffmpeg `hevc_videotoolbox` 编码（`hvc1` + `yuva420p`，CC0-1.0）。
- **性能处置**：演示素材初版 320×400@15fps 实测 CPU 10.21% 超预算 → 240×300@10fps 8.08% 仍略超 → 最终 160×200@8fps 5.71% / RSS 191.5 MB 达标；预算未放宽。更高分辨率/帧率素材请用户自备后按同一采样口径复测。

### 5. 默认桌面层与测试口径

- `StageWindow.level(floating:)`：默认 `CGWindowLevelForKey(.desktopWindow) + 1 = -2147483622`（高于系统壁纸 `-2147483624`、低于 Finder 桌面图标 `-2147483603`、低于普通窗口 0）；`--level floating` 仅保留为显式测量/对照开关（层级 3），启动写 warning，文档声明不是默认形态、不用于日常使用。
- 迭代 2 所有性能采样与截图均在虚拟显示器（displayID 29，3200×2000@1x）的**默认桌面层**完成，不使用 `--level floating`；Swift 单测断言默认启动为 desktop 且桌面层级低于图标层与普通窗口，floating 层级为 3。
- 性能测量在 `scripts/perf/measure.py` 中把 `VTDecoderXPCService` 纳入进程树/RSS 统计，以覆盖视频解码辅助进程。

## 依据（2026-12-22 实测）

**环境**：macOS 27.0 (26A428) arm64，Apple M5 Pro；虚拟显示器 `vdisplay 1600 1000 3600` → displayID 29，NSScreen 3200×2000@1x；默认桌面层 `-2147483622`；测量期间机器接 AC 电源（电池策略用 `--simulate-battery`）；外部 `ps` cputime 差分 / 墙钟（100%=1 核），进程树含 WebKit XPC 与 `VTDecoderXPCService`，RSS 为进程之和；预热 5 s。

| 场景（默认 CSS + 气泡 + 好感度，桌面层） | CPU 均值 / 峰 | RSS 均值 / 峰 | 渲染层 fps | 结论 |
| --- | --- | --- | --- | --- |
| 待机 30fps 60 s | **7.25%** / 7.90% | **143.8 MB** / 159.3 | 30.1 | 达标 |
| 待机 30fps 10 分钟 | **6.80%** / 8.54%（单点） | **129.2 MB** / 152.4 | 30.1 | 均值达标（单点峰值如实记录） |
| 空闲 0fps（40 s） | **0.26%** / 0.98% | 178.1 MB | 0 | 相对待机降幅 ≈96% |
| 遮挡 0fps（36 s） | **0.17%** / 0.38% | 140.4 MB | 0 | 降幅 ≈98% |
| 模拟锁屏稳定段（40 s 内 12–31 s） | **0.34%** / 0.98% | 116.0 MB | 0 | 降幅 ≈95% |
| 停用稳定段（40 s 内 12–31 s） | **0.05%** / 0.49% | 92.2 MB | 0 | 窗口已销毁 |
| 电池策略 15fps（`--simulate-battery` 60 s） | **5.29%** / 6.25% | **138.0 MB** / 171.1 | 15.1 | 达标 |
| 透明视频演示包（160×200@8fps） | **5.71%** / 6.31% | **191.5 MB** / 227.9 | 30.1（视频流 8fps） | 达标；含 VTDecoderXPCService 0.90% / 76.2 MB |
| 视频优化中间版 240×300@10fps | 8.08% / 10.13% | 175.9 MB | 30.1 | 略超，未采用 |
| 视频初版 320×400@15fps | 10.21% / 11.11% | 183.3 MB | 30.1 | 超预算，未采用 |

- 功能实测（全部在虚拟屏默认桌面层）：`dialogue source=pack lines=21`；偶尔说话（`standby`/`night`）与点击 `click` 台词、升级 `levelup` 台词（点击 +60 XP → Lv.2，`bubble-shown{category:levelup,trigger:levelup}`）；陪伴每 2 s +5 XP（测试加速）；重置后 0/60；写坏 DB 后 `affection-corrupt{movedTo,recoveredFromBackup:true}` + `affection-recovered{totalXp:80}` 保留数据；DB/备份 0600、目录 0700。
- 视频实测：`video-layer-created → video-started → video-ready{duration:3,videoTracks:1}`，progress time 在 3 s 循环内回绕（1.384→2.384→0.384→2.384）；锁屏触发 `video-paused{reason:locked}`、解锁 `video-resumed`；`--no-video` → `video-fallback{reason:disabled-by-option}`；移走 mp4 → `video-fallback{reason:file-missing}` 且 PNG 正常显示；两帧截图区域差异 `meanAbsDiff=27.189, changedFrac=0.3158`，透明背景正确（壁纸透出）。
- 安全与清理：运行中 `lsof -a -p <pid> -i -P -n` 无输出；`Info.plist` 无权限描述键；`pnpm audit --prod` 0 漏洞；退出后 `winlist` 无「AI 酱舞台」窗口、无 `AijiangStage` 进程，壁纸 Store md5 未变（`35af534bdf21ea2bd40ed4800ed77dc3`）。

## 后果

- 正面：气泡零新增窗口/层级/权限，天然不抢焦点、不拦截点击；好感度存储简单可靠且可恢复；视频复用同一桌面层窗口，不触碰壁纸，失败可回退；默认桌面层与实际产品形态一致，性能口径不再依赖置顶浮层。
- 负面/约束：
  - 气泡为 DOM，无法在视频层之上单独绘制（当前渲染层 `replace` 模式下视频在 WKWebView 之下，气泡仍在 WebView 内可见于视频之上，符合预期）；
  - 视频演示素材分辨率/帧率较低（160×200@8fps），高画质素材的待机 CPU 会更高，用户需按同一方法复测；
  - 虚拟显示器 3200×2000@1x 与迭代 1 主屏 1512×982@2x 口径不同，CPU 数值不可直接横比；虚拟屏上测试机接 AC 电源，真实电池功耗与真实锁屏仍待后续人工补测；
  - `AVPlayerLayer` 视频层位于 WebView 下方，若未来要求视频盖住气泡或与 DOM 精确逐像素混合，需要重新设计合成层次并复测性能。

## 备选

- **气泡用独立置顶小窗口**：会挡住用户窗口、抢焦点、增加窗口/命中复杂度，直接违反「不打扰/桌面层」原则，放弃。
- **Web 层 `fetch` 台词 JSON**：被 CSP `connect-src 'none'` 拦截；放宽 CSP 会削弱 S1，不采用。
- **好感度存 JSON 文件**：原子写简单但缺少事务与校验，并发/损坏恢复能力弱；SQLite 内置可用且无需第三方依赖，采用 SQLite。
- **页内 `<video>` 或 VP9 alpha WebM**：spike 已证不满足自动播放/alpha 支持且更耗 CPU，不采用。
- **默认包启用透明视频**：会抬高默认待机负载并拖累默认预算；保留为可选角色包能力，默认包继续纯 PNG。
- **继续在主屏用 `--level floating` 采样**：会干扰用户并偏离默认桌面层形态；改为虚拟显示器真实桌面层采样，floating 仅留作显式对照（带 warning）。
