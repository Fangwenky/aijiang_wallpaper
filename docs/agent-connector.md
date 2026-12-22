# Agent 连接器（v0.1 MVP）

AI 酱壁纸引擎通过本机 CLI 与 Unix Socket（或状态文件兜底）接收本机 Agent 工具的工作状态，并把状态映射为桌面层壁纸角色的动作、表情与小额气泡，同时在任务完成时给予好感度经验。**不监听任何 TCP/UDP 端口、不连接网络、默认不采集敏感内容。**

相关实现：`apps/desktop/Sources/ConnectorCore/`、`apps/desktop/Sources/AijiangAgent/`、`apps/desktop/Sources/AijiangStage/SettingsWindowController.swift`；协议与安全单测见 `apps/desktop/Tests/AijiangStageTests/ConnectorTests.swift`；决策见 [ADR-0005](adr/0005-agent-connector-settings.md)。

## 1. 快速接入 Claude Code（3 步）

> 原则：**不会自动修改你的 `~/.claude/settings.json`**。设置窗口的「复制 Claude Code 接入指引」只把指引写入剪贴板；命令行安装器默认只打印 diff，只有显式 `--confirm` 才备份并写入。

1. **备份现有配置**（文件不存在可跳过）：
   ```bash
   cp ~/.claude/settings.json ~/.claude/settings.json.bak
   ```
2. **生成或合并 hooks 配置**（在应用内获取可执行文件路径；若 app 在 `/Applications/AI 酱.app`，路径为 `"/Applications/AI 酱.app/Contents/MacOS/aijiang-agent"`）：
   ```bash
   # 方式 A：直接复制设置窗口「复制 Claude Code 接入指引」里的 JSON 合并进 ~/.claude/settings.json
   # 方式 B：用安装器预览 diff（不写文件）
   '/Applications/AI 酱.app/Contents/MacOS/aijiang-agent' hooks claude-code \
       --target ~/.claude/settings.json

   # 确认 diff 无误后再写入；会先备份为 settings.json.bak-<时间戳>，保留原有配置项
   '/Applications/AI 酱.app/Contents/MacOS/aijiang-agent' hooks claude-code \
       --target ~/.claude/settings.json --confirm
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

也可以不装 hooks，手动测试：
```bash
# 直接命令行上报（Host 未启动时自动写状态文件兜底）
AIJIANG_HOME=~/.aijiang ./dist/Aijiang.app/Contents/MacOS/aijiang-agent emit \
  --source claude-code --session-id demo --state thinking --project demo
./dist/Aijiang.app/Contents/MacOS/aijiang-agent emit --source claude-code --session-id demo --state running_tool --tool-name Bash --project demo
# 模拟 Claude hook 从 stdin 传入的 JSON（只读取白名单字段）
echo '{"session_id":"s1","cwd":"/Users/me/project","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"secret"}}' \
  | ./dist/Aijiang.app/Contents/MacOS/aijiang-agent emit --source claude-code --event PreToolUse
```

## 2. CLI 用法（`aijiang-agent`）

```
aijiang-agent 0.1.0

aijiang-agent emit --state thinking|running_tool|waiting_approval|done|error|idle \
    [--source <name>] [--session-id <id>] [--project <目录名>] [--tool-name <工具>] \
    [--summary <文本，宿主默认不采集>] [--ttl-sec <1..3600>] [--home <dir>] [--socket <path>] \
    [--event <ClaudeHookEvent>] [--no-fallback] [--verbose]

aijiang-agent emit --source claude-code --event PreToolUse    # 从 stdin 读取 Claude hook JSON（仅白名单字段）
aijiang-agent hooks claude-code [--agent-path <path>]         # 输出可复制的 hooks JSON
aijiang-agent hooks claude-code --target <settings.json> [--confirm]
aijiang-agent mcp                                             # 预留（v0.2），当前退出码 2
```

- 通信优先级：Unix Socket（`<home>/run/aijiang.sock`）→ 失败则原子写状态文件（`<home>/agents/<source>-<session>.json`）。Hook 模式下失败尽量退出 0，避免阻塞 Claude Code。
- 默认 `home` 为 `~/.aijiang`，可用 `--home`、`--socket` 或环境变量 `AIJIANG_HOME` 覆盖（测试用）。
- 默认 TTL：`done` 8 s、`idle` 5 s、`error` 20 s、其余 120 s；可用 `--ttl-sec` 覆盖（1..3600）。
- `--verbose` 会打印发送结果/目标（不打印 summary 内容）。

## 3. 本机 Unix Socket 与状态文件

- 目录与权限：`~/.aijiang/`、`~/.aijiang/run/`、`~/.aijiang/agents/` 均为 `0700`；`run/aijiang.sock` 为 `0600`；状态文件 `0600`、同目录临时文件 + `rename` 原子写。
- Socket：仅 `AF_UNIX` stream、逐行 JSON、单条消息上限 16 KB、400 ms 超时、`getpeereid` 校验同 uid；无任何 TCP/UDP 监听。Socket 不可用（例如长路径超过 `sun_path` 限制或被 sandbox 拒绝）时宿主降级为仅监听状态文件，并在设置窗口显示「未监听（socket 启动失败）」与日志 `connector-listen-failed`。
- 状态文件：`~/.aijiang/agents/<source>-<session>.json`，内容为单个事件 JSON（见下）。宿主用目录事件 + 500 ms 扫描读取；`lstat` 拒绝符号链接/非普通文件；过期或删除文件会移除对应会话；重复扫描同一事件自动去重，不会重复触发 done 经验。`SIGKILL` 后可能留下 0600 的 socket 文件，下次启动会 unlink 重建。
- 设置窗口「Agent 连接器」区显示：监听状态/权限、当前聚合状态、socket 路径、状态文件目录、活跃状态文件数、summary 开关。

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

校验规则：`v=1`；`source`/`session_id` 白名单字符与长度；`state` 枚举；`project` 仅目录 basename（不接受完整路径）；`tool_name` 清洗截断；`ts` 未来时间夹到当前；`ttl_sec` 夹在 1..3600；单条消息 ≤16 KB；非法消息拒绝且不破坏当前聚合。

## 4. 状态映射与聚合

| Agent 状态 | 角色表现（Web 层） | 小额气泡 | 默认 TTL |
| --- | --- | --- | --- |
| `thinking` | 闭眼思考 + `agent-think` 合成层动画 | 「思考中…」（多任务：`N 个任务进行中`） | 120 s |
| `running_tool` | 忙碌 `agent-busy` 动画 | 「正在用 Bash」（多任务按聚合标签） | 120 s |
| `waiting_approval` | 等待 `agent-wait` 动画 | 「等你确认一下～」（多任务：`等你确认（N 个任务）`） | 120 s |
| `done` | 完成 `agent-done` 动画 | 「任务完成啦！」 | 8 s（触发 +10 XP） |
| `error` | 慌张 `agent-error` 动画 | 「出错了，看看日志吧…」 | 20 s |
| `idle` | 回落普通待机 | 无 | 5 s |

- 多会话聚合：按优先级（等待确认/错误最高，其次执行工具/思考，再次完成/待机）取最高优先级状态，显示标签与活跃会话数；例如一个会话等待确认、另一个执行工具时显示「等待确认 · 2 个任务」。
- `done` 每次事件（含去重后状态文件）触发好感度 `addAgentDone()`，默认 +10 XP，来源记 `agent-done`，不增加点击/陪伴计数。
- 渲染层 Agent 小额气泡为桌面层窗口内 DOM（`pointer-events:none`），不新建窗口、不抢焦点；时长取台词显示时长的 65% 并夹在 1.6–3.2 s。
- 已知限制：视频 `replace` 模式中人物由原生 `AVPlayerLayer` 渲染，CSS Agent 动作只作用于 Web 层人物（默认纯 PNG 角色包不受影响）。

## 5. 隐私与默认最小采集

- 默认只采集：状态枚举、工具名、项目**目录名**（basename）、时间戳、source、session 标识、TTL。
- **不采集**：prompt、模型输出、命令参数/输出、文件内容、完整路径、transcript 路径（Claude hook stdin 中这些字段一律忽略，不进入事件、不落日志）。
- `summary` 默认丢弃；只有用户在设置窗口显式打开「允许采集可选 summary（默认关闭）」后，宿主才保留本次运行期间的状态 summary 并下发渲染层显示（日志仍只记录 `hasSummary`，不写 summary 文本）。该开关持久化到 `config.json` 的 `agentConnector.captureSummary`，默认 `false`；随时可关闭，之后事件 summary 立即丢弃。
- 所有数据仅本地保存：`~/.aijiang/`、`~/Library/Application Support/Aijiang/`；无遥测、无网络请求。
- 断网可用：全部功能在本地运行；在 `sandbox-exec` 禁止网络的沙箱内实测渲染/界面正常，Socket bind 被拒时自动降级状态文件。

## 6. 常见问题

- **设置窗口显示未监听**：检查 `~/.aijiang/run/` 权限（0700）与 socket 是否被其他进程占用；长路径（`AIJIANG_HOME` 很长）会触发 `sun_path` 限制，可改用默认路径或依赖状态文件。查看日志事件 `connector-start-failed`、`connector-listen-failed`、`connector-socket-rejected`。
- **角色不切换**：确认 `aijiang-agent emit` 使用与宿主相同的 `AIJIANG_HOME` / `--agent-home`；查看宿主 stats 中 `agent-event-rejected` 原因（invalid/too-large/expired/peer-rejected）和 `agent-state` 事件。
- **状态没有自动回落**：检查事件 `ttl_sec`（TTL 到期后下一次 500 ms 扫描回落 `idle`）；状态文件过期会被宿主 unlink；若事件带未来 ts 会被夹到当前时间。
- **hook 阻塞或失败**：Hook 命令 timeout 5 s，CLI 失败尽量 exit 0；先用预览模式确认路径含空格时已正确引用（生成器自动 `shellQuote`）。
- **summary 不显示**：默认关闭；在设置窗口打开开关后再触发新事件（旧事件不会回填）。

## 7. 后续（v0.2 预留）

- `aijiang-agent mcp`：当前仅预留子命令（退出 2），计划通过 stdio 提供 MCP 工具（`aijiang_report_status`、`aijiang_notify_done` 等）。
- Codex `notify` 配置适配器、其他工具薄适配器、更多状态文件示例脚本。
