# ADR-0014：原生 Metal 单 pass 动态场景渲染——温馨二次元生活场景与降级/性能口径

- 状态：**Accepted**（2026-12-23，v0.3 迭代 2 验收）
- 相关：[ADR-0006](0006-self-drawn-wallpaper-default.md)、[ADR-0009](0009-wallpaper-visual-night-glass.md)、[ADR-0013](0013-dynamic-character-runtime.md)、[场景设计规范](../design/wallpaper-engine-scenes.md)、[迭代 2 报告](../research/v0.3-iter2-cozy-scene.md)、[PLAN](../PLAN.md)、[README](../../README.md)

## 背景

- 用户否定此前「极夜 / 雪山 / 冰湖」冷色方向的动态背景，要求**温馨可爱的二次元生活场景**：暖光、生活物件与小动物、奶油白 / 蜜桃粉 / 薰衣草紫与暖黄灯光；同时保留 Wallpaper Engine 级的多层动态层次、氛围与设计感，不能是渐变底色加静态贴图。
- 原状（v0.1 迭代 4 / ADR-0006）：背景由原生 Core Animation 绘制（`WallpaperBackgroundView`，极光星夜 / 樱色晨曦两主题），只有数条 `CAShapeLayer` / `CAGradientLayer` 轨道动画，层次、光影与镜头感有限，无法承载 12 层生活场景、立体光照、粒子与后处理，也难以和 Agent / 活动 / 时段状态做细腻联动。
- 约束：
  - 仍为同一不透明整屏桌面层窗口（层级 `-2147483622`：系统壁纸之上、Finder 图标之下、普通窗口之下），停用/退出/`kill -9` 立即回原壁纸；不改系统壁纸、不新增常驻进程/网络端口。
  - 只允许原生 Metal 单 pass 渲染，**禁止 blur**（§3.6），不引入第三方图片/视频素材（场景全部程序化绘制，仓库保持 MIT）。
  - 性能预算不放宽：S0 30fps / 3.2MP，GPU p95 ≤ 4ms；待机总 CPU 目标 ≤ 8.0%（旧 CA 基线约 8.8%），RSS ≤ 141MB（宿主）/ ≤300MB（总）；降级与冻结策略沿用 S0–S3。
  - 角色/气泡/Agent HUD/设置/连接器/LLM 行为不变；旧配置里的 `aurora-night` 不能报错。

## 决策

### D1 单 pass 直出 drawable，取消离屏纹理与 post pass

- `SceneRenderer` 在每帧在一个 `MTLRenderCommandEncoder` 内依次编码：`fullscreenVertex + sceneStudy`（场景主体着色器）→ `spriteBack`（后景烘焙贴图）→ 舞台贴花（`stageDecalStudy`，scissor 裁剪）→ 粒子（`particleVertex/Fragment`，GPU 实例）→ 前景贴图 → `overlayStudy`（乘法混合的 scrim/暗角/颗粒/dither）。
- 不再创建离屏纹理与单独 post pass：调色（`gradeScene()`）在各场景/精灵着色器内完成；`overlayStudy` 使用独立 pipeline（srcRGB `.zero` / dstRGB `.sourceColor`，alpha `.zero` / `.one`）做全屏乘法叠加，一次 draw 完成。
- drawable 尺寸直接取 `renderScale` 渲染尺寸（S0：`sqrt(3.2MP / backing)` → 3200×2000 时 0.7072 → 2263×1414），`CAMetalLayer.contentsGravity = .resize` 由 Core Animation 合成放大到整屏；`maximumDrawableCount = 3`、`displaySyncEnabled = false`、`presentsWithTransaction = false`。
- 共享绑定：每帧一次设置 `fragment(0)` 场景 uniform、`vertex(1)` / `fragment(1)` 精灵 uniform、`fragment(1)` sampler；uniform buffer 采用 3 槽环形缓冲（`uniformBuffers` / `spriteBuffers`），避免等待 GPU 完成。
- GPU 帧时间以 completion handler 记录，只做加锁 append，由已有渲染循环 `tick()` 统一 `drainCompletedGPU()` 排空，不额外 dispatch 队列；统计保留 120 帧，`gpuMsP95` 供热路径与自检使用。

### D2 场景语义分层与状态联动

- 默认主题 `sunlit-study`（暖阳书房 · 午后飘窗）：`StudyPalette` 常量色板 + `sceneStudy` 片元 + 13 张 1× 烘焙贴图（`ProceduralSprites.bakeAll`，确定性种子）+ 12 层语义（L0–L11）、68 粒子（浮尘 42 / 花瓣 14 / 光点 12，≤220）。常量 `sceneStudyID / sceneStudyGoldenTime(=10.0) / sceneStudyStillTime(=10.0) / sceneStudyLayerCount(=12)`。
- `SceneState` 由宿主按状态变化推送（不逐帧）：`localHour`、`agentPhase`、`pomodoroPhase`、`activityId`、`powerMode`、`reduceMotion`；渲染器内部做指数平滑，`ScenePulse` 用绝对时间戳包络。
- 状态调制（`SceneShaders` 内按 uniform 分支）：thinking / running_tool → work（速度 ×1.12、光池/灯 +4%、浮尘 ×1.08）；waiting_approval → 光池 1.2s 脉冲 `#FFC66D`；done → 12 光点脉冲 1.2s；levelUp → 光点 + 地毯波纹 1.2s；error → 0.90 暗化保持 0.8s 后 1.2s 恢复；focus → 速度 ×0.62、亮度 0.90、粒子 ×0.55、饱和 −0.06；break → +6% / +0.04；18:00–06:00 切入傍晚变体（更暖灯光、窗外色温下移、灯光增益 1.22）。
- 可访问性：reduce motion → 冻结在 `t = 10.0` 静帧、隐藏粒子与前景（`S3`）。

### D3 质量档位与自动降档

- `SceneQualityTier` S0/S1/S2/S3：30fps/3.2MP、24fps/2.4MP、15fps/1.2MP、0fps 冻结（静帧 10.0s）；`grain` 仅 S0；`octaveScale` / `particleScale` 随档位下降。
- `SceneQualityPolicy.renderScale = max(0.10, min(userScale, min(1, sqrt(maxPixels / backingPixels))))`；`autoDowngrade`：10s 滞回内不改档，3s 均值 > 6ms 直接 S2，> 4ms 降一档（S0→S1→S2，S2 不再自动降）。
- 帧率取档位帧率与宿主目标帧率较小值；宿主 battery（15fps 背景冻结）/ idle / lock / occluded / paused 仍走 S3 冻结（`effectiveFPS = 0`，时间停在静帧）。

### D4 主题注册、旧主题迁移与回退

- `WallpaperTheme.all` 顺序改为 `sunlit-study`（默认，Metal 单 pass）→ `sakura-dawn`（第二主题，保留旧 Core Animation 实现 `LegacyCoreAnimationBackground.swift`）。
- `legacyAliases = ["aurora-night": "sunlit-study"]`：旧 config / 旧 `--wallpaper-theme aurora-night` 经 `canonicalID` 解析为 `sunlit-study`，CLI 迁移记录 `wallpaper-theme-migrated from aurora-night to sunlit-study source cli`，不报错、不改 config schema（仍为 v5）。未知 id 回退默认 `sunlit-study`。
- `WallpaperBackgroundView` 作为门面：`sunlit-study` 且非 `--scene-engine ca` 走 Metal（`backgroundEngine = metal-single-pass-scene`）；`sakura-dawn` 或 `--scene-engine ca` 走 legacy CA（`core-animation-native`），可用于 A/B 与回退。`--scene-quality S0..S3`、`--scene-time`、`--simulate-hour`、`--scene-metrics`、`--wallpaper-snapshot` 提供测试钩子。
- 设置外观页主题卡用 `WallpaperTheme.uiAccentHex / uiAccentAltHex / isLight` 驱动强调色与文字对比（不再硬编码主题 id），预览缩略图为程序化渲染。

## 依据（实测）

测试环境：macOS 27 arm64，虚拟显示器 `vdisplay 1600 1000 7200`（displayID 47，3200×2000@1x），CSS 角色后端，`--shell` 默认自绘壁纸层，预热 5s、3s 采样；证据在 `build/review-shots-scenes/`、`build/perf/scenes/`（均不进 git）。

- 单测：`swift test --package-path apps/desktop` **100 项 / 19 套件全绿**（新增 `WallpaperSceneTests`：主题/常量/wire 映射/档位策略/uniform 布局/Options 解析/shader 源码/黄金帧亮度/动画差异/傍晚/专注/reduce motion 冻结/legacy CA 仍可构建）。
- 渲染 GPU（S0，renderScale 0.7072，2263×1414，18 draw calls，68 粒子）：两次最终 `--scene-metrics` 采样 `gpuMsAvg 2.102 / 2.219`，`gpuMsP95 3.738 / 3.722`（≤4ms ✅）；自检 `gpuMsAvg 2.231, gpuMsP95 3.819`；30fps 稳定（20s 601 帧 / 16s 479–482 帧）。
- 应用内自检（`--wallpaper-selftest`）：`ok=true, sceneOK=true, snapshotOk=true, sceneId=sunlit-study, windowLevel=-2147483622, observedOwnLayer=-2147483622, snapshotMeanLuma=0.798, snapshotStdLuma=0.133`；无网络、仅虚拟屏 X=2560 窗口。
- 待机总 CPU（60s，`metal60`）：**11.44%**（AijiangStage 6.67% + WebContent 5.13% + WebKit GPU 0.51%），RSS 160.5MB（总）、AijiangStage 76.9MB；同日对照旧 CA（`ca60-aurora`）**8.75%**（AijiangStage 3.18% + WebContent 5.29% + GPU 0.53%），RSS 144.4MB、AijiangStage 66.1MB。
- 归因实验（同环境同一脚本）：
  - `clear-only`（Metal 每帧仅清屏到 drawable，不跑场景/精灵/粒子）：AijiangStage **6.74%**、总 12.02%，与完整场景 6.67% 持平 → AijiangStage CPU 增量来自虚拟显示器逐帧 Metal drawable 呈现固定成本，与场景负载无关。
  - `present-only`（仅提交空命令缓冲）：AijiangStage 4.26%、总 10.33%；`skip-render`（跳过渲染仅走计时器/状态）：AijiangStage 4.25%、总 10.03% → 定时器/状态路径无额外成本。
  - 金属渲染线程自身实测 ≈0.2ms/帧（≈0.6% CPU）。
- 档位对照：`--scene-quality S1` 总 10.10%（AijiangStage 6.03%）、`S3` 总 9.44%（AijiangStage 4.27%）；`displaySyncEnabled=true` 会使 GPU 计时含垂直同步等待并触发自动降档到 S1，故保持 `false`；`maximumDrawableCount=2` 时 p95 偶发 4.4–4.7ms，改 3 后稳定 3.72–3.82ms。
- 电源/空闲/锁屏/遮挡：`idle` 0.42%（0fps 冻结）、`lock` 0.50%（0fps）、`occluded` 0.43%（0fps）、`battery`（`--simulate-battery`，15fps 角色/背景冻结）总 **8.07%**（AijiangStage 3.01% + WebContent 3.62% + GPU 0.60%），RSS 187.4MB。均达标。
- 恢复与安全（`build/review-shots-scenes/restore/summary.txt`）：停用 / 重新启用 / `SIGTERM` / `kill -9` 后停用与退出整屏（除菜单栏）与基线逐像素差 **0.000**；壁纸 Store md5 与 mtime 前后不变（`35af534bdf21ea2bd40ed4800ed77dc3`）；运行中无 TCP/UDP 监听、鼠标坐标未变、仅虚拟屏 X=2560 窗口、无残留进程。
- 旧主题迁移：`--wallpaper-theme aurora-night` 启动日志 `wallpaper-theme-migrated from aurora-night to sunlit-study source cli`，运行在 `sunlit-study`。
- CPU 预算偏差：Metal S0 总 CPU 11.44% 高于旧 CA 8.75% 与旧基线约 8.8%，超出 ≤8.0% 目标约 3.4pp；归因于虚拟显示器逐帧呈现路径固定成本（clear-only 即 6.74%）。**预算不放宽**，如实记录，待真机/安静环境复测；可选降载为 `--scene-quality S1/S2` 或沿用空闲/电池/锁屏冻结。

## 后果

- 默认壁纸升级为 12 层、68 粒子、带光影/调色/时段/状态联动的温馨二次元生活场景；旧 CA `sakura-dawn` 保留为第二主题与 `--scene-engine ca` 对照/回退。
- `sunlit-study` 场景由 Swift 常量 + 内联 MSL 实现（尚无外部 JSON 加载器）；后续场景（`cozy-lamp` / `seaside-dusk` / `sakura-dawn` Metal 化）按同一 `SceneRenderer` 接口扩展。
- 新增 CLI 测试钩子与指标输出，可继续用于后续场景验收；`--scene-metrics` 输出 `engine/sceneId/tier/renderScale/renderWidth/renderHeight/drawableWidth/drawableHeight/fps/frames/gpuMsAvg/gpuMsP95/drawCalls/particles/foregroundVisible/snapshotOk`。
- 仓库仍无第三方素材；新增代码仅 Swift/Metal 源码与测试。

## 备选方案（未采用）

- **保留 CA 图层继续加层**：无法实现三维光照、粒子、调色与后处理，层次与镜头感不足；仅作为第二主题与回退保留。
- **双 pass（离屏纹理 + post pass）**：多 12.8MB 离屏纹理与 6.4MP 采样，违背单 pass 目标且增加带宽；改为调色内联 + 乘法 overlay。
- **WKWebView 内 WebGL2/Canvas2D**：待机 CPU 偏高（WebGL 约 12% 且需 CPU 合成），不符合预算。
- **预渲染视频循环**：体积大、缺乏状态响应与时段变化，且与「程序原创、无第三方素材」边界冲突。
- **`displaySyncEnabled=true`**：GPU 计时包含垂直同步等待，触发误降档；保持 `false`。
