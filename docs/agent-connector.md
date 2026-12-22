# Agent 连接器（v0.2）

AI 酱壁纸引擎通过本机命令行（`aijiang-agent`）、stdio MCP Server 与 Unix Socket（或状态文件兜底）接收本机 Agent 工具的工作状态，并把状态映射为桌面层壁纸角色的动作、表情与小额气泡，同时在任务完成时给予好感度经验。**不监听任何 TCP/UDP 端口、不连接网络、默认不采集敏感内容。**

相关实现：`apps/desktop/Sources/ConnectorCore/`（`AgentProtocol.swift`、`HookGenerator.swift`、`CodexAdapter.swift`、`MCPServer.swift`、`ConnectorHost.swift`、`AgentCLI.swift`）、`apps/desktop/Sources/AijiangAgent/`、`apps/desktop/Sources/AijiangStage/SettingsPages.swift`；协议与安全单测见 `apps/desktop/Tests/AijiangStageTests/ConnectorTests.swift` 与 `ConnectorV02Tests.swift`；决策见 [ADR-0005](adr/0005-agent-connector-settings.md)、[ADR-0011](adr/0011-codex-notify-mcp-server.md)。

## 0. 选一种方式接入

| 你的 Agent / 场景 | 推荐方式 | 能看到的壁纸状态 | 配置命令 |
| --- | --- | --- | --- |
| Claude Code | Hooks（7 个生命周期事件） | 思考 / 执行工具 / 等待确认 / 完成 / 结束 | `aijiang-agent hooks claude-code` |
| Codex CLI | `notify`（每轮完成）；可选 `hooks.json` | notify：完成；hooks：思考 / 执行工具 / 等待确认 / 完成 / 结束 | `aijiang-agent hooks codex` |
| 任何支持 MCP 的 Agent（Claude Code / Codex / Cursor…） | stdio MCP Server | 由 Agent 主动调用工具上报（六种状态都可） | 配置里运行 `aijiang-agent mcp` |
| 任意脚本 / 其它工具 | CLI 或状态文件 | 六种状态都可 | `aijiang-agent emit …` / 写 `~/.aijiang/agents/*.json` |

> 原则：**不会自动修改你的配置**。设置窗口的复制按钮只把指引写入剪贴板；命令行安装器默认只打印预览/diff，只有显式 `--confirm` 才先备份再写入。

---

## 1. 接入 Claude Code（3 步）

1. **备份现有配置**（文件不存在可跳过）：
   ```bash
   cp ~/.claude/settings.json ~/.claude/settings.json.bak
   ```
2. **生成或合并 hooks 配置**（`AG` 为应用内可执行文件路径；app 在 `/Applications/AI 酱.app` 时为 `"/Applications/AI 酱.app/Contents/MacOS/aijiang-agent"`）：
   ```bash
   # 方式 A：直接复制设置窗口「Agent 联动 → 接入 Claude Code → 复制命令」里的 JSON 合并进 ~/.claude/settings.json
   # 方式 B：用安装器预览 diff（不写文件）
   "$AG" hooks claude-code --target ~/.claude/settings.json

   # 确认 diff 无误后再写入；会先备份为 settings.json.bak-<时间戳>，保留原有配置项
   "$AG" hooks claude-code --target ~/.claude/settings.json --confirm
   ```
   生成的 hooks JSON 包含 7 个 Claude Code 事件（每个 timeout 5 s）：
   - `UserPromptSubmit` → `thinking`
   - `PreToolUse` → `running_tool`（携带工具名，如 Bash、Edit）
   - `PostToolUse` → `thinking`
   - `PermissionRequest` → `waiting_approval`
   - `Notification`（`matcher: "permission_prompt"`）→ `waiting_approval`
   - `Stop` → `done`（触发好感度经验）
   - `SessionEnd` → `idle`
3. **重启 Claude Code**。之后执行工具时壁纸角色会在 1 秒内切换状态（实测 emit→宿主聚合 5–13 ms），TTL 结束或会话结束后自动回落待机。

手动测试：
```bash
AG='./dist/Aijiang.app/Contents/MacOS/aijiang-agent'
$AG emit --source claude-code --session-id demo --state thinking --project demo
$AG emit --source claude-code --session-id demo --state running_tool --tool-name Bash --project demo
# 模拟 Claude hook 从 stdin 传入的 JSON（只读取白名单字段）
echo '{"session_id":"s1","cwd":"/Users/me/project","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"secret"}}' \
  | $AG emit --source claude-code --event PreToolUse
```

---

## 2. 接入 Codex CLI（3 步）

> 调用约定按 OpenAI Codex 公开文档核对（2026-12）：`notify` 是 `~/.codex/config.toml` 的**顶层**配置（必须在所有 `[table]` 之前；项目级 `.codex/config.toml` 里的 `notify` 会被 Codex 忽略）。它是一个 argv 数组，Codex 运行通知程序时会在**末尾追加一个 JSON 参数**（不是 stdin）。目前的官方事件类型是 `agent-turn-complete`，载荷示例：
> ```json
> {"type":"agent-turn-complete","thread-id":"01a15188-…","turn-id":"…","cwd":"/Users/you/projects/api","client":"codex-tui","input-messages":["…"],"last-assistant-message":"…"}
> ```
> AI 酱只读取白名单字段 `type` / `thread-id` / `turn-id` / `cwd` / `client`；`input-messages`、`last-assistant-message` 属于用户/模型内容，**不读取、不保存、不写日志**。

1. **备份现有配置**（文件不存在可跳过）：
   ```bash
   cp ~/.codex/config.toml ~/.codex/config.toml.bak
   ```
2. **预览 / 安全写入 `notify`**（默认只打印 diff，不修改文件；`--confirm` 才先备份 `.bak-<时间戳>` 再原子写入 0600）：
   ```bash
   $AG hooks codex --target ~/.codex/config.toml            # 只预览 diff
   $AG hooks codex --target ~/.codex/config.toml --confirm  # 备份并写入
   ```
   写入的顶层配置（`$AG` 会解析为绝对路径）：
   ```toml
   notify = ["/Applications/AI 酱.app/Contents/MacOS/aijiang-agent", "emit", "--source", "codex", "--event", "agent-turn-complete"]
   ```
   - 已有其他顶层 `notify`（如你自己的通知脚本）时：默认报告冲突、**不覆盖**，`--confirm` 返回退出码 1；确认要替换时追加 `--replace`（仍会先备份）。
   - 已包含等价配置（仅空白差异）时输出「无需修改」，不写文件。
   - 想手动配置：`$AG hooks codex` 会打印可直接粘贴的片段（含注释）。
3. **重启 Codex**。每轮结束时 `agent-turn-complete` → `done`（HUD「完成了」+ 完成气泡 + 默认 +10 XP，TTL 8 s 后自动回落）。`session-end` / `turn-aborted` → `idle`；`approval-requested` → `waiting_approval`（兼容映射，便于未来或手动调用）。

### 可选：Codex hooks（过程状态）

如果还想看到「思考 / 执行工具 / 等待确认」，Codex CLI 也支持与 Claude Code 同形的 `~/.codex/hooks.json`（`$CODEX_HOME/hooks.json`）。AI 酱会生成 6 个事件（`UserPromptSubmit` / `PreToolUse` / `PostToolUse` / `PermissionRequest` / `Stop` / `SessionEnd`，`SessionEnd` timeout 3 s），命令带 `--source codex`：

```bash
$AG hooks codex --format hooks --target ~/.codex/hooks.json            # 预览 diff
$AG hooks codex --format hooks --target ~/.codex/hooks.json --confirm  # 备份并写入
```

写完后在 Codex 里输入 `/hooks` **审阅并信任**这些 hook 才会生效（Codex 的信任按 hook 哈希记录，修改后需重新信任）；`[features] hooks = false` 会关闭 hooks。hook 从 stdin 读取事件 JSON（只解析白名单字段 `session_id`/`thread_id`、`cwd`、`tool_name`、`hook_event_name`）。`aijiang-agent` 在 hook 模式下失败也会尽量退出 0 且不向 stdout 输出，避免阻塞或破坏 Codex 的 hook 协议。

### 测试 Codex 适配器

```bash
# 用 Codex notify 的真实调用形态（JSON 作为末尾 argv）
$AG emit --source codex --event agent-turn-complete \
  '{"type":"agent-turn-complete","thread-id":"t1","cwd":"/tmp/demo","last-assistant-message":"done"}'
# 等价写法（不传 --event，由载荷 type 决定）
$AG emit --source codex '{"type":"session-end","thread-id":"t1","cwd":"/tmp/demo"}'
```

---

## 3. 通用 MCP Server（`aijiang-agent mcp`）

任何支持 MCP（Model Context Protocol）的 Agent（Claude Code、Codex、Cursor 等）都可以把 `aijiang-agent mcp` 配成 **stdio MCP Server**，让 Agent 在合适时机主动上报状态。

- 传输：stdio，**逐行 JSON-RPC 2.0**（每行一条消息）；stdout 只输出 JSON-RPC 响应，日志/错误只走 stderr（`--verbose` 时才输出）。
- 支持方法：`initialize`（协议版本协商，支持 `2025-06-18` / `2025-03-26` / `2024-11-05`，不认识的版本回落到 `2025-06-18`）、`notifications/initialized`（无响应）、`ping`、`tools/list`、`tools/call`。
- 错误处理：非法 JSON `-32700`、无效请求 `-32600`、未知方法 `-32601`、未知工具/参数结构错误 `-32602`、工具执行失败以工具结果 `isError: true` 返回（不崩溃）；单行上限 64 KB；收到 EOF 即退出 0。
- 进程内**不监听任何端口**；每次工具调用复用现有 `AgentEventDispatcher`：优先 Unix Socket（ack 校验），失败则原子写状态文件兜底。
- 进程生命周期跟随 Agent 客户端（按需启动、EOF 退出），**不是常驻进程**，不新增后台进程或定时器。

### 工具

| 工具 | 参数 | 说明 |
| --- | --- | --- |
| `aijiang_report_status` | `state`（必填：`thinking` / `running_tool` / `waiting_approval` / `done` / `error` / `idle`）、`tool_name?`、`project?`、`summary?` | 上报当前工作状态；`project` 只保留 basename，省略时用进程 cwd 的目录名；`summary` ≤200 字符且默认不显示（需用户在设置中开启「允许把任务摘要显示在壁纸上」） |
| `aijiang_notify_done` | `summary?`、`project?` | 上报「任务完成」：完成动作 + 完成气泡 + 好感度经验（默认 +10 XP），TTL 8 s |

TTL 与 hook 映射一致：`done` 8 s、`idle` 5 s、`error` 20 s、`thinking`/`running_tool`/`waiting_approval` 120 s。

### 配置示例

```json
{
  "mcpServers": {
    "aijiang": {
      "command": "/Applications/AI 酱.app/Contents/MacOS/aijiang-agent",
      "args": ["mcp"]
    }
  }
}
```

- **Claude Code**：`claude mcp add aijiang -- "/Applications/AI 酱.app/Contents/MacOS/aijiang-agent" mcp`，或把上面的 JSON 放进项目 `.mcp.json`（用户级在 `~/.claude.json` 的 `mcpServers`）。
- **Codex**：在 `~/.codex/config.toml` 加
  ```toml
  [mcp_servers.aijiang]
  command = "/Applications/AI 酱.app/Contents/MacOS/aijiang-agent"
  args = ["mcp"]
  ```
  或使用 `codex mcp add aijiang -- "/Applications/AI 酱.app/Contents/MacOS/aijiang-agent" mcp`。
- 设置窗口「Agent 联动 → 其他 Agent · MCP / CLI / 状态文件 → 复制 MCP 配置」会按当前应用的实际路径生成同一段 JSON。

### MCP Server 选项

```
aijiang-agent mcp [--source <name>] [--session-id <id>] [--project <目录名>]
                  [--home <dir>] [--socket <path>] [--verbose]
```

- `--source` 默认 `mcp`（壁纸 HUD 来源显示为原样截断；可用 `claude-code`/`codex` 等让 HUD 显示对应来源名）。
- `--session-id` 默认 `mcp-<pid>`（每个 MCP 客户端进程独立会话，TTL 到期自动消失）。
- `--home`、`--socket` 与 `emit` 一致（默认 `~/.aijiang` 或 `AIJIANG_HOME`）。

### 用脚本验证握手

```bash
printf '%s\n' \
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"demo","version":"1"}}}' \
  '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
  '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' \
  '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"aijiang_report_status","arguments":{"state":"running_tool","tool_name":"Bash","project":"demo"}}}' \
  '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"aijiang_notify_done","arguments":{}}}' \
  | $AG mcp --session-id mcp-demo
```

---

## 4. 通用状态文件（最低门槛）

任何语言/脚本都能直接写状态文件，宿主会像监听 Socket 一样读取它；**`source` 写 `codex` 同样工作**（HUD 显示「Codex」）。

- 路径：`~/.aijiang/agents/<source>-<session>.json`（目录 `0700`、文件 `0600`；建议原子写：同目录临时文件 + `mv` rename）。
- 内容：单个事件 JSON（内部统一 schema，见下）。宿主每 500 ms 扫描 + 目录事件触发；文件过期或删除会移除该会话；相同内容去重，不会重复触发 done 经验；符号链接/超大/非法 JSON 被拒绝并记录一次 `agent-file-rejected`。
- 同一会话更新状态时直接覆盖同名文件。

### 事件 JSON（内部统一 schema）

```json
{
  "v": 1,
  "source": "claude-code",
  "session_id": "abc123",
  "state": "thinking | running_tool | waiting_approval | done | error | idle",
  "project": "aijiang_wallpaper",
  "tool_name": "Bash",
  "summary": "可选，默认不采集",
  "ts": 1766400000,
  "ttl_sec": 120
}
```

校验规则：`v=1`；`source`（小写字母/数字/._-，≤32）与 `session_id`（字母/数字/._:-，≤128）白名单字符；`state` 枚举；`project` 仅目录 basename（≤64，不接受完整路径，自动截断）；`tool_name`（≤64）；`summary` ≤200 且宿主默认丢弃；`ts` 为 Unix 秒（未来时间夹到当前，不早于 0）；`ttl_sec` 夹在 1..3600；单条消息 ≤16 KB；非法消息拒绝且不破坏当前聚合。

### 示例：bash 一行上报

```bash
# 用法：aijiang_state <source> <session> <state> [tool_name] [project] [ttl]
aijiang_state() {
  local dir="$HOME/.aijiang/agents" source="$1" session="$2" state="$3" tool="$4" project="$5" ttl="${6:-120}"
  mkdir -p "$dir" && chmod 700 "$dir"
  local tmp="$dir/.tmp-$$-$RANDOM.json" target="$dir/${source}-${session}.json"
  printf '{"v":1,"source":"%s","session_id":"%s","state":"%s","project":"%s","tool_name":"%s","ts":%s,"ttl_sec":%s}\n' \
    "$source" "$session" "$state" "$project" "$tool" "$(date +%s)" "$ttl" > "$tmp"
  chmod 600 "$tmp" && mv -f "$tmp" "$target"
}

# 例：脚本开始 → 执行工具 → 完成
aijiang_state my-tool run1 thinking "" my-project 120
aijiang_state my-tool run1 running_tool Bash my-project 120
aijiang_state my-tool run1 done "" my-project 8
```

最短的一行写法（不保证转义，变量值请自行保证合法）：

```bash
printf '{"v":1,"source":"codex","session_id":"s1","state":"done","project":"demo","ts":%s,"ttl_sec":8}\n' "$(date +%s)" \
  > ~/.aijiang/agents/.tmp.json && chmod 600 ~/.aijiang/agents/.tmp.json \
  && mv ~/.aijiang/agents/.tmp.json ~/.aijiang/agents/codex-s1.json
```

### 示例：Python

```python
import json, os, time, uuid
from pathlib import Path

def report(source, session, state, project="", tool_name=None, ttl=120):
    d = Path.home() / ".aijiang" / "agents"
    d.mkdir(parents=True, exist_ok=True)
    os.chmod(d, 0o700)
    event = {"v": 1, "source": source, "session_id": session, "state": state,
             "project": project, "ts": int(time.time()), "ttl_sec": ttl}
    if tool_name:
        event["tool_name"] = tool_name
    tmp = d / f".tmp-{uuid.uuid4().hex}.json"
    tmp.write_text(json.dumps(event))
    os.chmod(tmp, 0o600)
    os.replace(tmp, d / f"{source}-{session}.json")

report("my-tool", "run-1", "running_tool", project="demo", tool_name="Bash")
report("my-tool", "run-1", "done", project="demo", ttl=8)
```

---

## 5. CLI 用法（`aijiang-agent`）

```
aijiang-agent 0.2.0

aijiang-agent emit --state thinking|running_tool|waiting_approval|done|error|idle \
    [--source <name>] [--session-id <id>] [--project <目录名>] [--tool-name <工具>] \
    [--summary <文本，宿主默认不采集>] [--ttl-sec <1..3600>] [--home <dir>] [--socket <path>] \
    [--event <ClaudeHookEvent|CodexEvent>] [--payload <json>] [--no-fallback] [--verbose]

aijiang-agent emit --source claude-code --event PreToolUse        # 从 stdin 读取 Claude hook JSON（仅白名单字段）
aijiang-agent emit --source codex --event agent-turn-complete '<Codex notify JSON>'
aijiang-agent hooks claude-code [--agent-path <path>]              # 输出可复制的 hooks JSON
aijiang-agent hooks claude-code --target <settings.json> [--confirm]
aijiang-agent hooks codex [--agent-path <path>]                    # 输出 Codex notify 片段（config.toml 顶层）
aijiang-agent hooks codex --target <config.toml> [--confirm] [--replace]
aijiang-agent hooks codex --format hooks [--target <hooks.json>] [--confirm]
aijiang-agent mcp [--source <name>] [--session-id <id>] [--project <目录名>] [--home <dir>] [--socket <path>] [--verbose]
```

- 通信优先级：Unix Socket（`<home>/run/aijiang.sock`）→ 失败则原子写状态文件（`<home>/agents/<source>-<session>.json`）。Hook/notify 模式下失败尽量退出 0，避免阻塞 Agent。
- 默认 `home` 为 `~/.aijiang`，可用 `--home`、`--socket` 或环境变量 `AIJIANG_HOME` 覆盖（测试用）。
- 默认 TTL：`done` 8 s、`idle` 5 s、`error` 20 s、其余 120 s；可用 `--ttl-sec` 覆盖（1..3600）。
- `--verbose` 会打印发送结果/目标（不打印 summary 内容）。
- 版本 0.2.0 起 `aijiang-agent mcp` 已启用（v0.1 预留退出码 2 的行为已移除）。

## 6. 本机 Unix Socket 与状态文件

- 目录与权限：`~/.aijiang/`、`~/.aijiang/run/`、`~/.aijiang/agents/` 均为 `0700`；`run/aijiang.sock` 为 `0600`；状态文件 `0600`、同目录临时文件 + `rename` 原子写。
- Socket：仅 `AF_UNIX` stream、逐行 JSON、单条消息上限 16 KB、400 ms 超时、`getpeereid` 校验同 uid；**无任何 TCP/UDP 监听**。Socket 不可用（例如长路径超过 `sun_path` 限制或被 sandbox 拒绝）时宿主降级为仅监听状态文件，并在设置窗口显示「未监听（socket 启动失败）」与日志 `connector-listen-failed`。
- 状态文件：`~/.aijiang/agents/<source>-<session>.json`，宿主持有目录事件 + 500 ms 扫描；`lstat` 拒绝符号链接/非普通文件；过期或删除文件会移除对应会话；重复扫描同一事件自动去重。`SIGKILL` 后可能留下 0600 的 socket 文件，下次启动会 unlink 重建。
- 设置窗口「Agent 联动」区显示：监听状态/权限、当前聚合状态、socket 路径、状态文件目录、活跃状态文件数、summary 开关。

## 7. 状态映射与聚合

| Agent 状态 | 角色表现（Web 层） | 小额气泡 | 默认 TTL |
| --- | --- | --- | --- |
| `thinking` | 闭眼思考 + `agent-think` 合成层动画 | 「思考中…」（多任务：`N 个任务进行中`） | 120 s |
| `running_tool` | 忙碌 `agent-busy` 动画 | 「正在用 Bash」（多任务按聚合标签） | 120 s |
| `waiting_approval` | 等待 `agent-wait` 动画 | 「等你确认一下～」（多任务：`等你确认（N 个任务）`） | 120 s |
| `done` | 完成 `agent-done` 动画 | 「任务完成啦！」 | 8 s（触发 +10 XP） |
| `error` | 慌张 `agent-error` 动画 | 「出错了，看看日志吧…」 | 20 s |
| `idle` | 回落普通待机 | 无 | 5 s |

- 多会话聚合：按优先级（等待确认/错误最高，其次执行工具/思考，再次完成/待机）取最高优先级状态，显示标签与活跃会话数；HUD 右上角显示状态文案、计数与来源（Claude Code / Codex / Cursor / Gemini CLI / Qwen Code / 其它来源原样截断）。
- `done` 每次事件（含去重后状态文件）触发好感度 `addAgentDone()`，默认 +10 XP，来源记 `agent-done`，不增加点击/陪伴计数。
- 渲染层 Agent 小额气泡为桌面层窗口内 DOM（`pointer-events:none`），不新建窗口、不抢焦点；时长取台词显示时长的 65% 并夹在 1.6–3.2 s。
- 已知限制：视频 `replace` 模式中人物由原生 `AVPlayerLayer` 渲染，CSS Agent 动作只作用于 Web 层人物（默认纯 PNG 角色包不受影响）。

## 8. 隐私与默认最小采集

- 默认只采集：状态枚举、工具名、项目**目录名**（basename）、时间戳、source、session 标识、TTL。
- **不采集**：prompt、模型输出、命令参数/输出、文件内容、完整路径、transcript 路径。Claude hook stdin 与 Codex 载荷（`input-messages`、`last-assistant-message`）中这些字段一律忽略，不进入事件、不落日志；MCP 工具描述也明确提示 Agent 不要发送 prompt/命令参数/文件内容/密钥。
- `summary` 默认丢弃；只有用户在设置窗口显式打开「允许把任务摘要显示在壁纸上」后，宿主才保留本次运行期间的状态 summary 并下发渲染层显示（日志仍只记录 `hasSummary`，不写 summary 文本）。该开关持久化到 `config.json` 的 `agentConnector.captureSummary`，默认 `false`；随时可关闭。
- 所有数据仅本地保存：`~/.aijiang/`、`~/Library/Application Support/Aijiang/`；无遥测、无网络请求。
- 断网可用：全部功能在本地运行；在 `sandbox-exec` 禁止网络的沙箱内实测渲染/界面正常，Socket bind 被拒时自动降级状态文件。

## 9. 常见问题

- **设置窗口显示未监听**：检查 `~/.aijiang/run/` 权限（0700）与 socket 是否被其他进程占用；长路径（`AIJIANG_HOME` 很长）会触发 `sun_path` 限制，可改用默认路径或依赖状态文件。查看日志事件 `connector-start-failed`、`connector-listen-failed`、`connector-socket-rejected`。
- **角色不切换**：确认 `aijiang-agent` 使用与宿主相同的 `AIJIANG_HOME` / `--home`；查看宿主 stats 中 `agent-event-rejected` 原因（invalid/too-large/expired/peer-rejected）和 `agent-state` 事件。
- **Codex notify 不生效**：`notify` 必须在 `~/.codex/config.toml` **顶层**（放在所有 `[table]` 之前）；项目级 `.codex/config.toml` 里的 `notify` 会被 Codex 忽略。改完重启 Codex；可先用 `aijiang-agent emit --source codex --event agent-turn-complete '<json>'` 手动验证，确认设置页「已就绪」。已有其他 `notify` 时安装器默认不覆盖，需 `--replace`。
- **Codex hooks 不触发**：新写入/修改的 hook 必须在 Codex 里输入 `/hooks` 审阅并信任；`[features] hooks = false` 会关闭全部 hooks。
- **MCP 工具看不到 / 调用报错**：确认配置的 `command` 是绝对路径且存在；`aijiang-agent mcp --verbose` 的日志只写 stderr，stdout 必须只有 JSON-RPC 行；`tools/call` 参数 `state` 必须是六种枚举之一（非法时返回 `isError: true` 与中文提示）。
- **状态没有自动回落**：检查事件 `ttl_sec`（TTL 到期后下一次 500 ms 扫描回落 `idle`）；状态文件过期会被宿主 unlink；若事件带未来 ts 会被夹到当前时间。
- **hook 阻塞或失败**：Hook 命令 timeout 5 s（Codex SessionEnd 3 s），CLI 失败尽量 exit 0 且不写 stdout；先用预览模式确认路径含空格时已正确引用（生成器自动 `shellQuote`）。
- **summary 不显示**：默认关闭；在设置窗口打开开关后再触发新事件（旧事件不会回填）。

## 10. 变更记录

- **v0.2（迭代 9）**：Codex notify 适配器（`emit --source codex --event agent-turn-complete <json>`、`hooks codex` 预览/diff/`--confirm` 备份写入/`--replace` 冲突保护、可选 `--format hooks` 生成 Codex hooks.json）；`aijiang-agent mcp` stdio MCP Server（initialize / tools/list / tools/call，工具 `aijiang_report_status` 与 `aijiang_notify_done`）；通用状态文件文档与 bash/python 示例；设置「Agent 联动」页更新为 Claude Code + Codex + 通用 MCP/CLI 三张卡；CLI 版本 0.2.0。
- **v0.1（迭代 3）**：`aijiang-agent` emit / hooks claude-code、AF_UNIX Socket、状态文件兜底、Claude Code hooks 映射。
