import Foundation

/// Agent 工作状态（PLAN 4.1 事件 Schema）。
public enum AgentState: String, Codable, CaseIterable, Sendable {
  case thinking
  case running_tool
  case waiting_approval
  case done
  case error
  case idle

  /// 聚合优先级：等待确认/报错（需要用户注意）最高，其次执行工具/思考，最后完成/空闲。
  public var priority: Int {
    switch self {
    case .error: return 60
    case .waiting_approval: return 55
    case .running_tool: return 40
    case .thinking: return 30
    case .done: return 20
    case .idle: return 10
    }
  }

  public var isAttention: Bool { self == .waiting_approval || self == .error }
  public var isWorking: Bool { self == .thinking || self == .running_tool || self == .waiting_approval }
  public var isActive: Bool { self != .idle }
}

public struct AgentEvent: Codable, Equatable, Sendable {
  public var v: Int
  public var source: String
  public var sessionId: String
  public var state: AgentState
  public var project: String
  public var toolName: String?
  public var summary: String?
  public var ts: Int
  public var ttlSec: Int

  enum CodingKeys: String, CodingKey {
    case v, source
    case sessionId = "session_id"
    case state
    case project
    case toolName = "tool_name"
    case summary
    case ts
    case ttlSec = "ttl_sec"
  }

  public init(v: Int = 1, source: String, sessionId: String, state: AgentState, project: String, toolName: String? = nil, summary: String? = nil, ts: Int, ttlSec: Int) {
    self.v = v
    self.source = source
    self.sessionId = sessionId
    self.state = state
    self.project = project
    self.toolName = toolName
    self.summary = summary
    self.ts = ts
    self.ttlSec = ttlSec
  }

  public var expiresAt: Date {
    Date(timeIntervalSince1970: Double(ts + ttlSec))
  }

  public func isExpired(now: Date) -> Bool {
    expiresAt <= now
  }
}

public enum AgentValidationError: Error, Equatable, CustomStringConvertible, Sendable {
  case tooLarge
  case invalidJSON
  case unsupportedVersion
  case missingField(String)
  case invalidField(String)

  public var description: String {
    switch self {
    case .tooLarge: return "too-large"
    case .invalidJSON: return "invalid-json"
    case .unsupportedVersion: return "unsupported-version"
    case .missingField(let f): return "missing-\(f)"
    case .invalidField(let f): return "invalid-\(f)"
    }
  }
}

public enum AgentLimits {
  public static let maxMessageBytes = 16 * 1024
  public static let defaultTTLSec = 120
  public static let minTTLSec = 1
  public static let maxTTLSec = 3600
  public static let maxSummaryChars = 200
  public static let maxSessionChars = 128
  public static let maxSourceChars = 32
  public static let maxProjectChars = 64
  public static let maxToolChars = 64
}

/// 字段清洗与隐私边界：只保留状态枚举、工具名、项目目录名、时间戳；summary 需显式允许。
public enum AgentSanitize {
  public static func source(_ raw: String) -> String {
    let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789._-")
    let filtered = String(lower.filter { allowed.contains($0) })
    return String(filtered.prefix(AgentLimits.maxSourceChars))
  }

  public static func sessionId(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._:-")
    let filtered = String(trimmed.filter { allowed.contains($0) })
    return String(filtered.prefix(AgentLimits.maxSessionChars))
  }

  public static func project(_ raw: String) -> String {
    // 只保留目录名（basename），绝不保留完整路径
    let unified = raw.replacingOccurrences(of: "\\", with: "/")
    let parts = unified.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
    var base = parts.last ?? ""
    if base == "." || base == ".." { base = "" }
    base = base.trimmingCharacters(in: .whitespacesAndNewlines)
    base = stripControl(base)
    return String(base.prefix(AgentLimits.maxProjectChars))
  }

  public static func toolName(_ raw: String?) -> String? {
    guard let raw = raw else { return nil }
    let t = stripControl(raw.trimmingCharacters(in: .whitespacesAndNewlines))
    guard !t.isEmpty else { return nil }
    return String(t.prefix(AgentLimits.maxToolChars))
  }

  public static func summary(_ raw: String?) -> String? {
    guard let raw = raw else { return nil }
    let collapsed = raw.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
    let t = stripControl(collapsed.trimmingCharacters(in: .whitespacesAndNewlines))
    guard !t.isEmpty else { return nil }
    return String(t.prefix(AgentLimits.maxSummaryChars))
  }

  public static func fileComponent(_ raw: String) -> String {
    let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
    let filtered = String(raw.map { allowed.contains($0) ? $0 : "_" })
    let trimmed = String(filtered.prefix(64))
    return trimmed.isEmpty ? "default" : trimmed
  }

  private static func stripControl(_ s: String) -> String {
    var out = String.UnicodeScalarView()
    for scalar in s.unicodeScalars where !(scalar.value < 0x20 || scalar.value == 0x7F) {
      out.append(scalar)
    }
    return String(out)
  }
}

/// 事件校验器：只解析白名单字段，忽略未知字段；默认丢弃 summary；限制消息大小与字段长度。
public enum AgentEventValidator {
  private static func cfBool(_ value: Any) -> Bool {
    guard let n = value as? NSNumber else { return false }
    return CFGetTypeID(n) == CFBooleanGetTypeID()
  }

  private static func intValue(_ value: Any?) -> Int? {
    guard let value = value else { return nil }
    if cfBool(value) { return nil }
    if let n = value as? NSNumber {
      let d = n.doubleValue
      guard d.isFinite, d.rounded() == d else { return nil }
      return Int(d)
    }
    if let i = value as? Int { return i }
    return nil
  }

  public static func validate(data: Data, now: Date = Date(), captureSummary: Bool = false, maxBytes: Int = AgentLimits.maxMessageBytes) throws -> AgentEvent {
    guard data.count <= maxBytes else { throw AgentValidationError.tooLarge }
    guard let obj = try? JSONSerialization.jsonObject(with: data, options: []), let dict = obj as? [String: Any] else {
      throw AgentValidationError.invalidJSON
    }
    guard let v = intValue(dict["v"]) else { throw AgentValidationError.invalidField("v") }
    guard v == 1 else { throw AgentValidationError.unsupportedVersion }

    guard let rawSource = dict["source"] as? String else { throw AgentValidationError.invalidField("source") }
    let source = AgentSanitize.source(rawSource)
    guard !source.isEmpty, source == rawSource.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
      throw AgentValidationError.invalidField("source")
    }

    guard let rawSession = dict["session_id"] as? String else { throw AgentValidationError.invalidField("session_id") }
    let sessionId = AgentSanitize.sessionId(rawSession)
    guard !sessionId.isEmpty, sessionId == rawSession.trimmingCharacters(in: .whitespacesAndNewlines) else {
      throw AgentValidationError.invalidField("session_id")
    }

    guard let rawState = dict["state"] as? String, let state = AgentState(rawValue: rawState) else {
      throw AgentValidationError.invalidField("state")
    }

    guard let rawTs = dict["ts"].flatMap(intValue) else { throw AgentValidationError.invalidField("ts") }
    let nowSec = Int(now.timeIntervalSince1970)
    guard rawTs >= 0 else { throw AgentValidationError.invalidField("ts") }
    // 未来时间最多容忍 5 分钟，避免异常时间戳导致会话永不过期
    let ts = rawTs > nowSec + 300 ? nowSec : rawTs

    let ttlRaw = dict["ttl_sec"].flatMap(intValue) ?? AgentLimits.defaultTTLSec
    guard ttlRaw > 0 else { throw AgentValidationError.invalidField("ttl_sec") }
    let ttl = max(AgentLimits.minTTLSec, min(AgentLimits.maxTTLSec, ttlRaw))

    let project = AgentSanitize.project((dict["project"] as? String) ?? "")
    let toolName = AgentSanitize.toolName(dict["tool_name"] as? String)
    // summary 只有在宿主配置显式开启时才保留；否则忽略（不存储、不下发、不写日志）
    let summary = captureSummary ? AgentSanitize.summary(dict["summary"] as? String) : nil

    return AgentEvent(v: 1, source: source, sessionId: sessionId, state: state, project: project, toolName: toolName, summary: summary, ts: ts, ttlSec: ttl)
  }
}

public struct AggregatedAgentState: Equatable, Sendable {
  public var state: AgentState
  public var activeCount: Int
  public var sessionCount: Int
  public var label: String
  public var summary: String?
  public var updatedAt: Int
  public var topSource: String
  public var topSession: String
  public var topProject: String
  public var topTool: String?

  public init(state: AgentState = .idle, activeCount: Int = 0, sessionCount: Int = 0, label: String = "", summary: String? = nil, updatedAt: Int = 0, topSource: String = "", topSession: String = "", topProject: String = "", topTool: String? = nil) {
    self.state = state
    self.activeCount = activeCount
    self.sessionCount = sessionCount
    self.label = label
    self.summary = summary
    self.updatedAt = updatedAt
    self.topSource = topSource
    self.topSession = topSession
    self.topProject = topProject
    self.topTool = topTool
  }
}

/// 多会话聚合（纯逻辑）：过期清理 + 最高优先级选择 + 多任务聚合标签。
public struct AgentAggregator: Sendable {
  struct Record: Sendable {
    var key: String
    var event: AgentEvent
    var expiresAt: Date
  }

  private var sessions: [String: Record] = [:]

  public init() {}

  /// 写入/更新会话；返回事件是否确实变化（用于 done 经验去重）。
  @discardableResult
  public mutating func upsert(key: String, event: AgentEvent, expiresAt: Date) -> Bool {
    if let old = sessions[key], old.event == event, old.expiresAt == expiresAt {
      return false
    }
    let changed = sessions[key]?.event != event
    sessions[key] = Record(key: key, event: event, expiresAt: expiresAt)
    return changed
  }

  @discardableResult
  public mutating func remove(key: String) -> Bool {
    sessions.removeValue(forKey: key) != nil
  }

  @discardableResult
  public mutating func prune(now: Date) -> Bool {
    let before = sessions.count
    sessions = sessions.filter { $0.value.expiresAt > now }
    return sessions.count != before
  }

  public func keys(withPrefix prefix: String) -> [String] {
    sessions.keys.filter { $0.hasPrefix(prefix) }
  }

  public func sessionState(key: String) -> AgentState? {
    sessions[key]?.event.state
  }

  public func sessionCount() -> Int { sessions.count }

  public func aggregate(now: Date) -> AggregatedAgentState {
    let active = sessions.values.filter { $0.expiresAt > now && $0.event.state != .idle }
    guard !active.isEmpty else { return AggregatedAgentState() }
    let sorted = active.sorted { a, b in
      if a.event.state.priority != b.event.state.priority { return a.event.state.priority > b.event.state.priority }
      if a.event.ts != b.event.ts { return a.event.ts > b.event.ts }
      return a.key < b.key
    }
    let top = sorted[0]
    let state = top.event.state
    let working = active.filter { $0.event.state.isWorking }.count
    var label: String
    switch state {
    case .thinking:
      label = "思考中"
    case .running_tool:
      label = top.event.toolName?.isEmpty == false ? (top.event.toolName ?? "工具执行中") : "工具执行中"
    case .waiting_approval:
      label = "等待确认"
    case .done:
      label = "任务完成"
    case .error:
      label = "出错了"
    case .idle:
      label = ""
    }
    if working >= 2 && (state == .thinking || state == .running_tool) {
      label = "\(working) 个任务进行中"
    } else if working >= 2 && state.isAttention {
      label += " · \(working) 个任务"
    }
    return AggregatedAgentState(
      state: state,
      activeCount: working,
      sessionCount: active.count,
      label: label,
      summary: top.event.summary,
      updatedAt: top.event.ts,
      topSource: top.event.source,
      topSession: top.event.sessionId,
      topProject: top.event.project,
      topTool: top.event.toolName
    )
  }
}
