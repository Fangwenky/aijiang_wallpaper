# ADR-0005：Agent 连接器与原生 AppKit 最小设置面板（v0.1 迭代 3 / MVP 收尾）

> 状态：Accepted（2026-12-22，基于 v0.1 迭代 3 实测）
> 相关：ADR-0001（窗口策略）、ADR-0002（外壳选型）、ADR-0003（渲染后端）、ADR-0004（气泡/好感度/透明视频/测试口径）、[v0.1 迭代 2 报告](../research/v0.1-iter2-bubble-affection-video.md)、[v0.1 MVP 验收报告](../research/v0.1-mvp-acceptance.md)、[Agent 连接器文档](../agent-connector.md)、[PLAN](../PLAN.md) §4.1/§5/§7.4

## 背景

- v0.1 迭代 3 要完成 MVP 收尾：Agent 连接器（`aijiang-agent` CLI、本机 Unix Socket 宿主、通用状态文件监听、Claude Code hooks 配置生成与安全写入、状态→角色动作/气泡/好感度映射、多会话聚合、TTL 回落）、最小设置窗口（从菜单栏打开）、对照 PLAN §5 逐条实测验收。
- 硬约束：默认形态仍是桌面层壁纸窗口（壁纸之上、Finder 图标之下），不新增网络端口/遥测；待机 CPU ≤8%、内存 ≤300 MB；S1–S9 继续成立；`summary` 默认关闭、最小采集；默认角色原创；不提交第三方版权素材。
- 用户新增硬性测试约束（2026-12-22，迭代 3 中途）：**测试不得移动用户真实鼠标指针或注入系统级鼠标/键盘事件**（禁止 `CGWarpMouseCursorPosition`、`CGEventPost`、cliclick、AppleScript 模拟点击等）。界面交互优先用应用内测试钩子或单测验证；必须真实界面操作时使用宿主提供的 Computer Use 受控方式。
- 设置面板在 PLAN §3.7 原设想是 React + TypeScript 的 WKWebView 页面。MVP 阶段需要一个最小可用、可验证、低风险的普通窗口，且不能把设置窗口做成置顶浮层。

## 决策

### 1. 共享 `ConnectorCore` SwiftPM library + 独立 `aijiang-agent` CLI

- 新增 `apps/desktop/Sources/ConnectorCore/`（库）供宿主 `AijiangStage` 与 CLI `AijiangAgent` 共用：协议模型/校验（`AgentProtocol.swift`）、Claude Hook 映射与配置生成/安装器（`HookGenerator.swift`）、ConnectorHost/UnixSocketServer/StateFileWriter/AgentSocketClient（`ConnectorHost.swift`）、CLI 主逻辑（`AgentCLI.swift`）。
- 新增独立可执行 `aijiang-agent`（`apps/desktop/Sources/AijiangAgent/main.swift`），由 `scripts/build-app.sh` 复制到 `dist/Aijiang.app/Contents/MacOS/aijiang-agent`。子命令：`emit`、`hooks claude-code`、`mcp`（预留，exit 2，v0.2 实现）。
- 单测集中在 `apps/desktop/Tests/AijiangStageTests/ConnectorTests.swift`（协议、聚合、Hook 映射/安装器、Host Socket 权限与 TTL、状态文件监听/去重/符号链接拒绝、ConfigStore 迁移、Agent done 经验）。

### 2. 仅本机 AF_UNIX Socket + 状态文件双通道（CLI 优先 Socket，自动兜底状态文件）

- 默认目录 `~/.aijiang/`（可用 `AIJIANG_HOME` 或 `--agent-home` 覆盖用于测试）：`run/aijiang.sock` 与 `agents/`，目录 0700。
- `UnixSocketServer` 仅 `AF_UNIX` stream：创建后 `chmod 0600`、`getpeereid` 校验同 uid、消息上限 16 KB、400 ms 超时、逐行 JSON；**不监听任何 TCP/UDP 端口**。绑定失败（权限/路径过长，例如离线 sandbox 拒绝 bind 或长路径超过 sockaddr_un 限制）时宿主**降级继续监听状态文件**并记录 `connector-listen-failed`，不清空连接器能力。
- `aijiang-agent emit` 优先通过 Socket 发送并校验 ack；Socket 不可用时原子写 `~/.aijiang/agents/<source>-<session>.json`（临时文件 0600 + rename，目录 0700）兜底。Hook 模式下失败尽量退出 0，不阻塞 Claude Code。
- 宿主用目录 `DispatchSource` 监听 + 500 ms 定时扫描：`lstat` 拒绝非普通文件（符号链接/目录）、限制大小，读取后校验；过期/删除文件移除会话并回落到聚合状态；重复扫描相同事件由聚合器去重，避免重复加好感度。

### 3. 协议与隐私：严格校验 + 默认丢弃 summary

- 事件 JSON（snake_case）：`{ v, source, session_id, state, project, tool_name?, summary?, ts, ttl_sec }`；`state ∈ thinking|running_tool|waiting_approval|done|error|idle`；`project` 仅目录 basename；`source/session_id` 字符集与长度受限；`ts` 不晚于当前时间（未来时间夹到当前），`ttl_sec` 夹在 1..3600。
- **默认最小采集**：`summary` 默认直接丢弃（宿主 `captureSummary=false`），需用户在设置面板显式开启；日志只记录状态枚举、工具名、项目名、ttl 与 `hasSummary`，不落盘 summary、prompt、命令参数、文件内容或完整路径；CLI 解析 Claude hook stdin 时只取白名单字段（`session_id`/`cwd`/`tool_name`/`hook_event_name`），不读取 prompt/transcript/tool_input。
- 聚合：多会话按优先级 `waiting_approval/error > running_tool > thinking > done > idle`（具体以 `AgentState.priority` 为准），聚合标签与活跃数（如「2 个任务进行中」）；TTL 到期自动回落 `idle`。`done` 触发好感度 `addAgentDone()`（默认 +10 XP，source `agent-done`，不计点击/陪伴）。
- TTL 默认：`done` 8 s、`idle` 5 s、`error` 20 s、其余 120 s（Hook 映射器按事件给出，CLI 可 `--ttl-sec` 覆盖）。

### 4. Claude Code Hooks：生成器只输出，不自动改用户配置

- `aijiang-agent hooks claude-code [--agent-path ...] [--target <settings.json>] [--confirm]`：默认打印可直接合并的 hooks JSON（7 个事件：`UserPromptSubmit`、`PreToolUse`、`PostToolUse`、`PermissionRequest`、`Notification(matcher=permission_prompt)`、`Stop`、`SessionEnd`，timeout 5）；给定 `--target` 默认只展示合并后的 diff、**不写文件**；只有再加 `--confirm` 才先备份为 `.bak-<ts>`（0600）再原子写回合并结果，保留原配置其他键。
- 设置面板只提供「复制 Claude Code 接入指引」到剪贴板（3 步文本 + Hook JSON），不自动修改 `~/.claude`；也引导用户用安装器预览后自行确认。
- 事件→状态映射：`UserPromptSubmit → thinking`、`PreToolUse → running_tool`（带 `tool_name`）、`PostToolUse → thinking`、`PermissionRequest/Notification(permission_prompt) → waiting_approval`、`Stop → done`、`SessionEnd → idle`；实际 Claude Code 2.1.352 的 hook 事件名与 stdin 字段按官方格式解析，并以真实 stdin JSON 走 CLI 验证。

### 5. 设置面板 MVP 采用原生 AppKit 普通窗口（偏离 PLAN §3.7 的 React/WKWebView 设想）

- 入口：菜单栏「设置…」（⌘,）与 `--open-settings`（仅测试钩子）；普通窗口 `level = .normal (0)`、`collectionBehavior = [.managed]`、`hidesOnDeactivate = false`、不置顶、不常驻浮层；显式打开时居中到当前舞台所在屏幕（虚拟屏测试时落在虚拟屏），尺寸 620×900 但不超过屏幕可见区域，内容超过时使用 `NSScrollView` 滚动。
- 原因：MVP 只要求最小设置窗口；原生 AppKit 避免引 React 构建/第二套 CSP 与二次桥接面，减少安全审查面与构建复杂度；全部配置读写仍经宿主 `ConfigStore`（schema v2 校验/迁移/0700/0600 原子写），与舞台窗口/渲染层解耦。后续 v0.2 如需更丰富设置页，可在保持 `ConfigStore` 契约不变的前提下替换为 WKWebView 页面。
- 功能：角色包、渲染后端、待机帧率上限；气泡开关与最小/最大间隔/冷却（应用按钮校验）；台词包覆盖显示/选择/清除（优先 CLI > 设置 > `dialogue.json`）；好感度查看与确认重置；Agent 连接器状态（监听/权限/socket/agents 目录/当前聚合）；`summary` 开关；复制 Claude Code 3 步接入指引；隐私说明；数据目录/连接器目录入口；关于/版本；保存反馈。
- 测试钩子 `--settings-selftest`：应用内通过控件动作与 `NSApp.sendAction` 内部事件分发验证菜单项 wiring、窗口属性、各设置项保存/恢复、指引复制（临时占用剪贴板后恢复）、菜单与设置两个重置确认弹窗内容（通过 `resetConfirmOverride` 检查 NSAlert，不弹真实模态框也不注入 OS 输入）。**不使用任何移动/注入系统鼠标键盘的手段**。

### 6. 配置 schema v2 与渲染层 Agent 表现

- `config.json` 升级为 `configVersion: 2`：新增 `dialoguePath`（绝对路径且 .json，非法丢弃）、`agentConnector.captureSummary/doneXp`；`normalize` 对 fps 1–60、idleSec 1–86400、renderer 白名单、bubble 间隔/冷却/时长、doneXp 0–100 做校验与裁剪；旧配置自动迁移并回写；损坏 JSON 保留原文件并记录 `lastLoadError`，不覆盖现场；写入 0600/目录 0700。
- 渲染层：`HostState` 新增 `agentState/agentActiveCount/agentLabel/agentSummary/agentSeq`；`agent/status.ts` 提供状态规范化、CSS 类名、thinking 闭眼、小额气泡文案（仅在宿主下发 summary 时拼接，时长夹 1.6–3.2 s、去重 key）；`main.ts` 把状态类应用到 `#stage-root` 并驱动小额气泡，`styles.css` 用合成层 transform 动画；Agent 气泡复用桌面层窗口内 `.speech-bubble.agent`（`pointer-events:none`），仍不新建窗口、不抢焦点。视频 `replace` 模式下视频层为原生 `AVPlayerLayer`，当前 CSS 角色动作仅作用于 Web 层人物（记录为已知限制）。

## 后果

- 正面：连接器与设置面板完整闭环生产状态；CLI/Host 共享校验逻辑，Socket/状态文件双通道容错；默认隐私最小采集且有单测+实测；设置窗口普通非置顶、不抢焦点、可滚动；菜单栏入口与一键复制指引降低接入成本；不新增依赖、不新增权限、不新增网络端口。
- 负面/约束：
  - 设置面板不是 PLAN 原设想的 React/WKWebView 页面，样式与可扩展性有限；后续模块化自动表单需要替换为 Web 设置页并重新做 CSP/桥接审查（ADR 演进）；
  - Claude hook 配置实际写入仍由 CLI 在用户显式 `--confirm` 后执行（或用户手动合并），MVP 没有在设置窗口内直接写 `~/.claude`（降低误改风险，但多一步终端操作）；
  - MCP Server 仅预留子命令（`aijiang-agent mcp` 退出 2），Codex `notify` 适配器与其它工具适配器留待 v0.2；
  - Socket 路径受 `sun_path` 长度限制，长路径/受限 sandbox 下自动降级状态文件（`status.listening=false`，UI 显示「未监听（socket 启动失败）」）；SIGKILL 后可能留下 0600 的 socket 文件，下次启动会 unlink 重建；
  - 视频 `replace` 模式人物由原生层渲染，Agent CSS 动作不作用于视频层。
- 测试口径补充（用户硬约束，2026-12-22）：性能/功能/界面测试优先在**虚拟显示器 + 默认桌面层**进行；应用内测试钩子（`--simclick`、`--simulate-battery`、`--simulate-lock`、`--settings-selftest` 等）与单测替代 OS 鼠标键盘注入；**禁止使用 `CGWarpMouseCursorPosition`、`CGEventPost`、cliclick、AppleScript/System Events 模拟点击等会操作用户真实指针或真实输入的手段**；必须真实界面操作时由宿主的 Computer Use 受控能力执行，不在用户主屏弹浮窗，结束清理测试进程/窗口/虚拟显示器。

## 备选

- **设置面板用 React + WKWebView**：功能扩展性更好，但 MVP 增加构建/桥接/CSP 审查成本，且当前设置项较少；保留到 v0.2 演进。未采用（本轮）。
- **设置面板放独立置顶浮窗**：会挡窗口/抢焦点，违反桌面层与不打扰原则；不采用。
- **连接器开放 TCP 端口或 HTTP**：方便跨进程/远程但扩大攻击面且违背本机隐私原则；坚持 AF_UNIX + 状态文件。未采用。
- **CLI 仅走 Socket 不写状态文件**：Host 未启动/受限 sandbox 时直接丢事件；保留原子状态文件兜底。未采用单通道。
- **Hook 生成器自动改 `~/.claude/settings.json`**：容易误改用户配置；改为只输出/预览 diff + 显式 `--confirm` 备份合并。未采用自动写入。
- **summary 默认采集**：可能泄露任务/代码信息；默认丢弃，需显式开启。未采用默认开启。
