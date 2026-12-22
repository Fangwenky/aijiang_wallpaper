import Foundation

/// Claude Code hooks 事件 → AI 酱内部状态映射（只读取白名单字段，不读取 prompt/tool_input/输出）。
public enum ClaudeHookMapper {
  public static let supportedEvents: [(event: String, state: AgentState, toolMatcher: String?, timeoutSec: Int)] = [
    ("UserPromptSubmit", .thinking, nil, 5),
    ("PreToolUse", .running_tool, "*", 5),
    ("PostToolUse", .thinking, "*", 5),
    ("PermissionRequest", .waiting_approval, "*", 5),
    ("Notification", .waiting_approval, "permission_prompt", 5),
    ("Stop", .done, nil, 5),
    ("SessionEnd", .idle, nil, 5),
  ]

  public static func state(forEvent event: String) -> AgentState? {
    switch event {
    case "UserPromptSubmit": return .thinking
    case "PreToolUse": return .running_tool
    case "PostToolUse": return .thinking
    case "PostToolUseFailure": return .error
    case "PermissionRequest": return .waiting_approval
    case "Notification": return .waiting_approval
    case "Stop", "SubagentStop": return .done
    case "SessionStart", "SessionEnd", "Interrupt": return .idle
    default: return nil
    }
  }

  /// Codex hooks（~/.codex/hooks.json）支持的事件子集（见 Codex hooks 文档：无 Notification，SessionEnd 默认/上限 3s）。
  public static let codexEvents: [(event: String, state: AgentState, toolMatcher: String?, timeoutSec: Int)] = [
    ("UserPromptSubmit", .thinking, nil, 5),
    ("PreToolUse", .running_tool, "*", 5),
    ("PostToolUse", .thinking, "*", 5),
    ("PermissionRequest", .waiting_approval, "*", 5),
    ("Stop", .done, nil, 5),
    ("SessionEnd", .idle, nil, 3),
  ]

  /// 未显式指定 ttl 时的默认值：done/idle 短 TTL，确保自动回落。
  public static func defaultTTL(for state: AgentState) -> Int {
    switch state {
    case .done: return 8
    case .error: return 20
    case .idle: return 5
    case .thinking, .running_tool, .waiting_approval: return AgentLimits.defaultTTLSec
    }
  }
}

/// 仅从 hook stdin JSON 提取四个白名单字段；其余字段（prompt、tool_input、transcript_path 等）直接丢弃。
public struct ClaudeHookPayload: Equatable, Sendable {
  public var sessionId: String?
  public var cwd: String?
  public var toolName: String?
  public var eventName: String?

  public init(sessionId: String? = nil, cwd: String? = nil, toolName: String? = nil, eventName: String? = nil) {
    self.sessionId = sessionId
    self.cwd = cwd
    self.toolName = toolName
    self.eventName = eventName
  }

  public static func parse(data: Data, maxBytes: Int = 1024 * 1024) -> ClaudeHookPayload? {
    guard !data.isEmpty, data.count <= maxBytes else { return nil }
    guard let obj = try? JSONSerialization.jsonObject(with: data, options: []), let dict = obj as? [String: Any] else {
      return nil
    }
    func str(_ key: String) -> String? {
      guard let s = dict[key] as? String, !s.isEmpty else { return nil }
      return s
    }
    // Codex hooks / notify 载荷可能用 thread-id/thread_id 作会话标识、type 作事件名；
    // 其余字段（input-messages、last-assistant-message 等）不在白名单内，一律忽略。
    return ClaudeHookPayload(
      sessionId: str("session_id") ?? str("thread-id") ?? str("thread_id"),
      cwd: str("cwd"),
      toolName: str("tool_name"),
      eventName: str("hook_event_name") ?? str("type")
    )
  }
}

public enum HookGenerator {
  public static func shellQuote(_ value: String) -> String {
    let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_./:@%+=,-")
    if !value.isEmpty && value.unicodeScalars.allSatisfy({ safe.contains($0) }) {
      return value
    }
    return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
  }

  public static func command(agentPath: String, event: String, source: String = "claude-code") -> String {
    "\(shellQuote(agentPath)) emit --source \(shellQuote(source)) --event \(event)"
  }

  static func hooksConfig(agentPath: String, source: String, events: [(event: String, state: AgentState, toolMatcher: String?, timeoutSec: Int)]) -> [String: Any] {
    var hooks: [String: Any] = [:]
    for item in events {
      let hook: [String: Any] = [
        "type": "command",
        "command": command(agentPath: agentPath, event: item.event, source: source),
        "timeout": item.timeoutSec,
      ]
      var entry: [String: Any] = ["hooks": [hook]]
      if let m = item.toolMatcher { entry["matcher"] = m }
      hooks[item.event] = [entry]
    }
    return ["hooks": hooks]
  }

  public static func claudeCodeConfig(agentPath: String) -> [String: Any] {
    hooksConfig(agentPath: agentPath, source: "claude-code", events: ClaudeHookMapper.supportedEvents)
  }

  /// Codex hooks.json（~/.codex/hooks.json 或 CODEX_HOME/hooks.json）：与 Claude Code 同形，source 记为 codex。
  public static func codexHooksConfig(agentPath: String) -> [String: Any] {
    hooksConfig(agentPath: agentPath, source: "codex", events: ClaudeHookMapper.codexEvents)
  }

  public static func codexHooksJSON(agentPath: String) -> String {
    jsonString(codexHooksConfig(agentPath: agentPath))
  }

  public static func jsonString(_ obj: [String: Any]) -> String {
    guard JSONSerialization.isValidJSONObject(obj),
          let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
          let text = String(data: data, encoding: .utf8) else { return "{}" }
    return text + "\n"
  }

  public static func claudeCodeJSON(agentPath: String) -> String {
    jsonString(claudeCodeConfig(agentPath: agentPath))
  }
}

public enum HookInstallError: Error, CustomStringConvertible {
  case invalidExistingConfig(String)
  case writeFailed(String)

  public var description: String {
    switch self {
    case .invalidExistingConfig(let s): return "existing settings is not a JSON object: \(s)"
    case .writeFailed(let s): return "write failed: \(s)"
    }
  }
}

public struct HookInstallPreview {
  public let targetPath: String
  public let changed: Bool
  public let existingText: String
  public let mergedText: String
  public let diff: String
  public let backupPath: String?
  public let wrote: Bool
}

/// 安全的 Claude Code settings.json 合并/写入工具：
/// 默认只生成预览与 diff；只有显式 confirm 才在备份后写入，绝不自动修改 ~/.claude。
public enum HookInstaller {
  public static func existingCommands(in entries: [Any]) -> Set<String> {
    var out: Set<String> = []
    func walk(_ value: Any) {
      if let dict = value as? [String: Any] {
        if let cmd = dict["command"] as? String { out.insert(cmd) }
        for (_, v) in dict { walk(v) }
      } else if let arr = value as? [Any] {
        for v in arr { walk(v) }
      }
    }
    walk(entries)
    return out
  }

  public static func merge(existing: [String: Any]?, generated: [String: Any]) -> [String: Any] {
    var merged = existing ?? [:]
    var hooks = (merged["hooks"] as? [String: Any]) ?? [:]
    let genHooks = (generated["hooks"] as? [String: Any]) ?? [:]
    for (event, genValue) in genHooks {
      let genEntries = (genValue as? [Any]) ?? []
      var entries = (hooks[event] as? [Any]) ?? []
      var commands = existingCommands(in: entries)
      for entry in genEntries {
        let newCommands = existingCommands(in: [entry])
        if !newCommands.isEmpty && newCommands.isSubset(of: commands) { continue }
        if let entryDict = entry as? [String: Any],
           let entryHooks = entryDict["hooks"] as? [Any],
           !entryHooks.isEmpty {
          // 同 event 已有相同命令时跳过，保留用户已有 matcher 配置
          let allPresent = entryHooks.allSatisfy { hook in
            guard let h = hook as? [String: Any], let cmd = h["command"] as? String else { return false }
            return commands.contains(cmd)
          }
          if allPresent { continue }
        }
        entries.append(entry)
        commands.formUnion(newCommands)
      }
      hooks[event] = entries
    }
    merged["hooks"] = hooks
    return merged
  }

  public static func canonicalJSON(_ obj: [String: Any]) -> String {
    guard JSONSerialization.isValidJSONObject(obj),
          let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
          let text = String(data: data, encoding: .utf8) else { return "{}\n" }
    return text + "\n"
  }

  /// 行级 unified diff（简单 LCS；仅用于展示变更，不依赖外部 diff 命令）。
  public static func lineDiff(oldText: String, newText: String, oldLabel: String, newLabel: String) -> String {
    if oldText == newText { return "" }
    let a = oldText.isEmpty ? [] : oldText.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    let b = newText.isEmpty ? [] : newText.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    let n = a.count, m = b.count
    if n > 1200 || m > 1200 {
      return "--- \(oldLabel)\n+++ \(newLabel)\n@@ full file changed (too large for line diff) @@\n"
    }
    var dp = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
    if n > 0 && m > 0 {
      for i in stride(from: n - 1, through: 0, by: -1) {
        for j in stride(from: m - 1, through: 0, by: -1) {
          dp[i][j] = a[i] == b[j] ? (dp[i + 1][j + 1] + 1) : max(dp[i + 1][j], dp[i][j + 1])
        }
      }
    }
    var i = 0, j = 0
    var lines: [String] = ["--- \(oldLabel)", "+++ \(newLabel)", "@@ -1,\(n) +1,\(m) @@"]
    while i < n && j < m {
      if a[i] == b[j] {
        lines.append(" " + a[i]); i += 1; j += 1
      } else if dp[i + 1][j] >= dp[i][j + 1] {
        lines.append("-" + a[i]); i += 1
      } else {
        lines.append("+" + b[j]); j += 1
      }
    }
    while i < n { lines.append("-" + a[i]); i += 1 }
    while j < m { lines.append("+" + b[j]); j += 1 }
    return lines.joined(separator: "\n") + "\n"
  }

  /// 预演/安装。confirm=false 时绝不创建备份或改动目标文件。
  public static func install(targetURL: URL, agentPath: String, confirm: Bool, now: Date = Date(), source: String = "claude-code") throws -> HookInstallPreview {
    let target = targetURL.standardizedFileURL
    let fm = FileManager.default
    let exists = fm.fileExists(atPath: target.path)
    var existingDict: [String: Any]? = nil
    var existingText = ""
    if exists {
      guard let data = try? Data(contentsOf: target) else {
        throw HookInstallError.invalidExistingConfig("unreadable")
      }
      guard data.count <= 2 * 1024 * 1024 else {
        throw HookInstallError.invalidExistingConfig("too-large")
      }
      existingText = String(data: data, encoding: .utf8) ?? ""
      if !existingText.isEmpty {
        guard let obj = try? JSONSerialization.jsonObject(with: data), let dict = obj as? [String: Any] else {
          throw HookInstallError.invalidExistingConfig("invalid-json-object")
        }
        existingDict = dict
      }
    } else {
      existingText = ""
    }
    let generated = source == "codex" ? HookGenerator.codexHooksConfig(agentPath: agentPath) : HookGenerator.claudeCodeConfig(agentPath: agentPath)
    let merged = merge(existing: existingDict, generated: generated)
    let mergedText = canonicalJSON(merged)
    let changed = !exists || existingText != mergedText
    let oldLabel = exists ? target.path : "/dev/null"
    let diff = changed ? lineDiff(oldText: existingText, newText: mergedText, oldLabel: oldLabel, newLabel: target.path) : ""
    let backup = fm.fileExists(atPath: target.path) ? URL(fileURLWithPath: target.path + ".bak-\(Int(now.timeIntervalSince1970))") : nil
    if !confirm || !changed {
      return HookInstallPreview(targetPath: target.path, changed: changed, existingText: existingText, mergedText: mergedText, diff: diff, backupPath: backup?.path, wrote: false)
    }
    do {
      try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      if let backup = backup, exists {
        if fm.fileExists(atPath: backup.path) { try? fm.removeItem(at: backup) }
        try fm.copyItem(at: target, to: backup)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
      }
      try Data(mergedText.utf8).write(to: target, options: .atomic)
      try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
    } catch {
      throw HookInstallError.writeFailed(error.localizedDescription)
    }
    return HookInstallPreview(targetPath: target.path, changed: true, existingText: existingText, mergedText: mergedText, diff: diff, backupPath: backup?.path, wrote: true)
  }
}
