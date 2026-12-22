import Foundation

public struct MCPServerConfig: Sendable {
  public var source: String
  public var sessionId: String
  public var project: String
  public var home: URL
  public var socketPath: String?
  public var verbose: Bool

  public init(source: String = "mcp", sessionId: String, project: String, home: URL, socketPath: String? = nil, verbose: Bool = false) {
    self.source = source
    self.sessionId = sessionId
    self.project = project
    self.home = home
    self.socketPath = socketPath
    self.verbose = verbose
  }
}

public enum MCPToolResult: Equatable, Sendable {
  case ok(String)
  case failed(String)
  case unknownTool(String)
}

/// 极简 stdio MCP Server（JSON-RPC 2.0，逐行 JSON）：
/// 支持 initialize / notifications/initialized / ping / tools/list / tools/call；
/// 工具调用内部复用 ConnectorCore 事件协议（AgentEvent + AgentSocketClient/StateFileWriter）。
public final class MCPServer {
  public static let supportedProtocolVersions = ["2025-06-18", "2025-03-26", "2024-11-05"]
  public static let defaultProtocolVersion = "2025-06-18"

  public static let reportStatusToolName = "aijiang_report_status"
  public static let notifyDoneToolName = "aijiang_notify_done"

  public let config: MCPServerConfig
  private let emitter: (AgentEvent) throws -> String

  public init(config: MCPServerConfig, emitter: @escaping (AgentEvent) throws -> String) {
    self.config = config
    self.emitter = emitter
  }

  public convenience init(config: MCPServerConfig) {
    self.init(config: config) { event in
      let outcome = try AgentEventDispatcher.send(
        event: event,
        home: config.home,
        socketPath: config.socketPath,
        noFallback: false
      )
      return outcome.viaSocket ? "本机通道" : "状态文件"
    }
  }

  // MARK: - 工具定义

  public static var toolDefinitions: [[String: Any]] {
    [
      [
        "name": reportStatusToolName,
        "description": "向 AI 酱桌面壁纸上报当前 Agent 工作状态（角色动作、小额气泡与好感度会随之变化）。只发送状态枚举、工具名、项目目录名与可选一行摘要；不要发送 prompt、命令参数、文件内容或密钥。",
        "inputSchema": [
          "type": "object",
          "properties": [
            "state": [
              "type": "string",
              "enum": AgentState.allCases.map { $0.rawValue },
              "description": "thinking 思考中 | running_tool 执行工具 | waiting_approval 等待用户确认 | done 任务完成 | error 出错 | idle 空闲",
            ],
            "tool_name": [
              "type": "string",
              "description": "正在使用的工具名，例如 Bash、Edit（仅 running_tool 时有意义，最长 64 字符）",
            ],
            "project": [
              "type": "string",
              "description": "项目目录名（只保留 basename，不要传完整路径；省略时使用当前工作目录名）",
            ],
            "summary": [
              "type": "string",
              "description": "可选的一行摘要（最长 200 字符）；默认不会显示，需用户在设置中开启「允许任务摘要」",
            ],
          ],
          "required": ["state"],
          "additionalProperties": false,
        ],
      ],
      [
        "name": notifyDoneToolName,
        "description": "通知 AI 酱桌面壁纸「任务完成」：角色播放完成动作、显示完成气泡，并增加好感度经验（默认 +10 XP）。",
        "inputSchema": [
          "type": "object",
          "properties": [
            "summary": [
              "type": "string",
              "description": "可选的一行完成摘要（最长 200 字符）；默认不显示，需用户开启摘要采集",
            ],
            "project": [
              "type": "string",
              "description": "可选项目目录名（只保留 basename）",
            ],
          ],
          "additionalProperties": false,
        ],
      ],
    ]
  }

  // MARK: - 工具执行

  public func executeTool(name: String, arguments: [String: Any], now: Date = Date()) -> MCPToolResult {
    switch name {
    case Self.reportStatusToolName:
      guard let rawState = arguments["state"] as? String, let state = AgentState(rawValue: rawState) else {
        return .failed("参数 state 无效：允许 thinking / running_tool / waiting_approval / done / error / idle")
      }
      return report(state: state, arguments: arguments, now: now)
    case Self.notifyDoneToolName:
      if let s = arguments["summary"], !(s is String), !(s is NSNull) {
        return .failed("参数 summary 必须是字符串")
      }
      return report(state: .done, arguments: arguments, now: now)
    default:
      return .unknownTool(name)
    }
  }

  private func report(state: AgentState, arguments: [String: Any], now: Date) -> MCPToolResult {
    for key in ["tool_name", "project", "summary"] {
      if let value = arguments[key], !(value is String), !(value is NSNull) {
        return .failed("参数 \(key) 必须是字符串")
      }
    }
    let projectRaw: String
    if let p = arguments["project"] as? String, !p.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      projectRaw = p
    } else {
      projectRaw = config.project
    }
    let source = AgentSanitize.source(config.source)
    let session = AgentSanitize.sessionId(config.sessionId)
    guard !source.isEmpty, !session.isEmpty else {
      return .failed("MCP Server 配置无效：source 或 session_id 不合法")
    }
    let event = AgentEvent(
      v: 1,
      source: source,
      sessionId: session,
      state: state,
      project: AgentSanitize.project(projectRaw),
      toolName: AgentSanitize.toolName(arguments["tool_name"] as? String),
      summary: AgentSanitize.summary(arguments["summary"] as? String),
      ts: Int(now.timeIntervalSince1970),
      ttlSec: CodexNotifyMapper.defaultTTL(for: state)
    )
    do {
      let route = try emitter(event)
      let stateText: String
      switch state {
      case .done: stateText = "任务完成"
      case .thinking: stateText = "思考中"
      case .running_tool: stateText = "执行工具"
      case .waiting_approval: stateText = "等待确认"
      case .error: stateText = "出错"
      case .idle: stateText = "空闲"
      }
      var detail = "已上报到 AI 酱壁纸：\(stateText)（来源 \(source)"
      if let tool = event.toolName { detail += "，工具 \(tool)" }
      if !event.project.isEmpty { detail += "，项目 \(event.project)" }
      detail += "）"
      if !route.isEmpty { detail += " · \(route)" }
      return .ok(detail)
    } catch {
      return .failed("上报失败：\(error)")
    }
  }

  // MARK: - JSON-RPC 2.0

  static func encodeLine(_ obj: [String: Any]) -> String {
    guard JSONSerialization.isValidJSONObject(obj),
          let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys, .withoutEscapingSlashes]),
          let text = String(data: data, encoding: .utf8) else {
      return "{\"jsonrpc\":\"2.0\",\"id\":null,\"error\":{\"code\":-32603,\"message\":\"Internal error\"}}"
    }
    return text
  }

  static func resultLine(id: Any, result: [String: Any]) -> String {
    encodeLine(["jsonrpc": "2.0", "id": id, "result": result])
  }

  static func errorLine(id: Any, code: Int, message: String) -> String {
    encodeLine(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])
  }

  /// 处理一行 JSON-RPC 消息；通知（无 id）返回 nil（不输出任何内容）。
  public func handleLine(_ line: String, now: Date = Date()) -> String? {
    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return nil }
    guard trimmed.utf8.count <= AgentLimits.maxMessageBytes * 4 else {
      return Self.errorLine(id: NSNull(), code: -32600, message: "Invalid Request: too large")
    }
    guard let data = trimmed.data(using: .utf8),
          let obj = try? JSONSerialization.jsonObject(with: data, options: []) else {
      return Self.errorLine(id: NSNull(), code: -32700, message: "Parse error")
    }
    guard let dict = obj as? [String: Any] else {
      return Self.errorLine(id: NSNull(), code: -32600, message: "Invalid Request")
    }
    let hasId = dict.keys.contains("id")
    let rawId: Any = dict["id"] ?? NSNull()
    guard let method = dict["method"] as? String, !method.isEmpty else {
      if !hasId { return nil }
      return Self.errorLine(id: rawId, code: -32600, message: "Invalid Request: missing method")
    }
    let params: [String: Any]
    if let p = dict["params"] {
      if let pd = p as? [String: Any] {
        params = pd
      } else if p is NSNull {
        params = [:]
      } else if !hasId {
        return nil
      } else {
        return Self.errorLine(id: rawId, code: -32602, message: "Invalid params")
      }
    } else {
      params = [:]
    }
    // 通知（notifications/initialized、notifications/cancelled 等）不回复、不执行副作用
    guard hasId else { return nil }

    switch method {
    case "initialize":
      let requested = (params["protocolVersion"] as? String) ?? ""
      let chosen = Self.supportedProtocolVersions.contains(requested) ? requested : Self.defaultProtocolVersion
      let result: [String: Any] = [
        "protocolVersion": chosen,
        "capabilities": ["tools": [:]],
        "serverInfo": ["name": "aijiang-agent", "version": AgentCLIVersion.version],
        "instructions": "AI 酱壁纸状态工具：用 aijiang_report_status 上报当前状态（thinking / running_tool / waiting_approval / done / error / idle），用 aijiang_notify_done 在任务完成时通知并增加好感度。只上报状态、工具名与项目目录名，不要发送 prompt、命令参数或文件内容。",
      ]
      return Self.resultLine(id: rawId, result: result)
    case "ping":
      return Self.resultLine(id: rawId, result: [:])
    case "tools/list":
      return Self.resultLine(id: rawId, result: ["tools": Self.toolDefinitions])
    case "tools/call":
      guard let name = params["name"] as? String, !name.isEmpty else {
        return Self.errorLine(id: rawId, code: -32602, message: "Invalid params: missing tool name")
      }
      let args: [String: Any]
      if let rawArgs = params["arguments"], !(rawArgs is NSNull) {
        guard let d = rawArgs as? [String: Any] else {
          return Self.errorLine(id: rawId, code: -32602, message: "Invalid params: arguments must be an object")
        }
        args = d
      } else {
        args = [:]
      }
      if config.verbose {
        FileHandle.standardError.write(Data("aijiang-agent mcp: tools/call \(name)\n".utf8))
      }
      switch executeTool(name: name, arguments: args, now: now) {
      case .ok(let text):
        return Self.resultLine(id: rawId, result: ["content": [["type": "text", "text": text]], "isError": false])
      case .failed(let text):
        return Self.resultLine(id: rawId, result: ["content": [["type": "text", "text": text]], "isError": true])
      case .unknownTool(let n):
        return Self.errorLine(id: rawId, code: -32602, message: "Unknown tool: \(n)")
      }
    case "notifications/initialized", "notifications/cancelled":
      return nil
    default:
      return Self.errorLine(id: rawId, code: -32601, message: "Method not found: \(method)")
    }
  }
}
