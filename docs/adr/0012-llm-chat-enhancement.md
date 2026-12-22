# ADR-0012：可选 LLM 对话增强（OpenAI 兼容端点、Keychain 存 Key、宿主代发请求与本地回退）

- 状态：**Accepted**（2026-12-23，基于 v0.2 迭代 10 实测）
- 相关：[ADR-0004](0004-bubble-affection-video.md)、[ADR-0008](0008-settings-swiftui-night-glass.md)、[ADR-0009](0009-wallpaper-visual-night-glass.md)、[ADR-0010](0010-schedule-activities.md)、[v0.2 迭代 10 报告](../research/v0.2-iter10-llm-chat.md)、[PLAN](../PLAN.md)、[README](../../README.md)

## 背景

- PLAN M7「LLM 对话增强」与 S4「API Key 只存 macOS Keychain」尚未落地；当前气泡台词全部来自本地台词包（角色包内置或用户覆盖），「偶尔说话 / 点击互动」只会念固定句子，缺少“像活人、会接情境”的对话感。
- 约束（延续既有产品原则与安全验收项）：
  - **默认关闭、默认不联网**：不开启时不得构造网络会话、不得读取钥匙串、不得新增常驻进程/定时器；应用整体仍保持「默认无遥测、无网络请求」。
  - **隐私白名单**：只为「偶尔说话 / 点击」生成一句短台词；只发送角色人设 prompt、当前时间（时:分 + 时段）、状态与当前活动、好感度等级、触发方式、最近话题分类标签、模型名与生成参数（温度、max_tokens、stream=false）；**不发送** Agent 工作状态/内容、文件与路径、项目名、聊天记录、系统信息。
  - **Key 只进 Keychain**：API Key 只保存到 macOS Keychain（service 以 `org.aijiang.` 为前缀，account `openai-compatible-api-key`），不写 config.json、ui-state.json、日志、诊断；请求头只在 `Authorization: Bearer …` 中出现。
  - **渲染层不联网**：渲染层 CSP 为 `connect-src 'none'`，不能发起网络请求；所有联网必须由宿主代发，再经既有白名单桥接回送台词。
  - **永不阻断陪伴**：请求失败（401/403、404、429、5xx、网络、超时、解析失败、限流、单飞忙、冷却、退避、功能关闭）一律静默回退本地台词，用户不应看到错误弹窗或空白气泡。
  - **保持设置窗口既有形态**：仍为 6 页、920×620 / 最小 820×560、level 0、Night Glass；不改窗口层级、壁纸背景与原壁纸保障。

## 决策

### 1. 触发范围与宿主/渲染层桥接

- 只有 `occasional`（偶尔说话）与 `click`（点击互动）两类触发走 LLM；`levelup` / `agent` / `schedule` / `simulate` 保持本地台词（它们承担状态表达与确定性，不宜被远程内容替换）。
- 触发时渲染层先用既有 `BubbleScheduler` / 本地台词包选好一条本地台词作为兜底（暂存在 `LLMRouter`），再向宿主发白名单消息 `llm-request`（仅 `requestId` / `trigger` / `category`，不携带台词/用户输入）；宿主校验 `requestId` 仅 `[A-Za-z0-9-]{1,40}`、`trigger`/`category` 截断 24 字符，非法记 `message-blocked reason=llm-request-fields`。
- 宿主发起请求并经既有 `m0Host.event` 回送 `llm-reply`（`requestId` + 清洗后的文本）或 `llm-fallback`（`requestId` + 原因码）；渲染层收到 reply 才显示 AI 气泡（带 `llm` 变体主题描边/光晕、按文本长度延长显示时长 1.8–9s），收到 fallback 或 7s 渲染层兜底超时或功能关闭时显示先前选好的本地台词。未知 `requestId` 一律忽略。

### 2. 端点校验与请求构造

- `LLMEndpoint.normalizeBaseURL`：只允许 `https://`，或显式本机回环 `http://localhost` / `http://127.0.0.1` / `http://[::1]`（本地模型/测试）；拒绝 userinfo、控制字符、超长、非法端口；去尾斜杠；非 `/chat/completions` 结尾自动补 `/chat/completions`（保留 query）。配置里保留用户原始输入，请求时再规范化；无效 URL 在设置页内联报错并拒绝保存。
- 请求体固定五项：`model`、`messages`（system = 人设 prompt + 本地整理的情境块；user = 一句短台词生成指令）、`max_tokens`（聊天 80 / 测试连接 24）、`temperature`（0–2，默认 0.8；测试连接 0.0）、`stream=false`。`messages[system]` 的情境块只由宿主 `LLMContextSanitizer` 生成：时间取时:分 + 时段中文标签；状态取宿主 reason 的固定中文标签；活动取 `ActivityCatalog.title`；好感度等级取当前等级；最近话题只取白名单分类映射的固定中文标签（不保存/不发送台词正文）。
- `LLMClient` 使用 `URLSession` 每次请求独立 ephemeral session（无缓存、无 Cookie、不写磁盘），`timeoutIntervalForRequest/Resource = timeout`，另有 `timeout + 0.25s` 的安全超时任务与响应大小上限 256 KB；`completed` + session 标识防止重复回调。
- 超时：聊天请求 5s、设置页测试连接 8s；渲染层兜底定时器 7s（略大于宿主聊天超时，确保先收到宿主回退事件）。

### 3. Keychain 与配置 schema v5

- `LLMKeychain` 直接使用 Security framework（`SecItemAdd/SecItemCopyMatching/SecItemUpdate/SecItemDelete`），默认 service `org.aijiang.wallpaper.llm`、account `openai-compatible-api-key`；`--llm-keychain-service` 仅用于测试隔离，非 `org.aijiang.` 前缀回退默认 service。Key 长度上限 4096，保存/清除在设置页进行；保存成功后清空输入框并提示「API Key 已保存到 macOS 钥匙串」。`LLMConfigNormalizer` 不读取 Keychain，默认关闭启动时也不读取 Keychain（`llm-ready` 的 `keyInKeychain` 在关闭时固定为 false）。
- `config.json` schema 升到 **v5**，新增嵌套字段 `llm`：`enabled`（默认 false）、`baseURL`、`model`（≤128）、`persona`（≤1000，空则用默认人设「你是住在用户桌面上的 AI 少女『小酱』…」，51 字）、`temperature`（0–2，默认 0.8）、`maxCallsPerHour`（1–120，默认 20）；normalize 负责清洗/裁剪非法值；v4 配置自动迁移写回。**config 中不存在任何 Key 字段**（单测与设置自检断言无 `apiKey` / `Authorization` 字段与明文 Key）。
- 是否对渲染层开启（`llmEnabled`）由 `LLMConfigNormalizer.isActive` 决定：显式开启 + 规范化端点合法 + 模型非空；任一不满足即保持本地台词零延迟。

### 4. 限流、单飞、退避与失败回退

- `LLMRateLimiter` 检查顺序：`disabled → invalidConfig → busy（单飞） → backoff → hourlyLimit → cooldown`，对应原因码与伤害最小化策略；`handleRequest` 对非 `occasional/click` 返回 `unsupported_trigger` 且不消耗限流额度。
- 单飞：同一时刻只允许一个在途请求；忙时后续触发立即回退 `busy`。每小时滑窗上限（默认 20，可配 1–120）限制费用与接口压力；气泡冷却复用 `userConfig.bubble?.cooldownSec`（默认 6s），冷却期内回退 `cooldown`。
- 任一失败设置 30s 失败退避（`backoff`），期间不再向端点发请求，直接回退本地台词。成功/失败均记录 `llm-request` / `llm-reply` / `llm-fallback` 事件。
- 错误映射：HTTP 401/403 → `invalid_key`、404 → `not_found`、429 或响应错误码 `insufficient_quota/rate_limit` → `rate_limited`、5xx → `server_error`、其他非 2xx → `http_error`；`URLError.timedOut` → `timeout`；其他连接类错误 → `network`；JSON 无法解析/choices 空/内容空 → `invalid_response`；`shutdown` 取消并抑制回调（`cancelled`）。
- 响应解析：支持 `choices[0].message.content` 字符串或分片数组、`choices[0].text`；清洗控制字符、折叠空白、限制 160 字符，空回复按失败处理；回复不写日志（只记 `chars` 与 `latencyMs`）。

### 5. 设置窗口「AI 对话（实验）」卡片

- 放在「陪伴」页 `dialogueCard` 与 `affectionCard` 之间，保持 6 页、920×620 / 最小 820×560、level 0 与 Night Glass 风格不变。
- 卡片内容：标题 + 状态徽标（关闭时「默认关闭 · 不联网」，开启后「已开启 · 仅请求你的端点」）+ 开关；隐私说明框（Key 只存钥匙串、不写配置/日志；默认不会连接 MiniMax 或任何第三方；逐条列出会发送字段与不会发送内容）；Base URL / 模型 / API Key 字段（SecureField ↔ TextField 眼睛切换、保存到钥匙串、清除、钥匙串状态点）；人设 TextEditor（计数/上限 1000）；每小时频率 Stepper（1–120）与温度 Slider（0–2）；保存设置 / 测试连接按钮；内联错误与测试结果视图（成功展示回复与耗时，失败显示中文原因，如「API Key 无效或无权限（401）…」）。
- 保存/开关/清除即时写 `ConfigStore`（原子写 0700/0600）并 toast 反馈；校验失败的编辑保留并内联提示。测试连接使用显式用户动作，不受聊天限流计数影响；输入框为空时回退使用钥匙串已保存的 Key。
- 设置自检新增 `settings-selftest-llm`：在隔离 service（`org.aijiang.wallpaper.llm.selftest-<pid>`）内验证默认关闭、非法 http 拒绝、保存 + schema v5、Keychain 保存/读回/清空、config/ui-state 无 Key、mock 测试连接成功（Authorization Bearer 使用钥匙串 Key、URL 为 `/v1/chat/completions`、请求体含模型）与 401 失败文案「API Key 无效」；结束后清除临时条目并恢复原配置。原有 6 页/尺寸/level 0 断言不变。

### 6. 日志与诊断脱敏

- `config-updated` 与宿主启动元数据新增 `llm` 摘要（enabled/active/endpointHost/endpointPath/model/maxCallsPerHour/temperature/personaChars/keyInKeychain/keychainService），不含 URL query、Key 或人设正文。
- 请求相关日志只含：`trigger`、`topic`（中文标签）、`model`、`endpointHost`、`endpointPath`、`bodyBytes`、`keyPresent`、`fields` 白名单清单、`latencyMs`、`chars`、`reason`（原因码）；**不含** Key、回复正文、人设正文、请求头或原始报文。

## 依据（实测）

- **构建与单测**：`bash scripts/build-app.sh` 成功；`swift test --package-path apps/desktop` **85 项 / 17 套件全绿**（新增 `LLMChatTests.swift` 13 项 / 4 套件：`LLMConfigTests` 3、`LLMPromptTests` 2、`LLMRateLimiterTests` 2、`LLMOrchestratorTests` 6）；`pnpm --dir packages/renderer typecheck` 通过，`pnpm --dir packages/renderer test` **62 项 / 9 文件全绿**（新增 `tests/llm.test.ts` 9 项）；既有 schema 断言由 v4 更新为 v5（ConnectorTests / ScheduleTests / WallpaperThemeTests / UIStateAndSettingsTests）。
- **设置窗口自检**（`--settings-selftest --duration 8`，exit 0，`build/iter10/ss-settings.jsonl`）：`settings-selftest-window`（6 页、920×620、最小 820×560、level 0）`ok:true`；新增 `settings-selftest-llm` `ok:true`（`defaultOff/badURLRejected/saved/configV5/keySaved/keyNotInConfig/configNoKeyField/mockTestOK/mockReqOK/mockAuth/mockTestInvalidKey/keyCleared/restored` 全 true）；其余既有自检全部 `ok:true`、`settings-selftest-done` 正常。
- **端到端 mock 实测**（本机 `127.0.0.1` mock OpenAI 兼容服务，`build/iter10/mock_openai.py`；虚拟显示器 displayID 41，3200×2000@1x，CSS 后端，`--simclick` 应用内点击，不移动系统光标/不注入 OS 键鼠事件）：
  - **默认关闭**：`llm-ready enabled:false active:false keyInKeychain:false`，无 `llm-request`，mock 请求数 0 增量；`--simclick 2.5` 与 occasional 只显示本地台词（`bubble-shown category=click/night`）；运行中 `lsof -a -p <pid> -i` 无任何 IP socket；未生成 config.json；渲染层无 `llm-enabled` 日志。
  - **点击触发成功**：配置 v5 `llm.enabled=true baseURL=http://127.0.0.1:<port>/v1 model=mock-model`（无 Key 本地模型模式，`auth_present:false`）→ `llm-request trigger=click` → mock 收到 `POST /v1/chat/completions`，`body_keys=[max_tokens, messages, model, stream, temperature]`、`messages_roles=[system,user]`、`max_tokens=80`、`temperature=0.8`、`stream=false` → `llm-reply latencyMs=9 chars=19` → `bubble-shown category=llm trigger=llm lineIndex=-1`，渲染层日志 `llm-reply shown chars=19`；截图显示「（mock 回复）今天也要元气满满哦。」。
  - **偶尔说话成功**：`--bubble-min 4 --bubble-max 4` → `llm-request trigger=occasional` → `llm-reply latencyMs=11 chars=19` → AI 气泡；4s 后下一次 occasional 因气泡冷却回退 `llm-fallback reason=cooldown` + 本地台词气泡。
  - **失败回退**：`slow-model`（mock 睡 10s）→ 宿主 5011ms 超时 `reason=timeout`，渲染层 `llm-fallback reason=timeout` 并显示本地点击台词（截图）；401 模型 → 9ms `reason=invalid_key`，第二次点击在 30s 退避期内直接 `reason=backoff` 且 mock 请求数只 +1；429 模型 → 6ms `reason=rate_limited`；500 模型 → 7ms `reason=server_error`；关闭的端口 59999 → 6ms `reason=network`；每种失败都正常显示本地台词气泡，无弹窗/空白。
  - **发送内容核对**：mock 记录的 `system_text` 只含人设 + 当前时间（时:分 + 时段）、状态与活动、好感度等级 Lv.1、最近话题「日常闲聊」、触发原因「被用户轻轻戳了一下」；`user_text` 为固定指令；无 Agent 内容、路径、项目名、聊天记录。
- **Keychain 与脱敏**：设置自检验证应用内保存/读回/清空 Key 且 mock 传输收到 `Authorization: Bearer <keychain key>`；独立 ad-hoc 二进制探针验证“同一二进制自建条目跨进程读取免弹窗”；本机 macOS 27 下由 `security` CLI 创建（含 `-A`/`-T`）的条目被其他进程读取时会触发登录钥匙串密码弹窗，因此端到端网络用例采用无 Key 本地模型模式，真实 Key 的钥匙串读写由应用内自检覆盖。泄漏检索：测试 Key 字符串在 config/stats/mock 日志计数 0；selftest 的临时 Key 在 stats 中计数 0；config 无 `apiKey/api_key/Authorization/Bearer` 字段；测试条目已删除。
- **性能**：30s 待机（`build/perf/iter10/standby-30.json`，10 点）CPU 均值 **9.06%**（8.49–9.55）、RSS 均值 142.5 MB（峰 152.7）、fps 30.1；与迭代 8/9 同环境基线（8.95% / 8.36%）同量级，本轮默认关闭且无新增常驻进程/定时器；未自行放宽 ≤8% 预算（环境基线偏高说明延续迭代 8 报告）。
- **截图**（主仓 `build/review-shots-llm/`，不进 git）：`01-settings-llm-default.png`、`02-settings-llm-full.png`、`03-bubble-llm-click.png`、`04-bubble-llm-occasional.png`、`05-bubble-fallback.png`。

## 后果

- 正面：M7 落地且完全可选；默认运行时零联网、零 Keychain 读取、无新增常驻开销；设置页在一张 Night Glass 卡片内完成开关、隐私说明、端点/模型/Key/人设/频率/温度配置与测试连接；请求由宿主代发，渲染层保持 CSP `connect-src 'none'`；白名单字段与脱敏日志让“会把什么发给谁”对用户透明；任何失败都无感回退本地台词，不破坏陪伴体验；单飞、冷却、小时上限、30s 退避控制费用与故障面。
- 约束/代价：
  - 只覆盖「偶尔说话 / 点击」，不支持多轮上下文/聊天记录（有意为之：不发送聊天记录与 Agent 内容）；`levelup/agent/schedule/simulate` 仍为本地台词。
  - 无流式输出；单次回复最多 160 字符；超时 5s 对慢速推理模型可能偏紧（可通过自备更快模型/本地模型缓解，后续可按需放宽为可配置）。
  - 真实第三方端点（OpenAI 等）未在本轮实测（网络/账号原因）；已用本地 mock 覆盖成功/401/429/5xx/超时/网络/退避/冷却与响应解析，设置自检覆盖 Keychain + Authorization。
  - ad-hoc 构建（`scripts/build-app.sh` 未做 Developer ID 签名）每次重新编译二进制 cdhash 会变化，升级后首次访问已保存 Key 时 macOS 可能要求一次钥匙串授权；正式签名分发（v1.0）后基于稳定签名要求可避免。测试中由 CLI 创建的条目会触发系统弹窗，属 macOS Keychain ACL 行为，不是应用缺陷。
  - 设置窗口默认高度 920×620 下「陪伴」页需滚动才能看全 AI 对话卡片（与日程页/Agent 页一致）；完整布局用 `--settings-window-height 1500` 截图验证。
- 修订记录：2026-12-23 初版（依据迭代 10 实测、截图、单测与性能数据）。

## 备选（未采用）

- **渲染层直接 `fetch` 用户端点**：渲染层 CSP 为 `connect-src 'none'`，放开会突破安全边界并把 Key 暴露给 Web 内容；改为宿主 URLSession 代发 + 白名单桥接。
- **通过 CLI 参数、config.json 或环境变量传 Key**：违反 S4（Key 只存 Keychain、不落配置/日志）；Key 仅由设置页写入钥匙串，请求时临时读取。
- **对所有气泡触发都走 LLM（含 levelup/agent/schedule/模拟）**：状态表达需要确定性与及时性，且 Agent 内容属于隐私边界；只让 occasional/click 走 LLM。
- **把「最近话题」或上下文写成自由文本 / 发送聊天记录**：可能夹带用户内容与隐私；只发送白名单分类映射的固定中文标签。
- **失败时弹窗提示或显示错误占位气泡**：打断陪伴与壁纸沉浸感；改为静默回退本地台词，仅在设置页测试连接/内联错误与日志原因码中体现。
- **把 LLM 卡片单独做成第 7 个设置页**：改动既有 6 页结构与自检断言且信息密度低；放在「陪伴」页气泡与好感度卡之间更贴近使用场景。
- **不限制频率/允许并发请求**：会带来费用失控、429 与卡顿；加入单飞、气泡冷却、每小时上限与失败退避。
- **使用 `/models` 或探测接口做连接测试**：并非所有 OpenAI 兼容端点都实现；统一用最小 `/chat/completions`（`max_tokens=24`、`temperature=0`）验证真实对话链路。
