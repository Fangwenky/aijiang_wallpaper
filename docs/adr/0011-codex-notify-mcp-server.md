# ADR-0011：Codex notify 适配器与 stdio MCP Server（v0.2 迭代 9）

- 状态：**Accepted**（2026-12-23，基于 v0.2 迭代 9 实测）
- 相关：[ADR-0005](0005-agent-connector-settings.md)、[ADR-0008](0008-settings-swiftui-night-glass.md)、[ADR-0009](0009-wallpaper-visual-night-glass.md)、[v0.2 迭代 9 报告](../research/v0.2-iter9-codex-mcp.md)、[PLAN](../PLAN.md)、[README](../../README.md)

## 背景

- v0.1 迭代 3（[ADR-0005](0005-agent-connector-settings.md)）落地了 Agent 连接器底座：`aijiang-agent` CLI、AF_UNIX Socket（`~/.aijiang/run/aijiang.sock`，目录 0700 / socket 0600，同 uid 校验，无 TCP/UDP）、通用状态文件兜底监听（`~/.aijiang/agents/*.json` 原子写 0600、TTL 清理、去重、拒绝符号链接）、Claude Code hooks 生成/预览/确认写入，以及状态 → 角色动作/气泡/好感度映射与多会话聚合。`aijiang-agent mcp` 当时仅预留，Codex 明确列为「留待 v0.2」。
- PLAN `4.1 已写下两条接入路径：Codex CLI 的 `notify` 配置与 stdio MCP Server（`aijiang_report_status` / `aijiang_notify_done`）。v0.2 迭代 9 的目标是补齐这两条路径，并把通用状态文件协议写清楚，让任何语言/任何 Agent 都能接入：
  - **Codex notify 适配器**：`aijiang-agent emit --source codex --event agent-turn-complete '<payload JSON>'` 与配置生成器 `aijiang-agent hooks codex`（默认预览 diff，`--confirm` 才备份并写入，`--replace` 处理已有 notify 冲突，`--format hooks` 生成可选 `~/.codex/hooks.json`）；
  - **stdio MCP Server**：`aijiang-agent mcp`，JSON-RPC 2.0 逐行协议，initialize / notifications/initialized / ping / tools/list / tools/call，复用 ConnectorCore 协议与 `AgentEventDispatcher`；
  - **通用状态文件整理**：`docs/agent-connector.md` 重写为 v0.2，含 schema、bash 一行与 Python 示例，并确认宿主监听对 `codex` 来源可用；
  - **设置窗口 Agent 联动页**：更新为 Claude Code / Codex CLI 两张 3 步接入卡 + 通用 MCP / CLI / 状态文件卡，保持 Night Glass 风格与自检。
- 硬约束沿用不变：不自动修改用户 `~/.claude`、`~/.codex` 配置（写入必须 `--confirm` 且先备份 `.bak-<ts>` 0600）；不读取 `prompt`、模型输出、命令参数或文件内容（Codex 载荷中的 `input-messages` / `last-assistant-message` 不读、不存、不记日志）；`summary` 默认丢弃；不新增常驻进程/定时器；不监听 TCP/UDP；原壁纸保障与 S1–S9 不变。

## 决策

### 1. Codex notify 调用约定与白名单解析

- 按 Codex 公开资料与社区实测核对：`notify` 是 `~/.codex/config.toml` 的**顶层 argv 数组**（项目级配置忽略它），Codex 在调用时**在末尾追加一个 JSON 参数**（不是 stdin）。当前官方唯一事件是 `agent-turn-complete`，载荷字段包括 `type` / `thread-id` / `turn-id` / `cwd` / `client` / `input-messages` / `last-assistant-message`。
- `CodexAdapter.swift` 的 `CodexNotifyPayload` 只解析白名单字段：`type`、`thread-id`（兼容 `thread_id`）、`turn-id`、`cwd`、`client`；**显式忽略** `input-messages`、`last-assistant-message` 及其他未知字段，不序列化、不落盘、不打印。
- `CodexNotifyMapper` 映射：`agent-turn-complete` / `turn-complete` / `task-complete` → `done`；`approval-requested` / `permission-requested` → `waiting_approval`；`turn-start` 等 → `thinking`；`session-end` / `turn-aborted` / `interrupted` → `idle`；`error` / `turn-error` → `error`。未识别类型默认 `thinking`（保守，不误判完成）。项目名取 `cwd` 的 basename，`session-id` 由 `thread-id`（或 `turn-id` / 默认）派生，仅保留安全字符。
- `emit --source codex --event <event>` 兼容两种输入：argv 末尾的位置参数 JSON 或 `--payload <json>`；也可从 stdin 读 JSON（当 Codex hooks 以 stdin 形式调用时）。hook 模式沿用既有约定：失败仍 exit 0 且不写 stdout，避免破坏 Codex 的 hook 协议；`--verbose` 才输出诊断到 stderr。

### 2. Codex 配置生成器：预览优先、显式确认、冲突保护

- `aijiang-agent hooks codex` 默认只打印可复制的 TOML `notify` 片段；`--target <config.toml>` 只打印 unified diff（插入位置在顶层、位于第一个表头之前），**不写任何文件**。
- `--confirm` 才落盘：先备份原文件为 `<target>.bak-<unix秒>`（0600，`O_EXCL` 语义），再原子写入（临时文件 + rename，0600）；目录目标、不可读目标、非法 TOML 顶层结构直接拒绝。
- **冲突保护**：若目标已有不同的顶层 `notify`，默认 `--confirm` 以非零退出并保持原文件不动（diff 中提示差异）；只有显式追加 `--replace` 才会替换并仍先备份。已有完全相同的 `notify` 时幂等输出「无需修改」。
- `--format hooks`（可选）：生成 `~/.codex/hooks.json` 风格的 hooks 配置（`CodexHookMapper.codexEvents` 事件子集：`UserPromptSubmit` 思考、`PreToolUse` 执行工具（matcher `*`）、`PostToolUse` 思考、`PermissionRequest` 等待确认、`Stop` 完成、`SessionEnd` 空闲，timeout 5s / SessionEnd 3s；Codex hooks 无 Notification 事件，且需用户在 Codex `/hooks` 中信任）。同样默认预览、`--confirm` 备份写入、尊重已有同名 hooks。
- 不自动探测或修改用户 `~/.codex` 下的任何文件；设置窗口的复制命令由用户在终端自行粘贴执行。

### 3. stdio MCP Server：逐行 JSON-RPC 2.0，复用共享事件分发

- `aijiang-agent mcp`（`MCPServer.swift` + `AgentCLI.runMCP`）从 stdin 逐行读取 JSON-RPC 消息、逐行写出响应；**stdout 只输出 JSON-RPC**，诊断只走 stderr（`--verbose` 时）。
- 方法支持：
  - `initialize`：协商协议版本（优先 `2025-06-18`，兼容 `2025-03-26` / `2024-11-05`），返回 `serverInfo { name: "aijiang-agent", version: "0.2.0" }`、`capabilities.tools`；
  - `notifications/initialized` 及所有无 `id` 通知：不回复、无副作用；
  - `ping` → `{}`；
  - `tools/list` → 两个工具定义（JSON Schema，`additionalProperties: false`）：`aijiang_report_status(state, tool_name?, project?, summary?)`（`state` 必填枚举六态）、`aijiang_notify_done(summary?, project?)`；
  - `tools/call` → 执行并把结果包成 MCP `content: [{type:"text", text}] + isError`；业务失败（如 state 非法、summary 类型错）以 `isError: true` 返回而不是协议错误，让模型能读懂并重试。
- 协议错误码：解析失败 `-32700`、无效请求 `-32600`、未知方法 `-32601`、未知工具/参数错误 `-32602`；错误响应带原 `id`（有则回显，无则 `null`）。
- 参数清洗：`tool_name` ≤64 字符、`project` 只取 basename、`summary` ≤200 字符且默认被宿主丢弃（与既有连接器隐私策略一致）。
- **共享事件分发**：emit 与 MCP 共用 `ConnectorCore.AgentEventDispatcher.send(event:home:socketPath:noFallback:)`：先尝试 AF_UNIX Socket（同 uid JSON 行协议，超时/拒绝时快速失败），失败且允许兜底时原子写 `~/.aijiang/agents/<source>-<session>.json`（0600、目录 0700），返回 `AgentSendOutcome`（socket/file）或 `AgentSendError`。默认 `--source mcp`、`--session-id mcp-<pid>`，可用 `--source` / `--session-id` / `--project` / `--home` / `--socket` 覆盖。
- MCP 进程为按需短生命周期子进程（客户端拉起、随客户端关闭），不常驻、不监听端口、不写额外状态。

### 4. 通用状态文件与监听确认

- `~/.aijiang/agents/*.json` 协议已由 `ConnectorHost` 既有监听器复用（0600、目录 0700、拒绝符号链接、原子写、TTL 清理、去重）。本次在 `docs/agent-connector.md` 明确字段 schema（`source` / `session_id` / `state` / `tool_name` / `project` / `summary?` / `ts` / `ttl_sec`，状态枚举与 CLI 一致），给出 bash 一行写入示例与 Python 示例（含临时文件 + `os.replace` 原子写、0600 权限）。
- 实测确认 `codex` 来源经状态文件与 Socket 两条路径都被宿主接收（`agent-file-received source=codex` / `agent-event-received source=codex`），HUD 来源标签显示 `Codex`；非法 JSON 被拒（`agent-file-rejected invalid-json`）不影响其他会话。

### 5. 设置窗口 Agent 联动页（Night Glass，6 页中的第 4 页）

- `SettingsPages.swift` 的 Agent 页改为 `connectCards`：保留顶部人话状态卡与 5 状态图例，下面两张 3 步接入卡（`integrationCard`）：
  - **Claude Code**（badge `Hooks`）：1) 复制/执行 config 预览命令；2) `--confirm` 写入；3) 重启 Claude Code 验证；
  - **Codex CLI**（badge `notify`）：1) 预览 `~/.codex/config.toml` 的 `notify` diff；2) `--confirm` 备份写入（或 `--format hooks` 可选）；3) 重启 Codex 验证完成提示；
  - **通用卡**（`genericCard`）：MCP / CLI / 状态文件三个 `capabilityChip`、MCP 配置 JSON 片段与「复制 MCP 配置」按钮、CLI 一行示例；
  - 下方保留 summary 开关与连接器详情折叠，布局沿用 `GlassCard` / token / 强调色联动，不新增页面、不改窗口尺寸与 level 0。
- `SettingsViewModel.swift` 新增 `codexCommandPreview` / `mcpCommandPreview` / `cliCommandPreview` 与 `copyCodexCommand()`（3 步指引 + notify 片段 + 可选 hooks.json）、`copyMCPConfig()`（JSON 转义），以及 `codexCopiedFlash` / `mcpCopiedFlash` 反馈；原有 `copyClaudeCommand()` 文案保持不变（旧自检 `settings-selftest-copy` 继续通过）。
- 设置自检新增 `settings-selftest-copy-codex`（`hasGuide/hasNotify/hasHooks/length 3293`）与 `settings-selftest-copy-mcp`（`hasServers/hasTools/length 759`），旧 6 页/尺寸/level 0 断言不变。

## 依据（实测）

- **构建与单测**：`bash scripts/build-app.sh` 成功（`dist/Aijiang.app` 含 `aijiang-agent 0.2.0`）；`swift test --package-path apps/desktop` **72 项 / 13 套件全绿**（原 66/11 + 新增 `ConnectorV02Tests.swift` 6 项 / 2 套件：`CodexAdapterTests` 4、`MCPServerTests` 2）。
- **Codex 配置生成器**（临时目录 `/tmp/aijiang-iter9-codex`）：无参输出片段；`--target` 预览 diff（`notify = [".../aijiang-agent", "emit", "--source", "codex", "--event", "agent-turn-complete"]` 插入顶层第一行、文件未变）；`--confirm` 写入并备份 `config.toml.bak-1797966294`（0600）；再跑幂等「无需修改」；冲突场景 `--confirm` exit 1 不改文件、`--replace` 成功替换并保留备份；`--format hooks` 生成 6 事件 hooks.json diff。
- **MCP 握手与外设驱动**（`build/iter9/mcp_drive.py`，通过 `dist/Aijiang.app/Contents/MacOS/aijiang-agent mcp` 子进程驱动）：`initialize` 返回 `protocolVersion 2025-06-18`、`serverInfo.aijiang-agent 0.2.0`、`tools` 为 `aijiang_report_status` / `aijiang_notify_done`、`required ["state"]`；非法 state 以 `isError:true` 返回；未知工具 `-32602`；stdout 仅 JSON-RPC 且末尾无残留、stderr 空、exit 0；`status` → `running_tool / Bash` 结果「已上报到 AI 酱壁纸：执行工具（来源 mcp，工具 Bash，项目 aijiang_wallpaper） · 本机通道」；`done` 成功。
- **端到端实测**（虚拟显示器 displayID 40，3200×2000@1x，默认自绘壁纸层，CSS 后端，不移动鼠标/不注入 OS 键鼠事件）：
  - MCP `aijiang_report_status(running_tool, Bash)` → HUD「正在执行 Bash · mcp」，日志 `hud shown state=running_tool stay=0 text=正在执行 Bash`；
  - MCP `aijiang_notify_done` → HUD「完成了」+ 气泡「任务完成啦！」+ XP +10（total 10），日志 `hud updated state=done stay=2400`；
  - 外部状态文件 `codex-script-demo.json`（source codex, waiting_approval）→ HUD「等你确认 · 2 个任务 · Codex」；首次写坏 JSON 被 `agent-file-rejected invalid-json` 拒绝，修正后以 `origin:file` 接收；
  - Codex notify 模拟（argv 末尾 JSON）→ `agent-event-received source=codex state=done origin=socket`，XP +10（total 20），HUD「完成了 · Codex」，`agents/` 无残留文件（走 Socket）；stats 中检索敏感词计数 0。
- **安全与权限**：`lsof` 无 `aijiang` 的 TCP/UDP socket；无残留 `aijiang-agent` 进程；临时 home 权限目录 700 / 文件 600；`summary` 默认不落盘；stats 无载荷正文泄漏。
- **设置与性能**：`--settings-selftest --duration 8` exit 0，`settings-selftest-window`（6 页、920×620、level 0）、`settings-selftest-copy`（Claude 3240）、`settings-selftest-copy-codex`（3293）、`settings-selftest-copy-mcp`（759）、`settings-selftest-done` 全部 `ok:true`；30s 待机采样（`build/perf/iter9/standby-30.json`，10 点）CPU 均值 **8.36%**（7.85–8.95）、RSS 均值 144.1 MB（峰 173.5）、fps 30.1——与迭代 8 基线（8.95% / 148.8 MB）同水平，连接器扩展未新增常驻进程/定时器；渲染层未改。

## 后果

- 正面：Codex CLI 从「仅预留」变为可用（notify 3 步 + 可选 hooks）；任意 MCP 客户端可用两个工具主动上报；通用状态文件有正式 schema 与 bash/Python 示例；emit 与 MCP 共享同一事件分发与兜底逻辑，协议/错误处理有单测与端到端实测；设置页能同时引导 Claude Code 与 Codex 两个工具，并给出 MCP/CLI/状态文件三条通用路径；隐私与安全边界未放宽（不读 prompt/输出、不自动改配置、不监听端口、不新增常驻进程）；性能与迭代 8 基线一致。
- 约束/代价：
  - Codex notify 当前官方仅 `agent-turn-complete`，日常「正在执行/思考」需可选 `--format hooks` 或 MCP/状态文件补足；Codex hooks 需用户在 Codex 中信任，且无 Notification 事件；
  - notify 载荷中 `input-messages` / `last-assistant-message` 被有意忽略，因此 Codex 路径没有摘要/对话内容展示；
  - MCP Server 是按需 stdio 子进程，客户端未拉起 `aijiang-agent mcp` 时不会收到事件（可同时用 notify/hooks/状态文件兜底）；不实现 MCP resources/prompts/sampling 等能力；
  - `--replace` 会替换用户已有顶层 `notify`（需显式参数，且仍先备份）；无法识别非数组形式的 notify 时按冲突处理；
  - 真实 Codex 客户端首次跑通（`codex` 实际调用 notify、`/hooks` 信任流程、MCP 客户端如 Codex/Claude Desktop 的配置粘贴）留待用户在真机验一次；本轮以公开约定的模拟载荷 + CLI/MCP 驱动脚本 + 单测 + 宿主机实测替代。
- 修订记录：2026-12-23 初版（依据迭代 9 实测、截图、单测与性能数据）。

## 备选（未采用）

- **让 `hooks codex` 默认直接改 `~/.codex/config.toml`**：违背「不自动修改用户 Agent 配置」与可预览原则；保持默认只打印/预览 diff，`--confirm` 才备份写入，冲突需 `--replace`。
- **解析并展示 Codex 载荷里的 `input-messages` / `last-assistant-message`**：属于 prompt/模型输出内容，超出「只展示元数据」的隐私边界；白名单只取 type/thread-id/turn-id/cwd/client。
- **为 Codex 单独新增一套状态文件写入/映射路径**：复用既有 `AgentEventDispatcher`（Socket 优先 + 文件兜底）与 `AgentState` 映射，避免两套协议漂移；状态文件只补 schema 文档与示例。
- **MCP 用 SSE/HTTP 或常驻守护进程**：引入网络端口与常驻进程，违反安全边界与性能约束；stdio 按需子进程最贴合 MCP 客户端约定。
- **MCP 工具参数非法时返回 JSON-RPC 协议错误**：模型侧无法感知并纠正；按 MCP 约定返回 `tools/call` 结果 `isError:true`，协议层只处理 JSON-RPC 格式/方法/工具名错误。
- **在设置页新增独立「MCP」页或弹出配置编辑框**：用户目标是「复制即用」；合并进 Agent 联动页的通用卡（3 个能力标签 + 复制 MCP 配置），保持 6 页与 Night Glass 信息密度。
- **新增常驻后台进程/定时器轮询 Codex 状态**：违背「不新增常驻进程/定时器」；一切通过 CLI/notify/hooks/MCP/状态文件事件驱动。
