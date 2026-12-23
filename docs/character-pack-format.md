# AI 酱角色包格式 v1 / v2（Aijiang Character Pack）

一个角色包 = 一个文件夹（内置原创包放在 `resources/characters/<pack-id>/`；用户本地角色包放在 `~/Library/Application Support/Aijiang/characters/<pack-id>/`，目录名需等于 `id`、目录 0700 / 文件 0600），包含 `character.json` 与分层 PNG/WebP 素材；可选择附带透明视频（HEVC with alpha）、台词包 JSON，或（v2）动态片段与表达式。渲染层用严格校验器加载（`packages/renderer/src/character/pack.ts`），宿主对用户本地包在启动扫描时执行同一套字段校验并额外校验素材文件（真实 PNG/WebP 类型、尺寸与 canvas 宽高比一致、逐段拒绝符号链接与非法路径），详见 [ADR-0007](adr/0007-local-character-packs.md) 与 [ADR-0013](adr/0013-dynamic-character-runtime.md)；拒绝远程 URL、绝对路径与目录穿越。

- `formatVersion: 1`：静态分层角色包（下文 §1–§4）。
- `formatVersion: 2`：动态角色包（必须带 `dynamic`，见「§v2 动态角色」）；v1 包继续完全兼容，v1 带 `dynamic` 会被拒绝。

## character.json 字段

| 字段 | 说明 |
| --- | --- |
| `format` | 固定 `"aijiang-character"` |
| `formatVersion` | `1`（静态）或 `2`（动态，必须提供 `dynamic`） |
| `id` | 小写字母/数字/连字符，2–64 字符 |
| `name` / `version` / `license` / `author?` / `description?` | 元信息 |
| `canvas` | `{ width, height }` 逻辑画布尺寸（64–4096） |
| `anchor` | `{ x, y }` 归一化脚底/锚点（0–1），用于缩放旋转与落点 |
| `layers[]` | 图层列表：`id`（唯一）、`z`、`src` 或 `variants`+`defaultVariant`、`motion?{ breathe, sway, blink }`、`offset?{x,y}` |
| `motions` | 参数动画：`breathing{ cycleMs, translateYPx, scaleY }`、`sway{ cycleMs, translateXPx, rotateDeg }`、`blink{ minIntervalMs, maxIntervalMs, durationMs, doubleChance }`、`click{ durationMs, hopPx, squash, cooldownMs, heartMs? }` |
| `video?` | 可选透明视频层（见下） |
| `dialogue?` | 可选台词包相对路径（仅 `.json`），格式见 [台词包格式 v1](dialogue-pack-format.md) |

## 透明视频（`video?`）

```json
"video": {
  "src": "video/aura-alpha.mp4",
  "mode": "replace",
  "loop": true,
  "fps": 8,
  "anchor": { "x": 0.5, "y": 0.5 },
  "scale": 1,
  "opacity": 1
}
```

| 字段 | 必填 | 默认 | 校验/含义 |
| --- | --- | --- | --- |
| `src` | 是 | — | 包内相对路径，仅 `.mp4` / `.mov`，必须为 HEVC with alpha（`hvc1` + alpha） |
| `mode` | 否 | `"background"` | `"background"`：视频层位于分层 PNG 主体之后；`"replace"`：视频激活时渲染层隐藏 PNG 主体，视频作为角色主体 |
| `loop` | 否 | `true` | 是否循环；关闭时播放到结尾停帧 |
| `fps` | 否 | `30` | 素材建议帧率元数据（1–60）；实际解码由视频自身帧率决定，渲染层只用于文档/性能提示 |
| `anchor` | 否 | `{0.5, 0.5}` | 视频相对角色布局矩形的归一化锚点（0–1） |
| `scale` | 否 | `1` | 视频相对角色布局矩形的缩放（0.1–4） |
| `opacity` | 否 | `1` | 视频图层不透明度（0–1） |

播放实现（ADR-0004）：

- 由 Swift 宿主创建原生 `AVPlayerLayer`（`AVQueuePlayer` + `AVPlayerLooper`）作为同一桌面层 `StageWindow` 的子视图，位于 `WKWebView` **之下**，与 Web 内容分层合成；**不使用页内 `<video>`**，也不支持 VP9 alpha WebM（spike 结论）。
- 仅当状态机处于可见的 `standby`（`targetFps > 0`）时播放；空闲 / 遮挡 / 锁屏 / 暂停 / 停用 / 电池降帧等状态暂停解码。
- 回退：`--no-video`、视频文件缺失、扩展名/模式无效、解码失败（`AVPlayerItem.status == .failed` 或 ready 超时）时记录 `video-fallback`（含 reason），销毁视频层并继续显示分层 PNG；`mode: "replace"` 时渲染层通过宿主 `video-status active=false` 恢复 PNG 主体。
- 性能建议：视频层会额外唤醒 VideoToolbox（`VTDecoderXPCService`），高分辨率/高帧率素材会显著增加待机 CPU；内置演示素材为 160×200@8fps（实测 5.71%，见 [v0.1 迭代 2 报告](research/v0.1-iter2-bubble-affection-video.md)）。默认角色包不启用 `video`，以守住默认待机预算。

## v2 动态角色（`dynamic`）

`formatVersion: 2` 在 v1 字段基础上扩展：

- `layers[]` 额外支持：`opacity`（0–1，默认 1）、`pivot`（`{x,y}` 归一化旋转支点，默认 0.5/0.5）、`spring`（`{stiffness, damping, gainDeg, drive: "sway"|..., kick}` 弹簧物理参数）。
- 顶层 `dynamic`（必填，`version` 固定 1）：

| 字段 | 必填 | 校验/含义 |
| --- | --- | --- |
| `version` | 是 | 固定 `1` |
| `thumb` | 否 | 包内缩略图（`.png` / `.webp`），优先用于设置卡片/引导/预览 |
| `priority` | 否 | 0–1000 整数（默认 0）；存在多个本地动态包时按降序自动选择 |
| `blinkExpression` | 否 | 眨眼时切换到的表情名（`expressions` 的键） |
| `defaultExpression` | 否 | 默认表情名（缺省使用图层默认状态） |
| `expressions` | 否 | 1–32 个具名表情：`{ "<name>": { "layers": { "<layerId>": { opacity?, dx?, dy?, rot?, scaleX?, scaleY?, variant? } } } }`；`dx/dy` 为 -400–400 px，`rot` -30–30°，`scaleX/scaleY` 0.2–3；`variant` 只能引用已有 `variants` 的图层；层引用必须存在 |
| `clips` | 否 | 1–24 个动态片段（见下）；片段激活时渲染层隐藏静态 `.layer` 并显示片段 |
| `states` | 否 | `idle / thinking / working / waiting / done / error / click / reading / tea / nap / sleep / daze / focus / break` → `{ expression?, clip? }`；引用必须存在于 `expressions` / `clips` |

片段（`clips.<name>`）：

| 字段 | 适用 | 说明 |
| --- | --- | --- |
| `type` | 全部 | `"image"` 或 `"sheet"` |
| `src` | image | 透明动态 WebP（或 PNG）相对路径，浏览器自动循环播放 |
| `sheet` + `frameWidth/frameHeight/columns/rows` | sheet | 精灵表图片与规则网格；宿主校验图片实际尺寸**严格等于** `columns×frameWidth × rows×frameHeight` |
| `row` / `frames` / `fps` / `loop` | sheet | 播放行（默认 0）、帧数（1–columns）、帧率（1–30，默认 6）、是否循环（默认 true） |
| `box` | 全部 | `{x,y,w,h}` 归一化矩形（默认整画布；不得超出画布） |
| `opacity` | 全部 | 0–1（默认 1） |

状态解析优先级（渲染层 `resolveVisualState`）：点击反应窗口（900ms）> Agent 状态 > 活动（非 idle）> 番茄钟 > 待机。`type: "image"` 的动态 WebP / 精灵表**不进入**宿主大图预缩放缓存（避免破坏帧网格/动画），按原尺寸由 WKWebView 读取。静态 `layers` 在 v2 中仍可保留（片段未激活或加载失败时作为 poster 兜底）。

## 台词（`dialogue?`）

- 指向包内 `.json` 相对路径，由宿主读取后注入渲染层（渲染页 `connect-src 'none'`，不做网络请求）。
- 独立覆盖优先：`--dialogue <path>` 或 `~/Library/Application Support/Aijiang/dialogue.json`；角色包内台词包次之；最后回退内置中文台词。
- 字段、分类、频率与冷却见 [docs/dialogue-pack-format.md](dialogue-pack-format.md)。

## 安全约束

- 素材路径只能是包内相对路径：图片仅允许 `.png` / `.webp`，视频仅允许 `.mp4` / `.mov`，台词仅允许 `.json`；拒绝绝对路径、`..`、`://` 与远程 URL。
- 宿主只把当前角色包清单、台词包与配置通过 `WKUserScript` 注入，WebView 只允许读取舞台目录（`aijiang://stage/`），不允许远程资源与导航；视频素材仅由宿主 `AVPlayerLayer` 以本地文件方式读取。
- 包内不得含任何受版权保护或来源不明的素材；仓库内置角色包全部为项目原创（CC0-1.0）。
