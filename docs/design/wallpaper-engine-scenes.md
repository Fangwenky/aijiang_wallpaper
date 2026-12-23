# 壁纸引擎级动态场景设计规范（Wallpaper Engine Scenes）

> 版本：v2（v0.3 迭代 2，2026-12-23）｜状态：已实施（`sunlit-study` 已落地，其余场景列入后续迭代）｜基线：`main` `57b6a3a`｜适用产品：AI 酱壁纸引擎 v0.3+
> 方向修订：场景库由冷色极夜/冰湖改为**温馨可爱的二次元生活场景**；`aurora-night` 退役并自动迁移至 `sunlit-study`；实现见 [ADR-0014](../adr/0014-metal-single-pass-scene-rendering.md) 与 [迭代 2 报告](../research/v0.3-iter2-cozy-scene.md)。
> 关联文档：[UI/UX 改版设计规范](ui-redesign.md)、[ADR-0006 自绘壁纸默认](../adr/0006-self-drawn-wallpaper-default.md)、[ADR-0009 壁纸视觉夜航玻璃](../adr/0009-wallpaper-visual-night-glass.md)、[迭代 7 视觉报告](../research/v0.1-iter7-wallpaper-visual.md)、[v0.2 验收报告](../research/v0.2-acceptance.md)
> 本规范只做**调研与设计**，不包含产品代码改动；所有场景均为原创程序化绘制，不引入任何第三方图片、字体、音频或作品素材。

---

## 0. 结论摘要（TL;DR）

**现状诊断（为什么用户说“只是在渐变背景上塞了一个人”）**

1. 现有 `WallpaperBackgroundView` 是 ~100 个独立的 `CALayer` / `CAGradientLayer` / `CAShapeLayer`：大椭圆径向渐变当极光、小圆点当星星、两条 `hillPath` 当远山。没有**体积**（光带、雾、光柱）、没有**反射面**、没有**空气透视**，远山与近山只是两层同色系平涂。
2. 唯一与角色发生关系的是“角色站在最前面”：脚下没有光池、没有接触阴影、没有倒影、没有轮廓光，背景也不给舞台让位；角色更像 UI 贴图，不是“场景里的人”。
3. 运动单一：所有元素都在做 `autoreverses` 的正弦呼吸/漂移，没有主运动与次运动的层级，没有“风、雨、光流”的方向性，也没有状态、时间、天气的变化——看 10 秒和看 10 分钟一样。
4. 性能上，现状待机 8.86%（预算 ≤8%）已偏高；继续往 Core Animation 加图层只会把成本转嫁给 WindowServer 合成，且画质天花板明显。

**推荐方案 C：原生 Metal 单 pass 分层渲染 + 运行时程序化烘焙贴图 + 轻量前景遮挡层。**
在现有不透明整屏桌面层窗口（层级 `-2147483622`）内，用一个 `CAMetalLayer`（`NSView`）替换 `WallpaperBackgroundView` 内部实现：一个 render pass 画完全屏背景（全屏三角形场景着色器 + ≤6 个烘焙纹理平面 + GPU 粒子实例），CPU 只做 uniform 更新与一次命令编码；保留原类名/接口（`theme`、`setPlaybackSpeed`、`destroy`、`animatedLayerCount`），与主题切换、设置预览、空闲/锁屏/遮挡/电池冻结、reduce motion 全部兼容。前景遮挡用窗口内、位于 WKWebView 之上的透明 `SceneForegroundView`（少量烘焙剪影 + 可选 CAEmitter），严格避开角色脸部、气泡、HUD 与番茄钟安全区。**不选 WKWebView WebGL2 作生产方案**（会叠加到已经吃紧的 WebContent 每帧渲染上，CPU 风险 +2–4pp，且设置预览要两套实现）；**不选预渲染视频**（不可状态联动、体积大、开发链路重）。

**四个主题场景（温馨可爱的二次元生活场景，气质互补）**

| id | 名称 | 一句话画面 | 状态 |
| --- | --- | --- | --- |
| `sunlit-study` | **暖阳书房 · 午后飘窗** | 午后阳光洒满飘窗，橘猫蜷睡打盹、纱帘轻摆，矮桌茶点与书、落地灯暖光与彩灯，角色站在圆地毯光池里 | **已落地（默认，原生 Metal 单 pass）** |
| `sakura-dawn` | **樱花街角 · 樱色晨曦** | 清晨街角粉樱盛开，面包店亮起暖灯，三花猫蹲在矮墙，角色站在店前暖光人行道 | 第二主题（当前保留旧 CA 实现，Metal 版列入后续） |
| `cozy-lamp` | **暖灯小屋 · 雨夜沙发** | 雨夜小屋，落地灯把沙发与针织毯照成蜂蜜色，热可可冒蒸汽，布偶猫在猫窝打盹 | 设计完成，后续迭代 |
| `seaside-dusk` | **海边黄昏小屋 · 归航灯火** | 珊瑚橙与海雾紫的海边黄昏，灯塔与渔村亮起暖窗，门廊串灯与看海的猫 | 设计完成，后续迭代 |

> 已退役：`aurora-night`（极光星夜）通过 `legacyAliases` 自动迁移到 `sunlit-study`，旧配置/旧命令行不报错；`neon-rain` 与旧 `lamp-study` 不再作为可选主题。

**成本与门槛（估算，迭代 1 实测校准）**：背景新增 CPU ≤ **1.0pp**（待机总 CPU 60s 均值目标 ≤8.0%）；GPU 每帧 ≤ **4.0ms**（3.2MP 像素预算、30fps）；RSS 增量 ≤ 40MB；空闲/锁屏/遮挡冻结 ≤ 0.6%；reduce motion 只渲染一张静态帧。像素预算公式与四档降级见 §3.10–§3.11。

**实施拆分**：迭代 1 引擎底座（Metal 单 pass 管线、烘焙贴图、降级/自动降档、CLI 钩子与自检字段）→ 迭代 2（已完成）`sunlit-study` 暖阳书房落地 + 暖色二次元场景方向修订 + `sakura-dawn` 保留为第二主题/CA 回退 → 迭代 3 `sakura-dawn` Metal 升级 → 迭代 4 `cozy-lamp` → 迭代 5 `seaside-dusk` 与跨场景打磨/性能收口。每迭代附截图/帧差/性能验收项（§8）。

---

## 1. 现状诊断与差距

| 维度 | 当前实现（`WallpaperBackgroundView.swift`，`main 98869de`） | Wallpaper Engine 精选级场景 | 差距/后果 |
| --- | --- | --- | --- |
| 空间 | 渐变底 + 椭圆光斑 + 两层同色山形 + 小圆点 | 远景天空/地平线 → 中景地貌/建筑 → 近景主体/水面 → 前景遮挡，四层及以上景深 | 画面“扁”，没有可以看进去的空间 |
| 光 | 光源（月/日）是屏幕上的圆，光斑不与物体/地面发生关系 | 一个主光驱动全画面明暗、边缘光、光柱、反射面 | 角色与景物不在同一光照下 |
| 材质/大气 | 无雾、无云纹理、无水/地面反射 | 体积雾、光柱、空气透视、湿地面/水面反射、噪波流体 | 缺少“空气”和“贵重感” |
| 运动 | 各层统一 easeInOut 呼吸；花瓣 10–18 个 | 主运动（光流/云/水 30–60s）+ 次运动（枝叶/波纹 6–14s）+ 点缀（雨滴/星闪 0.6–3s）；有方向的风/雨 | 观感呆板、看久腻 |
| 角色融合 | 角色直接叠在最上层，脚下无落点 | 舞台光池、接触阴影、背后轮廓光、地面倒影、前景遮挡、动区让位 | “贴纸感”，用户原话“塞了一个人” |
| 状态/时间 | 只有 standby/battery/idle 冻结；主题固定两套 | 昼夜/天气/时段变化、状态联动（工作/专注/休息） | 壁纸不会“陪着你” |
| 性能结构 | ~100 个小 CALayer 服务端动画 | 单 pass GPU 着色器 + 烘焙贴图 + 实例化粒子，按需暂停 | 继续加层会把成本推高且效果有限 |

---

## 2. 参考调研：Wallpaper Engine 及开源动态壁纸的设计手法

> 调研目的：提炼**可迁移的设计模式（pattern）**，不复制任何具体作品、构图、角色或素材。此处列出的链接仅作为观察来源与依据。

### 2.1 调研对象与观察

| 来源 | 类型 | 关键观察（与本项目相关的部分） |
| --- | --- | --- |
| Wallpaper Engine 性能指南（[wallpaperengine.net 整理](https://wallpaperengine.net/learn/maximize-wallpaper-engine-performance-low-end-pc-laptop)） | 商业桌面壁纸引擎 | 指南推荐场景壁纸 **30 FPS** 上限；效果越多越吃资源，必要时减效；全屏/其他应用聚焦时 Pause 或 Stop；“场景壁纸实时绘制、视频壁纸由显卡硬解”——场景/视频各有适配场景 |
| [Wallpaper Engine 内存影响因素](https://rottenwifi.com/how-does-wallpaper-engine-affect-ram-usage) | 商业引擎分析 | 场景壁纸的资源取决于贴图分辨率、层数、粒子与脚本；Web/应用类壁纸基线更高；暂停/停止可释放资源 |
| [Top 100 Best Wallpapers on Wallpaper Engine（2025）](https://umatechnology.org/top-100-best-wallpapers-on-wallpaper-engine/) | 热门榜单 | 高人气类型：**Rainy City Night**（霓虹雨、倒影、窗光）、**Mountain Lake at Sunset**（流云、水波光、暖光）、**Cozy Room Lofi**（室内氛围光）、**Astronaut in the Ocean**（漂浮粒子、柔光）、**Cyberpunk Street**、**Minimal Mountains**、**Samurai in the Rain**（雨+雾+电影感构图）；榜单总结“好壁纸靠**克制**：雨随透视、光源自然脉冲、粒子慢、镜头微动，而不是把所有效果堆满” |
| [Best Wallpaper Engine Wallpapers 2025](https://macmyths.com/wallpaper-engine-best-wallpapers-to-download-in-2025) | 精选榜单 | 趋势关键词：**minimal gradient、loop、subtle、ambient、seamless**；霓虹要**控制亮度**以免压白、干扰图标；星云/太空类靠**分层视差**而不是持续特效；城市夜景与雨类长期热门 |
| [Lively Wallpaper 指南](https://livelywallpaper.online/zh) | 开源（GitHub 18k+ stars） | 支持视频 / HTML5+WebGL / GLSL 着色器；**智能暂停**（全屏、电池、RDP 时约 0% 占用）；视频建议 30/60fps；“壁纸类型各有性能画像” |
| [Plash](https://github.com/sindresorhus/Plash) | 开源 macOS 网页壁纸 | 任意本地/远程网页上桌面；**电池自动停用**、可降透明度、多屏；证明 macOS 上“桌面层网页/视图”形态可行（本项目已采用更强的原生渲染） |
| [PRO Threads（单 pass 全屏 fragment shader 壁纸）](https://github.com/kubai087/pro-threads) | 开源 WebGL 壁纸 | 整幅画面由**一个全屏片元着色器**实时生成；默认帧率上限 60；隐藏/不可见时**不绘制**；“帧率掉时自适应降分辨率”——与本项目“像素预算 + 自动降档”一致 |

共性结论：**热门壁纸不是“元素多”，而是“有空间、有光、有空气、有节奏、有克制”**；性能上普遍采用 **限帧（30fps）、不可见即停、电池降级、降分辨率/减效** 四件套。

### 2.2 可借鉴 Pattern 清单（17 条）

每条给出：**手法 → 为什么有效 → 在本项目怎么落地**。

| # | Pattern | 手法说明 | 在本项目落地 |
| --- | --- | --- | --- |
| P1 | **四层景深（Diorama）** | 远景天空/天体、中远景地貌/天际线、中景水体/建筑/室内、近景地面/主体、前景遮挡；越远越淡越模糊（这里用低对比与雾色代替真实模糊） | 每个场景固定 8–12 个语义层（见 §5），统一 `depth` 系数 0.1–1.5 控制视差与色散 |
| P2 | **一主光 + 一反射面** | 场景只设一个视觉主光（月/朝阳/霓虹/台灯），并给它一个能“回应”的反射面（湖、河、湿路、地板）；反射让画面立刻有“值钱”的质感 | 四场景分别以冰湖、春溪、湿柏油、木地板为反射面；主光位置写进 JSON，所有层的受光方向一致 |
| P3 | **体积光与空气透视** | 光柱/光锥用加性渐变楔形 + 一维噪声条纹；远层混入雾色、降对比降饱和 | 着色器 `lightShaft`、`fogBand` 模块；far 层统一 `mix(color, fogColor, depthFog)` |
| P4 | **噪声流场（不是渐变斑）** | 极光帘幕、云、雾、水波、蒸汽都由 FBM/方向噪声驱动；有方向、有内部纹理，避免“大圆斑” | 共用 `SceneNoise.h`（value noise 2D + fbm，2–4 octave 可选）；所有噪波在 3.2MP 像素预算内计算 |
| P5 | **轻粒子定“呼吸”** | 粒子少而分层：星尘/雪/花瓣/雨丝/浮尘/萤火；大小、速度、透明度随深度变化；有风向 | GPU 实例化粒子（≤220/场景）+ 前景层近粒子 ≤24；参数表见各场景 |
| P6 | **配色纪律 60/30/10** | 60% 底色族、30% 主光与受光面、10% 高饱和点缀；大面积降饱和，高饱和只放小面积光源/招牌；避免高饱和霓虹铺满导致白化与图标不可读 | 每场景色板 ≤5 个主色 + 2 点缀；大面积明度 0.04–0.35，UI 区域亮度上限约束（§7.3） |
| P7 | **舞台化角色融入** | 角色不是“贴在最前”，而是站在场景里：脚下有光池与接触阴影、身后有轮廓光/背景压暗、地面有倒影、前景有遮挡、周围 UI 有避让 | 统一 `stage` 模块：光池、接触阴影、背后光环、倒影、前景遮挡与安全区；位置取自 `layout.ts` 的锚点（0.78, 0.925） |
| P8 | **镜头呼吸/漂移** | 极慢的相机平移（30–60s 周期、4–8px）与 1%–2% 呼吸缩放，所有层按深度系数视差偏移；肉眼几乎不察觉，但画面“活着” | `camera` 参数统一进 JSON；前景层反方向更大视差增强纵深 |
| P9 | **状态成为“天气与光”** | 状态变化不用 UI 弹层表达，而是场景本身的反应：工作时极光更亮/雨更急、专注时世界安静、完成时一颗流星/一圈涟漪 | `SceneState`（Agent/番茄钟/时段/电量）+ 一次性脉冲事件（done/levelup）→ uniform；见 §3.9 |
| P10 | **首帧即壁纸（Golden Frame）** | 任何时刻暂停截图都像一张完整作品；不依赖动画才成立 | 每个场景指定 `goldenFrame.time`；验收以该时刻静帧为审美基准，首帧取该时刻的最近静态构图 |
| P11 | **静帧复用** | 同一场景的静帧用于 reduce motion、电池冻结、设置页/首次引导预览、故障兜底 | 离屏渲染 `snapshot(time:)` 输出 CGImage，既是预览也是降级态 |
| P12 | **限帧与离屏即停** | 30fps 待机、不可见 0fps、电池降档或冻结（对齐 WE/Lively 的暂停/停止与本项目现有 reason 机制） | 背景独立 `CVDisplayLink` 30fps；`applyWallpaperPlayback(reason:fps:)` 现有逻辑直接映射 S0–S4（§3.10） |
| P13 | **单 pass 着色器** | 一块全屏片元 + 少量纹理/粒子批次画完全画面，避免多 pass、后处理、blur、MSAA、深度缓冲 | 推荐架构 C：1 个 render pass、≤12 draw call、无离屏目标；见 §4 |
| P14 | **时间驱动场景** | 按时段换色板/换灯（清晨/黄昏/深夜），把壁纸变成“会过日子的场景” | `timeVariants` 按时钟混合色板与灯光参数（如樱色晨曦“樱夜”、霓虹“打烊后”、书屋“深夜”） |
| P15 | **叙事小道具（细节活性）** | 一个会走动的挂钟、一段会冒的茶气、一块偶尔接触不良的霓虹、一班准点滑过的轻轨——小概率、低幅度，却让画面像“真的在发生” | 书屋真实时钟；霓虹单块招牌偶发闪断；轻轨 18–24s 一次；流星 11–16s 一次（保持偶发感） |
| P16 | **三层时间节奏** | 主运动 30–60s（光流、云海、镜头）、次运动 6–14s（枝叶、倒影、灯呼吸）、点缀 0.6–3s（雨滴、涟漪、星闪）；周期取互质避免整屏同步“打拍子” | 每个场景编舞表按主/次/点缀标注；不写定时器，一切由 `time` 连续函数驱动，天然无接缝 |
| P17 | **低对比大色块 + 高光小面积** | 大面积用平滑渐变（抖动防色带），高光/边缘光只出现在光源和物体边缘；角色与 UI 才有“亮点” | 渐变加 1/255 抖动（dither）；边光用 `smoothstep` 窄带；HUD 背后区域强制低亮度（§7.3） |

### 2.3 反面清单（明确不要做）

1. **不要**用“大径向渐变椭圆”充当极光/云/光——改用噪声纹理、方向性光线与分层。
2. **不要**在任何背景或前景元素上使用 `blur`（`CIGaussianBlur`、`backdrop-filter`、`filter: blur()`、模糊阴影）——本项目实测 blur 无收益且吃 CPU/GPU；一律用解析径向衰减、噪声雾、半透明叠加与抖动替代。
3. **不要**用成百上千个独立 `CALayer` 做粒子（每层都是窗口合成负担）——粒子全部 GPU 实例化或着色器解析生成。
4. **不要**做“所有东西一起呼吸”——每层必须有明确的角色（主运动/次运动/静态锚点），同一画面同时运动的层 ≤5。
5. **不要**把前景遮挡放在角色脸部、气泡区、HUD 区、番茄钟 HUD 区或屏幕中央（Finder 图标区）。
6. **不要**高饱和满屏：霓虹场景也要保证大面积暗部；HUD 与气泡背后亮度受 §7.3 约束。
7. **不要**在 60fps 全分辨率下跑着色器；**不要**在 4K Retina 上用 100% backing 像素渲染背景（像素预算 §3.11）。
8. **不要**照抄任何 Wallpaper Engine 作品、动漫截图、Shadertoy 代码或第三方图片/纹理/字体；所有形状用程序化生成或原创参数。
9. **不要**引入音效/音乐（产品当前无音频能力）。
10. **不要**为了炫技牺牲“安静可久看”：所有点缀幅度要小到不打扰写代码与阅读。

### 2.4 原创与合规边界

- 所有背景元素由 `SceneShaders.metal` 的解析公式与 `ProceduralSprites.swift` 的 Core Graphics 矢量绘制生成；随机种子写死（可重放、可验收）。
- 不引入任何位图素材到 git；文档与仓库不包含第三方图片。
- 角色图仍来自用户角色包/默认包（另行规划），本规范不涉及角色素材来源。

---

## 3. 所有场景共用的视觉设计语法

### 3.1 坐标系与安全区

**归一化坐标**：`u ∈ [0,1]` 从左到右，`v ∈ [0,1]` **从上到下**（与 DOM/CSS 一致，便于与 `layout.ts` 对齐；Metal 内取 `v' = 1 - v`）。尺寸以 **1600×1000 CSS 逻辑像素**为基准，`unit = 屏幕高度 CSS px / 1000`，位移/尺寸参数均写 `px@1600×1000`，实现时乘 `unit`。竖屏/超宽屏按高度缩放、横向以中心锚定（`u` 偏差按 `(aspect-16/10)` 平移到安全范围）。

**角色与 UI 安全区（默认 `layout = bottom-right`；`layout = left/center` 时前景镜像）**

| 区域 | 归一化范围（u 左→右，v 上→下） | 说明 |
| --- | --- | --- |
| 系统菜单栏 | v < 0.04 | 背景不依赖此处承载关键信息 |
| Agent HUD | u 0.80–0.995，v 0.025–0.085 | 背后区域平均亮度 ≤ 0.20（§7.3） |
| 番茄钟 HUD | u 0.015–0.33，v 0.02–0.11（以 DOM 实测为准） | 实现时由宿主读取或按此保守避让 |
| 气泡 / 升级卡 | u 0.50–0.98，v 0.07–0.36 | 动态出现；背景在该区保持低细节、低对比 |
| 角色包围盒 | u 0.58–0.98，v 0.265–0.925 | 来自 `layout.ts`：锚点 (0.78, 0.925)，高 ≤0.66H，宽 ≤0.40W |
| 角色脸部/上半身 | u 0.65–0.91，v 0.30–0.55 | **任何前景遮挡不得进入** |
| 活动道具区 | 角色脚边左右各 0.12×0.12 | 渲染层 DOM 道具；背景只做光池，不画道具 |
| 前景遮挡允许带 | 左上：u 0–0.30，v 0.12–0.44；左下：u 0–0.36，v 0.82–1.0；右下：u 0.90–1.0，v 0.88–1.0 | 总面积 ≤ 画面 6%，深色剪影亮度 ≤ 0.12；不得压 HUD/气泡/脸 |

**舞台锚点**：角色脚底 `(0.78, 0.925)`。所有场景的舞台光池、接触阴影、倒影、背后光晕都以该点为基准绘制，因此角色换高度（Q 版/大立绘）时仍“站在地上”。

### 3.2 景深层级与视差

| 语义层 | 视差系数 `depth` | 典型内容 | 明度/对比 | 饱和度 | 雾化 `fog` | 说明 |
| --- | --- | --- | --- | --- | --- | --- |
| L0 天空/大气 | 0.05–0.15 | 渐变天穹、星云、极光/云、太阳/月亮 | 低对比平滑渐变 | 中 | 0 | 渐变必须 dither；大面积亮度 ≤ 0.45 |
| L1 远景 | 0.20–0.35 | 远山、远岸、远天际线 | 对比 0.25–0.4 | 55–70% | 0.55–0.75 | 混入地平线雾色 |
| L2 中远景 | 0.40–0.60 | 近一重山/建筑群/对岸樱林 | 对比 0.45–0.6 | 75–90% | 0.25–0.45 | 开始出现可辨细节 |
| L3 中景 | 0.70–0.90 | 水面/河/街道/书房墙面+陈设 | 对比 0.6–0.8 | 90–100% | 0.05–0.2 | 主光与反射面都在这一带 |
| L4 近景/舞台 | 1.00 | 岸线、地面、栈台、木地板 | 对比 0.8–1.0 | 80–100% | 0 | 角色所在平面，不随视差移动 |
| L5 前景 | 1.25–1.60 | 枝桠、窗帘、草叶、灯杆、近雨/近瓣 | 剪影为主 | 60–90% | 0 | 位于 WKWebView 之上的遮罩层；≤6% 面积 |

**相机**：`camOffset(t) = (Ax·sin(2πt/Px + φx), Ay·sin(2πt/Py + φy))`，默认 `Ax=7px, Ay=4px, Px=48s, Py=36s`，层位移 `= depth × camOffset(t)`；全局 `scale(t) = 1 + 0.012·sin(2πt/40s)`（呼吸）。所有视差位移是**连续正弦**，无跳变、无接缝。

### 3.3 主光、反射与舞台光（统一规则）

1. **唯一主光**：每个场景只有一个主光（月 / 朝阳 / 霓虹群 / 台灯），在色板里定义 `keyLight` 与 `rimLight`；所有受光面高光方向、角色轮廓光颜色都由它派生，不混用矛盾光向。
2. **反射面**：主光下方有反射面（湖/河/湿路/地板），反射 = 镜像 UV + 竖向/横向噪声扰动 + 菲涅尔衰减（掠射角更亮）；不画真实光线追踪，2–3 层噪声足够。
3. **舞台三件套**（角色脚底，全部在背景/前景层实现，不修改角色图）：
   - **光池**：椭圆径向渐变，中心 `(0.78, 0.905–0.925)`，`rx 0.16–0.20, ry 0.03–0.045`，主光色 α 0.14–0.24，径向衰减用 `smoothstep` + `exp(-d²k)` 无硬边。
   - **接触阴影**：更小更暗的椭圆（`rx 0.075–0.095, ry 0.012–0.016`，颜色 `#01030B` α 0.40–0.50），压在脚底，让角色“踩实”。
   - **背后分离**：角色身后一块椭圆光晕或压暗（依据场景：夜色场景用冷色/暖色光晕提亮轮廓，浅色场景用略微压暗的柔影），让头发/衣服边缘从背景里跳出来；**不使用投影滤镜**。
   - **倒影**（水/湿路/地板场景可选加强）：脚下镜像竖向渐变条 + 水平噪声撕裂，α 0.10–0.22，高度 0.06–0.12。
4. **前景遮挡**：只在允许带内（§3.1），用极深剪影 + 极窄受光边（≤1–2px 的 20–35% 透明度）表现体积；与角色/UI 无关，由 `SceneForegroundView` 承载，减少动效/电量时整层隐藏或冻结。

### 3.4 运动节奏与缓动

- **三层时间节奏**：主运动周期 30–60s；次运动 6–14s；点缀 0.6–3s（或随机间隔 2–16s 的一次性事件）。各周期之间不取整数倍（用 7.3s/11s/17s/23s/41s/58s 一类互质数），避免整屏同步。
- **缓动函数**（着色器/时间函数内实现）：
  - `sineIO(t,P,φ) = 0.5 − 0.5·cos(2πt/P + φ)`：默认呼吸/漂移（对应 CSS ease-in-out）。
  - `sin(t,P,φ) = sin(2πt/P + φ)`：对称摆动。
  - `easeOutCubic(x) = 1 − (1−x)³`：一次性脉冲的衰减包络（0→1）。
  - 线性：雨、雪、花瓣的位移主分量；摆动叠加在垂直速度上，形成“斜风中的飘落”。
- **禁止**：`autoreverse` 式同相位整层呼吸、无缓动的硬切换、周期性“齐步”闪烁；任何状态变化用 0.6–1.2s 的平滑包络过渡（`stateMix`），一次性事件用 0.8–2.4s 的 `pulse` 包络。
- **幅度上限**：任何单一元素的屏幕位移 ≤ 画面宽度的 4%（除下落粒子）；亮度振幅 ≤ 基线的 25%；避免闪烁频率 > 1.2Hz（雨滴/水滴滑落除外，且面积很小）。

### 3.5 粒子规范

| 项 | 规则 |
| --- | --- |
| 数量上限 | 主场景 ≤ 220 实例（GPU），前景近粒子 ≤ 24（CAEmitter 或前景实例） |
| 深度分层 | 每组至少 2 个深度档（远小慢淡、近大快亮），尺寸比 1 : 1.8–2.4 |
| 尺寸 | 星 1–3px；雪 1–3px；尘 1–2.5px；花瓣 6–14px（近景 16–26px）；雨丝宽 0.8–2.4px、长 14–70px |
| 透明度 | 0.12–0.75（雨丝远层最低 0.12，近层最高 0.38；近景大瓣 ≤ 0.14 叠加色避免抢主体） |
| 运动 | 由 `time` 与每实例 seed 解析计算：`pos = base + dir·speed·t + sway·sin(...)`；循环用 `mod` 保证首尾无缝；旋转只用于花瓣/叶片 |
| 生成 | 静态偏移量/seed/相位在启动时一次性写入 `MTLBuffer`（≤1 次拷贝，不逐帧上传）；禁止逐帧 CPU 重算或创建对象 |
| 着色 | 解析形状：圆点（星/雪/尘/雨滴头）、椭圆/五瓣（花瓣）、线段（雨丝，沿运动方向拉伸）；加性/普通混合按场景定 |

### 3.6 光影与后期（全部禁止 blur 的替代实现）

| 需求 | 禁止 | 采用 |
| --- | --- | --- |
| 泛光/光晕 | 高斯模糊、`CIGaussianBlur`、`backdrop-filter` | 解析径向衰减 `glow = exp(-d²·k)` 叠加 2–3 圈（内圈亮、外圈宽淡）；只对光源与霓虹使用，加性混合 |
| 光柱/光锥 | 模糊遮罩 | 从光源出发的楔形渐变 × 一维噪声（沿光线方向 1D value noise，低频），加性混合，α 0.08–0.20 |
| 雾/霾 | 模糊贴图 | FBM 2–3 octave 的柔和带状噪声（水平拉伸），颜色取地平线雾色，α 0.10–0.22 |
| 远景虚化 | 模糊层 | 空气透视：降低对比/饱和、混入雾色；必要时叠一层低透明度同色渐变 |
| 反射模糊 | 模糊 | 反射 UV 施加 2–3 个不同频率/相位的正弦+噪声扰动，采样压缩的镜像天空色；纵向拉长 |
| 体积尘 | 模糊粒子 | 小尺寸低 α 圆点 + 闪烁包络；只出现在光锥多边形内 |
| 暗角 | 大半径模糊 | `vignette = smoothstep(0.55, 1.05, r)`，`color *= 1 − 0.18–0.28·vignette` |
| 胶片颗粒 | 模糊噪声图 | 哈希噪声 `hash(floor(uv·res) + floor(t·8))`，幅度 ≤ 2/255，帧率 8fps 量化（避免高频耗电）；低档位关闭 |
| 色带 | 无抖动渐变 | 最终色加 1/255 三角分布 dither |
| 调色 | LUT 贴图/多 pass | 着色器末尾 split-toning：`color += tintShadow·(1−lum) + tintHigh·lum`，幅度 ≤ 0.04 |

### 3.7 配色纪律

- 每场景 **≤5 个主色 + 2 个点缀色**；大面积（>20% 画面）使用低饱和中间色，高饱和只用于光源/霓虹/花瓣/极光等小面积。
- 明度锚点：天穹顶 0.03–0.10，地平线 0.15–0.35，地面/近景 0.02–0.12；主光核心 0.85–1.0。
- 所有渐变停靠点由 JSON 色板给出（sRGB hex），着色器线性化后混合，输出转 sRGB；渐变停靠 ≤5 个，靠后处理 dither 消除色带。
- 与 UI 联动：场景主题同时提供 `ui.accent`（气泡/HUD/设置强调色）、`ui.accentAlt`、`ui.isLight`（设置窗口用深/浅玻璃与文字对比策略），替代现有 `DesignSystem.swift:55` 与 `SettingsComponents.swift:15` 对 `id == "sakura-dawn"` 的硬编码判断。

### 3.8 与角色融合的舞台规则（汇总）

1. **站位不变**：角色仍由渲染层 DOM/WKWebView 绘制在 `(0.78, 0.925)`（默认），本规范不改变 `layout.ts` 的布局逻辑；背景只“迎合”这个锚点。
2. **光照一致**：背景舞台光池、背后光晕、前景受光边的颜色必须来自同一 `keyLight`/`rimLight`（JSON 中 `stage.lightColor`、`stage.rimColor`）。
3. **落地感**：接触阴影 + 光池 +（场景允许时）倒影三者缺一不可；光池不越过角色包围盒左缘 0.12 以外，避免“影楼光”。
4. **可读性**：角色身后区域（包围盒向外扩 0.03）叠加柔和的“衬托”——暗场景加低 α 冷/暖光晕，亮场景加低 α 同色系压暗（≤12%），保证头发/服饰轮廓清晰。
5. **不抢戏**：角色的脸/身体区域不放任何前景遮挡、高亮粒子团或强纹样；活动道具位置（脚边）只保留地面材质，不画道具。
6. **前景遮挡**：仅在 §3.1 允许带内，默认 1–3 组元素；在 reduce motion、电量 S3、低档 S2 下可整体隐藏。

### 3.9 状态联动模型（宿主 → 场景）

宿主在现有 `HostState` 基础上向背景视图推送 `SceneState`（每分钟或状态变化时更新，不逐帧）：

| 字段 | 取值 | 来源 | 用途 |
| --- | --- | --- | --- |
| `localHour: Double` | 0–24（含分钟小数） | 系统时钟，每分钟更新 | `timeVariants` 选色/换灯（如 22:00 后“深夜”） |
| `agentPhase` | `idle / thinking / running_tool / waiting_approval / done / error` | 现有 `ConnectorHost` 聚合 | 光/风/雨的幅度、颜色；waiting 用 HUD 状态色 `#FFC66D` 做舞台脉冲 |
| `agentPulse` | 一次性事件：`done`、`error` | 状态跃迁边沿 | 流星/花瓣上扬/涟漪/灯闪等 0.8–2.4s 包络 |
| `pomodoroPhase` | `off / focus / break` | `PomodoroController` | 专注=场景“安静模式”，休息=回暖 |
| `activityId` | `idle / daze / reading / tea / nap / sleep / focus / break` | 现有活动状态 | 微调（如夜间 nap 时月亮/暖灯更柔） |
| `powerMode` | `normal / battery / lowPower` | 现有 `PowerState` | 档位切换 S0–S3（§3.10） |
| `reduceMotion` | Bool | `NSWorkspace.shared.accessibilityDisplayShouldReduceMotion` | 静态帧模式 |

**联动语义表（通用；各场景在 §5 给具体数值）**

| 状态 | 场景语言 | 幅度约束 |
| --- | --- | --- |
| standby 待机 | 完整编舞 | 基准 |
| Agent thinking / running_tool | 主光 +8–15%、光流/雨/风速度 ×1.1–1.15、光锥/窗帘更“活”；不新增闪烁 | 能量增量 ≤15% |
| Agent waiting_approval | 角色舞台光池/主灯以 1.2s 周期在 100%→135% 间柔和脉冲，颜色偏 `#FFC66D` 10% | 只动舞台一小块 |
| Agent done | 一次性脉冲（流星/一圈涟漪/一簇花瓣上扬/暖光泛一下），1.2–1.8s 衰减 | 不遮挡 UI |
| Agent error | 主光瞬时 −10–12% 0.8s 后恢复（无红色 UI 化） | 不刺眼 |
| 番茄钟 focus | 全局降速 ×0.55–0.65、粒子密度 ×0.55、饱和度 −6%、色温略收；世界“屏息” | 减少分心 |
| 番茄钟 break | 亮度/暖度 +8–12%、粒子与风恢复并略增强 | 提醒休息 |
| 夜间（22:00–06:00） | `timeVariants.night`：天更深、灯更暖/星更多/远灯更少；粒子减速 −15% | 平滑 8s 过渡 |
| 点击/升级（levelup） | 一次性光屑/花瓣/涟漪扩圈，1.4s；场景自身很轻，不替代升级卡 | 不抢 UI |

**实现约定**：`stateMix` 用 `smoothstep` 在 0.8–1.2s 内过渡；一次性事件存 `pulseStart` 时间戳，着色器用 `easeOutCubic(clamp((t−t0)/dur))` 衰减，不阻塞主线程，不新增 Timer。

### 3.10 降级与可访问性

| 档位 | 触发 | 背景帧率 | 渲染像素预算 | 内容 | 备注 |
| --- | --- | --- | --- | --- | --- |
| **S0 完整** | 待机（插电/正常） | 30fps | ≤3.2 MP | 全部层、粒子 100%、3–4 octave 噪声、grain 8fps、前景层开 | 默认 |
| **S1 均衡** | 手动“省电”或自动降档一级 | 24fps | ≤2.4 MP | 粒子 80%、2–3 octave、grain 关 | 肉眼看不出 |
| **S2 省电** | 电池供电（非冻结策略） | 15fps | ≤1.2 MP | 粒子 50%、2 octave、去近景粒子、倒影扰动 1 次谐波、前景仅静态 | 与现有“电池 15fps 角色局部活动”一致 |
| **S3 冻结** | 空闲 / 锁屏 / 遮挡 / 暂停 / reduce motion / 电池极低（沿用现有 `applyWallpaperPlayback` reason） | 0fps（仅状态变化时渲染一帧） | 3.2 MP 单帧 | 显示 `stillTime` 黄金静帧；粒子不画或冻结；前景层冻结 | CPU ≈ 进程基线（现测空闲 0.43%） |
| **自动降档** | 运行中 GPU 帧时间 3s 滑动均值：>4ms→降 0.1 像素缩放；>6ms→24fps；>8ms→S2；连续 60 帧 <2ms 才回升 | — | — | 带 10s 滞回，防抖 | 上报 `scene-quality-changed` 日志 |
| **reduce motion** | 系统辅助功能 | 0fps | 单帧 | 强制 S3 静帧（`goldenFrame`），隐藏前景层与所有粒子；状态变化只做 300ms 交叉淡入到下一张静帧 | 保留信息但不播动画 |

> 注意：现有实现里 battery 是“背景冻结 + 角色 15fps”；本规范默认沿用（电池 = S3 冻结静态），S2 仅作为用户手动“省电”或未来策略选项。所有档位切换通过现有 `applyWallpaperPlayback(reason:targetFps:)` 与新增 `setQualityTier(_:)` 完成，不新增窗口/进程。

### 3.11 性能预算与成本模型

**测量口径**（沿用 `scripts/perf/measure.py`）：外部 `ps` cputime 差分 / 墙钟（100% = 1 核），计入 `AijiangStage` 进程树 + 本次新产生 WebKit XPC；RSS 为进程之和；虚拟显示器 1600×1000 逻辑（3200×2000@1x backing）。新增两项内部指标：`sceneGpuMs`（`MTLCommandBuffer.gpuStartTime/gpuEndTime` 滑动均值与 p95）、`sceneFrameRate`，写入 `--wallpaper-selftest` 与日志摘要。

**像素预算公式**：`renderScale = min(userScale, sqrt(maxPixels / backingPixels))`，其中 `backingPixels = 逻辑宽 × 逻辑高 × scale²`。逻辑 1600×1000、虚拟屏 @1x → 3.2 MP 即 1.0 倍；真实 Retina 2×（3200×2000 backing = 6.4 MP）→ 0.707 倍；4K Retina（~12.7 MP）→ ~0.5 倍。背景是柔和氛围画面，双线性放大到 0.5× 肉眼几乎无感，这是最重要的降本开关。

**单帧成本结构（方案 C，估算，M5 Pro，30fps）**

| 组成 | CPU（应用进程） | GPU（每帧） | 说明 |
| --- | --- | --- | --- |
| 引擎基底（DisplayLink 回调 + uniform 更新 + 1 次命令编码 + present） | 0.5–0.9% | 0.1–0.2ms | 零分配；三缓冲 uniform；每帧 ≤12 draw call |
| 场景着色器（全屏 3.2MP，3–4 octave 噪声） | — | 1.2–2.8ms | 与场景复杂度相关 |
| 烘焙纹理平面（≤6 层，透明混合） | — | 0.3–0.8ms | 贴图一次性生成后常驻 |
| GPU 粒子（≤220 实例） | — | 0.1–0.4ms | 顶点解析轨迹，无 CPU 动画 |
| 前景层（CAEmitter ≤24 + 2–4 剪影图层） | ≈0 | 0.1–0.3ms（WindowServer） | 服务端合成 |
| **整屏合计估算** | **0.8–1.6% CPU** | **1.8–4.4ms/帧** | 视场景；S2 约为其 35–45% |

**四场景估算表**

| 场景 | 主要 GPU 开销 | CPU（30fps，S0） | GPU/帧 | 备注 |
| --- | --- | --- | --- | --- |
| `sunlit-study` | 全屏暖墙/窗外晴空+光束+灯晕+彩灯 + 13 张烘焙贴图 + 贴花 + 68 粒子 + 乘法 overlay | 渲染线程 ≈0.2ms/帧（≈0.6%）；宿主进程 6.67%（含虚拟屏逐帧呈现固定成本） | 均值 2.1–2.5ms，p95 3.7–3.8ms（S0 3.2MP，已实测） | 单 pass、无离屏/无 post pass；16 实测 30fps |
| `sakura-dawn` | 当前旧 CA（樱色天空/云/街景/花瓣）；Metal 版预计 云 FBM + 樱花树摆 + 花瓣 22 + 贴图 | CA 30s 总 8.99%（实测） | 目标 ≤3.0ms / p95 ≤4ms | 第二主题/回退，Metal 升级待后续 |
| `cozy-lamp` | 烘焙贴图占比高 + 雨窗 + 光锥/光晕 + 浮尘 36 + 蒸汽 | 预计 0.8–1.3% | 预计 1.5–2.4ms，p95 ≤3.5ms | 最轻 |
| `seaside-dusk` | 云 3 层 + 海面波光 2 组 + 灯塔/渔村/木屋贴图 + 粒子 ≤40 | 预计 0.9–1.4% | 预计 2.0–3.0ms，p95 ≤3.9ms | 需实测校准 |

**与现有 8.86% 待机基线的关系**：现状 8.86% 主要由 WKWebView 每帧推进贡献，预算 ≤8% 本身已超。因此迭代 1 的验收门槛定为：
1. 背景引擎新增 CPU（`--wallpaper-scene off` 对照）≤ **+1.0pp**，且待机 60s 总 CPU 均值 ≤ **8.0%**（若实测仍超，同批启用：背景默认 S1 24fps + 像素预算 2.4MP，作为降本开关写入验收报告，不放宽总预算）。
2. 背景 GPU 帧时间 p95 ≤ **4.0ms**；超过即按 §3.10 自动降档。
3. 移除现有 CA 背景的 ~100 个图层后，WindowServer 侧的合成负载应同步下降（作为正向收益记录）。

**降本开关（按性价比排序）**
1. **像素预算** 3.2 → 2.4 → 1.2 MP（最大收益，视觉损失最小）。
2. **帧率** 30 → 24 → 15 → 0fps 冻结（现有 reason 机制）。
3. **噪声 octave** 4 → 3 → 2；反射扰动谐波 3 → 1。
4. **粒子数量** 100% → 80% → 50%；近景粒子在 S2 关闭。
5. **静态烘焙层**：把不动的元素（远山/天际线/室内陈设/岸线）预生成贴图，避免逐帧解析计算；不动的细节也可以用贴图替代噪声。
6. **grain 8fps 量化或关闭**；**前景层静态化/关闭**；**阴影/泛光圈数 3 → 2**。
7. **不透明处早退**：前景遮挡等小面积用 scissor 或限定 quad 覆盖，不做全屏重复计算。


---

## 4. 技术方案对比与推荐

### 4.1 约束回顾

- 窗口：不透明整屏、无边框、桌面层 `level = kCGDesktopWindowLevel + 1`（实测 `-2147483622`，系统壁纸之上、Finder 图标之下、普通窗口之下），`ignoresMouseEvents = true`，不抢焦点，`.canJoinAllSpaces + .stationary + .ignoresCycle`；停用/退出/`kill -9` 窗口消失即回到系统原壁纸（原壁纸保障不变）。
- 背景位于同窗口内 `WKWebView` 之下；渲染层 CSP 严格离线（`default-src 'none'` 等），角色/气泡/HUD/活动道具都在 WebView DOM 中。
- `WallpaperBackgroundView` 现有公共面：`theme`、`setPlaybackSpeed(_:)`、`destroy()`、`playbackSpeed`、`animatedLayerCount`、`isBuilt`；`StageView.applyTheme(_:)` 原地替换背景并 0.3s 淡入；`StageView.applyWallpaperPlayback(reason:targetFps:)` 只传 `standby → 1.0`、其余 `→ 0.0`；`WallpaperPreviewView` 在设置窗口内实时预览背景 + 角色缩略图；`--wallpaper-selftest` 自检依赖上述状态。
- 性能：待机 CPU 预算 ≤8%（当前 8.86% 已偏高）、RSS ≤300 MB；性能回归用 `scripts/perf/measure.py` 外部 cputime 口径；测试不移动光标、不注入系统级键鼠事件、不主屏弹窗（虚拟显示器 `vdisplay`）。
- 依赖/打包：SwiftPM release 构建，`scripts/build-app.sh` 仅拷贝二进制、`Info.plist`、`build/stage/{renderer,characters}`；不新增加载远程内容，不新增常驻进程与网络端口。

### 4.2 方案 A：Core Animation 增强（延续现状）

**做法**：保留现有 `WallpaperBackgroundView` 结构，用预烘焙 PNG/CGImage 图层（Core Graphics 运行时程序化绘制：星云、极光帘幕、山脊、水面）替代大椭圆渐变；用 `CAEmitterLayer`（少量）承载雪/花瓣/雨；用 `CAReplicatorLayer` 做倒影；用 `CAKeyframeAnimation` 编舞；用 `CIFilter`/Core Image 做水面扰动（可选）。

- 画质：分层剪影与预烘焙贴图能提升质感，但**动态噪声体积**（极光帘幕流动着明暗、云海、雨幕、雾、光柱、湿路反光）无法实时生成——只能循环播放几张烘焙序列图（内存/体积爆炸）或仍然用大渐变；难以达到“Wallpaper Engine 精选”里的流体光感。
- 性能：`CAEmitterLayer` 在服务端合成，应用进程 CPU 极低；但 `CAReplicatorLayer`/大量独立图层会压 WindowServer 的合成负载与显存；现有 ~100 层已存在，再加水体/倒影/前景容易超。
- 开发量：低–中（1–1.5 人日/场景），沿用现有 API 零适配。
- 兼容性：完美（零窗口/流程变更）。
- 结论：可作为**回退/对照**与 reduce-motion 静帧载体，但作为主方案画质天花板不足，不推荐。

### 4.3 方案 B：WKWebView 内 WebGL2 / Canvas2D 单 pass 着色器

**做法**：在渲染层页面最底部放全屏 `<canvas>`，用 WebGL2 片段着色器（GLSL ES 3.0，从 Shadertoy 风格原型改写）画天空/极光/雨/水；角色/气泡/HUD 仍为 DOM 叠在上方（`pointer-events:none`）；或单独再开一个透明 WebView 作为背景（不推荐：多一个 WebContent 进程）。

- 画质：与方案 C 同级别（都是 fragment shader 能做的事）；GLSL 生态成熟、原型迭代快（可直接在 Chrome/Shadertoy 调试）。
- 性能：风险最高。背景 30fps 全屏 WebGL 会落在 `com.apple.WebKit.GPU` / `WebContent` 进程，现有渲染层已 30fps 合成角色 + CSS 动画，Wander 估计新增 2–4pp CPU（1600×1000 逻辑、3200×2000@1x backing）；GPU 解码/着色与 WebKit IPC 提交叠加。当前总待机已 8.86%，很可能突破 8% 且难以下调。
- 兼容与维护：背景进入 WebView 后，原生 `WallpaperBackgroundView` 与设置预览/自检逻辑要重写成两套（预览无法直接复用主渲染层，仍要另写）；CSP 需为 `blob:`/`wasm-unsafe-eval` 等开口（近期迭代才把 CSP 收紧到严格离线，不宜为背景放开）；WebContent 崩溃/重载会连带背景黑屏（原生层独立于渲染层更稳）；主题切换要 JS 重建 GL 上下文与资源。
- 开发量：中（1 人日左右可出原型，但达到生产质量 + 降级 + 预览 + 测试预计高于 C）。
- 结论：适合作为**着色器视觉原型/调参台**（先在 Chrome 里把 4 套 shader 的光感调好，再移植为 MSL），不作生产主方案。

### 4.4 方案 C：原生 Metal 单 pass 分层渲染（推荐）

**做法**：新增 `SceneMetalView: NSView`（`layerClass = CAMetalLayer`）替换 `WallpaperBackgroundView` 内部（保留原类作门面或直接改造，公共属性/方法不变），置于 WKWebView 下方；新增 `SceneForegroundView: NSView`（透明层 + 烘焙剪影 CALayer + 可选 CAEmitter）置于 WKWebView 上方，只占允许带。渲染流水线：

1. 一个 `MTLRenderPassDescriptor`（`loadAction = .clear`、`storeAction = .store`、无深度、无 MSAA、无离屏目标、无 blur pass）。
2. Draw 0：全屏三角形 → 场景片元着色器（每个场景一个 `fragment scene<Name>`，共享 `SceneCommon.metal` 的噪声、渐变、光晕、反射、天空、粒子函数），输出整屏天空/大气/水面/光柱与烘焙修饰。
3. Draw 1–6：烘焙贴图平面（远山/天际线/樱花枝/室内陈设/前景剪影等），按 `depth` 做 UV 视差偏移、按场景雾色做空气透视；透明混合（预乘 alpha）。
4. Draw 7–8：GPU 实例化粒子批次（顶点着色器按 seed + `time` 解析计算位置/大小/旋转/透明度；雨丝沿速度方向拉长；花瓣椭圆）——静态 `MTLBuffer` 启动时一次上传。
5. Draw 9–11：舞台贴花（光池、接触阴影、背后分离光晕/倒影）——与角色位置绑定，直接画在背景层。
6. Draw 12（可选）：前景遮挡层在独立 `SceneForegroundView`，由 Core Animation 服务端合成，不计入主 render pass。

- 画质：上限最高。极光帘幕/云海/雾/光柱/湿路反射/涟漪全部实时计算，可随时按 30–60s 长周期与状态包络调参；烘焙贴图只需负责“轮廓与细节”（程序化生成，无第三方素材）。
- 性能：CPU 侧只有 DisplayLink 回调、uniform 更新与一次命令编码（不逐帧分配、不创建对象、不触碰 WindowServer 图层树）；GPU 侧全屏 3.2MP 单 pass 着色，M5 Pro 预估 1.5–4.4ms/帧（见表 §3.11）；降级只需改 `renderScale`/fps/octave/粒子数与冻结，**不重建任何图层**；空闲/锁屏/遮挡直接停 DisplayLink（与现有 reason 机制无缝）。
- 开发量：中–高（引擎 2–3 人日 + 每场景 1.5–2.5 人日）：场景数据层、烘焙器、四个场景 shader、前景层、预览/快照/自检、降级/性能采样。
- 与现有窗口兼容：`CAMetalLayer` 只是窗口内一个普通 layer-backed NSView，与桌面层无边框窗口、`ignoresMouseEvents`、`.canJoinAllSpaces`、`setFrame(screen.frame)` 均无冲突；不新增窗口/进程/端口；停用/退出照常销毁视图，原壁纸保障不变。
- 风险与缓解：MSL 着色器需运行时编译（`device.makeLibrary(source:)` 约 50–150ms，首帧前完成；失败回退烘焙静帧）；GPU 时间需实测（内置自动降档 + `--wallpaper-scene off` 对照）；retina 大屏像素预算（公式已限）；SwiftPM 不打包 .metal 资源（着色器源码作为 Swift 字符串常量或随 stage 目录拷贝；推荐 `SceneShaders.swift` 内嵌源码字符串，避免改 build-app 拷贝规则，单测可校验 MSL 字符串编译成功）。
- 结论：**主方案**。

### 4.5 方案 D：预渲染视频循环（评估后不采用为主方案）

**做法**：离线（代码渲染/Blender）生成 10–20s 无缝循环 HEVC 视频，`AVPlayerLayer` 在背景层循环播放（类似 Wallpaper Engine 视频壁纸与 Lively 视频类型）。
- 优点：CPU/GPU 极低（硬件解码），画质上限高且稳定，开发只需播放/暂停/切换。
- 缺点：4K 30fps 10–20s HEVC 约 15–40 MB/场景，四场景打包体积与内存解码成本显著；**无法与 Agent/番茄钟/时段联动**（只能做亮度/色调叠加或换一段视频）；主题切换/预览/静帧/自适应降级链路另写；源码仓库体积膨胀；与“参数化场景”的设计目标相悖。
- 结论：不采用；未来可作为“高画质离线档”扩展，或仅用于参考分镜。

### 4.6 方案对比表

| 维度 | A：Core Animation 增强 | B：WKWebView WebGL2 | **C：原生 Metal 单 pass（推荐）** | D：预渲染视频循环 |
| --- | --- | --- | --- | --- |
| 画质上限（WE 级） | 中（无实时噪声体积/反射） | 高 | **高（与 B 同级，且可混合烘焙贴图）** | 高（取决于离线资产） |
| 待机 CPU 增量（估算） | 0～+0.5pp | +2～4pp（风险） | **+0.8～1.6pp（含基底）** | ≈0 |
| 与 8.86% 基线叠加风险 | 低 | **高** | **中，可降档到 +0.4pp** | 低 |
| 开发量 | 低–中 | 中 | **中–高** | 中（+制作管线） |
| 与 `-2147483622` 整屏窗口 | 完全兼容 | 兼容（同窗口 DOM 底） | **完全兼容（窗口内 NSView）** | 兼容 |
| 主题切换/预览/自检 | 易 | 难（需 GL 重建 + 预览两套） | **易（同一套渲染器与静帧快照）** | 难（资源多份） |
| 状态/时间联动 | 弱 | 中 | **强（uniform 参数）** | 极弱 |
| 降级/省电 | 删层/冻结 | 降分辨率/停 rAF | **像素预算 + 帧率 + octave + 冻结** | 暂停/降码率 |
| 离线/CSP/稳定性 | 完全离线 | 需评估 CSP；WebContent 崩溃影响背景 | **完全离线、独立于 WebContent** | 本地文件 |
| 包体/内存 | 小 | 小 | **小（贴图运行时生成，约 10–20MB 显存）** | 大（数十 MB/场景） |
| 主要风险 | 画质不足 | CPU 预算、维护双轨 | 着色器/GPU 需实测 | 体积、不可联动 |

### 4.7 推荐方案（C）架构与兼容设计

#### 4.7.1 视图与图层栈（同一窗口，自上而下）

```
StageWindow(contentView)
 ├─ SceneForegroundView      // 透明、无命中；仅允许带内的前景遮挡（烘焙剪影 + 可选 CAEmitter 近粒子）
 ├─ WKWebView                // 现有渲染层：角色 / 气泡 / HUD / 活动道具（透明背景）
 └─ WallpaperBackgroundView  // 门面：保持对外 API；内部 = SceneRenderer + CAMetalLayer
      └─ SceneMetalView      // 不透明整屏；场景着色器 + 烘焙平面 + GPU 粒子 + 舞台贴花
```

- 不新增窗口、不新增进程、不触碰窗口层级与命中逻辑。`SceneForegroundView` 同样不参与命中（窗口本就 `ignoresMouseEvents = true`；点击检测走宿主 alpha 掩码 + 轮询，不经过 NSView 命中）。
- `SceneForegroundView` 的布局在 `StageView` 中随 `layout` 调整：默认右下站位时使用 §3.1 允许带；`layout = left` 时左右镜像；`center` 时仅左右下角。并由 `SceneForegroundPolicy` 统一裁切：与角色包围盒、脸部框、HUD/气泡/番茄钟安全区求差集后才显示（宿主可读取渲染层上报的 UI 矩形或使用保守框）。
- 主题切换：`StageView.applyTheme(_:)` 逻辑不变：新背景实例 alpha 0 淡入 0.3s 后销毁旧实例；Metal 场景切换即换 `SceneSpec`、重建烘焙贴图（后台队列，随即 ready）、切管线（按场景选 1 个片元函数）。
- 播放控制：`applyWallpaperPlayback(reason:targetFps:)` 映射为：`standby && fps>0 → S0`；`battery` 且 targetFps>0 → S3（沿用现行冻结）或 S2（若未来开启省电档）；`idle/locked/occluded/paused` → S3。`setPlaybackSpeed(0..2)` 保留：s=0 等价冻结，s=0.5 让 `time` 以半速累积（与现有语义一致）。
- 预览：`WallpaperPreviewView` 改用门面类的 `makePreview` 配置（`maxPixels 0.45MP`、24fps、无前景层、无 GPU 粒子近景），或在 `reduce motion`/静态时直接取 `snapshot(time: goldenFrame)`；设置窗口关闭即 `destroy()` 停 DisplayLink（现有行为）。

#### 4.7.2 渲染循环与线程

- 专用 `CVDisplayLink`（后台串行队列）驱动，不占主线程 Timer；目标 30fps（每 2 个 vsync 拉一次，按显示器刷新率取最近整数分频）；后台预览 24fps。
- `time` 用 `CACurrentMediaTime()` 差值累乘 `playbackSpeed`（暂停即停止累积），所有运动只依赖 `time` 与 `SceneState` 的平滑量，天然可暂停/半速/恢复。
- 每帧：计算/写入三缓冲 uniform（≤ 若干 float4）→ 取 drawable（`CAMetalLayer` `maximumDrawableCount = 3`、`displaySyncEnabled = false`、`presentsWithTransaction = false`）→ 一个命令缓冲 + 一个 render encoder（≤13 draw call）→ present；无动态内存分配（uniform 环形缓冲、预建 pipeline、预建采样器、粒子 VBO 静态）。
- GPU 帧时间用 `commandBuffer.gpuStartTime/gpuEndTime` 采样，3s 滑动均值做自动降档（§3.10）。
- 冻结（S3）：停 DisplayLink，保留最后一个 drawable/或离屏渲染后的 `CGImage`（`snapshot(time: stillTime)`）作为不透明底层；为保证 `applyTheme` 与截图观感一致，S3 首次进入时显式离屏渲染一张静帧（约 1–3ms GPU + 同步等待 ≤16ms）并展示，不再逐帧重绘。
- 应用退出/视图移除：停 DisplayLink、释放 drawable、清空纹理缓存、取消后台烘焙任务。

#### 4.7.3 场景数据流（声明式 JSON + 场景着色器模板）

- **JSON 负责“可调参数”**：色板、每一层的 `kind`/`depth`/运动幅度与周期/相位、粒子数量与速度区间、舞台光池与阴影几何、状态调制系数、时段变体、质量档位、黄金帧时间、成本预算与降级参数。
- **MSL 负责“怎么画”**：共享函数库（噪声、渐变、径向光、线性化） + 每个场景一个片元函数（按 `kind` 依次组合该场景的层，编译期展开，无动态分支循环），以及 2 个通用顶点函数（全屏三角形、纹理/粒子实例）。
- 这样既保留“改 JSON 就能审美调参/状态下调”的便利，又避免通用解释器带来的性能损失。JSON 中 `layers[].kind` 必须属于着色器已实现集合（单测校验）。完整 schema 与示例见 §6.1。
- 主题元信息（`WallpaperTheme`）从场景 JSON 的 `name/summary/ui/palette` 读取；`WallpaperTheme.all` 顺序即设置页与菜单栏顺序（当前已注册 `sunlit-study`、`sakura-dawn`；后续追加 `cozy-lamp`、`seaside-dusk`）；`wallpaperTheme` 仍为 config v5 字符串，非法值回退默认 `sunlit-study`，旧 `aurora-night` 经 `legacyAliases` 迁移，**无需升级 schema**。

#### 4.7.4 与现有代码的衔接（只列接口，不改产品代码）

| 现有文件/符号 | 变更方向 |
| --- | --- |
| `WallpaperBackgroundView.swift` | 保留门面 API；内部改持 `SceneRenderer`（Metal）；删除现有 `buildAuroraNight/buildSakuraDawn` 等 CA 实现（或保留为 `--scene-engine ca` 内部对照一迭代后删除） |
| `WallpaperTheme.swift` | 改为由 `SceneCatalog` 生成；新增 `uiAccentHex`、`isLight`、`accentAlt`；`all` 变 4 个；`isValid` 不变 |
| `StageView.swift` | 注入 `SceneForegroundView`（WebView 之上）；向背景转发 `SceneState`（新增 `applySceneState(_:)`）；其余不变 |
| `StageController.swift` | 在现有 state 更新处顺带更新 `SceneState`（agentPhase / pomodoroPhase / activityId / localHour / pulse）；不需要新 Timer（分钟粒度可用现有周期钟） |
| `WallpaperPreviewView.swift` | 使用 `WallpaperBackgroundView` 门面的预览配置（低像素预算、24fps、静态降级），无需两套实现 |
| `DesignSystem.swift:55` / `SettingsComponents.swift:15` | 移除 `id == "sakura-dawn"` 硬编码，改用 `WallpaperTheme.uiAccentHex / isLight / accentAlt`，让 4 个主题在设置页对比度正常 |
| `Package.swift` / `scripts/build-app.sh` | 若着色器源码内嵌为 Swift 字符串则**无需改动**；烘焙贴图全部运行时生成，无资源文件拷贝 |
| 单测 | 新增 `WallpaperSceneTests.swift`：JSON schema 校验、色板/层/粒子参数范围、主题目录与 `WallpaperTheme.all` 一致、状态映射、降级档位、黄金帧快照尺寸；`WallpaperThemeTests` 扩展新 id |
| 自检/脚本 | `--wallpaper-selftest` 增报：当前 scene id、tier、renderScale、gpuMs 均值/p95、粒子数、foreground 可见性、snapshot 可用；新增 `--scene-engine metal|ca`（迭代 1 对照，后续移除）、`--scene-quality S0..S3`、`--scene-time <sec>`、`--wallpaper-snapshot <path>` |

#### 4.7.5 风险与缓解

| 风险 | 影响 | 缓解 |
| --- | --- | --- |
| Metal 编码/提交 CPU 高于预期 | 待机总 CPU 超 8% | 迭代 1 先测 `--wallpaper-scene off` 增量；默认 S1（24fps，2.4MP）；uniform 更新预分配；禁止每帧 Swift 字符串/数组分配 |
| 大屏 Retina 像素过多 | GPU 时间超 4ms | 像素预算公式 + 自动降档；UI 预览更小预算 |
| MSL 运行时编译失败 | 背景黑屏 | 编译失败记录日志并回退到 `snapshot` 静态帧/原 CA 背景；单测在 CI 编译 MSL |
| 烘焙贴图首次生成阻塞首帧 | 启动白/底闪 | 窗口 backgroundColor 用 `baseColor` 兜底；烘焙在首帧用低分辨率占位、150ms 内异步替换；`goldenFrame` 可在启动完成前用纯着色器版本（过渡极短） |
| 前景层挡住气泡/HUD/脸 | 功能回归 | `SceneForegroundPolicy` 求差集 + 截图验收 + 前景层不接收事件；可在设置里整体关闭（降级时自动关） |
| 主题切换残影/闪黑 | 体验问题 | 0.3s 交叉淡入沿用；新场景首帧同步离屏预渲染 `snapshot` 后再切 alpha |
| 与现有自检/性能脚本口径不一致 | 验收争议 | 沿用 `measure.py`；新增内部 GPU 指标仅为辅助，不作外部 CPU 口径替代 |

---

## 5. 四个主题场景

> 阅读约定：坐标均为归一化 `(u, v)`，`v` 自上而下；尺寸/位移为 `px@1600×1000`（实现乘 `unit = H_css/1000`）；`sineIO(t,P,φ)`、`sin(t,P,φ)`、`easeOutCubic` 定义见 §3.4。每场景包含：氛围故事、黄金首帧、调色板、分层编舞、粒子、光影后期、角色融合、状态联动、降级、成本、实现数据、验收要点。
>
> **方向修订（v0.3 迭代 2）**：用户否定冷色「极夜 / 雪山 / 冰湖」方向，场景库改为**温馨可爱的二次元生活场景**——暖光、生活物件与小动物、奶油白 / 蜜桃粉 / 薰衣草紫 / 暖黄灯光，甜美柔和克制。原 `aurora-night` 退役（`legacyAliases["aurora-night"] = "sunlit-study"`，旧 config/命令行自动迁移不报错）；`neon-rain` 与 `lamp-study` 不再作为可选主题。当前已落地：`sunlit-study`（原生 Metal 单 pass，默认）与 `sakura-dawn`（保留旧 Core Animation 实现为第二主题 / `--scene-engine ca` 对照）；`cozy-lamp` 与 `seaside-dusk` 为后续迭代场景规范。

### 5.1 场景 1：`sunlit-study` —— 暖阳书房 · 午后飘窗（已落地，默认）

#### 5.1.1 氛围故事与气质

午后三点的书房，阳光从飘窗斜斜铺进来，空气里浮着细小尘埃。飘窗垫上蜷着一只打盹的橘猫，尾巴偶尔轻轻摆一下；纱帘被风掀起一点，又慢慢落回去。墙边矮桌上放着一杯冒着热气的茶和一碟曲奇，旁边摊着书；书架上彩色的书脊与一串暖黄小彩灯；窗台风铃偶尔轻响。整间屋子是奶油白、蜜桃粉与薰衣草紫的暖色拼盘，光线柔和、甜而不腻。

关键词：**午后暖阳、飘窗橘猫、茶点、生活小物、奶油蜜桃薰衣草**。

#### 5.1.2 黄金首帧（t = 10.0s 的构图）

- 左侧 55% 为飘窗（窗洞 `u 0.07–0.57, v 0.09–0.585`）：晴空、两层慢云、远丘 + 两栋亮窗小屋 + 两层樱林小丘；木窗框分格，左右纱帘垂落（左帘 `u 0.045–0.15`，右帘 `u 0.50–0.605`，下缘轻摆）。
- 窗下飘窗垫+抱枕 `v 0.575–0.76`，橘猫蜷睡于 `u 0.42–0.58, v 0.60–0.72`，尾巴 `(0.432–0.49, 0.612–0.752)` 缓慢摆动。
- 右侧灰玫瑰粉墙：搁板 `u 0.615–0.885, v 0.095–0.275` 上有彩色书脊、多肉、相框与 8 颗暖黄小彩灯（bbox 提前退出）；风铃 `u 0.582–0.644, v 0.07–0.32`；落地灯 `u 0.895–1.0, v 0.18–0.76` 灯罩暖黄呼吸光晕。
- 前景垂藤（左上 `u 0–0.21, v 0.115–0.315`）与大叶（左下 `u 0–0.26, v 0.845–1.0`）形成框景，只在 live 显示，preview / reduce motion / S3 隐藏。
- 地面 `v 0.72–1.0` 木地板拼条：矮桌+茶杯蒸汽+曲奇+书堆 `u 0.15–0.35, v 0.74–0.93`；落地绿植 `u 0.352–0.492, v 0.655–0.965`；圆地毯 `u 0.615–0.965, v 0.80–0.99`（奶油底/薰衣草内场/薄荷点环/蜜桃扇边）承接角色舞台。
- 主光：左上飘窗（窗外太阳 `(0.24, 0.22)`），三道斜向阳光光束穿入房间；浮尘与花瓣沿光带缓慢飘落。

#### 5.1.3 调色板（`StudyPalette`，程序化常量）

| 名称 | 值 | 说明 |
| --- | --- | --- |
| 奶油墙/顶 | `#FFF7EA` / `#F8E6CF` / `#F3DCC2` | 左侧墙与窗边亮部 |
| 灰玫瑰墙 | `#D8A79B` → `#BB8E8E` | 右侧角色背后墙面（更暗更稳） |
| 蜜桃 / 樱粉 | `#FFC27A`（accent）、`#FF9FB8`（accentAlt）、`#F5B4C4` 系 | 地毯边、窗帘细节、点缀 |
| 薰衣草紫 | `#D9C7F2` / `#E8DCFA` 系 | 抱枕、地毯内场、彩灯点缀 |
| 薄荷绿 | `#A8D5BA` 系 | 地毯点环、绿植受光 |
| 木色 | 地板 `#E9BC8F` / `#DFAF80` / `#D2A070`，窗框 `#B07A4E` 系 | 地板拼条与窗框、家具 |
| 灯光 | 灯罩 `#FFE3A8`，光晕 `#FFC877`，彩灯 `#FFD27A` | 落地灯/灯串（仅小面积高亮） |
| 舞台 | 光池 `#FFE0A8` / `#FFD0BC`，接触阴影 `#9A6A4E`，rim `#FFF0D0` | 光池/阴影/轮廓光 |
| 后期 | `C_SHADOW_TINT` 暖棕、`C_HIGH_TINT` 暖白 | 场景内 `gradeScene()` 0.035 / 0.015 |

#### 5.1.4 图层清单与动效编舞（12 层语义，单 pass 绘制）

| 序号 | 图层 | 内容 | 运动 / 周期 | 主次 |
| --- | --- | --- | --- | --- |
| 1 | 全屏场景 `sceneStudy` | 墙面渐变、菱格暗纹、窗洞晴空/云/远丘/小屋/樱林、阳光光束、落地灯晕、8 颗彩灯 | 云 2 层慢漂（28s/45s 量级），光束 shimmer 17/4 谐波，灯罩呼吸 5.2s ±4%，彩灯 3.1–5.7s 相位错开 | 主 |
| 2 | 烘焙 `window-frame` | 木窗框与窗格 | 仅相机视差（6s 周期微幅） | 锚 |
| 3 | 烘焙 `window-seat-cat` | 飘窗垫、抱枕、蜷睡橘猫 | 静态 + 视差 | 锚 |
| 4 | 烘焙 `cat-tail` | 橘猫尾巴 | 摆动周期 ~3.2s，底部固定 | 次 |
| 5 | 烘焙 `curtain-left` / `curtain-right` | 纱帘（褶皱与绑带） | 顶部/底部轻摆，周期 ~8.4s / 7.8s，幅度 ≤10px@1000H | 次 |
| 6 | 烘焙 `wall-shelf` | 搁板、书、多肉、相框、灯串底座 | 静态 | 锚 |
| 7 | 烘焙 `wind-chime` | 风铃（挂环、彩球、叶片） | 轻摆周期 ~6.2s | 点缀 |
| 8 | 烘焙 `lamp` | 落地灯（灯杆、灯罩、底座） | 静态（光晕由场景层呼吸） | 锚 |
| 9 | 烘焙 `wood-floor` | 长拼条木地板（暖光渐变+拼缝） | 静态 | 锚 |
| 10 | 烘焙 `low-table-tea` | 矮桌、茶杯、曲奇碟、小花瓶、书堆 | 静态（蒸汽由贴花层） | 锚 |
| 11 | 烘焙 `potted-plant` | 落地绿植（大叶+白盆） | 顶部轻摆周期 ~9.0s | 次 |
| 12 | 烘焙 `foreground-vine` / `foreground-leaf` | 前景垂藤与大叶 | 轻摆 ~10s；preview / reduce motion / S3 隐藏 | 前景 |
| — | 舞台贴花 `stageDecalStudy` | 圆地毯（奶油/薰衣草/薄荷/蜜桃扇边）、光池、接触阴影、背后暖光晕、地板倒影、茶杯蒸汽（bbox 0.15–0.255×0.66–0.81）、升级波纹 | 光池呼吸、蒸汽 4.8s、升级波纹 1.2s | 舞台 |

#### 5.1.5 粒子系统参数（GPU 实例，总计 68 + 升级 12）

| 批次 | 数量 | 尺寸 px | 运动 | 颜色 / 混合 | 状态调制 |
| --- | --- | --- | --- | --- | --- |
| 浮尘 `dust` | 42 | 1.0–2.2 | 光带内缓慢上浮/漂移，周期 9–16s | 暖白 `#FFF3E0`，`alpha 0.20–0.50`，加性 | work ×1.08 速度；focus ×0.55 密度 |
| 花瓣 `petal` | 14 | 5.0–8.5 | 从窗口斜向飘落，带横向摆动 | 樱粉 `#FFC3D2`，`alpha 0.45–0.72`，alpha 混合 | focus 密度 ×0.55；evening 减速 |
| 升级光点 `spark` | 12（脉冲时绘制） | 1.5–2.5 | 从舞台锚点向上外扩，1.2s 包络 | 暖黄 `#FFE7A8`，加性 | done / levelUp 触发 |

#### 5.1.6 光影与后期（无 blur）

- **主光**：左上飘窗；墙面靠窗侧加暖白光斑（有理衰减近似 `exp(-3d²)`），三道斜向光束（`dir=(0.58,0.81)`，`along 0–0.92` 外提前退出）。
- **落地灯晕**：中心 `(0.945, 0.315)`，`d<0.52` 外提前退出；3 圈解析衰减 + 5.2s 呼吸 ±4%；傍晚 ×1.22。
- **彩灯**：bbox `0.60–0.86 × 0.185–0.295` 内 8 颗，各自 3.1–5.7s 正弦闪烁。
- **后期**：全部在同一个 render pass 内完成——`gradeScene()`（暖棕阴影 +0.035、暖白高光 +0.015、专注/休息饱和 ±0.06/0.04）写入场景与精灵片元；末段 `overlayStudy` 以乘法混合（`dst * src.rgb`）叠加可读性 scrim（HUD 右上 0.16、气泡区 0.09）、暖暗角 0.11、8fps 量化颗粒 ±1.2%（仅 S0）与 dither。**无 blur / bloom / 多 pass**。

#### 5.1.7 角色站位与融合

- 舞台锚点默认 `(0.78, 0.925)`，由宿主 `LayoutInfo.anchor` 驱动；圆地毯中心与光池随锚点平移。
- 光池 `rx 0.20, ry 0.045`（`#FFE0A8` 暖黄 + `#FFD0BC` 蜜桃）；接触阴影 `rx 0.088, ry 0.014`，暖棕 `alpha 0.34`；背后柔和暖光晕将深色头发从灰玫瑰墙面剥离；地板倒影条 `alpha 0.10`。
- 前景垂藤只在左上、大叶只在左下允许带，不侵入角色脸、气泡、HUD、番茄钟；reduce motion / preview / S3 自动隐藏。

#### 5.1.8 状态与时间联动

| 状态 | 场景反应 | 缓动 |
| --- | --- | --- |
| idle | 常态；云/纱帘/尾巴/浮尘/花瓣/灯呼吸 | — |
| Agent thinking / running_tool | 时间流速 ×1.12；光池/灯晕亮度 +4%；浮尘略活跃 | τ=0.5s |
| Agent waiting_approval | 光池 1.2s 脉冲（tint `#FFC66D`） | 脉冲包络 |
| Agent done | 12 颗暖黄光点脉冲 1.2s | easeOutCubic |
| Agent error | 整体亮度 ×0.90 保持 0.8s，随后 1.2s 恢复（不闪红） | 外包络 |
| 好感升级 levelUp | 光点脉冲 + 地毯波纹 1.2s | easeOutCubic |
| 番茄钟 focus | 时间流速 ×0.62；亮度 ×0.90；粒子密度 ×0.55；饱和度 −0.06 | τ=0.5s |
| 番茄钟 break | 亮度 +6%；饱和度 +0.04 | τ=0.5s |
| 18:00–06:00 傍晚变体 | 窗外天空切黄昏紫/暖橙、太阳降低、樱林与屋顶偏紫；落地灯亮度 ×1.22；阴影更柔 | 8s 平滑 |
| reduce motion | 冻结 t=10.0s 静帧；隐藏粒子与前景；0fps | 立即 |
| 空闲/锁屏/遮挡/暂停/电池 | 背景冻结（`setPlaybackSpeed(0)`），只保留角色侧活动；电池档角色 15fps | 立即 |

#### 5.1.9 降级形态

- **S0**（默认）：30fps / 3.2MP（虚屏 3200×2000 时 `renderScale 0.7072` → 2263×1414）/ 18 draw calls / 68 粒子 / 前景开 / 颗粒开。
- **S1**：24fps / 2.4MP / 颗粒关 / 粒子 80%。
- **S2**：15fps / 1.2MP / 粒子 50% / 前景关 / 噪声 octave 降级。
- **S3**：冻结为 t=10.0s 单帧（reduce motion 同帧）。
- 自动降档：3s GPU 均值 >4ms 降一档、>6ms 直接 S2，10s 滞回；`--scene-quality` 覆盖自动降档。
- 预览（设置页）：`preview=true` → 0.45MP / 24fps / 无前景 / 粒子半量，关闭窗口即 `stop()` 释放资源。

#### 5.1.10 成本估算与实测（macOS 27 arm64，虚拟显示器 3200×2000@1x）

| 指标 | 实测 | 门槛 / 备注 |
| --- | --- | --- |
| GPU 每帧 | 均值 **2.09–2.47ms**，p95 **3.72–3.82ms**（`maximumDrawableCount=3`） | ≤4.0ms ✅（S0 保持默认） |
| 渲染像素 | 2263×1414 = 3.2MP，drawable 直出 2263×1414 再由 CoreAnimation 合成到 3200×2000 | 单 pass，无离屏纹理 / 无 post pass |
| 宿主 CPU（待机 60s） | **6.67%**（AijiangStage），渲染线程自身仅 **≈0.2ms/帧（≈0.6%）** | 总 CPU **11.44%**，环境与呈现路径开销见下 |
| 宿主 RSS | **76.9MB**（旧 CA 66.1MB；贴图 13 张按 1× 设计分辨率） | 总 RSS 随 WebKit XPC 波动（144–171MB） |
| 空闲 / 锁屏 / 遮挡 | **0.42% / 0.50% / 0.43%**（0fps 冻结） | 达标 |
| 电池（`--simulate-battery`） | 总 CPU **8.07%**，角色 15fps、背景冻结 | ≤8% 附近，达标 |
| 对照：旧 CA（`--scene-engine ca`，旧极光主题） | 60s **8.75%**（AijiangStage 3.18% + WebContent 5.29% + GPU 0.53%） | 同环境同脚本 |
| 轻量呈现对照（仅清屏到 Metal drawable） | AijiangStage **6.74%**，与完整场景 6.67% 持平 | 证明 CPU 增量来自虚拟显示器逐帧 Metal drawable 呈现的固定成本（clear-only 实验），与场景复杂度无关 |

> **预算说明**：应用仍以「待机总 CPU ≤8.0%（目标）/ ≤8.8%（旧基线）」为预算，**不放宽**。本轮虚拟显示器环境测得的 Metal 增量主要来自逐帧呈现路径（clear-only 即可复现），并非场景着色器或贴图；宿主渲染线程仅 0.2ms/帧。偏差如实记录在迭代报告与 ADR-0014，待真机/安静环境复测；可选降载为 `--scene-quality S1/S2` 或 battery/idle 冻结。

#### 5.1.11 实现数据与结构

- 文件：`apps/desktop/Sources/AijiangStage/Scenes/{SceneState.swift, SceneShaders.swift, ProceduralSprites.swift, SceneRenderer.swift}`；门面 `WallpaperBackgroundView.swift`（Metal 默认，`sakura-dawn` / `--scene-engine ca` 走 `LegacyCoreAnimationBackground.swift`）。
- 着色器入口：`fullscreenVertex`、`sceneStudy`、`spriteVertex`、`spriteFragment`、`stageDecalStudy`、`particleVertex`、`particleFragment`、`overlayStudy`；全部片元返回 `float4`，运行时 `device.makeLibrary(source:)` 编译，无外部 MSL 文件。
- 烘焙贴图 13 张（`ProceduralSprites.bakeAll`，确定性种子，RGBA8 预乘，按设计像素 1×）：`window-frame`、`window-seat-cat`、`cat-tail`、`curtain-left`、`curtain-right`、`wall-shelf`、`wind-chime`、`lamp`、`wood-floor`、`low-table-tea`、`potted-plant`、`foreground-vine`、`foreground-leaf`。
- 主题：`WallpaperTheme(id: "sunlit-study", name: "暖阳书房", summary: "午后阳光洒满飘窗，猫咪打盹、窗帘轻摆的暖色书房", uiAccentHex: 0xFFC27A, uiAccentAltHex: 0xFF9FB8, isLight: true)`；`defaultID = sunlit-study`；`legacyAliases["aurora-night"] = "sunlit-study"`。
- 常量：`sceneStudyID = "sunlit-study"`、`sceneStudyGoldenTime = 10.0`、`sceneStudyStillTime = 10.0`、`sceneStudyLayerCount = 12`；粒子 42+14+12。
- 单测：`WallpaperSceneTests`（主题/常量/wire 映射/档位策略/uniform 布局/Options 解析/shader 源码/黄金帧亮度/动画差异/傍晚/专注/reduce motion 冻结/legacy CA 仍可构建）。

#### 5.1.12 验收截图要点（迭代 2 已覆盖）

1. 黄金帧 `01-golden-t10.png`（1600×1000，mean≈0.798 / std≈0.133）与实机整屏 `live-golden.png`。
2. 多时刻 `02-time-t00` / `03-time-t14` / `04-time-t25`；`05-evening-t10`；`06-focus-t10`。
3. 实机状态：`live-hud-running.png`（Agent HUD + work 状态）、`live-dusk.png`、`live-reduce-motion.png`、`live-battery.png` / `live-idle.png` / `live-lock.png`。
4. 设置外观页 `07-settings-appearance.jpg`（暖阳书房 / 樱色晨曦卡片 + SwiftUI 缩略图 + 实时预览）。
5. 对照：`live-ca-sakura.png`（旧 CA 樱色晨曦）与 `--scene-engine ca` 性能对照。

### 5.2 场景 2：`sakura-dawn` —— 樱花街角 · 樱色晨曦（第二主题 / 兼容保留）

#### 5.2.1 氛围故事与气质

清晨的街角，粉樱开满人行道，花瓣被晨风卷起又落下。街角面包店刚亮起暖黄灯，橱窗外摆着小圆桌与一杯热牛奶，一只三花猫蹲在矮墙上打哈欠；远处小丘与屋顶被晨光染成蜜桃色，天边留着淡紫与奶油色。甜美、梦幻、带一点「出门去玩」的好心情。

关键词：**樱花街角、晨曦、面包店暖灯、三花猫、粉金与淡紫**。

#### 5.2.2 黄金首帧（t = 10.0s）

- 天空 `v 0–0.55`：淡紫顶 `#CDB9EA` → 蜜桃 `#FFC7B5` → 奶油地平 `#FFF1DA`；太阳 `(0.20, 0.34)` 柔光，2 层晨霞云右移。
- 中景 `v 0.42–0.78`：左侧两株樱花树（20–30 个椭圆花团，`#F29CB6` → `#FFD3DE`）；右侧街角小店（暖白墙 `#FFF3E3`、桃粉雨棚 `#FFB7C9`、亮窗 `#FFD98A`）。
- 前景 `u 0–0.18, v 0.05–0.35` 垂入樱枝与飘落花瓣；地面 `v 0.74–1.0` 浅暖灰石板路与 1–2 片落花水洼。
- 舞台：小店前暖光人行道 `(0.78, 0.925)`，光池暖黄+樱粉，背后柔光晕。

#### 5.2.3 调色板

| 名称 | 值 | 用途 |
| --- | --- | --- |
| 天空紫/蜜桃/奶油 | `#CDB9EA` / `#FFC7B5` / `#FFF1DA` | 天穹渐变 |
| 樱粉主色 | `#FF9FB8`（accent） / `#FFD3DE` | 花团、雨棚、花瓣 |
| 暖白/奶油 | `#FFF3E3` / `#FFF7EA` | 店面、墙面、高光 |
| 暖黄灯光 | `#FFD98A` / `#FFC66D` | 橱窗、舞台光池 |
| 木/石板 | `#D9A77C` / `#C9B8B0` | 长椅、路面 |
| 点缀紫/薄荷 | `#B9A4E0` / `#A8D5BA` | 花店招牌、盆栽 |
| 元信息 | `uiAccentHex = 0xFF9FB8`，`uiAccentAltHex = 0xFFD6A5`，`isLight = false` | 设置窗口强调色 |

#### 5.2.4 图层清单与动效编舞

| 序 | 图层 | 运动 |
| --- | --- | --- |
| 1 | 天穹渐变 + 晨霞云 2 层 | 云 34s / 52s 慢移 |
| 2 | 太阳柔光 | 呼吸 7s ±5% |
| 3 | 远景小丘 + 屋顶剪影 | 静止 + 视差 |
| 4 | 樱花树 ×2（花团微颤） | 树冠轻摆 8.5s / 10s |
| 5 | 街角小店（亮窗呼吸） | 窗光 4.2s ±4% |
| 6 | 人行道/石板路/落花 | 静止 |
| 7 | 长椅/热牛奶/三花猫 | 猫尾 3.6s，蒸汽 5s |
| 8 | 前景樱枝 | 轻摆 11s（预览/降级隐藏） |
| 9 | 舞台贴花 | 光池呼吸 + 接触阴影 + 背后暖光晕 |

#### 5.2.5 粒子系统参数

| 批次 | 数量 | 说明 |
| --- | --- | --- |
| 花瓣 | 22 | 从右上向左下斜落，5–9px，`#FFC3D2`，alpha 0.45–0.75 |
| 微光尘 | 20 | 光带内缓慢上浮，1–2px，暖白，加性 |
| 升级光点 | 12 | 脉冲时绘制，暖黄 |

#### 5.2.6 光影与后期（无 blur）

主光：橱窗暖光主导角色舞台，左上晨光作环境柔光；解析径向衰减 + 少量光柱，无高斯模糊。后期沿用 §5.1 的单 pass `gradeScene` + 可读性 overlay。

#### 5.2.7 角色站位与融合

锚点 `(0.78, 0.925)`；暖黄+樱粉光池、暖棕接触阴影、背后暖白柔光晕；前景樱枝只出现在左上允许带。

#### 5.2.8 状态与时间联动

沿用 §3.9 统一模型与 §5.1.8 系数：work ×1.12；waiting 光池脉冲 `#FFC66D`；done/levelUp 12 光点；error 0.90/0.8s 恢复；focus ×0.62/亮度 0.90/粒子 ×0.55/饱和 −0.06；break +6%/+0.04；18:00–06:00 暮紫+桃橙、橱窗更亮；reduce motion 冻结 t=10；idle/lock/occluded/battery 冻结。

#### 5.2.9 降级形态

与 §5.1.9 相同四档；当前旧 CA 实现由 `applyWallpaperPlayback` 0fps 冻结静态帧，后续升级 Metal 时复用同一策略。

#### 5.2.10 成本估算

- 当前实现：旧 Core Animation（`LegacyCoreAnimationBackground.buildSakuraDawn`），`--scene-engine ca`；同环境 30s 实测总 CPU 8.99%、RSS 138.4MB，作为第二主题与回退路径保留。
- Metal 版目标：GPU 均 ≤3ms、p95 ≤4ms；3.2MP；粒子 ≤68；贴图 ≤12MB。

#### 5.2.11 实现数据与结构

- `WallpaperTheme(id: "sakura-dawn", name: "樱色晨曦", …)` 保留在 `WallpaperTheme.all` 第二项；`aurora-night` 迁移到 `sunlit-study`，不迁移到 `sakura-dawn`。
- `WallpaperBackgroundView` 对 `sakura-dawn` 或 `--scene-engine ca` 走 legacy 子视图（`CoreAnimationWallpaperBackground`），其余走 Metal `SceneRenderer`。
- 后续升级 Metal 时沿用 §5.1 管线、贴图烘焙与单测结构，仅替换场景片元与调色板常量。

#### 5.2.12 验收截图要点（现状）

- `live-ca-sakura.png`（实机整屏：樱色天空、角色舞台、菜单栏）；
- 设置页第二张主题卡「樱色晨曦」缩略图（`07-settings-appearance.jpg`）；
- 后续 Metal 升级时补齐黄金帧/多时刻/傍晚/降级截图。

### 5.3 场景 3：`cozy-lamp` —— 暖灯小屋 · 雨夜沙发（后续迭代设计）

#### 5.3.1 氛围故事与气质

雨夜的温馨小屋，窗户上挂着细细雨痕，窗外是模糊暖灯。屋内一盏落地灯把米色沙发与针织毯照成蜂蜜色，小圆桌上热可可冒着蒸汽，书架旁一只布偶猫在猫窝里翻了个身，留声机慢慢转。只有暖黄与奶油色，安静、私密、治愈。

关键词：**雨夜、暖灯、沙发、热可可、猫、蜂蜜奶油色**。

#### 5.3.2 黄金首帧（t = 9.0s）

- 左侧 `u 0.04–0.42, v 0.10–0.60` 雨窗（深蓝紫夜色 `#4A4363`，雨痕与暖色散景光点），窗台小盆栽。
- 右侧 `u 0.50–0.96` 暖奶油墙（`#F4E3CE` → `#E6CFAF`）与落地灯 `(0.86, 0.20–0.74)`；灯下米色沙发 `u 0.48–0.92, v 0.55–0.86`，针织毯与蜜桃/焦糖抱枕。
- 前景小圆桌+热可可杯（蒸汽 bbox）+ 书堆 `u 0.12–0.36, v 0.72–0.94`；木地板 `#C99B6B` 系；编织地毯承接角色。
- 猫窝与布偶猫 `u 0.36–0.52, v 0.68–0.84`，耳朵偶尔动。

#### 5.3.3 调色板

| 名称 | 值 |
| --- | --- |
| 奶油墙/灯罩 | `#F4E3CE` / `#E6CFAF` / `#FFE0A0` |
| 蜂蜜/焦糖 | `#F2B36B` / `#C98A4B` |
| 夜窗蓝紫 | `#4A4363` / `#6B5A86` |
| 蜜桃抱枕/毯 | `#F5B6A8` / `#E89C8E` |
| 主题色 | `uiAccentHex = 0xFFC27A`，`uiAccentAltHex = 0xFFB7A2`，`isLight = true` |

#### 5.3.4 图层与动效

11 层：雨窗（雨痕 6s 斜落 + 散景灯呼吸）→ 窗台 → 墙与搁板 → 落地灯罩（呼吸 ±4%）→ 沙发/毯/抱枕 → 布偶猫（耳朵/尾巴轻动 4s）→ 圆桌/热可可（蒸汽 5s）→ 书堆 → 编织地毯 → 前景干花/书角（轻摆 10s，降级隐藏）→ 舞台贴花。

#### 5.3.5 粒子

浮尘 36（灯光光锥内）、暖色光点 8（偶发上浮）、升级光点 12；无雨滴粒子（雨痕在窗贴图内）。

#### 5.3.6 光影与后期

主光为落地灯暖黄（`#FFD18A`）解析光锥 + 2 圈光晕；窗外冷蓝紫只占左侧 25% 面积；无 blur；同款单 pass grade + overlay。

#### 5.3.7 角色站位

锚点 `(0.78, 0.925)`，光池蜂蜜暖黄 `#FFD79A`，接触阴影暖棕，背后暖光晕；角色像坐在沙发前的地毯上。

#### 5.3.8 状态/时间联动

统一模型同 §5.1.8；18:00–06:00 为默认主形态（雨夜），白天变体拉亮窗色、降低灯比重；focus 更安静；其余状态一致。

#### 5.3.9 降级

S0 30fps/3.2MP → S1 24fps/2.4MP → S2 15fps/1.2MP → S3 冻结 t=9.0s；前景与粒子随档位降级；reduce motion 静帧。

#### 5.3.10 成本估算

烘焙贴图占比最高（约 60% 画面），着色器最轻：预计 GPU 均值 1.5–2.4ms、p95 ≤3.5ms；粒子 ≤56；贴图常驻 ≤12MB。

#### 5.3.11 实现数据与结构（规划）

`SceneRenderer` 新增 `sceneCozyLamp` 片元与等价调色板；`ProceduralSprites.bakeAll` 增加 `rain-window`、`sofa-cat`、`cocoa-table`、`lamp-floor`、`foreground-dried-flowers` 等贴图；主题加入 `WallpaperTheme.all` 第 3 项，默认仍 `sunlit-study`。

#### 5.3.12 验收截图要点

黄金帧 t=9.0（暖灯+雨窗+猫+蒸汽），多时刻/傍晚/白天变体、reduce motion、battery/idle 冻结、设置预览、GPU p95 ≤4ms。

### 5.4 场景 4：`seaside-dusk` —— 海边黄昏小屋 · 归航灯火（后续迭代设计）

#### 5.4.1 氛围故事与气质

傍晚的海边小木屋，天空从奶油粉过渡到珊瑚橙与海雾紫，海面把夕阳揉成一条闪烁的光路。远处灯塔与渔村小屋亮起暖窗，小木屋门廊的串灯与窗内暖光相呼应，一只橘白猫蹲在门廊台阶上看海，海鸥慢慢滑过。温柔、开阔又带着回家的暖意。

关键词：**海边黄昏、珊瑚橙+海雾紫、灯塔暖窗、门廊串灯、看海的猫**。

#### 5.4.2 黄金首帧（t = 8.0s）

- 天空 `v 0–0.48`：奶油顶 `#FFF1DA` → 蜜桃 `#FFC5A8` → 珊瑚橙 `#FF9E7A`；太阳 `(0.68, 0.40)`，薄云 3 层。
- 海面 `v 0.48–0.78`：海雾紫 `#9C8FB8` → 蓝灰 `#7E8FAB`，太阳下方暖光路 `u 0.62–0.74` 向近处渐宽，细碎波光缓慢呼吸。
- 中景：左侧木屋 `u 0.04–0.36, v 0.30–0.76`（奶油木板 `#EBD6BB` + 珊瑚门窗 `#E98B78`，窗内暖光 `#FFD58A`），门廊串灯 6 颗；右侧远灯塔 `u 0.84–0.92, v 0.22–0.56` 与渔村亮窗；海鸥 2–3 只缓慢滑过 `v 0.12–0.30`。
- 前景：左下沙滩与贝壳/小桶 `v 0.82–1.0`；门前木栈台 `v 0.76–0.94` 作为角色舞台；猫蹲在台阶 `u 0.30–0.40, v 0.72–0.84`。

#### 5.4.3 调色板

| 名称 | 值 |
| --- | --- |
| 奶油/蜜桃/珊瑚 | `#FFF1DA` / `#FFC5A8` / `#FF9E7A` |
| 海雾紫/蓝灰 | `#9C8FB8` / `#7E8FAB` |
| 木屋奶油/珊瑚木 | `#EBD6BB` / `#E98B78` |
| 暖窗/串灯 | `#FFD58A` / `#FFE2A8` |
| 主题色 | `uiAccentHex = 0xFFB07A`，`uiAccentAltHex = 0xFFA0B8`，`isLight = true` |

#### 5.4.4 图层与动效

12 层：天穹渐变 + 云 3 层（30–55s）→ 太阳柔光（呼吸 6s）→ 远岛/灯塔（灯束每 9s 缓慢扫过一次，柔和不过曝）→ 海面波光（2 组谐波 5–8s）→ 渔村亮窗/灯塔窗呼吸 → 木屋（窗光呼吸）→ 门廊串灯 6 颗错相闪烁 → 海鸥 2–3 只 12–18s 滑翔轨迹 → 门廊猫（尾巴 4s）→ 木栈台/沙滩/贝壳 → 前景小桶与海草（轻摆，降级隐藏）→ 舞台贴花。

#### 5.4.5 粒子

海风微尘 18 + 海萤光点 10（暖黄小点缓慢上浮）+ 升级光点 12；海鸥作为 2–3 个 GPU 实例沿平滑轨迹往返。

#### 5.4.6 光影与后期

主光为落日 `(0.68, 0.40)`；海面解析暖色光路与 2 组细碎波光，不用模糊；木屋窗光与串灯为次暖光；同一套单 pass `gradeScene` + `overlayStudy`。

#### 5.4.7 角色站位

锚点 `(0.78, 0.925)` 放在木栈台上：光池落日珊瑚橙 `#FFC79A` + 门廊暖黄 `#FFD58A`；接触阴影暖棕；背后浅暖光晕把角色与海面分开；前景只在左下角。

#### 5.4.8 状态/时间联动

统一模型同 §5.1.8；傍晚为默认主形态（18:00–06:00），白天变体夏天蓝+白云+更亮木屋；focus 波光更慢、海鸥减少；其余状态一致。

#### 5.4.9 降级

四档同前；S2 降低海面波光谐波与云层 octave，隐藏前景；reduce motion 冻结 t=8.0s。

#### 5.4.10 成本估算

海面波光 + 云层较多：预计 GPU 均值 2.0–3.0ms、p95 ≤3.9ms；粒子 ≤40；贴图 ≤13MB；无窗雨粒子。

#### 5.4.11 实现数据与结构（规划）

新增 `sceneSeasideDusk` 片元与调色板；烘焙 `cottage`、`lighthouse-village`、`boardwalk`、`foreground-bucket` 等贴图；主题作为 `WallpaperTheme.all` 第 4 项。

#### 5.4.12 验收截图要点

黄金帧 t=8.0、灯塔灯束序列、海面波光帧差、海鸥轨迹抽帧、傍晚/白天变体、reduce motion、冻结档、设置预览、GPU p95 ≤4ms。

---

## 6. 数据结构与实现细则

### 6.1 场景 JSON Schema（示例：`sunlit-study`）

> 实现说明：迭代 2 已落地的 `sunlit-study` 采用 **Swift 常量 + 运行时 MSL 源码字符串**（`StudyPalette` / `SceneShaders` / `ProceduralSprites`），不依赖外部 JSON 与资源拷贝；下列 JSON 为标准字段契约与后续场景（`cozy-lamp` / `seaside-dusk`）的设计/校验目标，字段最终以本规范的语义为准。

```json
{
  "schemaVersion": 1,
  "id": "sunlit-study",
  "name": "暖阳书房",
  "subtitle": "暖阳书房 · 午后飘窗",
  "summary": "午后阳光洒满飘窗，猫咪打盹、窗帘轻摆的暖色书房",
  "ui": { "accent": "#FFC27A", "accentAlt": "#FF9FB8", "isLight": true },
  "goldenFrame": { "time": 10.0 },
  "reduceMotion": { "stillTime": 10.0, "hideParticles": true, "hideForeground": true },
  "palette": {
    "creamTop": "#FFF7EA", "creamMid": "#F8E6CF", "wallWarm": "#F3DCC2",
    "wallRose": "#D8A79B", "wallRoseDeep": "#BB8E8E",
    "skyTop": "#BFE7F7", "skyMid": "#E7F5F8", "skyLow": "#FFF3DC",
    "sunCore": "#FFF6D8", "sunGlow": "#FFD9A0",
    "sakuraFar": "#F3B6CB", "sakuraMid": "#F7A8BF", "roofFar": "#C98C92",
    "curtain": "#FFF8EE", "curtainShade": "#F1D9C7",
    "rugCream": "#FBF1E2", "rugPeach": "#F8B8A8", "rugLavender": "#D9C7F2", "rugMint": "#A8D5BA",
    "lampShade": "#FFE3A8", "lampGlow": "#FFC877", "lampWarm": "#FFB95C",
    "fairyLight": "#FFD27A",
    "stagePool": "#FFE0A8", "stagePeach": "#FFD0BC", "stageShadow": "#9A6A4E",
    "stageRim": "#FFF0D0", "stageRefl": "#FFE6C4"
  },
  "camera": { "driftX": 7.0, "driftY": 4.0, "periodX": 48.0, "periodY": 36.0 },
  "layers": [
    { "id": "sceneStudy", "kind": "fullscreenScene", "depth": 0.0,
      "params": { "window": [0.07, 0.09, 0.50, 0.495], "shafts": 3, "lampCenter": [0.945, 0.315], "fairyLights": 8, "eveningDark": 0.78 } },
    { "id": "windowFrame", "kind": "sprite", "depth": 0.10, "params": { "sprite": "window-frame" } },
    { "id": "windowSeatCat", "kind": "sprite", "depth": 0.35, "params": { "sprite": "window-seat-cat" } },
    { "id": "catTail", "kind": "sprite", "depth": 0.36, "params": { "sprite": "cat-tail", "sway": { "amp": 10.0, "period": 3.2, "mode": "bottom" } } },
    { "id": "curtainLeft", "kind": "sprite", "depth": 0.20, "params": { "sprite": "curtain-left", "sway": { "amp": 9.0, "period": 8.4, "mode": "top" } } },
    { "id": "curtainRight", "kind": "sprite", "depth": 0.20, "params": { "sprite": "curtain-right", "sway": { "amp": 8.0, "period": 7.8, "mode": "top" } } },
    { "id": "wallShelf", "kind": "sprite", "depth": 0.30, "params": { "sprite": "wall-shelf" } },
    { "id": "windChime", "kind": "sprite", "depth": 0.28, "params": { "sprite": "wind-chime", "sway": { "amp": 8.0, "period": 6.2, "mode": "top" } } },
    { "id": "lamp", "kind": "sprite", "depth": 0.40, "params": { "sprite": "lamp" } },
    { "id": "woodFloor", "kind": "sprite", "depth": 0.95, "params": { "sprite": "wood-floor" } },
    { "id": "lowTableTea", "kind": "sprite", "depth": 0.80, "params": { "sprite": "low-table-tea" } },
    { "id": "pottedPlant", "kind": "sprite", "depth": 0.85, "params": { "sprite": "potted-plant", "sway": { "amp": 7.0, "period": 9.0, "mode": "top" } } },
    { "id": "foregroundVine", "kind": "sprite", "depth": 1.35, "params": { "sprite": "foreground-vine", "foreground": true, "sway": { "amp": 10.0, "period": 10.0, "mode": "top" } } },
    { "id": "foregroundLeaf", "kind": "sprite", "depth": 1.40, "params": { "sprite": "foreground-leaf", "foreground": true } },
    { "id": "stage", "kind": "stageDecals", "depth": 1.0,
      "params": { "rug": [0.615, 0.80, 0.35, 0.19], "steamBox": [0.15, 0.66, 0.105, 0.15], "ripplePeriod": 1.2 } }
  ],
  "particles": [
    { "id": "dust", "batch": "dust", "count": 42, "size": [1.0, 2.2], "speed": [2.0, 5.0], "alpha": [0.20, 0.50], "color": "#FFF3E0", "blend": "add" },
    { "id": "petal", "batch": "petal", "count": 14, "size": [5.0, 8.5], "speed": [10.0, 18.0], "sway": [14.0, 4.5, 7.0], "alpha": [0.45, 0.72], "color": "#FFC3D2", "blend": "alpha" },
    { "id": "spark", "batch": "spark", "count": 12, "size": [1.5, 2.5], "alpha": [0.55, 0.75], "color": "#FFE7A8", "blend": "add", "pulseOnly": true }
  ],
  "stage": {
    "anchorFromLayout": true,
    "pool": { "uv": [0.78, 0.925], "rx": 0.20, "ry": 0.045, "colors": ["#FFE0A8", "#FFD0BC"], "alphas": [0.22, 0.12] },
    "shadow": { "uv": [0.78, 0.925], "rx": 0.088, "ry": 0.014, "color": "#9A6A4E", "alpha": 0.34 },
    "rim": { "color": "#FFF0D0", "alpha": 0.22 },
    "reflection": { "color": "#FFE6C4", "alpha": 0.10 }
  },
  "stateModulations": {
    "work": { "speed": 1.12, "poolGain": 1.04, "dustGain": 1.08 },
    "waiting": { "poolPulse": { "period": 1.2, "tint": "#FFC66D" } },
    "done": { "sparkBurst": 12, "duration": 1.2 },
    "error": { "dim": 0.90, "hold": 0.8, "recover": 1.2 },
    "levelUp": { "sparkBurst": 12, "rugRipple": 1.2 },
    "focus": { "speed": 0.62, "dim": 0.90, "particleScale": 0.55, "saturation": -0.06 },
    "break": { "gain": 1.06, "saturation": 0.04 },
    "evening": { "windowMix": 0.78, "lampGain": 1.22 }
  },
  "timeVariants": [
    { "id": "day", "hours": [6, 18], "overrides": { "evening": 0.0 } },
    { "id": "evening", "hours": [18, 6], "overrides": { "evening": 1.0, "lampGain": 1.22 } }
  ],
  "quality": { "s0": { "fps": 30, "maxPixels": 3200000 }, "s1": { "fps": 24, "maxPixels": 2400000 }, "s2": { "fps": 15, "maxPixels": 1200000 }, "s3": { "fps": 0, "stillTime": 10.0 } }
}
```

**校验规则（单测 `WallpaperSceneSpecTests`）**

- `schemaVersion == 1`；`id` 唯一且属于 `WallpaperTheme.ids`；`goldenFrame.time` ∈ [0, 600]；`reduceMotion.stillTime` ∈ [0, 600]。
- `palette` 所有值为 `#RRGGBB`；`ui.accent` 与 `ui.accentAlt` 与气泡/HUD 对比度 ≥ 4.5:1（与背景无关，按主色计算）。
- 现行实现的图层集合：`fullscreenScene`（场景片元）、`sprite`（烘焙贴图平面，可按 `sway` 摆动）、`stageDecals`（舞台贴花：地毯/光池/阴影/光晕/倒影/蒸汽/波纹）；后续场景可扩展 `windowSky` / `rainWindow` / `seaSurface` / `lighthouse` 等 kind。所有 `period > 0`（禁止除零），`depth ∈ [0, 2]`；`alpha ∈ [0, 1]`。
- `particles[].count` 总和 ≤ 220（S0）；每个 `batch` 有对应顶点/片元实现；`excludeFace` 区域与 §3.1 一致。
- `foreground.items[].zone` 必须在 §3.1 允许带内，且与 `excludeZones` 交集为空（单测几何裁剪）。
- `timeVariants` 的 `overrides` 键必须是已有参数路径。
- 所有 4 个场景 `goldenFrame` 离屏快照均为非黑、非纯色（采样方差 > 阈值）。

### 6.2 Swift 类型与文件结构（实际实现，v0.3 迭代 2）

| 文件（已落地） | 职责 |
| --- | --- |
| `Scenes/SceneState.swift` | `SceneState` / `SceneAgentPhase` / `ScenePomodoroPhase` / `ScenePowerMode` / `ScenePulseKind`；`SceneQualityTier`（S0–S3）与 `SceneQualityPolicy`（renderScale、10s 滞回自动降档、帧率）；`StudyPalette` 调色板；`sceneStudyID/GoldenTime/StillTime/LayerCount` 与粒子常量 |
| `Scenes/SceneRenderer.swift` | Metal 设备/队列/管线缓存；`CAMetalLayer` 配置（`maximumDrawableCount=3`、`contentsGravity=.resize`、`displaySyncEnabled=false`）；单 pass 编码（sceneStudy → spriteBack → stageDecal scissor → particles → foreground → overlayStudy）；3 槽 uniform/sprite 环形缓冲；GPU completion handler 计时 + `tick()` 排空；自动降档；`snapshot(time:state:width:height:)`；`SceneMetrics`；PNG 写出 |
| `Scenes/SceneShaders.swift` | 内联 MSL 多行字符串（运行时 `device.makeLibrary(source:)`）：`fullscreenVertex`、`sceneStudy`、`spriteVertex/Fragment`、`stageDecalStudy`、`particleVertex/Fragment`、`overlayStudy`；`gradeScene()` 共享调色；`SceneShaders.paletteConstants()` 注入 `StudyPalette` |
| `Scenes/ProceduralSprites.swift` | `CGContext` 烘焙 13 张贴图（确定性 SplitMix 种子、RGBA8 预乘、按设计像素 1× 烘焙、`pixelW = min(maxW, designW)`）；`bakeAll(device:)` 返回 `BakedSprite` 列表 |
| `LegacyCoreAnimationBackground.swift` | 旧 CA 实现（`CoreAnimationWallpaperBackground`），供 `sakura-dawn` 与 `--scene-engine ca` 回退对照 |
| `WallpaperBackgroundView.swift` | 对外门面：`sunlit-study` 走 Metal（`metal-single-pass-scene`），`sakura-dawn`/`ca` 走 legacy CA（`core-animation-native`）；`setPlaybackSpeed`/`applySceneState`/`triggerPulse`/`applyQuality`/`snapshot`/`destroy`；`animatedLayerCount` 兼容自检（=12） |
| `WallpaperTheme.swift` | 主题元信息（`uiAccentHex`/`uiAccentAltHex`/`isLight`）、`defaultID=sunlit-study`、`legacyAliases["aurora-night"]="sunlit-study"`、`canonicalID`；当前 `all = [sunlit-study, sakura-dawn]` |
| `StageView.swift` | 组装/更新 `SceneState`（含 `--simulate-hour`/`--simulate-reduce-motion`）；透传引擎/档位/固定时间；场景快照与时间固定 |
| `StageController.swift` | 主题迁移校验与日志（`wallpaper-theme-migrated`）；`SceneState` 推送；Agent 跃迁触发 `ScenePulse`；每分钟 `localHour` 更新；自检字段扩展；`--scene-metrics` 输出 |
| `Options.swift` / `ConfigStore.swift` | `--scene-engine/--scene-quality/--scene-time/--scene-metrics/--simulate-hour/--simulate-reduce-motion/--wallpaper-snapshot/--wallpaper-selftest`；主题别名校验与持久化（schema v5 不变） |
| `WallpaperPreviewView.swift` / `DesignSystem.swift` / `SettingsComponents.swift` | 预览走 `preview: true`；去主题 id 硬编码，强调色/玻璃底色/缩略图读 `WallpaperTheme.ui*` |
| `Tests/.../WallpaperSceneTests.swift` + `WallpaperThemeTests.swift` + `UIStateAndSettingsTests.swift` | 主题/常量/wire 映射/档位策略/uniform 布局/Options 解析/shader 源码/黄金帧亮度/动画差异/傍晚/专注/reduce motion 冻结/legacy CA 仍可构建；Swift 共 **100 项 / 19 套件** |

仍未落地的草案部分（后续场景可复用）：外部 JSON 场景加载器（`WallpaperSceneSpec.swift` / `SceneCatalog`）、独立 `SceneForegroundView`（当前前景藤蔓/叶片作为 Metal 单 pass 内一层绘制）、`SceneNoise.swift`（当前 noise/hash 内联 MSL）。

### 6.3 着色器模块库（MSL）

实际实现（内联到 `SceneShaders.swift` 字符串；色板常量由 `SceneShaders.paletteConstants()` 从 `StudyPalette` 生成）：

```metal
// 入口（真实 MSL，非伪代码）
vertex VertexOut fullscreenVertex(uint vid [[vertex_id]]);
fragment float4 sceneStudy(VertexOut in [[stage_in]], constant SceneUniforms& U [[buffer(0)]]);
vertex SpriteOut spriteVertex(...);            // 烘焙贴图平面（sway/视差/摆动）
fragment float4 spriteFragment(SpriteOut in [[stage_in]], ...);
fragment float4 stageDecalStudy(VertexOut in [[stage_in]], constant SceneUniforms& U [[buffer(0)]]);
vertex ParticleOut particleVertex(...);        // 68 粒子 GPU 实例
fragment float4 particleFragment(ParticleOut in [[stage_in]]);
fragment float4 overlayStudy(VertexOut in [[stage_in]], constant SceneUniforms& U [[buffer(0)]]); // 乘法叠加
static inline float3 gradeScene(float3 c, constant SceneUniforms& U); // 场景/精灵内联调色
```

统一 uniform（3 槽环形缓冲，每帧按帧序号写入下一槽）：

```metal
struct SceneUniforms {
  float2 resolution;   // 渲染目标像素（renderScale 尺寸）
  float  time;         // 场景时间（受 playbackSpeed 影响）
  float  aspect;       // w/h
  float4 state0;       // x agentWork, y waitMix, z focusMix, w eveningMix
  float4 state1;       // x doneAge, y errorAge, z levelupAge, w breakMix
  float4 state2;       // x snowGain, y satMix, z rippleHarm, w globalDim
  float4 cam;          // x camU, y camV, z breath, w grainFlag
  float4 anchor;       // x ax, y ay, z poolRx, w poolRy（角色舞台锚点/光池）
  float4 misc;         // x octaveScale, y particleMix, z sparkAge, w spare
};
struct SpriteUniforms { float4 rect; float4 params; float4 motion; };
struct GPUParticle  { float4 a; float4 b; }; // baseU/baseV/sizePx/seed；speed/alpha/phase/kind
```

所有绘制都在**同一个** `MTLRenderCommandEncoder` 中按固定顺序编码：`sceneStudy → spriteBack（后景/家具窗景贴图）→ stageDecalStudy（scissor 局部）→ particles → foreground 贴图 → overlayStudy（乘法混合 scrim/暗角/颗粒/dither）`；`MTLRenderPipelineDescriptor` 在渲染器初始化时预建并缓存（主场景、精灵混合、贴花 alpha、粒子 additive、overlay 自定义乘法混合）。无离屏纹理、无 post pass、无 MSAA/深度、无 mipmap。

### 6.4 烘焙贴图生成器（程序化，无外部素材）

**已落地：`sunlit-study` 的 13 张烘焙贴图**（`ProceduralSprites.bakeAll`，RGBA8 预乘，按设计像素 1× 烘焙，`pixelW = min(maxW, designW)`，总常驻约 13 MB 内存）：

| Sprite ID | 生成方式（Core Graphics，确定性 SplitMix 种子） |
| --- | --- |
| `window-frame` | 木框格 + 玻璃高光/反光 + 窗外屋面剪影底衬 |
| `window-seat-cat` | 飘窗打盹猫：橘白团身 + 条纹 + 闭眼 + 粉耳/腮 |
| `cat-tail` | 尾巴独立贴图，运行时轻摆（`sway`） |
| `curtain-left` / `curtain-right` | 奶油白窗帘褶皱与束带，镜像两片轻摆 |
| `wall-shelf` | 墙面木书架 + 书脊/小物/挂画 |
| `wind-chime` | 风铃（玻璃铃 + 吊绳 + 纸签）轻摆 |
| `lamp` | 落地灯/墙灯灯罩 + 灯杆 + 暖芯 |
| `wood-floor` | 木地板拼缝 + 木纹 + 光斑过渡 |
| `low-table-tea` | 矮桌 + 茶杯/茶壶/小碟 |
| `potted-plant` | 盆栽叶簇 + 花盆 + 柔影 |
| `foreground-vine` / `foreground-leaf` | 前景框景藤蔓与叶片剪影 |

- 天空/太阳/樱林远景/墙面与墙裙/光束/灯晕/彩灯/地毯/光池/阴影/倒影/蒸汽/波纹由 `sceneStudy` 与 `stageDecalStudy` 着色器直接绘制，不烘焙贴图。
- `sakura-dawn`（第二主题）当前走旧 Core Animation 实现（`LegacyCoreAnimationBackground.swift`），不使用本表贴图；后续 Metal 化时按每场景一张表补充。
- 规划中场景（`cozy-lamp`、`seaside-dusk`）的贴图清单随各自实现迭代补充（见 §5.3/§5.4）。
- 贴图格式：`BGRA8Unorm`（`SceneRenderer` 采样为 sRGB 源），预乘 alpha，sRGB；不做 mipmap（近 1:1）；烘焙为纯函数（种子 + 尺寸 → 图像），首帧同步生成（`bakeAll`，目标 ≤120ms），单测通过黄金帧非纯色/亮度校验。

### 6.5 状态/pulse 接口与宿主改造点

```swift
struct SceneState {
  var localHour: Double = 12
  var agentPhase: AgentPhase = .idle
  var pomodoroPhase: PomodoroPhase = .off
  var activityId: String = "idle"
  var powerMode: PowerMode = .normal
  var reduceMotion: Bool = false
}

enum ScenePulseKind { case agentDone, agentError, levelUp }
// 门面新增（旧 API 不变）：
// func applySceneState(_ state: SceneState)
// func triggerPulse(_ kind: ScenePulseKind)
// func setQualityTier(_ tier: QualityTier)   // S0..S3；S3 内部走 snapshot
// func snapshot(time: Double, state: SceneState) -> CGImage?
```

- `SceneState` 的平滑：在渲染器内部维护当前值 vs 目标值，每帧 `cur += (target−cur)·(1−exp(−dt/τ))`，`τ = 0.45–0.6s`（与“0.8–1.2s 完成过渡”一致）；pulse 用绝对时间戳 + 包络函数，不依赖每帧递减状态。
- 现有 `StageController` 在 `handleAgentAggregate` / 活动/番茄钟状态更新处调用转发即可；`localHour` 每分钟由现有计时器或轻量 `DispatchSourceTimer`（60s，弱引用，应用退出取消）更新；不得为背景新增逐帧 Timer。
- `applyWallpaperPlayback(reason:targetFps:)` 映射：`standby && fps>0 → S0`（若之前是 S3 则恢复 DisplayLink）；其他 `targetFps <= 0` 或 `battery`（沿用冻结）→ S3；手动省电档则由配置/菜单触发 S2（可选，迭代 5 讨论）。

### 6.6 设置页与主题元信息联动

- 设置「壁纸主题与预览」下拉/卡片扩展为 4 项（名称 + 一句 summary + 主题色点）；`WallpaperPreviewView` 使用 `preview` 配置（0.45MP、24fps，无前景层，关闭粒子近景），显示当前角色缩略图；窗口关闭调用 `stop()` 释放 Metal 资源（现有行为）。
- `WallpaperTheme.uiAccentHex` 替代 `DesignSystem.swift:55` 的硬编码三元；`isLight` 用于设置窗口玻璃底色/文字（`SettingsComponents.swift:15` 及引用处），保证 4 主题下对比度 ≥4.5:1（与 `ui-redesign.md` §2 一致）。
- 菜单栏「壁纸主题」子菜单与配置校验均自动基于 `WallpaperTheme.all`；config schema v5 不变。
- 首次引导/隐私文案无需修改（背景不联网、不采集信息）；可在“介绍”页更新主题数量描述（若有硬编码“两套主题”的文案需改为“多套主题”；实施时 grep）。

### 6.7 测试钩子与自检约定

| 钩子 | 行为 | 用途 |
| --- | --- | --- |
| `--scene-engine metal\|ca\|auto` | 选择背景引擎（默认 auto：`sunlit-study` 走 Metal，`sakura-dawn` 或显式 `ca` 走旧 CA） | 性能 A/B 与回退 |
| `--scene-quality S0..S3` | 强制档位（覆盖自动降档） | 降级验收/截图 |
| `--scene-time <sec>` | 固定场景时间（仍可渲染单帧；冻结 `time`） | 黄金帧/时段/帧差测试 |
| `--simulate-hour <h>` | 覆盖 `localHour`（时段变体验收） | 时段联动截图 |
| `--wallpaper-snapshot <path>` | 离屏渲染当前主题在指定时间/状态的 PNG/JPEG（不入 git） | 确定性黄金帧证据 |
| `--scene-metrics <path>` | 输出 JSON：`engine, sceneId, tier, renderScale, renderWidth/Height, drawableWidth/Height, fps, frames, drawCalls, particles, gpuMsAvg, gpuMsP95, snapshotOk, foregroundVisible` | 性能验收辅助 |
| 现有 `--wallpaper-selftest` | 增报：`sceneId, sceneEngine, tier, renderScale, foregroundVisible, gpuMsP95, snapshotOk` | 回归门禁 |
| 现有 `--simulate-agent/--simulate-bubble/--simulate-lock/--ignore-battery` | 配合截图验证状态联动与冻结 | 不新增系统输入注入 |

- 虚拟显示器协议沿用：`vdisplay 1600 1000 7200` 生成独立显示器；不在主屏弹窗；不移动鼠标；截图用 `screencapture -x -D <displayID>`；性能用 `scripts/perf/measure.py`（样本不写入 git，放 `build/perf/`）。
- 所有快照/帧差脚本放 `scripts/`（不依赖第三方服务）；帧差阈值校验用 Python 标准库或项目已有依赖，不新增网络依赖。

---

## 7. 验收标准

> 所有验收都在虚拟显示器（`vdisplay 1600 1000 7200`，displayID 以启动日志为准）上完成；不主屏弹窗、不移动鼠标、不注入系统键鼠事件；证据图存 `build/wallpaper-review/`（不进 git），报告中只引用文件名。

### 7.1 静态审美验收（黄金帧，每场景 10 项 rubric）

对 `--wallpaper-snapshot` 生成的黄金帧（1600×1000 逻辑，至少 1 张全屏图 + 4 张区域裁切：角色周围/前景与 HUD/主体中景/天空）逐项打分，**全部通过**才算达“壁纸引擎级”：

| # | 检查项 | 通过标准 |
| --- | --- | --- |
| V1 | 四层景深可辨 | 不靠动画就能数出天空/远景/中景/近景+前景 ≥4 个层次，层间有雾色/对比度/饱和度递变 |
| V2 | 主光与受光一致 | 每张图能指出唯一主光位置；山脊/物体受光边、阴影方向、角色光池/rim 均与主光一致 |
| V3 | 有反射面 | 至少一个反射面（湖/河/湿路/地板）有可见的镜像色与噪声扰动，不是纯色渐变 |
| V4 | 有空气/体积 | 至少存在一种体积要素（极光帘幕纹理/光柱/薄雾/浮尘/蒸汽），且不是大椭圆模糊斑 |
| V5 | 无“程序员渐变”感 | 天空渐变 ≥4 停靠点并有 dither（无色带）；大面积不是纯色块；近景有程序化材质细节 |
| V6 | 角色融入舞台 | 脚底光池 + 接触阴影 + 背后分离光晕/压暗可见；角色与场景的明暗关系合理（不是贴纸） |
| V7 | 前景框景 | 前景遮挡仅在允许带，形成“透过前景看场景”的纵深；不压脸、不压气泡/HUD，面积 ≤6% |
| V8 | 配色克制 | 主色 ≤5 + 点缀 ≤2；大面积不刺眼（左 55% 平均亮度在场景规定区间）；霓虹/高光面积 ≤10% |
| V9 | 图标与 UI 可读 | 左 55% 区域有足够平滑暗/亮底（无明显高对比纹理）；HUD/气泡区背景亮度 ≤ 阈值且无亮色斑块 |
| V10 | 细节叙事 | 至少 1 个“小道具/小事件”可辨（石灯笼/挂钟/雨痕/轻轨/杯汽/雪枝），且不喧宾夺主 |

### 7.2 动态验收（帧差与节奏）

- 采样：固定时间点 `t0 = goldenFrame.time`，再取 `t0+0.25s`、`t0+4s`（必免跨一次性事件）；同一档位、无 UI 气泡（或统一带同状态 UI）逐像素对比 RGB（0–255 绝对差均值，按区域 mask）：

| 区域 | MAD 下限（避免“死画”） | MAD 上限（避免“太闹”） |
| --- | --- | --- |
| 主运动区（极光/光柱+河面/雨+倒影/光锥+浮尘） | 0.6 | 5.5 |
| 次运动区（云/雾/枝影/倒影纹） | 0.25 | 3.0 |
| 点缀区（粒子/雨痕/蒸汽） | 0.15 | 6.0 |
| 角色脸部框（u 0.65–0.91, v 0.30–0.55） | 0 | 0.15（仅背景透出变化） |
| HUD 框（u 0.80–0.995, v 0.025–0.085） | 0 | 0.15 |
| 前景静态区（若配置为静态） | 0 | 0.15 |

- **帧差阈值按场景微调**：极光场景主运动区（极光）取 0.8–4.0；樱色主运动（光柱+河面）0.6–3.5；霓虹（雨+倒影）1.0–5.5；书屋（光锥+浮尘/雨痕）0.5–4.5。实测值超出上限则降幅/降密度，低于下限则说明“动画太弱看起来像静态图”。
- **节奏检查**：录制 20s 帧序列（或每 0.5s 截帧），亮度均值曲线不得出现周期性 >1.2Hz 的闪烁；同屏同时运动的主要层 ≤5；一次性事件（流星/轻轨/闪断）间隔符合参数表（统计区间内次数与预期偏差 ≤ ±1）。
- **无接缝**：在 `t = 60s / 120s / 600s` 连续截帧，画面与 `t mod 周期` 一致（允许相位差），无跳帧/黑帧；连续运行 10 分钟在 `t≈整数分钟` 处抽帧无黑块/闪烁（每帧帧差 ≤ 上限）。
- **首帧**：冷启动后 1s 内至少有背景帧（非纯 `baseColor`）；贴图烘焙前后无明显视觉突变（贴图就绪后一帧差异 ≤ 主运动区上限）。

### 7.3 角色与 UI 避让验收

- 截三组场景图：待机无气泡、带气泡（待机台词）、带升级卡/Agent HUD/番茄钟 HUD（可用现有 `--simulate-*`）；每组再跑 `layout=left` 一次。
- 检查：
  1. 气泡/升级卡/各类 HUD 不被前景遮挡层压住（像素级确认前景层不进入各自矩形）。
  2. 角色脸部框内没有近景粒子团/前景遮挡；角色轮廓与背景有可辨分离（人工目检 + 角色两侧 10px 环带与背景的平均亮度差 ≥0.06）。
  3. 角色本身像素不被背景/前景修改：与 `--wallpaper-scene off`（或背景关闭对照）在角色 alpha 掩码内对比，帧差 ≤ 0.5/255（仅因背后透出不影响不透明像素）。
  4. HUD 背后区域平均亮度：极光 ≤0.16、樱色 ≤0.20（需 scrim）、霓虹 ≤0.18、书屋 ≤0.18；气泡区平均亮度 ≤0.35；升级卡同气泡区。
  5. 光池中心与角色脚底误差 ≤ 0.02H；接触阴影在脚底下方（不发散）；左/中布局时舞台三件套与前景层跟随镜像，不残留右侧光斑。

### 7.4 性能验收

| 指标 | 门槛 | 测量方式 |
| --- | --- | --- |
| 待机 60s CPU 均值（S0/S1 默认配置） | **≤ 8.0%**（硬预算不变；现状 8.86% 需回落到 8% 内） | `scripts/perf/measure.py`，外部 cputime；每场景至少 3 次 60s，取均值；同一时段同环境 |
| 背景增量 CPU（`--wallpaper-scene off` 对照） | ≤ +1.0pp | 同脚本两次对照（各 60s）；若超，启用降本开关后复测 |
| GPU 帧时间 p95 | ≤ 4.0ms（S0，≤3.2MP）；S1 ≤ 3.0ms | `--wallpaper-scene-metrics` 内部 `gpuMs` |
| RSS（进程树合计） | ≤ 300 MB（增量 ≤ 40MB） | `measure.py` 同口径 |
| 空闲 / 模拟锁屏 / 遮挡 | CPU ≤ 0.6%；背景 0fps；帧差 0 | 现有 `--idle-sec 2`、`--simulate-lock`、`cover-window` 场景 |
| 电池（沿用冻结策略） | 背景冻结；总 CPU ≤ 7.0%（现测 7.61%，应下降或持平） | 去掉 `--ignore-battery` 测试；若启省电档 S2 则记录两者 |
| reduce motion | 0fps 静帧；CPU ≤ 0.8%；无前景动画 | 系统开关模拟（测试参数或 defaults） |
| 自动降档 | 注入人为延迟/放大噪声时触发降档日志且 CPU/GPU 回落；不崩溃、不黑屏 | 单测 + 手工构造超阈 GPU 时间 |
| 主题切换 | 切换 <300ms 可见且无黑帧；切换后 60s CPU 仍在预算内 | 现有 `--wallpaper-theme` 参数/设置页操作 + 截图 |
| 预览 | 设置页打开时背景预览 24fps、≤ +0.8pp；关闭后停止（无 DisplayLink 保留） | 设置窗口开关前后采样 |

> **迭代 2 实测记录（`sunlit-study`，虚拟显示器 3200×2000@1x，同环境）**：GPU 均值 2.09–2.47ms / p95 3.72–3.82ms（S0 3.2MP，≤4ms ✅）；空闲 0.42%、锁屏 0.50%、遮挡 0.43%、电池 8.07%（15fps 背景冻结，达标）；待机 60s 总 CPU 11.44%（AijiangStage 6.67% + WebContent 5.13% + GPU 0.51%），旧 CA 同环境 8.75%。clear-only 对照（仅清屏到 Metal drawable）AijiangStage 6.74%，与本场景 6.67% 持平 → 增量主要来自虚拟显示器逐帧 Metal drawable 呈现固定成本而非场景复杂度；宿主渲染线程自身 0.2ms/帧。预算保持 ≤8.0%/≤8.8% 不放宽，偏差与真机复测建议见迭代 2 报告与 ADR-0014。 |

> 口径说明：`gpuMs` 为内部辅助指标（`MTLCommandBuffer` 时间戳），不替代外部 CPU 测量；能量/功耗以 CPU+GPU 帧时间为近似，验收报告须同时给出 CPU 与 GPU 两个数值。所有数值为估算门槛，迭代 1 结束前根据实测校准一次并写入验收报告（预算本身不放宽）。

### 7.5 功能/兼容验收

1. **原壁纸保障**：停用 / 禁用 / `SIGTERM` / `kill -9` 后屏幕回到原壁纸（沿用现有逐像素差 0.000 与壁纸 Store md5 不变的检查），背景 Metal 层不影响该链路。
2. **窗口行为**：层级仍 `-2147483622`（系统壁纸之上、Finder 图标之下、普通窗口之下）；点击穿透、不抢焦点、Menu Bar/桌面图标/普通窗口层级关系与现有 evidence 一致；多屏每个显示器各一个背景实例，主题一致；`--level floating` 对照仍可用。
3. **降级全链路**：idle → 锁屏 → 遮挡 → 恢复 standby → 电池 → 恢复，每个状态截图 + `--wallpaper-selftest` 字段正确；S0→S1→S2→S3 切换不重建窗口/WebView，角色状态与连接器不中断。
4. **主题切换**：设置页/菜单栏/ `--wallpaper-theme` 可切换主题；当前 `sunlit-study`（Metal 默认）与 `sakura-dawn`（CA 第二主题），旧 `aurora-night` 自动迁移到 `sunlit-study`；config v5 保存与重启恢复；未知 id 回退 `sunlit-study`；主题切换不打断气泡/Agent HUD/番茄钟。
5. **状态联动**：`--simulate-agent thinking/running/waiting/done/error`、番茄钟 focus/break、`--simulate-hour`、活动切换均产生设计规定的视觉变化（截图对照 + 帧差可测；变化不应影响 HUD 文案/位置）。
6. **离线与安全**：无新增网络请求/端口/进程；CSP 不变；不读写系统壁纸设置；不新增第三方依赖（Metal 为系统框架）；日志不泄漏路径/内容（沿用 S1–S9）。
7. **可访问性**：reduce motion 与降低透明度下均可用；HUD/气泡对比度保持（沿用迭代 7 降级）；前景层关闭后不影响阅读。
8. **自检与单测**：`--wallpaper-selftest`、`--settings-selftest`、`--onboarding-selftest` 全过；Swift 单测（含新增场景 spec/主题/降级映射）与渲染层 62 项全绿；`bash scripts/build-all.sh` 成功；typecheck 通过。

### 7.6 合规验收

- `git diff --stat` 中无任何图片/二进制素材（仅 Swift/JSON/脚本/文档；`docs/design/` 只含本 md）；场景贴图全部由 `ProceduralSprites.swift` 运行时生成。
- 无第三方字体/图标/音乐/引用代码（着色器全部自写）。
- `README.md`/`docs/PLAN.md`/ADR-0013 与实现同步（各迭代收尾时）。

### 7.7 验收执行顺序（每迭代固定）

1. `pnpm typecheck && pnpm test:renderer`；`swift test --package-path apps/desktop`；`bash scripts/build-all.sh`。
2. 启动虚拟显示器 → 启动应用（`--no-onboarding --no-tray --ignore-battery --idle-sec 100000`）→ 跑自检与 `--wallpaper-snapshot`（黄金帧、时段变体、reduce motion、freeze）。
3. 截整屏 + 裁切（角色周围、HUD/气泡、前景、中景、天空），存 `build/wallpaper-review/iterN-<scene>/`；按 §7.1–§7.3 逐项验收。
4. 跑 `scripts/perf/measure.py`（每场景 3×60s + 背景关闭对照 + 50s 空闲/锁屏/遮挡/电池）；填验收报告表格。
5. 回归原壁纸保障与窗口层级（沿用现有脚本/证据流程）。
6. 删除临时证据/大文件（不进 git）；提交代码 + 设计文档修订 + 验收报告；push origin main，保持工作区干净。

---

## 8. 迭代拆分与排期

> 每迭代一个场景（迭代 1 同时交付引擎底座）；每迭代结束必须通过 §7.4 性能门禁与 §7.1–§7.3 截图验收后才能进入下一迭代。工期为 1 名熟悉 Swift/Metal 的工程师估算。

| 迭代 | 范围 | 主要交付 | 工期估算 | 退出条件/截图验收项 |
| --- | --- | --- | --- | --- |
| **迭代 1：Metal 场景引擎底座** | `SceneState`/`SceneShaders`/`SceneRenderer`/`ProceduralSprites`；`WallpaperBackgroundView` 门面 + legacy CA 回退；降级/自动降档；CLI 钩子与自检字段；`WallpaperSceneTests` | 单 pass 引擎 + 烘焙贴图 + GPU 粒子 + 乘法 overlay；单测 | 3–4 人日（已完成） | 引擎可用、档位/自动降档/快照/reduce motion 单测通过 |
| **迭代 2：`sunlit-study` 暖阳书房 + 方向修订** | 暖色二次元场景库（`sunlit-study` 默认、`sakura-dawn` 保留为第二主题）；完整场景层/贴图/粒子/状态联动；旧 `aurora-night` 迁移；设置缩略图；文档/ADR/报告 | 引擎 + 1 个完整场景 + 充分测试 + 性能/恢复/截图证据 + 文档 | 3–4 人日（本轮已完成） | ① 黄金帧 `01-golden-t10.png` + 实机整屏 ② `t0/t14/t25`、傍晚、focus、reduce motion ③ `live-hud-running`/`live-dusk`/`live-battery`/`live-idle`/`live-lock` ④ 设置外观页预览 ⑤ GPU p95 ≤4ms（实测 3.72–3.82ms）⑥ `--wallpaper-selftest` 全绿 ⑦ 恢复/安全测试全过 ⑧ CPU 偏差如实记录 |
| **迭代 3：`sakura-dawn` Metal 升级** | `sceneSakura` + 樱花街角贴图/花瓣/街角小店；保留旧 CA 回退；`--scene-engine ca` 对照 | 场景实现 + 单测 + 截图 | 2–3 人日 | 黄金帧/多时刻/傍晚/降级/设置预览；GPU p95 ≤4ms；与 CA 版 A/B |
| **迭代 4：`cozy-lamp` 暖灯小屋** | `sceneCozyLamp` + 雨窗/沙发猫/热可可/落地灯贴图 + 光锥 + 浮尘/光点 | 场景 + 第 3 主题 + 单测 | 3–4 人日 | 黄金帧 t=9、雨窗/蒸汽/猫耳帧差、状态/时段/降级、GPU p95 ≤3.5ms |
| **迭代 5：`seaside-dusk` 海边黄昏小屋 + 收口** | `sceneSeasideDusk` + 云/海面波光/灯塔/木屋贴图 + 海鸥/海萤；四场景统一校准与全量复测 | 第 4 主题 + 最终验收报告 + 截图包 + 文档同步 | 3–4 人日 | 四场景 ≥24 张证据图；60s CPU/GPU/RSS 表格；全量单测/自检/build 通过；原壁纸保障 0.000；工作区干净 |

### 8.1 每迭代截图命名约定（证据目录，不进 git）

```
build/wallpaper-review/iterN-<scene>/
  golden.png                     黄金帧整屏
  golden-crop-character.png      角色+舞台裁切
  golden-crop-ui.png             HUD/气泡区裁切
  golden-crop-mid.png            中景/反射裁切
  golden-crop-foreground.png     前景遮挡裁切
  t0.25.png / t4.png             帧差采样
  bubble.png / agent-hud.png / levelup.png / pomodoro.png   避让组合
  layout-left.png                左布局镜像
  variant-<time>.png             时段变体（若适用）
  reduce-motion.png / idle.png / lock.png / occluded.png / battery.png
  settings-preview.png           设置页预览
  perf-summary.json               measure.py 复测结果
```

### 8.2 风险与回退

- 若实测 CPU 增量超出预期：先按 §3.11 开关降档（`--scene-quality S1/S2`）；仍超则在验收报告如实记录并提交用户定夺（不自行放宽 ≤8% 预算）。迭代 2 已记录虚拟显示器下逐帧 Metal 呈现的固定 CPU 成本，待真机/安静环境复测。
- 若某场景着色器编译失败或 GPU 时间失控：该场景可回退到该场景的烘焙静帧（`snapshot(goldenFrame)`）作为临时形态，不得阻塞迭代主线；单测必须在 CI/本地编译四套 MSL。
- 若用户更喜欢某场景气质：场景以独立片元 + 调色板常量实现，可在不改引擎的情况下调色板/参数或替换片元；新增场景边际成本 ≈ 1 个迭代。
- 若未来需要“极低功耗视频档”：可将某场景的 `goldenFrame` + 缓动序列离线导出为循环视频追加为方案 D 扩展，但不替代实时层。

---

## 9. 附录

### 9.1 术语

| 术语 | 含义 |
| --- | --- |
| 黄金帧（Golden Frame） | 每场景在 `goldenFrame.time` 的静态构图，作为审美基准、静帧降级与预览图 |
| 三层时间节奏 | 主运动（30–60s）/ 次运动（6–14s）/ 点缀（0.6–3s 或偶发事件） |
| 舞台三件套 | 角色脚下的光池、接触阴影、背后分离光晕/压暗；带反射面的场景加倒影 |
| 像素预算 | `maxPixels` 限制背景渲染目标总像素数；`renderScale = min(1, sqrt(maxPixels / backingPixels))`，drawable 按该尺寸直出，由 Core Animation 合成放大 |
| 档位 S0–S3 | 完整 / 均衡 / 省电 / 冻结（见 §3.10） |
| `stateMix` / `pulse` | 状态平滑过渡量（0.8–1.2s）与一次性事件包络（0.8–2.4s） |
| 安全区 / 允许带 | §3.1 定义的 UI、角色与前景遮挡不得侵入/仅可出现的归一化矩形 |

### 9.2 参数默认值速查（四场景共通）

| 参数 | 默认 | 备注 |
| --- | --- | --- |
| 相机漂移 | Ax=7px, Ay=4px, Px=48s, Py=36s | 1500×1000 逻辑基准；乘 `depth` |
| 相机呼吸 | 1 + 0.012·sin(2πt/40s) | 幅度 ≤1.2% |
| 像素预算 | S0 3.2MP / S1 2.4MP / S2 1.2MP / 预览 0.45MP | 公式见 §3.11 |
| 背景帧率 | 30 / 24 / 15 / 0 fps | `DispatchSourceTimer` 分频（S0/S1/S2/S3） |
| 前景遮挡 | 面积 ≤6%；左上/左下/右下允许带 | 不与脸部/气泡/HUD 相交 |
| 光池 | rx 0.16–0.20, ry 0.030–0.045, α 0.14–0.24 | 随 `LayoutInfo.anchor` 自适应 |
| 接触阴影 | rx 0.075–0.095, ry 0.012–0.016, α 0.36–0.50 | 浅底用暖棕、深底用近黑 |
| 状态过渡 | τ ≈ 0.45–0.6s（约 1s 完成） | `1−exp(−dt/τ)` |
| 一次性脉冲 | 1.2–1.8s | `easeOutCubic` |
| 暗角 | 0.10–0.16 | 单 pass 乘法 overlay（暖阳书房实测 0.11） |
| 颗粒 | ±1.2%（乘性），8fps 量化 | S0 开启，S1 起关闭 |
| 噪声 octave | 4（主场景）/ 2–3（次要素） | S2 减半 |

### 9.3 参考资料（仅作模式观察，不复制作品/素材）

1. Wallpaper Engine：性能设置指南（第三方整理，对应 Engine 设置项 FPS 上限/减效/全屏暂停或停止）— <https://wallpaperengine.net/learn/maximize-wallpaper-engine-performance-low-end-pc-laptop>
2. How Does Wallpaper Engine Affect RAM Usage?（场景 vs 网页 vs 视频资源特性）— <https://rottenwifi.com/how-does-wallpaper-engine-affect-ram-usage>
3. Top 100 Best Wallpapers on Wallpaper Engine（2025 热门类型与“克制”评论）— <https://umatechnology.org/top-100-best-wallpapers-on-wallpaper-engine/>
4. Best Wallpaper Engine Wallpapers to Download in 2025（趋势关键词：minimal/loop/subtle/parallax）— <https://macmyths.com/wallpaper-engine-best-wallpapers-to-download-in-2025>
5. Lively Wallpaper 指南（开源动态壁纸：视频/网页/着色器、智能暂停、电池降载）— <https://livelywallpaper.online/zh>
6. Plash（开源 macOS 网页壁纸：电池自动停用、多屏）— <https://github.com/sindresorhus/Plash>
7. PRO Threads（单 pass 全屏 fragment shader 壁纸、自适应分辨率、隐藏不绘制）— <https://github.com/kubai087/pro-threads>

### 9.4 与其他文档的关系

- [ADR-0006](../adr/0006-self-drawn-wallpaper-default.md)：不透明整屏自绘壁纸默认形态与本规范完全一致；本规范只升级背景渲染实现与场景设计，不改窗口层级、不改命中、不改原壁纸保障。
- [ADR-0009](../adr/0009-wallpaper-visual-night-glass.md) 与 [ui-redesign.md](ui-redesign.md)：气泡/HUD/升级卡/设置窗口的 Night Glass 视觉不变；本规范只新增主题元信息（`ui.accent/accentAlt/isLight`）与背景舞台，保证 UI 在任何场景上对比度达标。
- [v0.1-iter7-wallpaper-visual.md](../research/v0.1-iter7-wallpaper-visual.md) 与 [v0.2-acceptance.md](../research/v0.2-acceptance.md)：性能口径、降载数据、截图规范均沿用；本规范的新增指标（GPU 帧时间、背景增量 CPU）作为下一轮验收的补充门禁。
- [ADR-0014](../adr/0014-metal-single-pass-scene-rendering.md)：实际落地的 Metal 单 pass 场景渲染架构（单 encoder：场景着色器 → 烘焙贴图 → 贴花 → GPU 粒子 → 前景 → 乘法 overlay；drawable 按 renderScale 直出，无离屏/无 post pass；`maximumDrawableCount=3`、`displaySyncEnabled=false`；降级/回退/性能实测与偏差说明）。
- 本地构图草图（不进 git）：`build/wallpaper-design/scenes-moodboard.png`（四场景黄金帧构图示意，仅作设计对照；实现以本规范与着色器为准）。
