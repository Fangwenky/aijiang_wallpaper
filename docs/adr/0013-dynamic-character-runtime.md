# ADR-0013：动态角色运行时——默认展示本地 AI 娘，分层部件 + 动态片段双路线

- 状态：**Accepted**（2026-12-23，v0.3 迭代 1 验收）
- 相关：[ADR-0007](0007-local-character-packs.md)、[ADR-0003](0003-renderer-backend-and-render-path.md)、[ADR-0004](0004-bubble-affection-video.md)、[ADR-0009](0009-wallpaper-visual-night-glass.md)、[ADR-0010](0010-schedule-activities.md)、[ADR-0016](0016-absolute-cpu-time-performance.md)（性能口径与片段需求驱动/挂起由迭代 4 更新）、[动态来源调研](../research/v0.3-dynamic-character-sources.md)、[迭代报告](../research/v0.3-iter1-alive-characters.md)、[角色包格式 v1/v2](../character-pack-format.md)、[PLAN](../PLAN.md)、[README](../../README.md)

## 背景

- 用户验收否定了 v0.2 的静态占位形象：「现在这个效果太差了啊，就这几个固定的样子，也没有动态起来啊」「不是说换成 AI 娘的图吗」「不是让你去开源项目找有没有成品的一些便于操控的比如 live2D 等的形象吗」。
- 原状：内置默认角色是项目原创占位（分层静态 PNG）；本地 11 个角色包也全是静态单图（只有轻微的 CSS 呼吸/摆动与眨眼显隐），没有表情切换、没有角色部件级动画、没有 Agent/日程状态的表情/动作联动；虽然本地已有 DeepSeek/Claude 等更好看的 AI 娘，但首次启动/config 仍停在原创占位。
- 约束：
  - 待机 CPU 预算 ≤8%、内存 ≤300 MB、fps 30 不降；不新增常驻进程/定时器/网络请求（性能口径与落地方案由 [ADR-0016](0016-absolute-cpu-time-performance.md) 与[迭代 4 报告](../research/v0.3-iter4-absolute-performance.md) 更新：绝对 ms/s 预算、动态 WebP 片段 `clip-self` 需求驱动、挂起态释放片段解码）。
  - **第三方素材不进 MIT 仓库**；Cubism Core 专有许可不能随仓库分发；WKWebView WebGL 路线 CPU 偏高。
  - 不改用户已有的 11 个本地角色包；不编造来源/许可；仓库只放运行时代码、协议与文档。

## 决策

### D1 角色包协议升级到 formatVersion 2（向后兼容 v1）

- v1 保持不变（静态分层 + 运动参数 + 可选视频）。
- v2 必填 `dynamic`（version=1），允许：
  - 图层新增 `opacity`（0–1，默认 1）、`pivot`（归一化旋转支点）、`spring`（弹簧物理：`stiffness/damping/gainDeg/drive/kick`）。
  - `dynamic.expressions`：1–32 个具名表情，每项按图层覆盖 `opacity / dx / dy / rot / scaleX / scaleY / variant`。
  - `dynamic.clips`：1–24 个动态片段，`type: "image"`（透明 animated WebP/GIF? 仅 png/webp，运行时 `<img>` 播放）或 `type: "sheet"`（精灵表：`frameWidth/frameHeight/columns/rows/row/frames/fps/loop`），均带归一化 `box`。
  - `dynamic.states`：14 个视觉状态（`idle/thinking/working/waiting/done/error/click/reading/tea/nap/sleep/daze/focus/break`）到 `expression` / `clip` 的映射；`blinkExpression` / `defaultExpression`，`thumb` 缩略图，`priority` 0–1000。
- 宿主 Swift 校验器（`LocalCharacterPacks.swift`）与渲染层 TS 校验器（`packages/renderer/src/character/pack.ts`）同步实现；宿主额外校验素材存在/类型/尺寸，精灵表尺寸必须严格等于 `columns×frameWidth × rows×frameHeight`；动态素材（片段/精灵表/缩略图）**不进入大图预缩放缓存**（避免破坏帧网格）。

### D2 运行时双路线

1. **分层部件路线（Claude）**：现有 CSS 渲染器扩展——每帧按状态解析表情覆盖、眨眼/睡眠闭眼、点击反应；图层样式只写变化项；`spring` 层用半隐式欧拉子步（≤16ms、dt clamp ≤80ms、限幅 `gainDeg*4+6`）驱动摆动与点击 `kick`，支持发丝/头花独立物理。
2. **动态片段路线（DeepSeek / Kimi）**：片段元素绝对定位在归一化 `box` 内；`image` 用透明动态 WebP 自动循环；`sheet` 由 JS 按 `fps` 切列（`background-position`）；片段激活时隐藏静态图层（`.has-clip .layer { visibility: hidden }`），回退时显示静态 poster 图层。

状态解析优先级：`click > agent > activity(!idle) > pomodoro > idle`（`expression.ts` 的 `resolveVisualState`），点击窗口 900ms；v1 包在眨眼时仍强制闭眼图层行为不变。

### D3 默认展示本地 AI 娘（替代占位默认）

- 启动选择规则（`StageController.resolveActivePack`）：
  1. CLI `--character` 强制任意角色；
  2. config.json 指向本地包/用户显式选回的角色 → 尊重；
  3. 否则若存在本地角色包：自动选 **动态包（`dynamic.priority` 降序）** → 本地其它包；
  4. 仅当没有任何本地包才回退内置原创占位。
- 自动选择**不写回 config.json**；记录 `character-auto-selected` 事件（含 `packId/dynamic/priority/reason`）。
- **显式选择标记**：`UserConfig.characterPackExplicit: Bool?`（configVersion 仍为 5，可选字段）。用户在设置/菜单/引导中选定角色时写 `characterPackExplicit = true`；之后即使选回内置占位 `aijiang-original-default` 也尊重选择。旧 config（`characterPack = aijiang-original-default` 且无显式标记）在存在本地包时升级后自动展示本地动态角色（本机为 `deepseek-live` priority 100）。
- 显示与排序：`CharacterPackCatalog.sortedForDisplay`（本地动态 priority 降序 → 本地其它 → 内置）；`isDynamic` 包在设置角色卡与引导页显示「动态」实底胶囊徽章；设置外观副标题「共 N 个 · 内置 X · 本地 Y · 动态 Z」；引导页出现「已找到 N 个角色（本地 X · 动态 Y）· 已优先展示本地 AI 娘」；菜单项提示加「· 动态」；缩略图优先 `dynamic.thumb`。

### D4 Live2D 离线烘焙（而非原生运行时）

- 构建期用本地源模型（`Andersen216/dsh-whale-girl-live2d`，美术 CC BY-NC-SA 4.0）在无头 Chrome + pixi-live2d-display 中渲染：`idle` 动作（4s/30fps 循环）+ 12 个 exp3 表情组合 → 480×560 透明 PNG ×48 帧 @12fps → 合成透明动态 WebP（无限循环）。
- 无缝循环处理：模型动作曲线首尾不闭合（接缝帧差 14–19），合成时定位最大跳变帧为接缝并将开头 8 帧从末帧向真实帧平滑过渡，循环首尾帧差降至 1.8–2.4（低于内部相邻帧最大差 3.4–5.1）。
- 运行时不加载 Cubism Core、不使用 WebGL；模型与烘焙素材只在本机，不进入仓库（详见调研报告）。

### D5 许可边界

- 仓库仅包含运行时代码/协议/测试/文档；三个动态包（`deepseek-live` CC BY-NC-SA 4.0、`claude-live` CC BY-NC-SA 4.0、`kimi-live` CC BY-NC 4.0）由本地脚本生成并安装到用户目录（0700/0600），署名与修改说明写入各自 manifest 与 `docs/character-sources.md`。
- 不采用无 LICENSE/禁止再分发/许可不明的动态素材（YJackie-Li/DeepSeek-chan、tim4431/ai_chan_live2d、yapengfan/GPT-Dragon-Live2D、stars-trails/dsh-pet-ai-girls、MC-freshman/qwen-chan-pet）；不新建 GPT/Qwen/MiniMax 动态包。

## 依据（实测）

- 渲染层：`pnpm --dir packages/renderer typecheck` 通过；Vitest **10 文件 76 项全绿**（新增 `dynamic.test.ts` 14 项：v2 校验、状态优先级、表情/眨眼/睡眠、弹簧数值、片段帧选择等）。
- Swift：`swift test --package-path apps/desktop` **91 项 / 18 套件全绿**（新增 3 项：v2 校验与非法 dynamic 拒绝、默认包优先本地动态→本地→内置、缩略图优先 dynamic.thumb）。
- 应用内自检（真实角色目录，display 45）：`settings-selftest` 除预期 LLM 无效 Key 负向用例（`ok:false reason:invalid_key`）外全部 `ok:true`（含 character/local-character/redesign）；`onboarding / menu / schedule / wallpaper` 全 `ok:true`。
- 默认选择实测：沿用用户当前 config（`characterPack: aijiang-original-default`，无显式标记）启动 → `character-auto-selected packId=deepseek-live priority=100 reason=local-preferred`，启动后 config.json 未被改写；扫描 `accepted=14 rejected=0`。
- 待机性能（虚拟显示器 3200×2000@1x、CSS 后端、极光星夜、`--ignore-battery --idle-sec 100000 --no-onboarding --no-tray --no-bubble`，预热 5s）：
  - `deepseek-live`（动态 WebP）：30s **7.35%** / 60s **7.30%**，RSS 均值 136.1 / 133.3 MB，fps 30.4 / 30.5。
  - 同日对照 `deepseek-stand`（v1 静态）：30s 5.58% / 60s 3.87%。动态增量约 +1.8pp（30s）/ +3.4pp（60s），仍满足 ≤8% / ≤300 MB 预算。

## 后果

- 首次启动即展示本地动态 AI 娘（本机为 DeepSeek 鲸鱼娘 Live2D 烘焙）；用户可在设置/引导/菜单随时切回其它角色（含内置占位），选择会被尊重。
- 新增/修改动态包只需按 v2 协议放目录；v1 包继续有效。
- 仓库保持 MIT 且不含第三方素材；不引入 Cubism Core/WebGL 依赖与额外进程。
- 后续可扩展：GPT/Qwen/MiniMax 若出现清晰授权素材按同一协议新增动态包；可继续压缩 WebP 体积（当前 deepseek-live 约 15MB，12 片段各约 1.2–1.5MB）；可在设置页增加片段/优先级编辑能力（当前只读展示）。

## 备选方案（未采用）

- **直接内置 Live2D 原生运行时**：Cubism Core 专有许可不能进 MIT 仓库；WKWebView WebGL 待机 CPU 偏高。
- **VRM/GLB 3D 角色**：源仓库无动画资产，需要 three.js/WebGL 运行时，成本与功耗高。
- **VP9 alpha WebM 作为片段**：WKWebView 可播但会被计入 WebView 视频负载，且与 ADR-0004「原生 AVPlayerLayer 播放 HEVC alpha」选择冲突；许可清晰度也不足。
- **把第三方角色素材打包进仓库/Release**：违反许可与仓库边界。
