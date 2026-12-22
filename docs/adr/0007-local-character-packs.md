# ADR-0007：用户本地角色包目录、严格校验与自绘壁纸显示规则（v0.1 迭代 5）

- 状态：**Accepted**（2026-12-22，基于 v0.1 迭代 5 实测）
- 相关：[ADR-0006](0006-self-drawn-wallpaper-default.md)、[ADR-0003](0003-renderer-backend-and-render-path.md)、[ADR-0005](0005-agent-connector-settings.md)、[v0.1 迭代 5 报告](../research/v0.1-iter5-local-character-packs.md)、[PLAN](../PLAN.md) §3.2/§3.6、[角色包格式 v1](../character-pack-format.md)、[README](../../README.md)

## 背景

- 用户审核选定了六大模型的拟人化「AI 酱」形象（DeepSeek 女仆、Claude、GPT、Qwen、MiniMax 章鱼娘；Kimi 四个预选待确认），打包为 19 个角色包暂存版并通过渲染层 `validateCharacterPack` 校验。这些是同人/第三方素材，**不得进入公开仓库**，只能放在用户本机应用数据目录。
- PLAN §3.6 原本就规划了本地角色包目录 `~/Library/Application Support/Aijiang/characters/<pack-id>/`，但迭代 1–4 宿主只扫描 `resources/characters/`（stageDir），设置窗口与菜单栏看不到本地包。
- 真实角色包包含 2286×4096 大立绘、4096 宽设定板与 Q 版三视图，需要验证自绘壁纸层上的显示尺寸/锚点，并复测大图角色包的待机 CPU ≤ 8%、内存 ≤ 300 MB。

## 决策

### 1. 用户本地角色包目录

- 路径：`~/Library/Application Support/Aijiang/characters/<pack-id>/`（根目录/包目录 0700，`character.json` 与素材文件 0600）。
- 宿主启动时扫描该目录（不存在则以 0700 创建）；测试/高级用途可用 `--characters-dir <path>` 或环境变量 `AIJIANG_CHARACTERS_DIR` 覆盖，缓存目录可用 `--characters-cache-dir` / `AIJIANG_CHARACTERS_CACHE_DIR` 覆盖。
- 拒绝符号链接根目录、符号链接包目录、符号链接 `character.json`/素材文件；非法目录名、缺失/损坏清单、字段或素材校验失败的包记录 `character-pack-rejected`（含 dir / reason）后跳过，**不影响应用启动与其他角色**。
- 通过校验的本地包权限收紧为目录 0700、清单与引用文件 0600。
- 仓库内 `resources/characters/` 仍只保留原创占位包与原创透明视频演示包；`.gitignore` 已排除其他 `resources/characters/*` 与 `*.aijiang-pack/`。仓库**不分发任何第三方/同人素材**。

### 2. 与渲染层一致的严格校验（宿主机新增 `CharacterPackValidator`）

字段范围与 `packages/renderer/src/character/pack.ts` 的 `validateCharacterPack` 对齐（format/formatVersion、id 规则、canvas 64–4096、anchor 0–1、layers 1–64 且 id 唯一、src/variants 互斥、motion/offset、motions 各字段范围、可选 video/dialogue 及位置范围），本地包额外要求：

- 目录名必须等于清单 `id`；
- 所有素材路径为包内相对路径：拒绝绝对路径、`..`/`. `段、反斜杠、`://`、`data:`、控制字符与超长段；
- 逐段 `lstat` 拒绝符号链接，最终必须是普通文件；
- 每张层图：扩展名 `.png`/`.webp`，文件 1 B–64 MB，ImageIO 识别出的真实 UTI 必须 conform 到 PNG/WebP（不信任扩展名），像素宽高 ≤ 8192、总像素 ≤ 64 MP，**宽高比与 canvas 误差 ≤ 3%**；
- 可选视频：`.mp4`/`.mov` 普通文件 ≤ 256 MB；可选台词：`.json` 对象 ≤ 256 KB；
- 渲染层仍会在 WebView 内用 `validateCharacterPack` 再校验一次（纵深防御）。

### 3. 与内置包合并的优先级

- 角色列表 = 内置包（按 id 排序）在前 + 本地包（按 id 排序）在后；设置下拉与菜单栏「角色」子菜单都列出全部角色（两者之间加分隔线）。
- **同名冲突：用户本地包覆盖内置包**（记 `character-pack-override`）。
- **例外：内置默认角色 id `aijiang-original-default` 保留给原创占位包**，本地包使用该 id 会被拒绝（`reserved-builtin-id`），确保默认角色始终是原创占位包、不会被同人图顶替。
- `config.json` 继续使用 schema v3 的 `characterPack` 字段保存所选角色 id（可为本地包 id），无新增字段；重启时若该本地包已被删除，沿用既有逻辑记录 warning 并回退 `aijiang-original-default`。
- 菜单栏/设置选中本地角色后走既有 `updateUserConfig` 流程：写 config.json 并重建舞台窗口。

### 4. 本地资源读取与预缩放缓存

- 本地包资源经自定义只读 scheme 暴露为 `aijiang://stage/local-characters/<pack-id>/<rel>`（`packBase = "../local-characters/<pack-id>/"`）；`StageSchemeHandler` 只允许 PNG/WebP/JSON，解析路径时与扫描器共用同一套非法路径/符号链接拒绝逻辑，并限制在本地角色根目录或缓存根目录内。
- **大图预缩放缓存**（`CharacterPackCache`）：选中/启动本地包时，把长边 > `maxEdge`（默认 1600px，可用 `--pack-cache-edge` 覆盖 256–4096）的层图用 ImageIO 缩略图 API 等比缩为 PNG，写入 `~/Library/Application Support/Aijiang/cache/characters/<pack-id>/<rel>`（目录 0700、文件 0600），不改动用户原包。指纹 = 逻辑版本 + 清单规范 JSON + 各源文件大小/mtime + maxEdge；命中直接复用，源文件变化自动重建。
- Scheme 读取时**缓存优先、原文件兜底**（≤1600px 的图不复制，直接读原文件）。命中掩码构建（≤320px 缩略）与设置窗口预览（≤512px 缩略）同样改为低分辨率解码，避免把 4096 级原图整张解码进宿主内存。
- 实测（claude-stand，2286×4096 / 源图 10.6 MB）：首次预缩放 164 ms、缓存 1.9 MB；二次启动命中缓存。缓存后待机 60 s CPU 均值 **7.5%**、RSS 均值 **114.9 MB**（峰 154.2 MB）；不缓存（`--pack-cache-edge 4096`）对照 30 s 为 6.8% / 120.8 MB——本机 RSS 口径下两者都在预算内，预缩放定位为降低大图解码内存与加载字节的稳健性措施，而非达标前提。

### 5. 自绘壁纸显示规则（适用于所有角色包）

- 角色显示框宽高比取自 `canvas.width / canvas.height`；同时受两个上限约束：
  - 高度上限 = 视口高度 × 66%；
  - 宽度上限 = 视口宽度 × 40%；
  - 先按高度上限算宽度，若超过宽度上限则改按宽度上限反算高度。
- 效果（3200×2000 虚拟屏）：竖版大立绘（2286×4096 / 1152×2048）→ 1320px 高（66%）、737–743px 宽；4096 宽设定板 → 1280px 宽（40%）、690–930px 高；Q 版三视图（1536×1024）→ 1280×853；横版三视图（2048×1152）→ 1280×720。大图不会撑爆屏幕，也不会因为固定高度把宽图推成巨幅。
- 位置：默认锚点落在屏幕横向 78%、地面线 `y = H − min(150, 7.5%H)`，再按包内 `anchor` 换算左上角，并夹在左右 `[0, W−w]`、上下 `[min(48, 3%H), H−h−min(48, 3%H)]` 内。`anchor` 语义（脚底/中心锚点）与角色包格式不变；`layout=left/center` 继续保留。
- 设置窗口实时预览按当前角色包 canvas 真实宽高比绘制（修复原固定 600×760 导致设定板/横图被拉伸的问题）。
- 显示规则在 `packages/renderer/src/layout.ts` 实现，单测覆盖竖版立绘、4096 宽设定板、Q 版横图与小视口。

### 6. 设置/菜单自检与单测

- 设置窗口角色下拉与菜单栏「角色」子菜单均可选择本地角色并写入 config.json；`--settings-selftest` 新增 `settings-selftest-local-character`：下拉选中首个本地包 → 校验 activePack/config/持久化/舞台 packID → 通过菜单项 action 分发切回原角色 → 校验恢复；不注入任何 OS 键鼠事件。
- 新增 Swift 单测 `LocalCharacterPacksTests`（8 项）覆盖：有效本地包扫描与权限收紧、坏包跳过（符号链接/路径穿越/错误扩展名/伪 PNG/宽高比不符/锚点越界/id 与目录名不符/层图与清单符号链接/非法目录名）、符号链接根目录、资源解析拒绝符号链接与穿越、合并优先级与默认 id 保护、大图缓存缩放/复用/原图不变/小图不缓存、字段校验、本地 pack id 配置持久化。

## 后果

- **正面**：用户选定并放到本机的同人/第三方角色包可以像内置角色一样在设置和菜单选择、持久化并渲染到自绘壁纸；仓库保持无第三方素材；默认角色与未配置状态仍是原创占位包；大图显示尺寸/位置可控、内存与 CPU 合规。
- **代价与限制**：本地包目录名必须与 `character.json` 的 `id` 一致；依赖大图缓存会占用少量应用数据磁盘（每个大图包约 1–2 MB）；本轮未对本地包流程实测透明视频层（现有本地包均为分层 PNG）；Kimi 四个预选包未安装，用户确认后按同一目录放入即可被自动识别；截图仅作本地验收证据，版权归原作者/官方所有，仓库不分发原素材与角色包。
