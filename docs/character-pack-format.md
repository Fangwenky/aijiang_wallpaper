# AI 酱角色包格式 v1（Aijiang Character Pack）

一个角色包 = 一个文件夹（建议放在 `resources/characters/<pack-id>/`），包含 `character.json` 与分层 PNG/WebP 素材。渲染层用严格校验器加载（`packages/renderer/src/character/pack.ts`），拒绝远程 URL、绝对路径与目录穿越。

## character.json 字段

| 字段 | 说明 |
| --- | --- |
| `format` | 固定 `"aijiang-character"` |
| `formatVersion` | 固定 `1` |
| `id` | 小写字母/数字/连字符，2–64 字符 |
| `name` / `version` / `license` / `author?` / `description?` | 元信息 |
| `canvas` | `{ width, height }` 逻辑画布尺寸（64–4096） |
| `anchor` | `{ x, y }` 归一化脚底/锚点（0–1），用于缩放旋转与落点 |
| `layers[]` | 图层列表：`id`（唯一）、`z`、`src` 或 `variants`+`defaultVariant`、`motion?{ breathe, sway, blink }`、`offset?{x,y}` |
| `motions` | 参数动画：`breathing{ cycleMs, translateYPx, scaleY }`、`sway{ cycleMs, translateXPx, rotateDeg }`、`blink{ minIntervalMs, maxIntervalMs, durationMs, doubleChance }`、`click{ durationMs, hopPx, squash, cooldownMs, heartMs? }` |
| `video?` | 可选透明视频：`src`（HEVC with alpha `.mp4/.mov`）、`loop?`、`fps?`（**本迭代仅定义格式与校验，原生 AVPlayerLayer 播放放入下一迭代**） |

## 安全约束

- 素材路径只能是包内相对路径，仅允许 `.png` / `.webp`（视频 `.mp4` / `.mov`）。
- 宿主只把当前角色包清单通过 `WKUserScript` 注入，WebView 只允许读取舞台目录（`stage/`），不允许远程资源与导航。
