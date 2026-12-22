import Foundation

/// Codex CLI `notify` 事件载荷。
/// Codex 在 `notify = [...]`  argv 末尾追加一个 JSON 参数，字段：
/// `type`（目前只有 agent-turn-complete）、`thread-id`、`turn-id`、`cwd`、`client`、
/// `input-messages`、`last-assistant-message`（见 OpenAI Codex 配置文档）。
/// 隐私边界：只读取白名单字段 type / thread-id / turn-id / cwd / client；
/// input-messages 与 last-assistant-message 属于用户/模型内容，一律不读取、不保存、不记录。
public struct CodexNotifyPayload: Equatable, Sendable {
  public var type: String?
  public var threadId: String?
  public var turnId: String?
  public var cwd: String?
  public var client: String?

  public init(type: String? = nil, threadId: String? = nil, turnId: String? = nil, cwd: String? = nil, client: String? = nil) {
    self.type = type
    self.threadId = threadId
    self.turnId = turnId
    self.cwd = cwd
    self.client = client
  }

  public static func parse(data: Data, maxBytes: Int = 1024 * 1024) -> CodexNotifyPayload? {
    guard !data.isEmpty, data.count <= maxBytes else { return nil }
    guard let obj = try? JSONSerialization.jsonObject(with: data, options: []), let dict = obj as? [String: Any] else {
      return nil
    }
    func str(_ keys: String...) -> String? {
      for key in keys {
        if let s = dict[key] as? String {
          let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
          if !t.isEmpty { return t }
        }
      }
      return nil
    }
    return CodexNotifyPayload(
      type: str("type", "event"),
      threadId: str("thread-id", "thread_id"),
      turnId: str("turn-id", "turn_id"),
      cwd: str("cwd"),
      client: str("client")
    )
  }
}

/// Codex 事件类型 → AI 酱内部状态。
public enum CodexNotifyMapper {
  /// 目前 Codex notify 唯一的官方事件是 agent-turn-complete；其余为面向未来/手动调用的兼容映射。
  public static let supportedTypes: [(type: String, state: AgentState, note: String)] = [
    ("agent-turn-complete", .done, "一轮任务完成（Codex notify 官方事件）"),
    ("session-end", .idle, "会话结束"),
    ("turn-aborted", .idle, "回合被中断/取消"),
    ("approval-requested", .waiting_approval, "等待用户确认"),
  ]

  public static func state(forType raw: String?) -> AgentState? {
    guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !raw.isEmpty else { return nil }
    switch raw {
    case "agent-turn-complete", "turn-complete", "task-complete":
      return .done
    case "approval-requested", "permission-requested":
      return .waiting_approval
    case "turn-start", "turn-started", "agent-turn-start":
      return .thinking
    case "session-end", "turn-aborted", "turn-interrupted", "interrupted":
      return .idle
    case "error", "turn-error":
      return .error
    default:
      return nil
    }
  }

  /// 默认 TTL 与 hook 映射一致：done 8s / idle 5s / waiting 120s。
  public static func defaultTTL(for state: AgentState) -> Int {
    ClaudeHookMapper.defaultTTL(for: state)
  }

  /// Codex config.toml 顶层 `notify` 的 argv 数组（Codex 会在末尾追加事件 JSON）。
  public static func notifyArguments(agentPath: String) -> [String] {
    [agentPath, "emit", "--source", "codex", "--event", "agent-turn-complete"]
  }

  /// TOML 基本字符串转义（路径含空格/引号/反斜杠时保持合法）。
  public static func tomlString(_ value: String) -> String {
    var out = "\""
    for scalar in value.unicodeScalars {
      switch scalar {
      case "\\": out += "\\\\"
      case "\"": out += "\\\""
      case "\n": out += "\\n"
      case "\r": out += "\\r"
      case "\t": out += "\\t"
      default:
        if scalar.value < 0x20 || scalar.value == 0x7F {
          out += String(format: "\\u%04X", scalar.value)
        } else {
          out.unicodeScalars.append(scalar)
        }
      }
    }
    out += "\""
    return out
  }

  public static func notifyTOML(agentPath: String) -> String {
    "notify = [" + notifyArguments(agentPath: agentPath).map(tomlString).joined(separator: ", ") + "]"
  }

  /// 解析单行 TOML 字符串数组（足够识别用户现有的 notify）；失败返回 nil。
  public static func parseStringArray(_ raw: String) -> [String]? {
    var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if let eq = t.firstIndex(of: "="), t[..<eq].trimmingCharacters(in: .whitespaces) == "notify" {
      t = t[t.index(after: eq)...].trimmingCharacters(in: .whitespacesAndNewlines)
    }
    guard t.hasPrefix("["), t.hasSuffix("]") else { return nil }
    let inner = String(t.dropFirst().dropLast())
    var result: [String] = []
    var current = String.UnicodeScalarView()
    var inString = false
    var escaped = false
    var sawString = false
    var afterString = false
    for scalar in inner.unicodeScalars {
      if inString {
        if escaped {
          switch scalar {
          case "n": current.append("\n")
          case "r": current.append("\r")
          case "t": current.append("\t")
          case "\\": current.append("\\")
          case "\"": current.append("\"")
          default: current.append(scalar)
          }
          escaped = false
        } else if scalar == "\\" {
          escaped = true
        } else if scalar == "\"" {
          result.append(String(current))
          current = String.UnicodeScalarView()
          inString = false
          afterString = true
        } else {
          current.append(scalar)
        }
      } else if scalar == "\"" {
        inString = true
        sawString = true
        afterString = false
      } else if scalar == " " || scalar == "\t" || scalar == "," {
        continue
      } else if scalar == "#" {
        break
      } else {
        return nil
      }
    }
    guard !inString, escaped == false else { return nil }
    if !sawString && !inner.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
    _ = afterString
    return result
  }
}

public enum CodexConfigInstallError: Error, CustomStringConvertible {
  case unreadable(String)
  case tooLarge
  case writeFailed(String)

  public var description: String {
    switch self {
    case .unreadable(let s): return "config.toml unreadable: \(s)"
    case .tooLarge: return "config.toml too large (limit 2 MB)"
    case .writeFailed(let s): return "write failed: \(s)"
    }
  }
}

public struct CodexConfigInstallPreview {
  public let targetPath: String
  public let changed: Bool
  /// 现有顶层 notify 与 AI 酱不同：默认不覆盖，只有显式 --replace 才替换。
  public let conflict: Bool
  public let existingNotifyLine: String?
  public let existingText: String
  public let mergedText: String
  public let diff: String
  public let backupPath: String?
  public let wrote: Bool
}

/// Codex ~/.codex/config.toml 的顶层 notify 合并器：
/// 默认只预览 diff；只有显式 confirm 才先备份（.bak-<ts>，0600）再原子写入；
/// 遇到用户已有的其他 notify 默认报告冲突、不覆盖（需要 --replace）。
public enum CodexConfigInstaller {
  public struct MergeResult {
    public let text: String
    public let changed: Bool
    public let conflict: Bool
    public let existingLine: String?
  }

  static func isTopLevelNotifyLine(_ line: String) -> Bool {
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    if trimmed.isEmpty || trimmed.hasPrefix("#") { return false }
    guard let eq = trimmed.firstIndex(of: "=") else { return false }
    let key = trimmed[..<eq].trimmingCharacters(in: .whitespaces)
    return key == "notify"
  }

  static func completeness(_ line: String) -> Bool {
    // 粗略判断单行数组是否闭合（忽略字符串内的括号）
    var depth = 0
    var inString = false
    var escaped = false
    for scalar in line.unicodeScalars {
      if inString {
        if escaped { escaped = false }
        else if scalar == "\\" { escaped = true }
        else if scalar == "\"" { inString = false }
      } else if scalar == "\"" {
        inString = true
      } else if scalar == "[" {
        depth += 1
      } else if scalar == "]" {
        depth -= 1
      }
    }
    return !inString && depth <= 0
  }

  public static func merge(existingText: String, agentPath: String) -> MergeResult {
    let newLine = CodexNotifyMapper.notifyTOML(agentPath: agentPath)
    let wanted = CodexNotifyMapper.notifyArguments(agentPath: agentPath)
    let lines = existingText.components(separatedBy: "\n")
    var inTable = false
    var existingIndex: Int? = nil
    var existingLine: String? = nil
    var existingComplete = true
    for (i, line) in lines.enumerated() {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      if trimmed.hasPrefix("[") {
        inTable = true
        continue
      }
      if !inTable, isTopLevelNotifyLine(line) {
        existingIndex = i
        existingLine = line
        existingComplete = completeness(line)
        break
      }
    }
    if let idx = existingIndex, let old = existingLine {
      if existingComplete, let eq = old.firstIndex(of: "=") {
        let rhs = String(old[old.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
        if let parsed = CodexNotifyMapper.parseStringArray(rhs), parsed == wanted {
          return MergeResult(text: existingText, changed: false, conflict: false, existingLine: old)
        }
      }
      var out = lines
      out[idx] = newLine
      return MergeResult(text: out.joined(separator: "\n"), changed: true, conflict: true, existingLine: old)
    }
    // 没有顶层 notify：插到文件最前面（一定位于所有 [table] 之前）
    let merged: String
    if existingText.isEmpty {
      merged = newLine + "\n"
    } else if existingText.hasSuffix("\n") || existingText.hasSuffix("\r") {
      merged = newLine + "\n" + existingText
    } else {
      merged = newLine + "\n" + existingText + "\n"
    }
    return MergeResult(text: merged, changed: true, conflict: false, existingLine: nil)
  }

  public static func install(
    targetURL: URL,
    agentPath: String,
    confirm: Bool,
    replace: Bool = false,
    now: Date = Date()
  ) throws -> CodexConfigInstallPreview {
    let target = targetURL.standardizedFileURL
    let fm = FileManager.default
    let exists = fm.fileExists(atPath: target.path)
    var existingText = ""
    if exists {
      var isDir: ObjCBool = false
      guard fm.fileExists(atPath: target.path, isDirectory: &isDir), !isDir.boolValue else {
        throw CodexConfigInstallError.unreadable("not-a-file")
      }
      guard let data = try? Data(contentsOf: target) else {
        throw CodexConfigInstallError.unreadable("read-failed")
      }
      guard data.count <= 2 * 1024 * 1024 else { throw CodexConfigInstallError.tooLarge }
      existingText = String(data: data, encoding: .utf8) ?? ""
    }
    let merged = merge(existingText: existingText, agentPath: agentPath)
    let oldLabel = exists ? target.path : "/dev/null"
    let diff = merged.changed ? HookInstaller.lineDiff(oldText: existingText, newText: merged.text, oldLabel: oldLabel, newLabel: target.path) : ""
    let backup = exists ? URL(fileURLWithPath: target.path + ".bak-\(Int(now.timeIntervalSince1970))") : nil
    let blockedByConflict = merged.conflict && !replace
    if !confirm || !merged.changed || blockedByConflict {
      return CodexConfigInstallPreview(
        targetPath: target.path, changed: merged.changed, conflict: merged.conflict,
        existingNotifyLine: merged.existingLine, existingText: existingText, mergedText: merged.text,
        diff: diff, backupPath: backup?.path, wrote: false
      )
    }
    do {
      try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      if let backup = backup, exists {
        if fm.fileExists(atPath: backup.path) { try? fm.removeItem(at: backup) }
        try fm.copyItem(at: target, to: backup)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
      }
      try Data(merged.text.utf8).write(to: target, options: .atomic)
      try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
    } catch {
      throw CodexConfigInstallError.writeFailed(error.localizedDescription)
    }
    return CodexConfigInstallPreview(
      targetPath: target.path, changed: true, conflict: merged.conflict,
      existingNotifyLine: merged.existingLine, existingText: existingText, mergedText: merged.text,
      diff: diff, backupPath: backup?.path, wrote: true
    )
  }
}
