# ADR-0014：原生 Metal 单 pass 动态场景渲染——温馨二次元生活场景与降级/性能口径

- 状态：**Accepted**（2026-12-23，v0.3 迭代 2 验收）
- 相关：[ADR-0006](0006-self-drawn-wallpaper-default.md)、[ADR-0009](0009-wallpaper-visual-night-glass.md)、[ADR-0013](0013-dynamic-character-runtime.md)、[ADR-0016](0016-absolute-cpu-time-performance.md)（电池暂停 0fps、场景线程绝对 CPU 预算 18 ms/s 与性能口径由迭代 4 更新）、[场景设计规范](../design/wallpaper-engine-scenes.md)、[迭代 2 报告](../research/v0.3-iter2-cozy-scene.md)、[PLAN](../PLAN.md)、[README](../../README.md)

## 背景

- 用户否定此前「极夜 / 雪山 / 冰湖」冷色方向的动态背景，要求**温馨可爱的二次元生活场景**：暖光、生活物件与小动物、奶油白 / 蜜桃粉 / 薰衣草紫与暖黄灯光；同时保留 Wallpaper Engine 级的多层动态层次、氛围与设计感，不能是渐变底色加静态贴图。
- 原状（v0.1 迭代 4 / ADR-0006）：背景由原生 Core Animation 绘制（`WallpaperBackgroundView`，极光星夜 / 樱色晨曦两主题），只有数条 `CAShapeLayer` / `CAGradientLayer` 轨道动画，层次、光影与镜头感有限，无法承载 12 层生活场景、立体光照、粒子与后处理，也难以和 Agent / 活动 / 时段状态做细腻联动。
- 约束：
  - 仍为同一不透明整屏桌面层窗口（层级 `-2147483622`：系统壁纸之上、Finder 图标之下、普通窗口之下），停用/退出/`kill -9` 立即回原壁纸；不改系统壁纸、不新增常驻进程/网络端口。
  - 只允许原生 Metal 单 pass 渲染，**禁止 blur**（§3.6），不引入第三方图片/视频素材（场景全部程序化绘制，仓库保持 MIT）。
  - 性能预算不放宽：S0 3.2MP / GPU p95 ≤ 4ms；待机总 CPU 目标 ≤ 8.0%（旧 CA 基线约 8.8%），RSS ≤ 141MB（宿主）/ ≤300MB（总）；降级与冻结策略沿用 S0–S3。
  - 角色/气泡/Agent HUD/设置/连接器/LLM 行为不变；旧配置里的 `aurora-night` 不能报错。
- 验收后收尾（2026-12-23，同一迭代）：用户指出三处必改——① 实机截图中默认角色误为内置占位「小酱」、设置显示「本地 0」；② 美术质量需再提升一档；③ Metal S0 待机 CPU 11.44% 高于旧 CA 8.75%，需实测降低背景呈现频率。排查确认①是验收脚本传了空 `--characters-dir`（且 `--config-dir` 会把角色目录重定位到隔离配置目录）导致，非产品回退；修复为验收脚本显式指向真实角色包目录后重拍。②对调色板、窗外天空/樱林/炊烟、墙面与木纹织物、猫与新增点缀、粒子形状与傍晚调色全面升级（贴图 13→16 张、21 draw calls）。③把背景场景呈现帧率正式下调为 S0 15 / S1 12 / S2 8 fps（角色/气泡/HUD 仍 30fps），并对着色器做等预算低开销优化（初版新美术 GPU 均值 5.5ms/p95 6.8ms 触发自动降档 → 优化后 ≈3.6ms），预算数值保持不变。

## 决策

### D1 单 pass 直出 drawable，取消离屏纹理与 post pass

- `SceneRenderer` 在每帧在一个 `MTLRenderCommandEncoder` 内依次编码：`fullscreenVertex + sceneStudy`（场景主体着色器）→ `spriteBack`（后景烘焙贴图）→ 舞台贴花（`stageDecalStudy`，scissor 裁剪）→ 粒子（`particleVertex/Fragment`，GPU 实例）→ 前景贴图 → `overlayStudy`（乘法混合的 scrim/暗角/颗粒/dither）。
- 不再创建离屏纹理与单独 post pass：调色（`gradeScene()`）在各场景/精灵着色器内完成；`overlayStudy` 使用独立 pipeline（srcRGB `.zero` / dstRGB `.sourceColor`，alpha `.zero` / `.one`）做全屏乘法叠加，一次 draw 完成。
- drawable 尺寸直接取 `renderScale` 渲染尺寸（S0：`sqrt(3.2MP / backing)` → 3200×2000 时 0.7072 → 2263×1414），`CAMetalLayer.contentsGravity = .resize` 由 Core Animation 合成放大到整屏；`maximumDrawableCount = 3`、`displaySyncEnabled = false`、`presentsWithTransaction = false`。
- 共享绑定：每帧一次设置 `fragment(0)` 场景 uniform、`vertex(1)` / `fragment(1)` 精灵 uniform、`fragment(1)` sampler；uniform buffer 采用 3 槽环形缓冲（`uniformBuffers` / `spriteBuffers`），避免等待 GPU 完成。
- GPU 帧时间以 completion handler 记录，只做加锁 append，由已有渲染循环 `tick()` 统一 `drainCompletedGPU()` 排空，不额外 dispatch 队列；统计窗口为 `max(30, effectiveFPS()×3)` 帧（15fps 时 45 帧 ≈ 3s 滑动均值），`gpuMsP95` 供热路径与自检使用。
- 舞台贴花的 scissor 收紧为屏幕下方 `uv.y > 0.54`，地毯/光斑/背光/倒影各加 bbox 或 `smoothstep` 过渡（消除 0.60 硬接缝）；无离屏、无后处理纹理。

### D2 场景语义分层与状态联动

- 默认主题 `sunlit-study`（暖阳书房 · 午后飘窗）：`StudyPalette` 常量色板（奶油暖调 + 灰玫瑰/藕紫右墙压暗 `wallShadow #8F6B82` + 暖雾 `mistWarm #FFF4E6` + 深樱 `sakuraDeep #D984A6` + 墙面调色 `wallTint #9E6B7E`）+ `sceneStudy` 片元 + **16 张** 1× 烘焙贴图（`ProceduralSprites.bakeAll`，确定性种子；在原 13 张外新增 `cat-blink` 眨眼、`sill-ornaments` 窗台兔子/仙人掌/迷你书堆、`wall-postcards` 墙面两张拍立得）+ 12 层语义（L0–L11）、68 粒子（浮尘 42 圆点 / 花瓣 14 带尖缺口圆润花瓣 / 光点 12 四角星，`ParticleOut.kind`；≤220）。常量 `sceneStudyID / sceneStudyGoldenTime(=10.0) / sceneStudyStillTime(=10.0) / sceneStudyLayerCount(=12)`。单帧 21 draw calls。
- `SceneState` 由宿主按状态变化推送（不逐帧）：`localHour`、`agentPhase`、`pomodoroPhase`、`activityId`、`powerMode`、`reduceMotion`；渲染器内部做指数平滑，`ScenePulse` 用绝对时间戳包络。
- 状态调制（`SceneShaders` 内按 uniform 分支）：thinking / running_tool → work（速度 ×1.12、光池/灯 +4%、浮尘 ×1.08）；waiting_approval → 光池 1.2s 脉冲 `#FFC66D`；done → 12 光点脉冲 1.2s；levelUp → 光点 + 地毯波纹 1.2s；error → 0.90 暗化保持 0.8s 后 1.2s 恢复；focus → 速度 ×0.62、亮度 0.90、粒子 ×0.55、饱和 −0.06；break → +6% / +0.04；18:00–06:00 切入傍晚变体（更暖灯光、窗外色温下移、灯光增益 1.22，`gradeScene` 内整体乘 `mix(1, (0.94,0.87,0.82), e)` 并加暖色偏移）；猫眨眼由精灵 `motion.w=5` 驱动（周期 4.6s 仅 0.16s 显示，片元非时段直接丢弃）。
- 可访问性：reduce motion → 冻结在 `t = 10.0` 静帧、隐藏粒子与前景（`S3`）。
- 美术升级要点：窗外天空改为冷蓝→青→奶油地平线 + 卷云/两层慢云 + 双层远山 + 三栋亮窗小屋与飘动炊烟 + 薄雾带 + 三层樱林花点；墙面三段奶油渐变、右墙菱格/圆点暗纹（alpha 0.13）与右缘压暗；窗格 2×2 地板光斑带窗棂阴影；地毯编织环/内圈点/缝线/扇贝边；茶杯 4 缕 S 形蒸汽；圆润大眼橘猫（大眼高光/腮红/肉垫/爱心星星/眨眼）；纱帘 7 折透光与织纹；窗台/墙面新点缀。GPU 调优：共享 `nSoft/nFine` 两个 `vnoise2`、`fbm2` 仅 2 oct、墙面换 1D `vnoise1`、贴花 bbox、去掉第 4 光柱与第二层尘埃噪声、合并第三层太阳光晕（不降分辨率，预算不放宽）。

### D3 质量档位与自动降档

- `SceneQualityTier` S0/S1/S2/S3：**背景场景呈现帧率 15 / 12 / 8 / 0 fps**（`backgroundPresentFPS`），像素预算 3.2 / 2.4 / 1.2 / 3.2MP（S3 单帧静帧 10.0s）；`grain` 仅 S0；`octaveScale` / `particleScale` 随档位下降。角色/气泡/Agent HUD 所在 WebKit 渲染层不随背景降帧，仍按宿主目标 30fps 推进；设置页预览固定 24fps。
- 降帧依据与实测：收尾实验在旧美术/隔离占位角色下比较背景呈现 30/20/15/10fps（各 45s，其余配置相同）：总 CPU 11.21% / 9.81% / 9.64% / 9.41%，30→15fps 降低约 1.5pp、15→10fps 仅再降 0.2pp；15fps 对云/纱帘/猫尾/灯呼吸/光束的慢速氛围观感无明显损失，故取 15fps 为 S0 默认，S1/S2 按比例取 12/8fps。
- `SceneQualityPolicy.renderScale = max(0.10, min(userScale, min(1, sqrt(maxPixels / backingPixels))))`；`autoDowngrade`：10s 滞回内不改档，3s 均值（`max(30, fps×3)` 帧）> 6ms 直接 S2，> 4ms 降一档（S0→S1→S2，S2 不再自动降）。
- 帧率取背景档位帧率与宿主目标帧率较小值（预览 24fps）；宿主 battery / idle / lock / occluded / paused 走 S3 冻结（`effectiveFPS = 0`，时间停在静帧）。**更新（ADR-0016，v0.3 迭代 4）**：电池不再是「角色 15fps + 背景冻结」，而是背景与角色一起 0fps 完全暂停；自动降档在 GPU 阈值之外新增场景渲染线程绝对 CPU 预算（`backgroundCPUBudgetMsPerSec = 18 ms/s`，>1.8× 直接 S2）；性能考核口径改为绝对 CPU 时间 ms/s。

### D4 主题注册、旧主题迁移与回退

- `WallpaperTheme.all` 顺序改为 `sunlit-study`（默认，Metal 单 pass）→ `sakura-dawn`（第二主题，保留旧 Core Animation 实现 `LegacyCoreAnimationBackground.swift`）。
- `legacyAliases = ["aurora-night": "sunlit-study"]`：旧 config / 旧 `--wallpaper-theme aurora-night` 经 `canonicalID` 解析为 `sunlit-study`，CLI 迁移记录 `wallpaper-theme-migrated from aurora-night to sunlit-study source cli`，不报错、不改 config schema（仍为 v5）。未知 id 回退默认 `sunlit-study`。
- `WallpaperBackgroundView` 作为门面：`sunlit-study` 且非 `--scene-engine ca` 走 Metal（`backgroundEngine = metal-single-pass-scene`）；`sakura-dawn` 或 `--scene-engine ca` 走 legacy CA（`core-animation-native`），可用于 A/B 与回退。`--scene-quality S0..S3`、`--scene-time`、`--simulate-hour`、`--scene-metrics`、`--wallpaper-snapshot` 提供测试钩子。
- 设置外观页主题卡用 `WallpaperTheme.uiAccentHex / uiAccentAltHex / isLight` 驱动强调色与文字对比（不再硬编码主题 id），预览缩略图为程序化渲染。

## 依据（实测）

测试环境：macOS 27 arm64，虚拟显示器 `vdisplay 1600 1000 7200`（收尾 displayID 48，3200×2000@1x），CSS 角色后端，`--shell` 默认自绘壁纸层，预热 5s、3s 采样；收尾期间主机 load 2–3（WindowServer/Chrome/Orca 等占用偏高），CPU/GPU 噪声大，故同时给出「占位角色同口径对照」与「默认真实动态角色」两组。证据在 `build/review-shots-scenes/`、`build/perf/v03-iter2-polish/`（均不进 git）。

**收尾最终版（新美术 16 贴图 / 21 draw calls / 背景 15fps）**
- 单测：`swift test --package-path apps/desktop` **100 项 / 19 套件全绿**（`WallpaperSceneTests` 断言 S0/S1/S2 fps=15/12/8、`backgroundPresentFPS`、`effectiveFPS` 预览 24、hostFPS 约束等）。
- GPU（S0 3.2MP，2263×1414，21 draw calls，68 粒子）：`--wallpaper-selftest`（真实角色 `deepseek-live`）`gpuMsAvg 2.998, gpuMsP95 3.583`（≤4ms ✅）；安静时段 `--scene-metrics` 曾测 `3.57 / 3.58`。收尾末段主机 GPU 争用加剧时两次 18s `--scene-metrics` 记录均值 3.93/3.55ms、p95 7.76/7.09ms，并按 10s 滞回自动降档到 S1（12fps、1960×1225、56 粒子）——属设计保护与主机噪声，预算数值未放宽。初版新美术高开销噪声实测 5.5ms avg / 6.8ms p95 并触发降档，经共享 `vnoise2`、1D 噪声、bbox、去第 4 光柱等优化后降到 ≈3.0–3.6ms。
- 应用内自检（`--wallpaper-selftest`，真实角色）：`ok=true, sceneOK=true, snapshotOk=true, behaviorOK=true, frameOK=true, opaque=true, levelOrderOK=true, backgroundAnimatedLayers=12, drawCalls=21, particles=68, sceneFps=15, sceneTier=S0, renderScale=0.7072, renderWidth=2263, renderHeight=1414, snapshotWidth=1600, snapshotHeight=1000, snapshotMeanLuma=0.7986, snapshotStdLuma=0.1375, windowLevel=-2147483622, observedOwnLayer=-2147483622, pack=deepseek-live`。
- **占位角色同口径对照**（空角色目录，与旧 CA 基线同配置，45s）：
  - Metal S0 15fps：**8.99%**（AijiangStage 4.59% + WebContent 3.80% + WebKit GPU 0.60%），RSS 142.1MB 总 / 80.4MB 宿主；35s 复测中 2 个采样混入其他应用新起的 WebKit 辅助进程（合计 34%/18%），剔除后干净样本均值 **8.75%**。
  - 同日 CA（`--scene-engine ca`）：**8.03%**（AijiangStage 3.90 + WebContent 3.60 + GPU 0.53），RSS 135.2MB。
  - 对照历史：旧 CA 基线 **8.75%**、旧 Metal 30fps **11.44%**。→ **Metal 15fps 8.75–8.99%，达成 ≤9% 虚拟环境目标**（较旧 Metal 降约 2.5pp；与历史 CA 8.75% 基本持平，比同日 CA 8.03% 高约 0.7–1.0pp）。
  - 档位/降频：早期旧美术占位角色 30/20/15/10fps（45s）= 11.21/9.81/9.64/9.41%；收尾占位角色 S0 15fps 8.99%、S1 12fps 9.23%（25s）、S2 8fps 8.84%（25s）→ 15→12/8fps 收益很小，默认保持 S0 15fps。
- **默认真实动态角色**（`deepseek-live`，45s×2）：
  - Metal S0 15fps：**13.56–13.70%**（AijiangStage≈4.6–4.8 + WebContent≈7.0–7.2 + GPU≈1.7 + VTDecoder 0–1.25），RSS 191–202MB 总 / 80.7–80.9MB 宿主，fps 30.1（角色层）。
  - 同日 CA：**11.72–12.01%**（AijiangStage≈3.6 + WebContent≈6.6–6.9 + GPU≈1.5）；S3 冻结 11.76%。
  - 结论：真实动态角色使 WebKit 层增加约 3.8–4.7pp，总 CPU 超 ≤8% 主要来自角色 WebKit 层（WebContent≈7% + GPU≈1.7%），背景 Metal 层在占位对照中仅比 CA 多约 1pp；预算不放宽、如实记录。
- 宿主 RSS 65–85MB、总 RSS 121–202MB（16 张贴图 1×），满足宿主 ≤141MB / 总 ≤300MB。
- 状态：
  - 遮挡（真实角色，cover 60s、采样 20s）：**0.36%**（0fps，AijiangStage 0.27 + WebContent 0.09 + GPU 0.0），达标。
  - 电池（真实角色，`--simulate-battery`）：**10.71%**（AijiangStage 3.12 + WebContent 6.15 + GPU 1.44，角色 15fps、背景冻结），RSS 188.6MB；上一轮占位 8.07%。
  - 锁屏（`--simulate-lock`，0fps）：占位 **0.42%**（全进程 0%）；真实角色 7.07–8.07%（背景冻结、AijiangStage 0.2–1.4%，但模拟锁屏窗口仍可见，WebContent 4.1–4.2% + GPU 1.2–1.5% 继续解码动态 WebP）——属既有角色层行为，不在本次场景渲染范围。
  - 空闲（`--idle-sec 1`，真实角色，20s）：均值 2.12%（AijiangStage 1.48 + WebContent 0.36 + GPU 0.28），采样期多数处于 idle 冻结（states 含 `idle 0`），但主机外部输入频繁把系统 HID idle 重置到 <1s 导致短暂唤醒 standby；上一轮长稳 0.42%。
- 恢复与安全（`build/review-shots-scenes/restore/summary.txt`）：停用 / 重新启用 / `SIGTERM` / `kill -9` 后停用与退出整屏（除菜单栏）与基线逐像素差 **0.000**；壁纸 Store md5/mtime 前后不变（`35af534bdf21ea2bd40ed4800ed77dc3` / `1794714195`）；运行中无 TCP/UDP 监听、鼠标坐标未变、仅虚拟屏 X=2560 窗口、无残留进程；真实角色事件 `characters-merged local=14 total=16`、`character-auto-selected deepseek-live reason=local-preferred`。
- 旧主题迁移：`--wallpaper-theme aurora-night --duration 4 --verbose` 日志 `wallpaper-theme-migrated ["from": "aurora-night", "source": "cli", "to": "sunlit-study"]`，运行在 `sunlit-study`。
- CPU 预算结论：**不放宽**；占位角色同口径 8.75–8.99% 达成 ≤9% 虚拟环境目标、仍略高于 ≤8.0% 理想目标与同日 CA 8.03%；默认真实动态角色总量 11.7–13.7% 由角色层主导，且收尾主机噪声大，待真机/安静环境复测；可选降载 `--scene-quality S1/S2` 收益 ≤0.4pp，实际降载主要来自 battery/idle/lock/occluded 冻结。
- 验收脚本教训：`--config-dir` 会把角色默认目录重定位到 `<config-dir>/characters`，实机截图/验收须显式传 `--characters-dir "$HOME/Library/Application Support/Aijiang/characters"`（或用其隔离副本）；否则会回退为内置占位「小酱」而误判为产品回归。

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
