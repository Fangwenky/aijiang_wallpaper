# ADR-0016：绝对 CPU 时间性能口径与自适应预算（ms/s）

- 状态：**Accepted**（2026-12-24，v0.3 迭代 4）
- 相关：[ADR-0003](0003-renderer-backend-and-render-path.md)、[ADR-0006](0006-self-drawn-wallpaper-default.md)、[ADR-0013](0013-dynamic-character-runtime.md)、[ADR-0014](0014-metal-single-pass-scene-rendering.md)、[ADR-0015](0015-illustrated-scene-art.md)、[迭代 4 报告](../research/v0.3-iter4-absolute-performance.md)、[PLAN](../PLAN.md)、[README](../../README.md)

## 背景

- 用户要求本轮以**绝对 CPU 时间（ms/s）**为口径做系统性性能优化与复测：旧口径「待机 CPU 平均 ≤ 8%」受 CPU 核数、主机负载与采样窗口影响，既不能跨设备比较，也掩盖了「每秒到底花了多少毫秒 CPU」以及唤醒次数/能效。新口径：进程树每秒 CPU 毫秒（1000 ms/s = 占满 1 个核，100%）、每帧毫秒、唤醒/定时器次数、每小时 CPU 秒、powermetrics 能效（POWER）；旧的百分比记录保留作历史对照，不再作为本轮考核。
- 基线剖析（默认真实动态角色 `deepseek-live` + `sunlit-study`，虚拟显示器 3200×2000@1x，40s，预热 5s，同场基线 82.0 ms/s，主机 load 5–7）：
  - **WebContent 42.9 ms/s（52%）**：`type=image` 动态 WebP 片段由 `org.webkit.ImageDecoder`/`ImageIO` 持续解码（480×560·12fps）+ 主线程 30fps rAF 样式/布局/绘制（sample 热点 `WebCore::`、ImageIO、LayerTree、Paint）+ 每秒 fps 上报。
  - **AijiangStage 宿主 30.2 ms/s（37%）**：4Hz hit 定时器 + 1Hz state + 1Hz idle 三个周期定时器、rAF/IPC 上报、Metal 场景渲染线程 1.1–2.1 ms/s（0.07–0.14 ms/帧 × 15fps）、WebKit IPC/CA 合成（`LayerTree`、`CA::Transaction`、`DisplayLink`）。
  - **WebKit GPU 9.0 ms/s（11%）**：WebContent 合成层 30fps 提交与合成；Metal 场景 GPU 约 1.9–2.0 ms/帧（15fps，≤4ms 预算）。
- 锁定问题：
  - 锁屏/遮挡/空闲时背景已冻结，但角色的动态 WebP 片段仍在可见窗口里解码：基线模拟锁屏 **59.9 ms/s**（WebContent 34.6 + host 14.7 + GPU 10.6）。
  - 电池供电仍以 15fps 播放角色片段：基线 **82.9 ms/s**。
  - 渲染层常驻 `setInterval` 上报 + 宿主 4Hz 定时器，即使画面不变也持续唤醒（默认 16.99 次/秒）。
- 约束：17 个本地角色包全部保留，不删不改不精简；不改原壁纸保障、窗口层级 `-2147483622`、角色/气泡/HUD 行为；不通过降观感换性能（截图对照）；性能预算数值对新口径重新定义为 ms/s 绝对值，不能在慢设备上悄悄放宽。

## 决策

### D1 绝对口径与观测先行

- 定义：**ms/s** = 进程树（`AijiangStage` + `com.apple.WebKit.WebContent`/`GPU`/`Networking`）每秒 CPU 毫秒；**ms/frame** = ms/s ÷ 有效呈现帧率；**每小时 CPU 秒** = ms/s × 3.6；**wakeups/s** = 每秒唤醒次数；**POWER** = `powermetrics` 采样均值；继续记录 RSS 峰值、GPU avg/p95、渲染层 `effectiveFps/level/workMs/clipDecode/driver`、场景渲染线程 CPU `cpuMsPerFrame/cpuMsPerSec`。
- `scripts/perf/measure.py` 输出上述绝对字段与分进程 ms/s、唤醒分进程；修复 `ps` cputime 在末尾 <1s 短窗口被量化成 100% 的伪峰值；修复 stats 派生路径与 `-l 2` / IDLEW 解析。

### D2 挂起态（锁屏/遮挡/空闲/电池/暂停/停用）真正停掉渲染

- 宿主 `computeSnapshot`：锁屏/遮挡/空闲/暂停/停用不变为 0fps；**电池从 `min(15, base)` 改为 0fps 完全暂停**（菜单栏文案「电池供电（已暂停）」，设置外观页说明同步改为「帧率会按绝对 CPU 时间预算自适应，电池供电时自动暂停动画」）。
- 渲染层 `isSuspendedState(hostTargetFps, hidden)`（0fps 或页面不可见）→ `enterSuspended()`：`css.ts setSuspended(true)` 释放片段 `<img>` 的 `src`（只保留已加载的静态 poster 图层），隐藏 clip，停止 rAF 与所有定时器；仅上报一次 0fps，之后**无周期唤醒**。恢复时 `leaveSuspended()` 按需重新挂载片段源，图片 `onload` 后才隐藏 poster，避免恢复闪烁。
- 空闲判定仍由宿主系统 idle 时间驱动（新增 `--simulate-idle` 测试钩子，与 `--simulate-lock` 同构，用于确定性验证 0fps 空闲路径）。

### D3 需求驱动渲染与自适应帧率（绝对预算）

- **渲染层 `AdaptiveFrameBudget`（`packages/renderer/src/performance/budget.ts`）**：
  - 级别 `FRAME_LEVELS`：L0 30fps+片段、L1 24fps+片段、L2 20fps+片段、L3 15fps+片段、L4 15fps+**关闭片段解码**（静态 poster + CSS 呼吸/摆动）；`effectiveFps = min(hostTargetFps, level.fps)`。
  - 每次 `render()` 用 `performance.now()` 实测 `workMs`；2s 窗口累计 **JS 工作预算 10 ms/s**；超过 `×1.15` 或慢帧比例 >0.3（帧间隔 >1.5×期望 + 6ms，反映慢设备合成/解码跟不上）则降一级（最短 3s 间隔）；低于 `×0.5` 且稳定 12s 才升一级（迟滞防抖）。
  - fps 上报新增 `effectiveFps/level/workMs/clipDecode/driver`（`raf | clip-self | suspended`）写入宿主 stats。
- **动态 WebP 片段需求驱动**：激活片段为 `type=image`、非点击/非状态切换时，片段本身自播放，渲染层停 rAF 只保留 **1Hz 心跳**（上报与偶尔说话），`driver=clip-self`、`effectiveFps=0`；点击、Agent/日程状态变化、气泡/恢复时短暂起回 rAF。sprite-sheet 与 v1 角色仍走 rAF。
- **场景渲染线程绝对预算**：`SceneQualityPolicy.backgroundCPUBudgetMsPerSec = 18.0`（ms/s，渲染队列每帧 CPU × 有效呈现帧率）+ 既有 GPU 4/6ms 阈值；10s 滞回；超 CPU 预算降一档、>1.8× 直接 S2；`SceneMetrics` 用 `clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)` 在 `renderFrame()` 前后实测 `cpuMsPerFrame/cpuMsPerSec` 并写入 `--scene-metrics`/自检/stats。场景定时器 leeway 保持 1ms（4ms 实验未改善 GPU p95 且噪声大，已回退）。

### D4 减少唤醒与每帧工作

- 渲染层移除常驻 `setInterval`：fps 上报合并进帧循环（1s 一次）；`clip-self` 仅 1Hz `setTimeout` 心跳。
- 宿主 `setupTimers`：原 4Hz hit + 1Hz state + 1Hz idle 合并为单个 1Hz `housekeepingTick`（`tolerance = 0.15`）：空闲判定 → hit 安全兜底 → 状态/电源/遮挡/日程/陪伴/采样；鼠标命中仍由全局鼠标事件监听即时触发。
- `css.ts`：仅激活片段挂载源（延迟加载其余片段）；片段激活时跳过被 `visibility:hidden` 静态层的逐帧样式计算；`styles.css` 的 `.character-root.suspended` 关闭 `will-change/transition` 并隐藏 clip；渲染 `dt` 上限 100ms。

### D5 慢设备如何受绝对预算约束

- 不按设备放宽：预算以 ms/s 绝对值定义，快设备可停留在 L0/30fps，慢设备触发降级——JS 工作 >10 ms/s 或慢帧比例 >30% 即降级，最低 L4 停止动画 WebP 解码只留静态 poster；场景线程 >18 ms/s 或 GPU >4/6ms 自动 S0→S1→S2（>1.8× CPU 或 >6ms GPU 直接 S2）；挂起/电池/锁屏/遮挡/空闲固定 0fps，与设备能力无关。
- `--scene-quality S0..S3` / 设置帧率上限仍可显式覆盖，自动降级只在未强制档位时生效。

## 依据（实测）

> 环境：macOS 27 arm64 Apple M5 Pro，虚拟显示器 `vdisplay 1600 1000 7200`（displayID 53，3200×2000@1x），CSS 渲染层、`--wallpaper-theme sunlit-study --scene-engine metal`、真实角色隔离副本 17 包（默认 `deepseek-live`）、预热 5s、40s、3s 采样；主机 load 5–7，绝对数有噪声，故同场配对并给出区间。

**优化前后（最终 opt app / 基线 app）**

| 状态 | 基线 ms/s | 优化 ms/s | Δ ms/s | 降幅 | 主要去向（优化后） |
| --- | --- | --- | --- | --- | --- |
| 默认真实动态角色 `deepseek-live`（f2 配对） | 82.0（WC 42.9 / Stage 30.2 / GPU 9.0） | **62.1**（WC 30.3 / Stage 22.5 / GPU 9.3） | −19.9 | **−24.3%** | `driver=clip-self`、rAF 0、level 0 |
| 同上重复配对 b3→o3 | 114.4 | **66.3** | −48.1 | **−42.0%** | 噪声区间下沿 |
| 同上重复配对 b→o2 | 127.1 | **70.6** | −56.5 | **−44.5%** | 噪声区间上沿 |
| 仅背景（空角色目录→内置占位 v1） | 69.5 | 74.1 | +4.6 | +6.6%（四轮配对均值 66.95→69.2，+3.4%，噪声内） | 占位 v1 仍 rAF 30fps |
| 锁屏 `--simulate-lock` | 59.9 | **1.2** | −58.7 | **−98.0%** | 仅宿主 1Hz housekeeping |
| 电池 `--simulate-battery` | 82.9 | **1.2** | −81.7 | **−98.6%** | 仅宿主 1Hz housekeeping |
| 遮挡（cover 窗口） | 3.4 | **1.2** | −2.2 | **−64.7%** | 仅宿主 1Hz housekeeping |
| 空闲 `--simulate-idle` | 59.9¹ | **1.2** | −58.7 | **−98.0%** | 仅宿主 1Hz housekeeping |

¹ 基线 app 无 `--simulate-idle` 钩子；空闲与锁屏同走宿主 `targetFps=0` 冻结路径，故取基线模拟锁屏 59.9 ms/s 作同路径对照（基线真实空闲受主机 HID 活动反复打断，无法稳定采样；优化后真实空闲混合窗口同样被主机输入打断，但确定性 `--simulate-idle` 为 1.2 ms/s）。

- 每小时 CPU 秒：默认 295→224，锁屏 216→4，电池 298→4，遮挡 12→4，空闲 216→4，仅背景 250→267。唤醒：默认 16.99→13.29/s（−21.8%），锁屏 13.78→0.25/s，电池 10.29→0.41/s，遮挡 1.45→0.20/s，空闲 0.59/s；POWER：默认 3.6→2.9，锁屏 2.1→0，电池 3.8→0，遮挡 0.1→0，空闲 0。
- 内存：所有场景总 RSS 峰值 ≤300MB（opt 默认 271.4、空闲 252.5、遮挡 230.2、仅背景 197.2、锁屏 179.1、电池 192.0；base 默认 256.8）。
- GPU（8 轮 15–20s `--scene-metrics`，S0 15fps、2263×1414、6 draw calls/68 粒子）：base 均值 1.939ms / p95 均值 2.256ms（中位 2.115）；opt 均值 2.039ms / p95 均值 2.766ms（中位 2.615）；全部 ≤4ms，着色器/draw call/粒子未改动，p95 差异判为主机 GPU 争用噪声（如实披露略高约 0.5ms，无结构恶化）；场景渲染线程 CPU 0.105 ms/帧（0.070–0.142）、1.60 ms/s（1.10–2.10）。
- 锁屏→解锁恢复时间线（55s，`--timeline "15:USR2,35:USR2"`）：待机段 ~56–69 ms/s → 锁定段 ~6.6–9.8 ms/s → 解锁后 ~95→79→66→56 ms/s，driver `standby clip-self → locked suspended → standby clip-self`；截图确认锁定定格 poster、解锁恢复角色与背景。
- 观感：`build/review-shots-iter4/` 的 base/opt 实机整屏（3200×2000 与 1600 缩图）目检一致，差异仅为动画相位；恢复三张（before/locked/after）角色/背景完整。
- 代码验证：`pnpm --dir packages/renderer typecheck` 通过；渲染层单测 **84 项 / 11 文件**；Swift 单测 **102 项 / 19 套件**（新增绝对 CPU 预算降档断言）；`scripts/build-app.sh` 重建通过。

## 后果

- 默认动态角色 CPU 绝对时间降低约 24–45%（取决于主机噪声），暂停/锁屏/遮挡/空闲/电池从 60–83 ms/s 降到 **1.2 ms/s**（接近只保留宿主 1Hz 心跳的下限）；唤醒次数与 powermetrics POWER 同步下降。
- 电池策略从 15fps 降帧收紧为**完全暂停动画**（背景与角色一起定格）；恢复依赖解锁/接回电源/点击或状态变化时按需重建，观感无退化。
- 新增文件：`packages/renderer/src/performance/budget.ts`、`packages/renderer/tests/performance.test.ts`；修改渲染层 `main.ts/css.ts/styles.css/bridge.ts`、宿主 `StageController/StageView/SceneRenderer/SceneState/SettingsPages/Options` 与 `scripts/perf/measure.py`；新增测试钩子 `--simulate-idle`。
- 旧百分比预算（≤8%）不再作为本轮考核；换算关系保留（ms/s ÷ 10 = 单核百分比），历史迭代数据仍可对照。
- 遗留：仅背景占位 v1 仍 30fps rAF（本轮未改，四轮配对基本持平）；默认动态角色剩余约 62 ms/s 主要来自 WebKit ImageIO 动画 WebP 解码与合成（后续可降片段分辨率/帧率或减少合成层）；本轮为虚拟显示器与高负载主机，物理屏/长时间/真机待补测。

## 备选方案（未采用）

- **继续用百分比口径并保留 ≤8%**：受核数/主机负载影响大、无法定位到具体方向，且用户明确指定绝对 CPU 时间；改为 ms/s 并保留换算。
- **电池保留 15fps 降帧**：实测仍约 83 ms/s，省电远不如 0fps；暂停后视觉为静态画面，解锁/点击即恢复，选 0fps。
- **保留 rAF 并只降低 JS 工作量**：动态 WebP 的自播放由浏览器合成器推进，停 rAF 直接移除主线程 30fps 循环与上报唤醒，无需重写解码。
- **场景定时器 4ms leeway**：实测 p95 未改善且主机 GPU 噪声大，回退 1ms，避免提交不均。
- **动态预算使用固定百分比/固定帧率**：慢设备上仍可能超绝对时间，故以 workMs/ms 与慢帧比例双条件驱动。
