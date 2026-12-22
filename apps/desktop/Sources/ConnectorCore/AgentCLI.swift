import Foundation
import Darwin

public enum AgentCLIVersion {
  public static let version = "0.2.0"
}

/// aijiang-agent CLI 核心逻辑（独立于 main.swift，便于单测注入 stdin/环境）。
public enum AgentCLI {
  struct Parsed {
    var options: [String: String] = [:]
    var flags: Set<String> = []
    var positionals: [String] = []
  }

  static func parse(_ args: [String]) -> Parsed {
    var p = Parsed()
    var i = 0
    while i < args.count {
      let arg = args[i]
      if arg.hasPrefix("--") {
        let body = String(arg.dropFirst(2))
        let parts = body.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        let key = String(parts[0])
        if parts.count > 1 {
          p.options[key] = String(parts[1])
        } else if i + 1 < args.count, !args[i + 1].hasPrefix("--") {
          // 只有已知带值选项才消费下一个 token；其余按 flag 处理
          let valueKeys: Set<String> = ["source", "session-id", "state", "project", "tool-name", "summary", "ttl-sec", "event", "home", "socket", "target", "agent-path", "aijiang-agent", "payload", "format"]
          if valueKeys.contains(key) {
            i += 1
            p.options[key] = args[i]
          } else {
            p.flags.insert(key)
          }
        } else {
          p.flags.insert(key)
        }
      } else {
        p.positionals.append(arg)
      }
      i += 1
    }
    return p
  }

  static func readStdinLimited(maxBytes: Int = 1024 * 1024) -> Data {
    var data = Data()
    var chunk = [UInt8](repeating: 0, count: 8192)
    while true {
      let n = chunk.withUnsafeMutableBytes { raw in read(STDIN_FILENO, raw.baseAddress, raw.count) }
      if n > 0 {
        if data.count < maxBytes {
          let take = min(n, maxBytes - data.count)
          data.append(chunk, count: take)
        }
      } else if n == 0 {
        break
      } else if errno == EINTR {
        continue
      } else {
        break
      }
    }
    return data
  }

  static func defaultAgentPath(arguments: [String]) -> String {
    let arg0 = arguments.first ?? "aijiang-agent"
    if arg0.contains("/") {
      return URL(fileURLWithPath: arg0).standardizedFileURL.resolvingSymlinksInPath().path
    }
    return "aijiang-agent"
  }

  static func resolveHome(_ raw: String?, env: [String: String]) -> URL {
    if let h = raw, !h.isEmpty {
      return URL(fileURLWithPath: (h as NSString).expandingTildeInPath, isDirectory: true).standardizedFileURL
    }
    return ConnectorPaths.defaultHome(env: env)
  }

  public static func run(
    arguments: [String],
    stdinData: Data? = nil,
    env: [String: String] = ProcessInfo.processInfo.environment,
    stdout: (String) -> Void = { FileHandle.standardOutput.write(Data($0.utf8)) },
    stderr: (String) -> Void = { FileHandle.standardError.write(Data($0.utf8)) }
  ) -> Int32 {
    let sub = arguments.count > 1 ? arguments[1] : "--help"
    let rest = arguments.count > 2 ? Array(arguments[2...]) : []
    switch sub {
    case "--help", "-h", "help":
      stdout(helpText)
      return 0
    case "--version", "-v", "version":
      stdout("aijiang-agent \(AgentCLIVersion.version)\n")
      return 0
    case "emit":
      return runEmit(arguments: arguments, rest: rest, stdinData: stdinData, env: env, stdout: stdout, stderr: stderr)
    case "hooks", "hook":
      return runHooks(arguments: arguments, rest: rest, stdout: stdout, stderr: stderr)
    case "mcp":
      return runMCP(arguments: arguments, rest: rest, stdinData: stdinData, env: env, stdout: stdout, stderr: stderr)
    default:
      stderr("未知子命令：\(sub)\n" + helpText)
      return 2
    }
  }

  static let helpText = """
  aijiang-agent \(AgentCLIVersion.version) · AI 酱壁纸 Agent 连接器命令行

  用法：
    aijiang-agent emit --state thinking|running_tool|waiting_approval|done|error|idle \\
        [--source <name>] [--session-id <id>] [--project <目录名>] [--tool-name <工具>] \\
        [--summary <文本，宿主默认不采集>] [--ttl-sec <1..3600>] [--home <dir>] [--socket <path>]
    aijiang-agent emit --source claude-code --event PreToolUse    # 从 stdin 读取 Claude hook JSON（仅提取白名单字段）
    aijiang-agent emit --source codex --event agent-turn-complete '<Codex notify JSON>'
        # Codex notify 适配器：解析 type/thread-id/cwd，agent-turn-complete → done
    aijiang-agent hooks claude-code [--agent-path <path>]         # 输出可复制的 hooks 配置片段
    aijiang-agent hooks claude-code --target <settings.json> [--confirm]
        # 预览合并 diff（不写入）；只有显式 --confirm 才会先备份再写入
    aijiang-agent hooks codex [--agent-path <path>]               # 输出 Codex notify 配置片段（config.toml 顶层）
    aijiang-agent hooks codex --target <config.toml> [--confirm] [--replace]
        # 预览/写入 ~/.codex/config.toml 的 notify（默认不改文件；已有其他 notify 需显式 --replace）
    aijiang-agent hooks codex --format hooks [--target <hooks.json>] [--confirm]
        # 可选：生成 ~/.codex/hooks.json（思考/执行工具/等待确认/完成/结束）
    aijiang-agent mcp [--source <name>] [--session-id <id>] [--home <dir>]
        # stdio MCP Server（JSON-RPC 2.0）：工具 aijiang_report_status / aijiang_notify_done

  默认通信：~/.aijiang/run/aijiang.sock（目录 0700 / socket 0600，仅本机 AF_UNIX）。
  Host 未运行时 emit/mcp 会原子写入 ~/.aijiang/agents/<source>-<session>.json（0600）作为兜底。
  默认只上报状态枚举、工具名、项目目录名与时间戳；不读取或发送 prompt、命令参数、文件内容。
  """

  // MARK: - hooks

  static func runHooks(arguments: [String], rest: [String], stdout: (String) -> Void, stderr: (String) -> Void) -> Int32 {
    let targetName = rest.first
    if targetName == nil || targetName == "--help" || targetName == "-h" {
      stdout("用法：aijiang-agent hooks claude-code [--agent-path <path>] [--target <settings.json> [--confirm]]\n" +
             "      aijiang-agent hooks codex [--agent-path <path>] [--target <config.toml> [--confirm] [--replace]] [--format notify|hooks]\n")
      return (targetName == nil || targetName == "--help" || targetName == "-h") ? 0 : 2
    }
    guard targetName == "claude-code" || targetName == "codex" else {
      stderr("未知 hook 适配器：\(targetName ?? "")\n")
      return 2
    }
    let opts = parse(Array(rest.dropFirst()))
    let agentPath = opts.options["agent-path"] ?? opts.options["aijiang-agent"] ?? defaultAgentPath(arguments: arguments)
    if targetName == "codex" {
      return runHooksCodex(agentPath: agentPath, opts: opts, stdout: stdout, stderr: stderr)
    }
    if let target = opts.options["target"], !target.isEmpty {
      let url = URL(fileURLWithPath: (target as NSString).expandingTildeInPath).standardizedFileURL
      do {
        let preview = try HookInstaller.install(targetURL: url, agentPath: agentPath, confirm: opts.flags.contains("confirm"))
        if !preview.changed {
          stdout("已包含全部 AI 酱 hooks，无需修改：\(preview.targetPath)\n")
          return 0
        }
        if !preview.diff.isEmpty {
          stdout(preview.diff)
          if !preview.diff.hasSuffix("\n") { stdout("\n") }
        }
        if preview.wrote {
          stdout("已写入：\(preview.targetPath)\n")
          if let b = preview.backupPath { stdout("已备份原配置：\(b)\n") }
        } else {
          stdout("预览模式：未修改任何文件。\n")
          if let b = preview.backupPath { stdout("确认写入前会先备份为：\(b)\n") }
          stdout("确认无误后重新运行并追加 --confirm。\n")
        }
        return 0
      } catch {
        stderr("处理 Claude Code 配置失败：\(error)\n")
        return 1
      }
    }
    stdout(HookGenerator.claudeCodeJSON(agentPath: agentPath))
    return 0
  }

  static func runHooksCodex(agentPath: String, opts: Parsed, stdout: (String) -> Void, stderr: (String) -> Void) -> Int32 {
    let format = (opts.options["format"] ?? "notify").lowercased()
    guard format == "notify" || format == "hooks" else {
      stderr("未知 Codex 接入格式：\(format)（允许 notify | hooks）\n")
      return 2
    }
    let confirm = opts.flags.contains("confirm")
    let replace = opts.flags.contains("replace")
    guard let target = opts.options["target"], !target.isEmpty else {
      if format == "hooks" {
        stdout(HookGenerator.codexHooksJSON(agentPath: agentPath))
      } else {
        stdout(codexNotifySnippet(agentPath: agentPath))
      }
      return 0
    }
    let url = URL(fileURLWithPath: (target as NSString).expandingTildeInPath).standardizedFileURL
    if format == "hooks" {
      do {
        let preview = try HookInstaller.install(targetURL: url, agentPath: agentPath, confirm: confirm, source: "codex")
        if !preview.changed {
          stdout("已包含全部 AI 酱 Codex hooks，无需修改：\(preview.targetPath)\n")
          return 0
        }
        if !preview.diff.isEmpty {
          stdout(preview.diff)
          if !preview.diff.hasSuffix("\n") { stdout("\n") }
        }
        if preview.wrote {
          stdout("已写入：\(preview.targetPath)\n")
          if let b = preview.backupPath { stdout("已备份原配置：\(b)\n") }
          stdout("提示：在 Codex 里输入 /hooks 审阅并信任这些 hook 后才会生效。\n")
        } else {
          stdout("预览模式：未修改任何文件。\n")
          if let b = preview.backupPath { stdout("确认写入前会先备份为：\(b)\n") }
          stdout("确认无误后重新运行并追加 --confirm。\n")
        }
        return 0
      } catch {
        stderr("处理 Codex hooks 配置失败：\(error)\n")
        return 1
      }
    }
    do {
      let preview = try CodexConfigInstaller.install(targetURL: url, agentPath: agentPath, confirm: confirm, replace: replace)
      if !preview.changed {
        stdout("已包含 AI 酱 Codex notify，无需修改：\(preview.targetPath)\n")
        return 0
      }
      if preview.conflict && !replace {
        if !preview.diff.isEmpty {
          stdout(preview.diff)
          if !preview.diff.hasSuffix("\n") { stdout("\n") }
        }
        stdout("检测到已有的 notify 配置：\(preview.existingNotifyLine?.trimmingCharacters(in: .whitespaces) ?? "")\n")
        stdout("为避免覆盖你自己的通知程序，默认不会替换它，文件未改动。\n")
        stdout("确认要替换为 AI 酱 notify，请重新运行并追加 --replace（仍会先备份）。\n")
        return confirm ? 1 : 0
      }
      if !preview.diff.isEmpty {
        stdout(preview.diff)
        if !preview.diff.hasSuffix("\n") { stdout("\n") }
      }
      if preview.wrote {
        stdout("已写入：\(preview.targetPath)\n")
        if let b = preview.backupPath { stdout("已备份原配置：\(b)\n") }
        stdout("重启 Codex 后生效；每轮结束会在壁纸上显示「完成了」并增加好感度。\n")
      } else {
        stdout("预览模式：未修改任何文件。\n")
        if let b = preview.backupPath { stdout("确认写入前会先备份为：\(b)\n") }
        stdout("确认无误后重新运行并追加 --confirm。\n")
      }
      return 0
    } catch {
      stderr("处理 Codex 配置失败：\(error)\n")
      return 1
    }
  }

  static func codexNotifySnippet(agentPath: String) -> String {
    let quoted = HookGenerator.shellQuote(agentPath)
    return """
    # AI 酱壁纸 · Codex 接入
    #
    # 方式一（推荐，每轮结束上报「完成」并加好感度）：把下面这一行加到 ~/.codex/config.toml 顶层
    # （必须位于所有 [table] 之前；Codex 会忽略项目级 .codex/config.toml 里的 notify）：
    #
    \(CodexNotifyMapper.notifyTOML(agentPath: agentPath))
    #
    # 或让安装器预览 diff 后安全写入（默认只预览；--confirm 才先备份 .bak-<时间戳> 再写）：
    #   \(quoted) hooks codex --target ~/.codex/config.toml
    #   \(quoted) hooks codex --target ~/.codex/config.toml --confirm
    #
    # 方式二（可选，额外看到思考/执行工具/等待确认）：写入 ~/.codex/hooks.json
    #   \(quoted) hooks codex --format hooks --target ~/.codex/hooks.json --confirm
    # 写完后在 Codex 里输入 /hooks 审阅并信任这些 hook，再重启 Codex。
    #
    # Codex 调用 notify 时会在命令末尾追加一个 JSON 参数（type/thread-id/cwd 等）；
    # AI 酱只读取白名单字段，不读取 input-messages / last-assistant-message。

    """
  }

  // MARK: - mcp

  static func runMCP(
    arguments: [String],
    rest: [String],
    stdinData: Data?,
    env: [String: String],
    stdout: (String) -> Void,
    stderr: (String) -> Void
  ) -> Int32 {
    if rest.contains("--help") || rest.contains("-h") {
      stdout("用法：aijiang-agent mcp [--source <name>] [--session-id <id>] [--project <目录名>] [--home <dir>] [--socket <path>] [--verbose]\n" +
             "stdio MCP Server（JSON-RPC 2.0，逐行 JSON）；工具：aijiang_report_status / aijiang_notify_done。\n" +
             "stdout 仅输出 JSON-RPC 响应，日志与错误写到 stderr。\n")
      return 0
    }
    let opts = parse(rest)
    let verbose = opts.flags.contains("verbose")
    let source = AgentSanitize.source(opts.options["source"] ?? "mcp")
    guard !source.isEmpty else {
      stderr("aijiang-agent mcp: 无效 source\n")
      return 2
    }
    let sessionRaw = opts.options["session-id"] ?? "mcp-\(getpid())"
    let session = AgentSanitize.sessionId(sessionRaw)
    guard !session.isEmpty else {
      stderr("aijiang-agent mcp: 无效 session-id\n")
      return 2
    }
    let home = resolveHome(opts.options["home"], env: env)
    let project = opts.options["project"] ?? FileManager.default.currentDirectoryPath
    let config = MCPServerConfig(
      source: source,
      sessionId: session,
      project: project,
      home: home,
      socketPath: opts.options["socket"],
      verbose: verbose
    )
    let server = MCPServer(config: config)
    if let data = stdinData {
      let text = String(data: data, encoding: .utf8) ?? ""
      for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
        let line = String(rawLine)
        if line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
        if let response = server.handleLine(line) {
          stdout(response + "\n")
        }
      }
      return 0
    }
    // 真实 stdio：读 stdin 直到 EOF；每行独立响应并立即写出（stdout 不缓冲额外内容）。
    while let line = readLine(strippingNewline: true) {
      if line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
      if let response = server.handleLine(line) {
        stdout(response + "\n")
      }
    }
    return 0
  }

  // MARK: - emit

  static func runEmit(arguments: [String], rest: [String], stdinData: Data?, env: [String: String], stdout: (String) -> Void, stderr: (String) -> Void) -> Int32 {
    let opts = parse(rest)
    let verbose = opts.flags.contains("verbose")
    let hookMode = opts.options["event"] != nil || (opts.options["source"]?.lowercased() == "claude-code")
    func fail(_ msg: String, code: Int32) -> Int32 {
      stderr("aijiang-agent: \(msg)\n")
      return hookMode ? 0 : code
    }

    var explicitState: AgentState? = nil
    if let rawState = opts.options["state"] {
      guard let st = AgentState(rawValue: rawState) else {
        return fail("无效 state：\(rawState)（允许：thinking/running_tool/waiting_approval/done/error/idle）", code: 2)
      }
      explicitState = st
    }

    let sourceRaw = opts.options["source"] ?? (hookMode ? "claude-code" : "generic")
    let source = AgentSanitize.source(sourceRaw)
    guard !source.isEmpty else { return fail("无效 source", code: 2) }

    // 显式载荷优先：--payload <json>，或 Codex notify 追加在 argv 末尾的 JSON 参数。
    var explicitPayload: Data? = nil
    if let raw = opts.options["payload"], !raw.isEmpty {
      explicitPayload = Data(raw.utf8)
    } else if let positional = opts.positionals.last(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{") }) {
      explicitPayload = Data(positional.utf8)
    }
    let needsStdin = explicitState == nil || source == "claude-code" || opts.options["event"] != nil
    var payloadData: Data? = explicitPayload
    if payloadData == nil && needsStdin {
      if let provided = stdinData {
        payloadData = provided
      } else if isatty(STDIN_FILENO) == 0 {
        payloadData = readStdinLimited(maxBytes: 1024 * 1024)
      }
    }
    let hookPayload: ClaudeHookPayload? = payloadData.flatMap { ClaudeHookPayload.parse(data: $0, maxBytes: 1024 * 1024) }
    let codexPayload: CodexNotifyPayload? = payloadData.flatMap { CodexNotifyPayload.parse(data: $0, maxBytes: 1024 * 1024) }

    let eventName = opts.options["event"] ?? hookPayload?.eventName ?? codexPayload?.type
    let state: AgentState
    if let explicit = explicitState {
      state = explicit
    } else if let mapped = eventName.flatMap({ ClaudeHookMapper.state(forEvent: $0) ?? CodexNotifyMapper.state(forType: $0) }) {
      state = mapped
    } else if let raw = eventName {
      return fail("未知 hook 事件：\(raw)", code: 2)
    } else {
      return fail("缺少 --state 或 --event", code: 2)
    }

    let sessionRaw = opts.options["session-id"] ?? hookPayload?.sessionId ?? codexPayload?.threadId ?? "default"
    let session = AgentSanitize.sessionId(sessionRaw)
    guard !session.isEmpty else { return fail("无效 session-id", code: 2) }
    let projectSource = opts.options["project"] ?? hookPayload?.cwd ?? codexPayload?.cwd ?? FileManager.default.currentDirectoryPath
    let project = AgentSanitize.project(projectSource)
    let toolName = AgentSanitize.toolName(opts.options["tool-name"] ?? hookPayload?.toolName)
    // 只接受显式 --summary；绝不从 hook/notify 载荷（可能含 prompt/模型输出）提取
    let summary = AgentSanitize.summary(opts.options["summary"])
    var ttl = ClaudeHookMapper.defaultTTL(for: state)
    if let rawTTL = opts.options["ttl-sec"], let v = Int(rawTTL) {
      guard v > 0 else { return fail("无效 ttl-sec", code: 2) }
      ttl = max(AgentLimits.minTTLSec, min(AgentLimits.maxTTLSec, v))
    }

    let home = resolveHome(opts.options["home"], env: env)
    let event = AgentEvent(v: 1, source: source, sessionId: session, state: state, project: project, toolName: toolName, summary: summary, ts: Int(Date().timeIntervalSince1970), ttlSec: ttl)

    do {
      let outcome = try AgentEventDispatcher.send(
        event: event,
        home: home,
        socketPath: opts.options["socket"],
        noFallback: opts.flags.contains("no-fallback")
      )
      if verbose {
        if outcome.viaSocket {
          stdout("sent socket state=\(state.rawValue) source=\(source) project=\(project) tool=\(toolName ?? "")\n")
        } else {
          stdout("socket 不可用，已写入状态文件：\(outcome.stateFilePath ?? "") state=\(state.rawValue)\n")
        }
      }
      return 0
    } catch {
      return fail("\(error)", code: 1)
    }
  }
}
