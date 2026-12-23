# 角色形象一致性处理流程（Character Consistency Pipeline）

> 版本：v1（2026-12-23）｜状态：试点已验证｜适用：AI 酱壁纸多状态动态角色差分素材
> 关联文档：[角色包格式 v1](../character-pack-format.md)、[壁纸引擎级动态场景设计规范](wallpaper-engine-scenes.md)、[ADR-0007 本地角色包](../adr/0007-local-character-packs.md)
> 适用工具：MiniMax Photo 插件（`minimax-photo`）宿主图片能力——参考图生图 + 自动抠图；本规范只涉及**素材生产与暂存角色包**，不改 `packages/renderer`、`apps/desktop` 产品代码。
> 合规约束：试点对象为第三方开源同人立绘，**所有生成物只落 `build/`（已 gitignore），不进公开仓库、不覆盖用户 `~/Library/Application Support/Aijiang/characters/` 现有 11 个角色包**；本仓库只提交本规范文档。

---

## 0. 结论摘要

- **试点角色**：`claude-stand`（Claude 娘 · 橙发白礼服全身立绘，1013×1868，alpha 干净；选它而非 DeepSeek 是因为原图轮廓与线条更锐利、发丝与服装细节更多，更容易暴露一致性缺陷）。
- **产出**：5 个状态差分（`idle / happy / shy / focus / sleep`），统一画布 1080×1920 RGBA、统一锚点 `(0.500, 0.9651)`；拼图 `build/photo-consistency/claude-stand/states-sheet.png`。
- **一致性结论**：10 组两两对比 alpha 轮廓 IoU **0.967–0.985**、调色板直方图余弦 **0.988–0.997**、dHash 汉明距离 **3–12/256**；人工逐项核对确认脸型五官、橙发与花饰、礼服/腰封/裙摆纹样、书本、短靴、画风与光影一致，只改变表情与局部手势。**已知偏差**：生成形象整体比原立绘略偏瘦长（约窄 8–10%），但 5 个状态内部比例完全统一；详见 §7.3。
- **可复用流程**：原立绘 → 浅底参考图 → `generate_image`（图1 身份锚 + 图2 idle 构图锚）→ 白底原图 → `remove_image_background` 透明抠图 → alpha 清洗 + 主体归一化 → 自动指标 + 人工质检 → 拼图 → 暂存 pack（v1 `variants` 方案）。
- **卡点**：无登录/额度/权限阻塞，MiniMax Photo 宿主图片能力全程可用（5 次生成 + 5 次抠图全部成功，另 1 次留白验证试验图未采用）。

---

## 1. 流程总览

```
[1 选角] 挑素材：原始透明立绘（画质好、单人居中、无设定板/拼图/文字）
   ↓
[2 参考图] 原立绘平铺到浅灰纯色底 → build/photo-consistency/<char>/ref/<char>-ref.png（上传换 temp_url）
   ↓
[3 身份锚定生成] MiniMax Photo generate_image：
      3a 只带图1 → 先生成基线 idle（作为构图/画风第二锚）
      3b 图1（原立绘）+ 图2（idle 原始输出）→ 一批生成其余状态
   ↓
[4 透明抠图] remove_image_background（白底原图 → 透明 PNG）
   ↓
[5 归一化] alpha<8→0、alpha≥248→255 → 裁主体 bbox → 等比缩放到统一角色高度
             → 脚底中心/脚底底边对齐统一画布与锚点 → states/<char>-<state>.png
   ↓
[6 质检] 自动指标（alpha IoU / 调色板余弦 / dHash）+ 透明边缘目检 + 逐项人工核对
   ↓
[7 拼图] states-sheet.png（棋盘格透明底 + 状态标签）
   ↓
[8 暂存 pack] pack/character.json（pack v1 variants）+ pack/state/<state>.png
   ↓
[9 记录] generation-log.json（工具/参数/提示词文件/node id/尺寸/sha256 血缘）
```

所有中间物都写在 `build/photo-consistency/<character>/`（`build/` 被 `.gitignore` 忽略），不触碰用户现有角色包目录。

---

## 2. 参考图准备

| 项 | 规范 |
| --- | --- |
| 素材来源 | 优先用户本机已有角色包 `~/Library/Application Support/Aijiang/characters/<pack>/layers/main.png`（透明 PNG）；其次调研报告里核验过画质的开源立绘 |
| 参考图内容 | **只要单张原始立绘**。严禁使用/混入第三方设定板、三视图、拼图、带字海报、带背景壁纸（否则模型会学会排版而生成多视图） |
| 预处理 | 把透明立绘 `alpha_composite` 到浅灰纯色底 `#EEEEEE`（`(238,238,238)`），转 RGB PNG。目的：让模型清楚看到完整轮廓与服装细节，避免透明区被平台压黑/压白 |
| 上传 | `mcode-tools upload-temp-url <ref.png>` 得到 24h 有效的 `temp_url`；平台限制单图 ≤64 MB、单边 128–8192 px、宽高比 ≤4:1 |
| 一张图只锚定一个角色 | 一次流程只针对一个 `<character>`；不要用 A 角色参考图微调出 B 角色 |
| 试点参考图 | `build/photo-consistency/claude-stand/ref/claude-stand-ref.png`（1013×1868，来自本机 `claude-stand/layers/main.png`） |

---

## 3. 提示词模板与固定身份描述

### 3.1 为什么不用 seed

MiniMax Photo 宿主生图接口（`connector__matrix__generate_image`）**没有暴露 seed 参数**，同一角色跨调用的一致性不能依赖 seed。本流程用 **「身份锚定法」** 替代：

1. **固定身份描述块**：把角色的不可变设计逐条写死（发型发色、瞳色、头饰、服装结构、配饰、道具、画风），每次原样复用，只替换末尾「当前状态」。
2. **固定参考**：图1 永远是原立绘；其余状态额外带图2 = 基线 idle 的原始输出，用来锁构图、比例、光影与上色质感。
3. **固定参数**：所有状态使用同一 `aspect_ratio`、`area`、`output_format`，不中途改尺寸。
4. **基线先行**：先单独生成 `idle`，人工确认身份无漂移后再进入批量；后续所有状态都以这份 idle 为第二锚。
5. **一批生成**：其余状态放在同一个 `requests` 数组里一次提交（可用 `n:1` 逐状态），减少跨批次随机漂移。

### 3.2 身份描述块模板（试点的 Claude 娘实例，其他角色按同样结构改写）

```text
图1是原始角色身份参考，图2是同一角色已完成的「待机 idle」全身差分图。
请严格以图1的角色设计为唯一身份标准，以图2的构图、人物比例、站姿、光影与上色质感为一致基准，
只改变表情与必要的局部手势，生成同一位角色的单人全身差分立绘。

必须完全保持：<同一张脸与五官 / 瞳色 / 发型发色与刘海走向 / 头饰 / 服装各部件与纹样 / 配饰 / 手持道具 / 鞋袜>。
画风与图1、图2完全一致：<画风标签，例：精细日系动漫插画，干净线稿，细腻赛璐璐上色与柔和光影>。
竖版全身，头顶到脚尖完整入画，角色居中，占画面高度约 92%，上下留少量空白。
背景为纯白色 #FFFFFF，纯色无渐变、无阴影、无地面、无场景、无文字、无水印、无边框、无任何符号道具；
只有一个角色的单人立绘，不要设定板、不要多姿态拼图、不要多个视图、不要Q版。

当前状态【<状态名> <英文键> / <情绪或场景>】：<表情、眼神、嘴型、红晕、眉眼、头部姿态、必要的手部动作>。
```

第一条 `idle` 生成时去掉图2，把「以图2为基准」改成「严格以图1为参考」并描述与图1一致的站姿。完整逐字提示词归档在 `build/photo-consistency/claude-stand/raw/gen-idle.json` 与 `raw/gen-4states.json`（每次生成前写入该 JSON 再被子进程读取，保证可追溯）。

### 3.3 提示词注意点（实拍经验）

- **表情/手势写具体动作，不写抽象词**：「眼睛弯成月牙、张嘴露齿笑、左手轻抬到胸前」远好于「看起来很开心」。
- **禁止项显式写**：`不要设定板/多姿态拼图/多个视图/Q版/文字水印/边框`；打瞌睡状态还要显式写 `不要气泡、Zzz 字母、枕头、月亮等任何符号道具`，否则模型习惯加 Zzz 或气泡，破坏干净立绘。
- **不要求模型留白**：实测提示词写「角色占画面 78%、四周留 11% 纯白」模型仍会满幅输出（详见 §10）；统一留白交给 §5 后处理。
- **状态差异只在「表情 + 最少手势」**：变化越小一致性越高。需要大动作（转身、奔跑）时建议单独走「新参考图重生成」而不是差分。
- 同一批的提示词里身份描述块必须**逐字相同**，只改最后一段。

---

## 4. 状态清单与情绪映射

试点 5 个状态（与壁纸产品状态机对齐，后续运行时任务如改名以其 schema 为准）：

| 状态键 | 中文 | 触发 / 情绪映射 | 表情与姿态要点（提示词差异段核心） | 姿态变化强度 |
| --- | --- | --- | --- | --- |
| `idle` | 待机 | 默认展示、待机活动 | 温柔平和默认微笑，眼睛自然睁开带笑意，嘴唇闭合，站位与图1一致 | 0（基线锚） |
| `happy` | 开心 | 好感度提升、升级、完成一次番茄钟/任务 | 眼睛弯成月牙笑眼，张嘴甜美笑，淡红晕，眉扬头微抬，左手轻抬到胸前 | 小（+抬手） |
| `shy` | 害羞 | 点击角色、被夸奖、低好感被摸头 | 双颊大片红晕，眼神害羞躲闪看向一侧，眉微蹙，嘴微抿，头微低偏侧，左手轻触脸颊/嘴边 | 小（+手到脸） |
| `focus` | 专注 | 番茄钟进行中、需要安静陪伴 | 眉微收紧、目光坚定凝视前方、嘴唇轻抿沉静投入，双手把书端正抱到胸前 | 中（手臂+书本位置） |
| `sleep` | 打瞌睡 | 空闲休息、夜间/锁屏前、低耗模式 | 双眼轻闭睫毛清晰，表情安详嘴微张，头向一侧微低倾斜，双肩放松，书本松抱怀中 | 小（闭合眼+头偏） |

扩展预留（本轮不产出，按同一流程追加即可，注意 pack v1 单层 `variants` 上限 **8** 个）：

| 候选状态键 | 场景 | 建议要点 |
| --- | --- | --- |
| `working` | Agent 工作中 / HUD 运行 | 认真侧目看手中书页或微微点头，保持同手姿避免大改 |
| `cheer` | 长时间工作后提醒休息 | 眨眼/单眼闭（wink），活泼但不换服装 |
| `surprised` | 首次连接 Agent / 错误提醒 | 眼睛睁大、眉上抬、嘴微张呈 O 型，手保持原位 |

> 超过 8 个状态时不能全塞进单层 `variants`（校验器硬限制 ≤8）；需要与运行时新 schema 一起设计分组（见 §9）。

**情绪映射原则**：状态键用英文小写短词，与产品状态/事件解耦；界面文案、气泡台词、好感度数值变化由运行时决定，**差分图只负责表情**，不要在图里画爱心、气泡、Zzz、计时器图标等任何符号。

---

## 5. 尺寸、构图与锚点规范

### 5.1 与现有角色包显示规则对齐（[ADR-0007](../adr/0007-local-character-packs.md)）

- 宿主预缩放缓存：`CharacterPackCache` 把层图**长边 >1600px（默认 `maxEdge=1600`）** 等比预缩为 PNG 写入 `~/Library/Application Support/Aijiang/cache/characters/<pack-id>/`，不改原包。→ 我们的统一画布长边 1920 会走缓存预缩放，属预期行为；素材不必强行压到 1600，但**不要超过 4096**（`canvas` 校验上限）。
- 显示约束：角色**高度 ≤ 66% 视口高度**、**宽度 ≤ 40% 视口宽度**，锚点落在屏幕横向 78% 与地面线 `H − min(150, 7.5%H)`，按包内 `anchor` 换算。→ 统一画布 9:16、角色顶天立地时，被 66% 屏高限制后宽度约 `0.5625 × 0.66H = 0.37H`，在宽屏上不会触发 40% 宽度红线；角色比例接近原大立绘观感。
- 3200×2000 参考屏：1080×1920 画布 → 显示高度 1320 px、画布宽 742 px，角色本体约 614×1048 px（宽 19%、高 52% 屏高），与现有 `claude-stand`（1013×1868 → 显示约 1320 高）一致。

### 5.2 统一画布与锚点（所有状态必须完全相同）

| 参数 | 值 | 说明 |
| --- | --- | --- |
| 画布 `canvas` | **1080×1920** RGBA PNG | 9:16，长边 1920 >1600 走宿主缓存 |
| 角色高度 | **1660 px**（画布高 86.5%） | 上下留白：上 194 px（10.1%）、下 67 px（3.5%）；留白放在透明边距里，避免满幅贴边 |
| 角色宽度上限 | 1040 px | 等比缩放，超宽时按宽度缩 |
| 水平对齐 | 脚底中心对齐画布 `x = 540` | 脚底中心 = 主体 bbox 底部 5% 行内 alpha>128 像素的 x 均值；5 状态原始脚底中心在 710.7–713.6 px（漂移 ≤0.2% 宽），归一化后完全重合 |
| 垂直对齐 | 脚底底边对齐画布 `y = 1853` | `anchor.y = 1853 / 1920 = 0.9651` |
| `anchor` | `{ "x": 0.5, "y": 0.9651 }` | 供运行时的呼吸、摇摆、点击跳动绕脚底旋转与落地 |
| 命名 | `states/<character>-<state>.png` | 例：`claude-idle.png`；pack 内为 `state/<state>.png` |

归一化算法（已在试点执行，脚本见 `build/photo-consistency/claude-stand/raw/normalize.py`）：
1. `alpha < 8 → 0`，`alpha ≥ 248 → 255`（与用户现有角色包的 alpha 归一化口径一致，压掉抠图软噪声）；
2. 取 `alpha > 8` 的包围盒裁出主体；
3. `scale = min(1660 / h, 1040 / w)` 用 Lanczos 等比缩放；
4. 脚底中心对 `x=540`、底边对 `y=1853` 合成到 1080×1920 透明画布。

> 基线 5 张原始图的 `alpha>8` bbox 都正好等于整幅 1504×2784（模型满幅构图），归一化后都缩放到 897×1660，落点均为 `(116, 194)`，因此轮廓天然对齐、切换状态不会跳位。

---

## 6. 透明背景与边缘质检

### 6.1 生产路径

1. **提示词固定白底** `#FFFFFF` 纯色无阴影（不要绿色幕布，模型容易在发丝边留绿色溢色）。
2. 原图下载后交给 `connector__matrix__remove_image_background`（平台抠图，输出透明 PNG，支持长边 ≤10240 px、≤40MP）。试点 5 张全部成功、输入输出同为 1504×2784。
3. 后处理做 alpha 清洗 + 归一化（§5.2）。

### 6.2 质检项与判定

| 检查 | 方法 | 通过标准 | 不通过怎么修 |
| --- | --- | --- | --- |
| 四角与背景透明 | 读 alpha，检查四角 `alpha=0`、透明像素占比（试点 38.6–39.8% 为 0） | 四角为 0，无整片半透明雾 | 重新抠图或 alpha 阈值清洗 |
| 软边/光晕 | 把成品分别合成到**深色 `#181A26`** 与 **洋红 `#FF00FF`** 两种底目检（洋红最容易显白边/绿边）；试点预览 `cut/_preview-idle.png` | 发丝/裙边无白色雾边、无背景色残留、无锯齿断口 | 重跑抠图；仍不干净则该状态重生成（不要用硬阈值硬切） |
| 内部漏抠 | 目检白色衬衫、白领口、白袜、浅色花饰是否被抠穿 | 实体内部 alpha≥248，无透明孔洞 | 重跑抠图；必要时重生成 |
| 边界贴边 | 统计主体 bbox 是否触达原始图边缘（`x0≤1 / y0≤1 / x1≥w-2 / y1≥h-2`） | 归一化后成品四周透明留白 ≥ 上 170px、下 60px；**原始贴边率记录在 `states/normalize-report.json`** | 原图贴边只能靠透明留白兜底；若裁切损及头饰/鞋尖等关键特征，该状态重生成 |
| 尺寸/格式 | `file` 或 PIL：1080×1920、RGBA、PNG | 5 张完全一致 | — |

**试点观察（重要）**：模型对「留白」指令不敏感——首轮提示词写 92% 满幅得到 1504×2784 贴边图；二次试验把要求改成 78% + 四周 11% 留白（`raw/gen-idle-v2.png`，node `476949329924575`），输出仍是满幅贴边。因此**不要把留白交给模型**，统一用 §5.2 的透明留白后处理；原图贴边处仅涉及极少数发梢/鞋尖（顶部约 23px 宽、底部约 130px 宽），归一化留白后肉眼无明显裁切感。若后续角色出现关键特征被切（帽尖、呆毛、手持道具），再改用扩图或重生成。

---

## 7. 前后一致性质检

### 7.1 自动指标（每次流程产出 `states/qa-report.json`）

在 1080×1920 统一画布上计算：

1. **alpha 轮廓 IoU**：两张状态图 `alpha>128` 掩码的交并比。衡量轮廓/站位/比例稳定度。
2. **调色板直方图余弦**：对主体内像素做 8×8×8 RGB 三维直方图后算余弦。衡量服装、发色、画风色调一致度。
3. **dHash 汉明距离**：白底合成后缩到 17×16 灰度，相邻像素差分得 256 bit 指纹，比较不同 bit 数。衡量整体构图与明暗分布变化（数值越低越像，阈值允许表情带来小幅变化）。
4. **脚底锚点漂移**：归一化前脚底中心 x 均值与脚底 y；应 <0.5% 画布宽。

| 指标 | 建议阈值 | 试点 5 状态实测（10 组两两） |
| --- | --- | --- |
| alpha IoU | ≥ 0.93 | **0.967 – 0.985** |
| 调色板余弦 | ≥ 0.96 | **0.988 – 0.997** |
| dHash 汉明距离 | ≤ 20 / 256 | **3 – 12** |
| 脚底中心漂移（原始） | ≤ 0.5% 宽 | 710.7–713.6 / 1504（约 0.19%） |

明细（试点）：

| 组合 | alpha IoU | dHash | 余弦 | 组合 | alpha IoU | dHash | 余弦 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| idle–happy | 0.9846 | 6 | 0.9877 | happy–focus | 0.9793 | 7 | 0.9960 |
| idle–shy | 0.9718 | 8 | 0.9923 | happy–sleep | 0.9848 | 7 | 0.9947 |
| idle–focus | 0.9813 | 9 | 0.9947 | shy–focus | 0.9672 | 7 | 0.9966 |
| idle–sleep | 0.9770 | 3 | 0.9943 | shy–sleep | 0.9852 | 7 | 0.9963 |
| happy–shy | 0.9842 | 4 | 0.9937 | focus–sleep | 0.9710 | 12 | 0.9963 |

> 指标只用于**筛异常**，不能单独判合格：调色板余弦对「换了配饰但同色系」不敏感，必须配合 §7.2 人工逐项核对与拼图目检。

### 7.2 人工核对清单（逐状态对照原立绘，全部为「是」才通过）

- [ ] 脸型、五官位置、瞳色一致；眼型只在表情允许范围内变化
- [ ] 发色/发型走向/刘海分缝一致，无新增挑染或发饰
- [ ] 头饰（花朵+黑缎带+流苏）、耳饰、领口蝴蝶结/胸针位置与形状一致
- [ ] 服装：领型、泡泡袖、束腰、链条、腰饰流苏、裙摆拼片颜色与花纹、裙边褶皱层数一致
- [ ] 配饰与道具：手持书本封面纹样与颜色、裙摆花饰、短靴系带与鞋跟一致
- [ ] 画风：线稿粗细、上色方式（赛璐璐/渐变）、高光位置、整体饱和度一致
- [ ] 比例：头身比、肩宽、裙摆宽度一致（跨状态）
- [ ] 画面只有单人全身立绘：无背景、无地面阴影、无文字水印、无气泡符号、无多视图/设定板
- [ ] 状态表达清晰：不看文字标签也能一眼分辨 5 种情绪；表情变化没有破坏脸部结构
- [ ] 透明边缘：深底/洋红底目检无白边、无漏抠

### 7.3 试点人工核对结论与已知偏差

- 5 个状态逐项通过 §7.2；拼图 `states-sheet.png` 可直接核对。
- **与原立绘的偏差**：生成立绘的整体身形比原图略偏瘦长（同高对比下裙摆宽度约窄 8–10%，头略小），属于模型对参考图的风格化再绘制。**5 个状态之间比例完全一致**（轮廓 IoU 0.967+），不影响状态切换与呼吸/摇摆/点击动画；若必须 100% 贴合原图比例，需要改用「原图分层改表情」的路线（原图只有单层透明图，成本更高），本轮不采用。
- 姿态差异：`focus` 把书本双手抱到胸前、`shy` 手抬到嘴边，是各自情绪的必要动作；其余状态保持与 idle 相同的抱书站姿。

---

## 8. 命名与文件布局

```text
build/photo-consistency/<character>/          # 全部本地、不进 git；<character> 用角色包 id（如 claude-stand）
├── ref/
│   └── <character>-ref.png                   # 浅灰底参考图（上传用）
├── raw/                                      # 工具原始产物与调用参数（血缘）
│   ├── gen-<state|nstates>.json              # 逐字提示词 + 参考图 URL + 参数
│   ├── claude-<state>.png                    # 白底原图（1504×2784）
│   ├── url-*.json / cut-*.json               # get-asset-url 返回与抠图返回（node_id）
│   └── normalize.py / qa_sheet.py / make_pack.py
├── cut/
│   └── claude-<state>.png                    # 平台抠图透明 PNG（1504×2784）
├── states/
│   ├── claude-<state>.png                    # 归一化成品（1080×1920 RGBA，唯一交付给运行时的源）
│   ├── normalize-report.json                 # 每状态缩放/落点/原始贴边标记
│   └── qa-report.json                        # 两两一致性指标
├── states-sheet.png                          # 5 状态拼图（棋盘格透明底 + 标签）
├── generation-log.json                       # 生成记录：工具/参数/node id/日期/sha256
└── pack/                                     # 暂存角色包（v1 variants 方案，未安装）
    ├── character.json
    └── state/{idle,happy,shy,focus,sleep}.png
```

命名规则：状态键 `^[a-z0-9_-]{1,24}$`（同时满足 pack v1 variants 键名校验）；文件名一律 `<character>-<state>.png`；pack id 建议 `<character>-photo-states`（小写字母/数字/连字符，2–64 字符）。**`build/` 整体被 `.gitignore` 忽略，第三方角色图片永远不进公开仓库。**

---

## 9. 产出可被壁纸引擎读取的角色包

### 9.1 试点采用的 v1 最小方案：单层 `variants`

现有 pack v1 校验器（`packages/renderer/src/character/pack.ts`）允许图层用 `variants` + `defaultVariant`（≤8 个变体，键名 `[a-z0-9_-]{1,24}`），`layerVariantRel(layer, variant)` 按变体名取图，无变体时回退 `defaultVariant`。因此 5 个状态**无需改 schema** 即可装进 v1：

```json
{
  "format": "aijiang-character",
  "formatVersion": 1,
  "id": "claude-stand-photo-states",
  "name": "Claude 娘 · 多状态差分（MiniMax Photo 试点）",
  "version": "0.1.0",
  "license": "同人二创 · 仅本地验证，禁止再分发（原设立绘署名 ZipZipPipe；差分由 MiniMax Photo 生成）",
  "canvas": { "width": 1080, "height": 1920 },
  "anchor": { "x": 0.5, "y": 0.9651 },
  "layers": [{
    "id": "main", "z": 10,
    "variants": {
      "idle": "state/idle.png", "happy": "state/happy.png", "shy": "state/shy.png",
      "focus": "state/focus.png", "sleep": "state/sleep.png"
    },
    "defaultVariant": "idle",
    "motion": { "breathe": 0.4, "sway": 0.3 }
  }],
  "motions": { "breathing": { "cycleMs": 4200, "translateYPx": 4, "scaleY": 0.008 },
    "sway": { "cycleMs": 5600, "translateXPx": 3, "rotateDeg": 0.7 },
    "blink": { "minIntervalMs": 2600, "maxIntervalMs": 5600, "durationMs": 140, "doubleChance": 0.22 },
    "click": { "durationMs": 640, "hopPx": 16, "squash": 0.055, "cooldownMs": 350, "heartMs": 760 } }
}
```

- 暂存位置：`build/photo-consistency/claude-stand/pack/`（**未安装**，不在 `~/Library/Application Support/Aijiang/characters/`）。
- 试装方式（后续人工决定，本次不执行）：把整个 `pack/` 复制为 `~/Library/Application Support/Aijiang/characters/<pack-id>/`，目录 0700、文件 0600，目录名必须等于 `id`；宿主启动扫描会按同一套字段 + 文件校验加载，`defaultVariant=idle` 保证默认显示正常。
- 已知限制：当前渲染层是否/何时切换 `variant` 取决于正在进行的「动态角色引擎与 AI 娘素材接入」任务；本轮只保证包**可被校验、可加载、默认态正确**，状态切换由运行时任务接入。

### 9.2 给运行时任务的接入约定（建议）

1. 状态键沿用 `idle / happy / shy / focus / sleep`（扩展：`working / cheer / surprised`），运行时把动作状态映射到图层 variant 即可；本流程产物只需改 file 路径、不需改尺寸/锚点。
2. **建议新增**（由运行时任务定 schema，本流程先按最小方案落地）：`states` 映射表（`{ "idle": { "variant": "idle", "hold": ... }, ... }`）与情绪/事件到状态键的映射；若新 schema 超过 8 状态，按分组或分层拆分。
3. 呼吸/摇摆继续作用在整层，锚点固定在脚底 `(0.5, 0.9651)`；切换 variant 时不做交叉缩放，避免跳位。
4. 若运行时引入 `blink` 变体（open/closed）与多状态叠加，需要单层 `variants` 之外的分层结构，届时由运行时任务定义，本流程按新 schema 补充归一化输出即可（画布/锚点/命名不变）。
5. **互不覆盖**：暂存包 id 带 `-photo-states` 后缀，不覆盖现有 `claude-stand` 等 11 个用户包。

---

## 10. 试点生成记录（2026-12-23）

- **工具**：MiniMax Photo 插件（`minimax-photo` v0.2.39）宿主图片能力，经 `mcode-tools connector` 调用：`connector__matrix__generate_image`（参考图生图）、`connector__matrix__remove_image_background`（抠图）。未在插件编辑器画布中手动绘制。
- **参数**：`aspect_ratio="13:24"`、`area="2K"`、`output_format="png"`、`n=1`；输出原始尺寸 1504×2784。
- **血缘**：`~/Library/Application Support/Aijiang/characters/claude-stand/layers/main.png`（1013×1868）→ 平铺浅灰底 `ref/claude-stand-ref.png` → 生图 → 白底原图 `raw/claude-<state>.png` → 抠图 `cut/claude-<state>.png` → 归一化 `states/claude-<state>.png` → `pack/state/<state>.png`；拼图 `states-sheet.png`。
- 机器可读记录：`generation-log.json`（含 sha256 前 16 位、node id、文件路径）。

| 状态 | 生成批次（参考图） | 生图 node_id | 抠图 node_id | raw sha256¹ | state sha256¹ |
| --- | --- | --- | --- | --- | --- |
| idle | `gen-idle.json`（仅图1） | 476948482764879 | 476948700083556 | `f660c1d4fbd0b523` | `bcc8c15ecd289e31` |
| happy | `gen-4states.json`（图1 原立绘 + 图2 idle raw） | 476948683576008 | 476948773012522 | `154c11fae903123d` | `2d2da4d2eb692c95` |
| shy | 同上 | 476948453875827 | 476948710388268 | `847b0f8cb5638d27` | `e63fec892a891448` |
| focus | 同上 | 476948481839722 | 476948960736274 | `a3b60a92a94cc52e` | `40fa1c212b1610fd` |
| sleep | 同上 | 476948643509161 | 476948960736296 | `1940be695e37ed98` | `23571ad1a72de567` |

¹ sha256 前 16 位，完整值在 `generation-log.json` 中按同算法可复算。

- 未采用的试验：`raw/claude-idle-v2.png`（node `476949329924575`，验证「留白」提示词无效，见 §6.2）。
- 状态逐字提示词：`raw/gen-idle.json`、`raw/gen-4states.json`（身份描述块 + 各状态差异段，身份块逐字一致）。
- **日期**：2026-12-23。

---

## 11. 复现步骤（换角色/追加状态时照做）

1. 确认插件/工具可用：`mcode-tools connector tool connector__matrix__generate_image`、`... remove_image_background`；检查连接器列表无 `provider_failures`。若出现登录/额度/权限错误：停下并把错误原样告知用户，不要绕过。
2. 建目录 `build/photo-consistency/<char>/{ref,raw,cut,states,pack/state}`。
3. 平铺参考图（浅灰底），`mcode-tools upload-temp-url` 得到 `temp_url`。
4. 写 `raw/gen-idle.json`（单参考），调用 `generate_image`；`get-asset-url <node_id>` 取 `download_url` 下载 `raw/<char>-idle.png`。检查：单人居中、无设定板、服装无缺件、背景纯白。
5. 上传 idle 原图得第二锚 URL；写 `raw/gen-<n>states.json`（图1 原立绘 + 图2 idle，身份描述块逐字复用，仅改状态段），一次提交其余状态；下载全部 raw。
6. 逐张 `upload-temp-url` → `remove_image_background` → 下载到 `cut/`；保存返回 JSON。
7. 跑归一化脚本得到 `states/`；跑 QA + 拼图脚本得到 `qa-report.json` 与 `states-sheet.png`，做 §6.2 / §7.2 目检。
8. 生成 `pack/` 与 `generation-log.json`；**不安装到用户角色目录、不提交 build**。
9. 在本文档追加该角色的生成记录（或另建 `docs/design/character-consistency-log-<char>.md` 只在确需入库时；默认记录留在 build 的 `generation-log.json`）。

> 试点用到的 3 个小脚本（`normalize.py` / `qa_sheet.py` / `make_pack.py`）留在 `build/photo-consistency/claude-stand/raw/` 供参考，后续接入运行时/批量化时再决定是否提取为仓库内工具脚本。

---

## 12. 已知问题与后续

| 项 | 现状 | 后续 |
| --- | --- | --- |
| 生成模型满幅构图、忽略留白指令 | 用透明留白后处理兜底；原始贴边仅极少数发梢/鞋尖 | 如需严格不裁切：先用平台扩图/edit 补画布，或换支持构图控制的模型 |
| 生成形象较原立绘略瘦长 | 5 状态内部一致；与原图同高下裙摆窄约 8–10% | 若要严格贴合原图比例，可尝试在图1外加入同角色不同角度/比例参考，或改用原图分层改表情 |
| 生图接口无 seed | 用「固定身份描述块 + 图1 + 图2 基线 + 同批生成」替代 | 平台若开放 seed/角色一致性 ID，可替换 §3.1 锚定法 |
| 单层 variants ≤8 | 试点 5 状态够用 | 运行时新 schema 支持更多状态/分层时再扩展 |
| 第三方同人素材 | 生成物只在 build（gitignore），未安装、未入库 | 公开发布时只分发原创/已授权角色包 |
