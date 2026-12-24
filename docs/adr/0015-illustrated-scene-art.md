# ADR-0015：AI 精绘插画主背景 + 动态层叠加（默认场景 sunlit-study 美术升级）

- 状态：**Accepted**（2026-12-24，v0.3 迭代 3）
- 相关：[ADR-0014](0014-metal-single-pass-scene-rendering.md)、[ADR-0006](0006-self-drawn-wallpaper-default.md)、[ADR-0013](0013-dynamic-character-runtime.md)、[ADR-0016](0016-absolute-cpu-time-performance.md)（绝对 CPU 时间口径、电池暂停与场景线程预算由迭代 4 更新）、[场景设计规范](../design/wallpaper-engine-scenes.md)、[角色一致性流程](../design/character-consistency-pipeline.md)、[迭代 3 报告](../research/v0.3-iter3-illustrated-scene.md)、[README](../../README.md)

## 背景

- 用户反馈：默认场景「暖阳书房」虽然已是 12 层/68 粒子的 Metal 单 pass 动态场景，但主视觉仍由程序化矢量绘制（`SceneShaders.swift` 全屏片元 + `ProceduralSprites.swift` 16 张烘焙贴图）构成，「太多是 SVG 之类画的，有点太 AI 了」；要求**背景绘图与部分角色部件改用 MiniMax 画图模型生成的二次元插画**，把程序化矢量风升级为 AI 精绘插画 + 动态层叠加。
- 约束：
  - 用 MiniMax 图片生成模型产出高品质二次元插画（非写实、非扁平矢量）：温馨可爱生活感（奶油暖色房间、大飘窗与纱帘、窗外蓝天卷云/樱林/小镇屋顶、阳光光柱、窗台睡橘猫、书架彩灯、风铃、拍立得/小挂画、茶几茶点与绿植、右下角预留角色站位）；16:10 横构图、高分辨率、无水印/文字/UI、不含第三方角色。
  - 壁纸必须仍然在动、不是静态图：保留/精修动态层（光柱浮尘、纱帘轻摆、云影、猫小动、蒸汽、灯/彩灯呼吸、舞台光池、时段过渡），避免生成背景与动态层风格割裂。
  - 不改原壁纸保障/窗口层级/角色与气泡 HUD 行为；虚拟显示器测试、不在主屏弹窗、不动鼠标；不写 `~/Downloads`。
  - 生成素材自制无版权问题、不含第三方角色；公开仓库可提交原创生成背景图，但控制体积（单张 ≤2–3MB），源文件留 `build/art-source/` 不进 git。
  - 性能不放宽：背景静态化/少量纹理后 CPU 应不高于现状（对照基线：占位角色 Metal 15fps 8.75–8.99%；默认真实动态角色 11.7–13.7%），GPU p95 ≤4ms；宿主 RSS ≤141MB / 总 RSS ≤300MB。

## 决策

### D1 主背景改为 AI 精绘插画三时段同构图变体，程序化场景保留为回退

- 用 MiniMax 图片生成（`connector__matrix__generate_image`，4K / 16:10 / JPEG）先文生图 5 张候选（2 组提示词），评估后选 `study-afternoon-v1-1`（窗台正中天然有圆软垫可放睡猫、右下圆形地毯正好承接角色锚点 `(0.78, 0.925)`、暖奶油色调最治愈、无文字/水印/人物）。
- 以选定午后图为参考图做同构图换光（编辑路径）：`dusk.jpg`（黄昏晚霞 + 落地灯/彩灯暖光）、`night.jpg`（星空弯月 + 暖灯氛围），家具/窗帘/视角一致；另以午后图为画风参考生成睡橘猫贴图（白底 PNG）并用 `remove_image_background` 抠成透明 `cat.png`。
- 物化资源入仓库 `resources/scenes/sunlit-study/`：`afternoon.jpg` / `dusk.jpg` / `night.jpg`（2560×1600 JPEG q86，约 1.20 / 1.01 / 0.91 MB）+ `cat.png`（720×523 透明 RGBA，0.57 MB），合计 **3.68 MB**；源图（4K 原始/抠图/3200×2000 版本）与 `generation-log.json` 留 `build/art-source/`（gitignored）。
- `scripts/build-app.sh` 将 `resources/scenes/` 拷入 `Aijiang.app/Contents/Resources/Scenes/`；`IllustratedSceneAssets` 定位顺序：`AIJIANG_SCENE_DIR` → bundle `Resources/Scenes` →（仅非 .app 开发/单测）可执行文件上溯仓库 `resources/` 与 `#filePath` 兜底。**任一资源缺失自动回退**到原 `sceneStudy` + 16 张程序化贴图路径（`artMode="procedural"`），自检/降级接口不变。

### D2 动态层叠加：着色器光效 + 独立猫精灵 + 贴花 + GPU 粒子

在插画之上用 Metal 单 pass 继续叠真实动态（同一渲染器/同一 drawable/无离屏/无 blur）：

1. **三时段交叉淡化**：`SceneTimeOfDay.weights(hour:)` 平滑权重（05–07 夜→午后、16–18 午后→傍晚、19:30–21 傍晚→夜晚），三张底图按权重混合于 `sceneIllustrated`；`--simulate-hour` 可验证，旧程序化路径仍用二元 evening。
2. **底图微动**：约 ±0.5% 呼吸缩放（27s）+ 48s/36s 慢速镜头漂移。
3. **窗内云影/天光流动**：窗格蒙版驱动柔和明暗漂移与暖光闪动（14s 级周期）。
4. **纱帘轻摆**：左右帘区域局部 UV 水平形变（7.4s + 3.9s 双频）+ 织物受光高光呼吸。
5. **阳光光柱**：3 束带噪声浮尘调制与慢闪的斜射光束，午后/傍晚/夜间强度不同（夜间转为微弱月光）。
6. **落地灯呼吸光晕**（5.2s）、**书架彩灯 7 颗各自闪烁**（2.9–5.4s 互质周期）、**风铃小闪光**（4.6s）。
7. **睡猫独立精灵**：`cat.png` 作为 `BakedSprite` 落在窗台圆软垫（`IllustratedSceneLayout.catRect`），新增精灵动态模式 6：底边锚定呼吸缩放 ±2.4%（4.8s）+ 尾巴微摆；`spriteFragment` 按 `cam.x/cam.y` 时段权重做黄昏偏暖/夜间压暗着色；猫下有贴花接触阴影。
8. **舞台与氛围贴花** `stageDecalIllustrated`：角色脚下光池/接触阴影/背后轮廓光/倒影/等待脉冲/升级波纹（锚点 `(0.78, 0.925)` 落在插画地毯上）、木地板窗光微流动、茶杯 4 缕 S 形蒸汽（傍晚/夜晚减弱避免与烘焙蒸汽叠重）。
9. **GPU 粒子 68**（浮尘 42 / 樱瓣 14 / 光点 12，随完成/升级脉冲）与 **overlayStudy**（可读性 scrim/暗角/颗粒/dither）原样复用；状态联动（work/wait/focus/break/done/error/levelUp）、reduce motion 静帧、S0–S3 档位、battery/idle/lock/occluded/paused 冻结不变。
- 渲染顺序（插画模式）：`sceneIllustrated`（底图+光效）→ `stageDecalIllustrated`（贴花/猫阴影/蒸汽）→ 猫精灵 → 粒子 → `overlayStudy`；**6 draw calls**（有脉冲时 7），较程序化 21 大幅下降。
- `SceneUniforms`（112B）布局不变：复用 `cam.x/cam.y` 传 dusk/night 权重，`state0.w` 在插画模式置 0 避免二次压暗；`SceneMetrics` 新增 `artMode`（`illustrated`/`procedural`）并写入 `--scene-metrics` 与 `--wallpaper-selftest` 日志。

### D3 性能与体积口径

- 资源从 3 张 3200×2000（3×25.6MB）改为 2560×1600 JPEG + 解码为 RGBA8 纹理（3×16.4MB + 猫 1.5MB ≈ 51MB），在 S0 内部分辨率 2263×1414 下仍为超采样；商用 app 只认 bundle 资源，避免误用源码目录。
- 实测（虚拟显示器 displayID 50，3200×2000@1x，2026-12-24，宿主较安静）：
  - GPU（`--scene-metrics` 20s，S0 15fps，2263×1414）：插画 **均值 1.948ms / p95 3.375ms**（自检 1.92/2.30）；同场程序化回退 均值 2.356 / p95 3.858ms。p95 ≤4ms 达标。
  - CPU 占位对照（无角色包，同口径）：插画 40s **5.47%**（3.85–6.58%），同场程序化 30s 5.66%（4.93–6.24%）→ 不高于现状（上一迭代 8.75–8.99% 为更高主机噪声下的记录）。
  - 默认真实动态角色 `deepseek-live` 30s：**9.34%**（7.23–13.54%，上一迭代 11.7–13.7%），增量仍由角色 WebKit 层主导。
  - RSS：占位插画宿主峰值 129.9MB / 总峰值 229.1MB；真实角色宿主峰值 122.5MB / 总峰值 233.7MB（≤141MB / ≤300MB）；程序化对照 80.2MB / 147.1MB。

### D4 边界与后续

- 生成物全部为本项目原创 AI 产出，不含第三方角色/IP、无文字/水印；仓库只提交 `resources/scenes/sunlit-study/` 4 个压缩资产与源码/文档，`build/art-source/`（原始 4K、候选、提示词、生成记录）不进 git。
- 原壁纸保障、窗口层级 `-2147483622`、角色/气泡/HUD/连接器/LLM 行为、安全 S1–S9 均未改动；`aurora-night` 迁移、`sakura-dawn` 旧 CA 第二主题保持不变。
- `sakura-dawn` 插画化、`cozy-lamp`/`seaside-dusk` 插画生成与猫多帧动作（眨眼/伸懒腰/双帧尾巴）列入后续迭代；详见迭代 3 报告 §7。

## 后果

- 默认场景主视觉从程序化矢量升级为 AI 精绘二次元插画，叠加 13+ 类真实动态与三时段平滑过渡；dawn 静帧与实机整屏（叠 DeepSeek 鲸鱼娘）见 `build/review-shots-art/`（不进 git）。
- 渲染路径仍为单 `SceneRenderer` + 单 pass + 同窗口层级；draw calls 21→6、GPU 均值/ p95 下降约 17%/13%；新增约 51MB 纹理内存，RSS 仍在预算内。
- 资源缺失时自动回落程序化场景，单测/预览/低配环境不会黑屏；`SceneShaders.source()` 仍无 blur、无外部着色器文件。
- 新增单测：时段权重、资源定位/完整性、`sceneIllustrated`/`stageDecalIllustrated` 着色器存在、插画模式下 `artMode == "illustrated"` 与快照可用；Swift 单测 102 项 / 19 套件全绿。

## 备选方案（未采用）

- **纯静态插画 + 少量粒子**：不能体现「壁纸仍在动」，昼夜切换生硬，故叠加多类动态层并保留三时段底图。
- **只对程序化着色器做调色/滤镜**：仍是矢量观感，无法解决用户「太 AI 了」的核心反馈。
- **每时段只做一张 3200×2000 纹理**：3×25.6MB 使宿主 RSS 逼近 141MB 上限（实测 141.9MB），改为 2560×1600 后降至 ~122–130MB，观感无明显损失。
- **把猫烘焙进底图，仅用局部 UV 扭曲做小动**：易在窗框/软垫上产生撕裂伪影；改为单独生成+抠图的透明猫精灵，呼吸/尾巴摆动更自然且可复用阴影贴花。
- **全屏 WebGL/视频循环渲染插画**：CPU/体积/状态联动均劣于单 pass Metal 纹理叠加；不采用。
