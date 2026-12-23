# 角色形象来源与许可（本地用户自选素材）

> 更新：2026-12-23｜适用于本机 `~/Library/Application Support/Aijiang/characters/` 中的用户本地角色包。
>
> **重要：本仓库不包含任何第三方图片文件。** 本文档只记录来源、作者、许可与署名（纯文字）；所有角色立绘 / Q 版原图与派生图只存放在本机用户数据目录，由用户自行备置与选择，不随仓库、安装包或 Release 分发。各素材均为社区同人创作，与 DeepSeek / Anthropic（Claude）/ OpenAI（GPT）/ 月之暗面（Kimi）/ 阿里（Qwen）/ MiniMax 等模型厂商无关，不代表官方授权。

## 1. 本机已安装的干净角色包（11 个）

每个模型 1 个全身立绘 + 1 个 Q 版 / 半身（MiniMax 无干净 Q 版素材，仅全身）。全部为透明底 PNG（`layers/main.png`），并统一做过 **alpha 归一化**（`alpha <= 7 → 0`，`alpha >= 248 → 255`，RGB 未改动）。

| 模型 | 形态 | 本地 pack-id | 来源仓库（文件） | 作者 / 署名 | 许可 | 处理 |
| --- | --- | --- | --- | --- | --- | --- |
| DeepSeek（鲸鱼娘） | 全身立绘 | `deepseek-stand` | [Small-tailqwq/dsh-deep-whale](https://github.com/Small-tailqwq/dsh-deep-whale) → `maid-atelier/assets/maid-atelier-maid-left-v5.webp` | 上善无形（原设）→ ZipZipPipe（女仆设计）→ Small-tailqwq | CC BY-NC-SA 4.0 | alpha 归一化 |
| DeepSeek（鲸鱼娘） | Q 版 | `deepseek-chibi` | [SelinLee/ai-moe-atlas](https://github.com/SelinLee/ai-moe-atlas) → `deep-whale-maid.zip` → `delighted/large-1024.png`（上游 Small-tailqwq/dsh-deep-whale） | 上善无形 → ZipZipPipe → Small-tailqwq（ai-moe-atlas 收录） | CC BY-NC-SA 4.0 | alpha 归一化 |
| Claude（小克） | 全身立绘 | `claude-stand` | [JAdpp/dsh-whale-galgame](https://github.com/JAdpp/dsh-whale-galgame) → `assets/default/claude-zipzippipe.webp` | ZipZipPipe（经 JAdpp 去白底 / 裁切 / 转 WebP） | 署名 ZipZipPipe + 非商用（改编许可未确认；见 §2.1） | alpha 归一化 |
| Claude（小克） | Q 版 | `claude-chibi` | [rf-liu/ai-pets](https://github.com/rf-liu/ai-pets) → `gpt-niang-usage/assets/claudia/idle.png` | CrossPet（lokicorvus/crosspet）→ kirito1207/claudia-pet → rf-liu/ai-pets | CC BY-NC-SA 4.0 | alpha 归一化 |
| GPT / ChatGPT（白龙娘） | 全身立绘 | `gpt-stand` | [JAdpp/dsh-whale-galgame](https://github.com/JAdpp/dsh-whale-galgame) → `assets/default/gpt-zipzippipe.webp` | ZipZipPipe（经 JAdpp 去白底 / 裁切 / 转 WebP） | 署名 ZipZipPipe + 非商用（改编许可未确认；见 §2.1） | alpha 归一化 |
| GPT / ChatGPT（白龙娘） | 半身（Q 版比例） | `gpt-chibi` | [rf-liu/ai-pets](https://github.com/rf-liu/ai-pets) → `gpt-niang-usage/assets/gpt-dragon-niang-bust.png` | rf-liu/ai-pets gpt-niang 系列 | 自定义非商业声明：不得商用、不得作独立素材包分发（见 §2.3） | alpha 归一化 |
| Kimi 娘 | 全身立绘 | `kimi-stand` | 原图 [SelinLee/ai-moe-atlas](https://github.com/SelinLee/ai-moe-atlas) → `zipzippipe-kimi.zip` → `portrait/original.jpg`；BiRefNet 重抠 | ZipZipPipe（原设）；重抠 BiRefNet-general-lite | 署名 ZipZipPipe + 非商用（改编许可未确认；见 §2.1） | BiRefNet-general-lite 重抠 + 白底去白边 + alpha 归一化 |
| Kimi 娘 | Q 版 | `kimi-chibi` | [stars-trails/dsh-pet-ai-girls](https://github.com/stars-trails/dsh-pet-ai-girls) → `packs/kimi-moon/dsh-pet/kimi-moon-character.png` | stars-trails（致敬 ZipZipPipe 原设） | 无 LICENSE：非商业学习归档（权利不明；见 §2.4） | alpha 归一化 |
| Qwen（千问娘） | 全身立绘 | `qwen-stand` | 原图 [SelinLee/ai-moe-atlas](https://github.com/SelinLee/ai-moe-atlas) → `zipzippipe-qwen.zip` → `portrait/original.jpg`；BiRefNet 重抠 | ZipZipPipe（原设）；重抠 BiRefNet-general-lite | 署名 ZipZipPipe + 非商用（改编许可未确认；见 §2.1） | BiRefNet-general-lite 重抠 + 白底去白边 + alpha 归一化 |
| Qwen（千问娘） | Q 版 | `qwen-chibi` | [Lin-Ruipeng/qwen-chan-stickers](https://github.com/Lin-Ruipeng/qwen-chan-stickers) → `out/1024/12_ojousama.png` | ZipZipPipe（原设）；Lin-Ruipeng/qwen-chan-stickers 非官方二创 | 个人非商业使用；角色形象 © ZipZipPipe | 裁掉贴图顶部配字区域（y≥174）+ alpha 归一化 |
| MiniMax 娘 | 全身立绘 | `minimax-stand` | [lmy414/ai-chan-sheets](https://github.com/lmy414/ai-chan-sheets) → `参考原图/08_MiniMax娘_海螺AI/章鱼风衣形态/原图_立绘_章鱼风衣.png` | 未标注 | **unknown**（作者未标注，仅本地个人试用；见 §2.5） | alpha 归一化（清除 1–4 级噪点） |

> 此前用 macOS Vision 抠图的 11 个旧包（含 4 张设定板 / 三视图 / 壁纸 / 官方海报与不干净的抠图）已从本机角色目录撤下，备份在任务空间 `artifacts/excluded-packs/old-vision-packs/`（不在仓库内）。设定板、全视角人设图、壁纸图、海报不再作为角色包使用。

### 1.1 动态角色包（v2，3 个，2026-12-23 新增）

由本地脚本从开源素材生成，安装在本机用户目录（不进仓库、不进安装包）；`formatVersion: 2`。素材许可与署名见各行（详见 [v0.3 动态形象来源调研](research/v0.3-dynamic-character-sources.md)）：

| 模型 | 本地 pack-id | 动态形态 | 来源仓库（文件） | 作者 / 署名 | 许可 | 处理 |
| --- | --- | --- | --- | --- | --- | --- |
| DeepSeek（鲸鱼娘） | `deepseek-live` | 12 个 480×560 透明动态 WebP 片段（12fps/48 帧无缝循环）+ 静态 poster | [Andersen216/dsh-whale-girl-live2d](https://github.com/Andersen216/dsh-whale-girl-live2d) → `c_0120.moc3` + 贴图 + `idle.motion3.json` + 12 个 `exp3` 表情 | 原设 上善无形 → 女仆设计 ZipZipPipe → 氵六青 / Andersen216 | CC BY-NC-SA 4.0（美术；代码 MIT） | 本地无头 Chrome + pixi-live2d-display 用 idle 动作 + 表情离线逐帧烘焙，重编码动态 WebP（含首尾接缝平滑） |
| Claude（小克） | `claude-live` | 26 图层分层（含表情部件）+ 15 表情 + 发丝/头花弹簧 | [deanzhang2026-max/claude-chan-desktop-pet](https://github.com/deanzhang2026-max/claude-chan-desktop-pet) → `web/rig/claude.psd`（19 层）+ `web/sprite/claude/*.png` | deanzhang2026-max（画师分层 PSD；原设 ZipZipPipe） | CC BY-NC-SA 4.0 | 导出分层 PNG；合成到 1424×1424 透明留白画布并对源裁切硬边做 44–72px 柔和淡出；重排 z 序、对齐表情部件、增加 pivot/弹簧参数 |
| Kimi 娘 | `kimi-live` | 精灵表 8×9 格（256×288/帧），9 片段按行播放 | [Momoyeyu/kimi-chan-pet](https://github.com/Momoyeyu/kimi-chan-pet) → `kimi-chan/spritesheet.png` + `pet.json` | Momoyeyu（致敬 ZipZipPipe 原设） | CC BY-NC 4.0（角色美术与桌宠素材；代码 MIT） | 复制精灵表，生成 640×720 静态 poster 层与 512×576 缩略图，按状态映射动画行 |

> 默认展示：存在本地角色包且用户未显式选回内置占位时，启动自动选择本地动态包（priority：deepseek-live 100 > claude-live 90 > kimi-live 80）；选择不写回 config.json。GPT / Qwen / MiniMax 暂无可直接接入的清晰授权动态素材，保留 v1 静态包。

## 2. 许可分级与注意事项

### 2.1 ZipZipPipe 原设（Claude / GPT 全身、Kimi / Qwen 全身原图）

- 作者：ZipZipPipe（胖次狐，B 站 UID 4168597）；原帖：<https://www.bilibili.com/opus/1233069202138464289>。
- 同一批图在两个来源仓库的记录存在冲突：[JAdpp/dsh-whale-galgame](https://github.com/JAdpp/dsh-whale-galgame) 的 `LICENSE.md` 将 `assets/default/` 的 Claude / GPT 立绘标为 CC BY-NC-SA 4.0；而 [SelinLee/ai-moe-atlas](https://github.com/SelinLee/ai-moe-atlas) 的 `public/RIGHTS.md` 与包内 manifest 记录为 `LicenseRef-ZipZipPipe-NC`（须署名 ZipZipPipe、不可商用、`modify: false`，并注明 CC BY-NC-SA 仅针对 DeepSeek）。
- 本机按**保守口径**处理：**署名 ZipZipPipe + 非商用，不宣称 CC BY-NC-SA，改编（去白底 / 重抠 / 裁切）许可未确认**。相关衍生图仅本地个人非商业使用，不公开再分发；如需长期公开使用，请先向原作者确认改编与共享条款。

### 2.2 CC BY-NC-SA 4.0（DeepSeek 全部、Claude Q 版）

- 许可全文：<https://creativecommons.org/licenses/by-nc-sa/4.0/>。义务：署名、非商用、注明修改、衍生作品以相同许可共享。
- DeepSeek 署名链：原设 上善无形（<https://www.bilibili.com/opus/1231977657712771073>）→ 女仆二次设计 ZipZipPipe（<https://t.bilibili.com/1231980045693616162>）→ Small-tailqwq（<https://github.com/Small-tailqwq/dsh-deep-whale>）/ AnimaVN（JayziLi，`cfff9e8f`）→ SelinLee/ai-moe-atlas 收录。修改：alpha 归一化。
- Claude Q 版（Claudia）：CrossPet（`lokicorvus/crosspet`）→ `kirito1207/claudia-pet` → `rf-liu/ai-pets`；CC BY-NC-SA 4.0；修改：alpha 归一化。

### 2.3 自定义限制（GPT 半身）

- `gpt-dragon-niang-bust.png`（rf-liu/ai-pets，`CHARACTER-NOTICE.txt`）：非商用，**不得作为独立素材包分发**，请保留原 NOTICE；本机仅用作本地角色包的个人使用，不再分发。该图是 Q 版比例半身，用作 GPT 的 `gpt-chibi`。

### 2.4 无许可 / 权利不明（Kimi Q 版、MiniMax 全身）

- **Kimi Q 版**（stars-trails/dsh-pet-ai-girls）：仓库**无 LICENSE 文件**，README 称「仅作非商业学习与二创归档」，并致敬 ZipZipPipe Kimi 娘原设（Entry 06）。仅本地个人非商业使用，不再分发；后续若补全授权或更换素材，可只替换该包。
- **MiniMax 全身**（lmy414/ai-chan-sheets 参考原图「章鱼风衣形态」）：**作者未标注、许可 unknown**（仓库自述为 2026-12-08 用户提供的透明底立绘附件）。仅本地个人试用，不再分发；MiniMax 无干净 Q 版素材，故只有全身包。备选为 ZipZipPipe 记者形态重抠（署名 + 非商用、改编未确认），但本机选用的是章鱼风衣形态。

### 2.5 其他提醒

- 所有素材均为非商业同人 / 社区二创；付费、广告、周边、企业使用等商业场景须逐项另行取得原作者授权。
- 若权利人提出异议，删除 `~/Library/Application Support/Aijiang/characters/<pack-id>/` 对应目录即可下架，不影响引擎与其余角色包。

## 3. 素材处理口径

- **不重抠优先**：DeepSeek / Claude / GPT / MiniMax 使用调研候选里现成的透明素材（仅做 alpha 归一化）。
- **仅 BiRefNet 重抠**：Kimi / Qwen 全身来自 `ai-moe-atlas` 白底原图，用 `rembg 2.0.95` 的 `birefnet-general-lite` + 白底去白边（`F = (C − (1−α)·255) / α`）+ alpha 归一化；不再使用 macOS Vision。
- **裁剪**：Qwen Q 版使用 `qwen-chan-stickers` 的「大小姐驾到」1024 贴图，裁去顶部配字区域（行 y≥174 为角色本体），得到 574×800 的无字 Q 版。
- **alpha 归一化**：统一 `alpha <= 7 → 0`、`alpha >= 248 → 255`。
- **完整元数据清单**（逐包作者、来源 URL、许可等级、署名文本、修改说明）保存在本地任务工作目录 `manifest.json`（不进入仓库）。

## 4. 未采用 / 排除的素材类别

- 设定板、全视角人设图、三视图、壁纸、海报、官方 MV / 宣传物料：不是「角色本体」，不当作角色包放在壁纸上。
- 白底 + 水印的原创套（如 fuzhu-ai-chan/ai-chan-designs）：不去水印、不直接当透明角色。
- 仅白底 / 带配字且不适合做无字角色本体的 Q 版贴图（仅 Qwen 贴图经裁字后使用）。

## 5. 本地角色包格式与校验

- 格式：`aijiang-character` v1（静态）/ v2（动态），见 [character-pack-format.md](character-pack-format.md) 与 [ADR-0013](adr/0013-dynamic-character-runtime.md)。
- 位置：`~/Library/Application Support/Aijiang/characters/<pack-id>/`（目录 0700、文件 0600）；v1 每包 `character.json` + `layers/main.png`，v2 另含 `layers/`（含 `layers/expr/`）、`clips/`（动态 WebP 或精灵表）、`thumb.webp`。
- 宿主启动时以 `characters-scan` 校验并记录日志；2026-12-23 实测 14 个包（11 个 v1 静态 + 3 个 v2 动态）全部接受（accepted=14, rejected=0）；默认自动选中 `deepseek-live`，三套动态包在自绘壁纸层（`aurora-night`）上完成舞台与状态联动截图验收（`build/review-shots-alive/`，不进 git）。
