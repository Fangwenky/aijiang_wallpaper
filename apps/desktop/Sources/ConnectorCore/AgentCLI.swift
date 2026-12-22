import Foundation
import Darwin

public enum AgentCLIVersion {
  public static let version = "0.1.0"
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
          let valueKeys: Set<String> = ["source", "session-id", "state", "project", "tool-name", "summary", "ttl-sec", "event", "home", "socket", "target", "agent-path", "aijiang-agent"]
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
      stderr("aijiang-agent mcp：MCP Server 模式属于 v0.2（已预留接口与文档，本版本未启用）。请使用 emit 或 hooks claude-code。\n")
      return 2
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
    aijiang-agent hooks claude-code [--agent-path <path>]         # 输出可复制的 hooks 配置片段
    aijiang-agent hooks claude-code --target <settings.json> [--confirm]
        # 预览合并 diff（不写入）；只有显式 --confirm 才会先备份再写入
    aijiang-agent mcp                                             # 预留（v0.2）

  默认通信：~/.aijiang/run/aijiang.sock（目录 0700 / socket 0600，仅本机 AF_UNIX）。
  Host 未运行时 emit 会原子写入 ~/.aijiang/agents/<source>-<session>.json（0600）作为兜底。
  默认只上报状态枚举、工具名、项目目录名与时间戳；不读取或发送 prompt、命令参数、文件内容。
  """

  static func runHooks(arguments: [String], rest: [String], stdout: (String) -> Void, stderr: (String) -> Void) -> Int32 {
    let targetName = rest.first
    if targetName == nil || targetName == "--help" || targetName == "-h" {
      stdout("用法：aijiang-agent hooks claude-code [--agent-path <path>] [--target <settings.json> [--confirm]]\n")
      return targetName == nil || targetName == "--help" || targetName == "-h" ? 0 : 2
    }
    guard targetName == "claude-code" else {
      stderr("未知 hook 适配器：\(targetName ?? "")\n")
      return 2
    }
    let opts = parse(Array(rest.dropFirst()))
    let agentPath = opts.options["agent-path"] ?? opts.options["aijiang-agent"] ?? defaultAgentPath(arguments: arguments)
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

    let needsStdin = explicitState == nil || source == "claude-code" || opts.options["event"] != nil
    var payload: ClaudeHookPayload? = nil
    if needsStdin {
      let data: Data
      if let provided = stdinData {
        data = provided
      } else if isatty(STDIN_FILENO) == 0 {
        data = readStdinLimited(maxBytes: 1024 * 1024)
      } else {
        data = Data()
      }
      payload = ClaudeHookPayload.parse(data: data, maxBytes: 1024 * 1024)
    }

    let eventName = opts.options["event"] ?? payload?.eventName
    let state: AgentState
    if let explicit = explicitState {
      state = explicit
    } else if let mapped = eventName.flatMap({ ClaudeHookMapper.state(forEvent: $0) }) {
      state = mapped
    } else if let raw = eventName {
      return fail("未知 hook 事件：\(raw)", code: 2)
    } else {
      return fail("缺少 --state 或 --event", code: 2)
    }

    let sessionRaw = opts.options["session-id"] ?? payload?.sessionId ?? "default"
    let session = AgentSanitize.sessionId(sessionRaw)
    guard !session.isEmpty else { return fail("无效 session-id", code: 2) }
    let projectSource = opts.options["project"] ?? payload?.cwd ?? FileManager.default.currentDirectoryPath
    let project = AgentSanitize.project(projectSource)
    let toolName = AgentSanitize.toolName(opts.options["tool-name"] ?? payload?.toolName)
    // 只接受显式 --summary；绝不从 hook stdin（可能含 prompt/tool 内容）提取
    let summary = AgentSanitize.summary(opts.options["summary"])
    var ttl = ClaudeHookMapper.defaultTTL(for: state)
    if let rawTTL = opts.options["ttl-sec"], let v = Int(rawTTL) {
      guard v > 0 else { return fail("无效 ttl-sec", code: 2) }
      ttl = max(AgentLimits.minTTLSec, min(AgentLimits.maxTTLSec, v))
    }

    let home: URL
    if let h = opts.options["home"], !h.isEmpty {
      home = URL(fileURLWithPath: (h as NSString).expandingTildeInPath, isDirectory: true).standardizedFileURL
    } else {
      home = ConnectorPaths.defaultHome(env: env)
    }
    let paths = ConnectorPaths(home: home)
    let socketPath = opts.options["socket"] ?? paths.socketURL.path
    let event = AgentEvent(v: 1, source: source, sessionId: session, state: state, project: project, toolName: toolName, summary: summary, ts: Int(Date().timeIntervalSince1970), ttlSec: ttl)

    do {
      _ = try AgentSocketClient.send(event: event, socketPath: socketPath)
      if verbose { stdout("sent socket state=\(state.rawValue) source=\(source) project=\(project) tool=\(toolName ?? "")\n") }
      return 0
    } catch {
      if opts.flags.contains("no-fallback") {
        return fail("socket 发送失败：\(error)", code: 1)
      }
      do {
        let path = try StateFileWriter.write(event: event, paths: paths)
        if verbose { stdout("socket 不可用，已写入状态文件：\(path.path) state=\(state.rawValue)\n") }
        return 0
      } catch let writeError {
        return fail("socket 与状态文件均不可用：socket=\(error) file=\(writeError)", code: 1)
      }
    }
  }
}
