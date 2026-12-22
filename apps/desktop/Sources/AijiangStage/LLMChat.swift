import Foundation
import Security

// MARK: - 迭代 10：LLM 对话增强（默认关闭；API Key 只存 macOS 钥匙串；仅请求用户自配的 OpenAI 兼容端点）
// 隐私边界：发往端点的内容只有 人设 prompt + 当前时间/状态/活动/好感度等级/触发方式/最近话题分类；
// 不发送 Agent 内容、文件与路径、项目名、聊天记录或任何系统信息。日志只记长度/状态/耗时，不记 Key、不记回复正文。

struct LLMUserConfig: Codable, Equatable {
  /// 总开关：默认关闭（false / 缺省）；只有显式开启后才会发起网络请求
  var enabled: Bool?
  /// OpenAI 兼容 Base URL（https://…；本地模型/测试允许 http://127.0.0.1 / http://localhost）
  var baseURL: String?
  /// 模型名（如 gpt-4o-mini）
  var model: String?
  /// 角色人设 prompt（≤1000 字；缺省用内置默认人设）
  var persona: String?
  /// 温度 0...2（缺省 0.8）
  var temperature: Double?
  /// 每小时最多调用次数 1...120（缺省 20）；与气泡冷却共同限流
  var maxCallsPerHour: Int?
}

enum LLMDefaults {
  static let enabled = false
  static let temperature = 0.8
  static let maxCallsPerHour = 20
  static let maxPersonaLength = 1000
  static let maxModelLength = 128
  static let maxBaseURLLength = 512
  static let maxKeyLength = 4096
  static let maxReplyLength = 160
  static let maxTokens = 80
  static let requestTimeoutSec: TimeInterval = 5.0
  static let testTimeoutSec: TimeInterval = 8.0
  static let failureBackoffSec: TimeInterval = 30.0
  static let hourlyWindowSec: TimeInterval = 3600.0
  static let maxResponseBytes = 256 * 1024
  static let defaultPersona = "你是住在用户桌面上的 AI 少女「小酱」，温柔、机灵、有点小傲娇，说话简短口语化，像朋友一样陪伴用户。"
}

// MARK: - 配置规范化（ConfigStore schema v5）

enum LLMConfigNormalizer {
  static func normalize(_ input: LLMUserConfig?) -> LLMUserConfig? {
    guard let input = input else { return nil }
    var out = LLMUserConfig()
    out.enabled = input.enabled
    if let rawURL = input.baseURL {
      let t = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
      // 非法/非 https（非本机）地址直接丢弃，避免配置文件残留危险值
      out.baseURL = (t.isEmpty || LLMEndpoint.normalizeBaseURL(t) == nil) ? nil : t
    }
    if let rawModel = input.model {
      let t = rawModel.trimmingCharacters(in: .whitespacesAndNewlines)
      let cleaned = t.count > LLMDefaults.maxModelLength ? String(t.prefix(LLMDefaults.maxModelLength)) : t
      out.model = cleaned.isEmpty ? nil : cleaned
    }
    if let rawPersona = input.persona {
      let t = rawPersona.trimmingCharacters(in: .whitespacesAndNewlines)
      out.persona = t.isEmpty ? nil : String(t.prefix(LLMDefaults.maxPersonaLength))
    }
    if let t = input.temperature { out.temperature = max(0.0, min(2.0, t)) }
    if let n = input.maxCallsPerHour { out.maxCallsPerHour = max(1, min(120, n)) }
    return out
  }

  static func persona(_ cfg: LLMUserConfig?) -> String {
    let p = (cfg?.persona ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return p.isEmpty ? LLMDefaults.defaultPersona : p
  }

  static func temperature(_ cfg: LLMUserConfig?) -> Double {
    max(0.0, min(2.0, cfg?.temperature ?? LLMDefaults.temperature))
  }

  static func maxCallsPerHour(_ cfg: LLMUserConfig?) -> Int {
    max(1, min(120, cfg?.maxCallsPerHour ?? LLMDefaults.maxCallsPerHour))
  }

  /// 渲染层是否应把「偶尔说话 / 点击」交给 LLM：开关开启 + 端点合法 + 模型名非空（Key 可空，兼容本地无鉴权模型）。
  static func isActive(_ cfg: LLMUserConfig?) -> Bool {
    guard let cfg = cfg, cfg.enabled == true else { return false }
    guard let base = cfg.baseURL, LLMEndpoint.endpointURL(forBase: base) != nil else { return false }
    let model = (cfg.model ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return !model.isEmpty
  }
}

// MARK: - 端点校验（仅 https，或显式本机回环用于本地模型/测试）

enum LLMEndpoint {
  static let localHosts: Set<String> = ["localhost", "127.0.0.1", "::1"]
  static let chatCompletionsSuffix = "/chat/completions"

  /// 返回规范化后的完整 chat/completions 端点；不合法返回 nil。
  /// - 仅 https://；http:// 只允许 localhost / 127.0.0.1 / ::1（本地模型或测试）
  /// - 拒绝 URL 内嵌用户名/密码、空白/控制字符、超长、非法端口
  /// - Base URL 以 /v1 结尾时自动补 /chat/completions；已是 …/chat/completions 则保持
  static func normalizeBaseURL(_ raw: String) -> String? {
    let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty, t.count <= LLMDefaults.maxBaseURLLength else { return nil }
    if t.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F || CharacterSet.whitespaces.contains($0) }) {
      return nil
    }
    guard let comps = URLComponents(string: t) else { return nil }
    guard let scheme = comps.scheme?.lowercased(), let host = comps.host?.lowercased(), !host.isEmpty else { return nil }
    guard comps.user == nil && comps.password == nil else { return nil }
    if scheme == "https" {
      // ok
    } else if scheme == "http", localHosts.contains(host) {
      // 仅本机回环
    } else {
      return nil
    }
    if let port = comps.port, !(1...65535).contains(port) { return nil }
    var path = comps.path
    while path.hasSuffix("/") { path.removeLast() }
    if !path.hasSuffix(chatCompletionsSuffix) {
      path += chatCompletionsSuffix
    }
    var out = URLComponents()
    out.scheme = scheme
    out.host = host
    out.port = comps.port
    out.path = path
    out.query = comps.query
    guard let str = out.string, str.count <= LLMDefaults.maxBaseURLLength + 32 else { return nil }
    return str
  }

  static func endpointURL(forBase raw: String) -> URL? {
    guard let s = normalizeBaseURL(raw) else { return nil }
    return URL(string: s)
  }
}

// MARK: - Keychain（Security framework；San 前缀 org.aijiang.；不写配置文件/日志）

struct LLMKeychain {
  static let defaultService = "org.aijiang.wallpaper.llm"
  static let account = "openai-compatible-api-key"
  let service: String
  let account: String

  init(service: String = LLMKeychain.defaultService, account: String = LLMKeychain.account) {
    let trimmed = service.trimmingCharacters(in: .whitespacesAndNewlines)
    self.service = trimmed.hasPrefix("org.aijiang.") ? trimmed : LLMKeychain.defaultService
    self.account = account
  }

  private var baseQuery: [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
  }

  var hasKey: Bool {
    (read()?.isEmpty == false)
  }

  /// 只读取出 Key 值（仅用于拼 Authorization 请求头），不打印/不落盘。
  func read() -> String? {
    var q = baseQuery
    q[kSecReturnData as String] = true
    q[kSecMatchLimit as String] = kSecMatchLimitOne
    var out: CFTypeRef?
    let st = SecItemCopyMatching(q as CFDictionary, &out)
    guard st == errSecSuccess, let data = out as? Data, let s = String(data: data, encoding: .utf8) else { return nil }
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    return t.isEmpty ? nil : t
  }

  @discardableResult
  func save(_ raw: String) -> Bool {
    let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !key.isEmpty, key.count <= LLMDefaults.maxKeyLength else { return false }
    let data = Data(key.utf8)
    var addQ = baseQuery
    addQ[kSecValueData as String] = data
    var st = SecItemAdd(addQ as CFDictionary, nil)
    if st == errSecDuplicateItem {
      let attrs: [String: Any] = [kSecValueData as String: data]
      st = SecItemUpdate(baseQuery as CFDictionary, attrs as CFDictionary)
    }
    return st == errSecSuccess
  }

  @discardableResult
  func delete() -> Bool {
    let st = SecItemDelete(baseQuery as CFDictionary)
    return st == errSecSuccess || st == errSecItemNotFound
  }
}

// MARK: - 上下文白名单（只允许非敏感字段；分类映射为固定中文标签）

struct LLMContext: Equatable {
  var trigger: String      // occasional | click
  var category: String     // 白名单分类原始键（仅用于映射）
  var hour: Int
  var minute: Int
  var hostReason: String   // standby / battery / idle / paused / occluded / locked / disabled
  var activityTitle: String
  var affectionLevel: Int
  var recentTopic: String  // 固定中文标签（不包含台词文本/Agent 内容）
}

enum LLMContextSanitizer {
  static let triggers: Set<String> = ["occasional", "click"]

  static func triggerLabel(_ trigger: String) -> String {
    trigger == "click" ? "被用户轻轻戳了一下" : "自己偶尔想说句话"
  }

  static func timeOfDayLabel(hour: Int) -> String {
    switch hour {
    case 5..<8: return "清晨"
    case 8..<12: return "上午"
    case 12..<14: return "中午"
    case 14..<18: return "下午"
    case 18..<20: return "傍晚"
    case 20..<23: return "夜晚"
    default: return "深夜"
    }
  }

  static func hostStateLabel(_ reason: String) -> String {
    switch reason {
    case "standby": return "在桌面待机陪伴"
    case "battery": return "在用电池省电陪伴"
    case "idle": return "安静休息中"
    case "paused": return "动画暂停中"
    case "occluded": return "被窗口挡住"
    case "locked": return "锁屏中"
    case "disabled": return "已停用"
    default: return "在桌面待机陪伴"
    }
  }

  static func sanitizeCategory(_ raw: String) -> String {
    let t = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard t.count <= 24, t.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }) else { return "standby" }
    return t.isEmpty ? "standby" : t
  }

  /// 只保留白名单分类 → 固定中文话题标签；log_unknown 一律归为「日常闲聊」。
  static func topicLabel(category: String) -> String {
    switch sanitizeCategory(category) {
    case "standby": return "日常闲聊"
    case "night": return "夜晚陪伴"
    case "idle": return "安静待着"
    case "battery": return "省电陪伴"
    case "click": return "被戳一下"
    case "levelup": return "升级开心"
    case "llm": return "聊天"
    case let c where c.hasPrefix("schedule_"): return "日常活动"
    case let c where c.hasPrefix("agent_"): return "陪你工作"
    default: return "日常闲聊"
    }
  }
}

// MARK: - 请求构造（OpenAI 兼容 /v1/chat/completions）

struct LLMHeader: Equatable {
  let name: String
  let value: String
}

struct LLMBuiltRequest: Equatable {
  let url: URL
  let headers: [LLMHeader]
  let body: Data
  let timeoutSec: TimeInterval
  let model: String
  let maxTokens: Int

  func headerValue(_ name: String) -> String? {
    let lower = name.lowercased()
    return headers.first(where: { $0.name.lowercased() == lower })?.value
  }
}

enum LLMPromptBuilder {
  /// 明确列出会发送给端点的字段（设置页展示与日志 fields 共用同一份清单）。
  static let sentFieldNames: [String] = [
    "model",
    "messages[system] = 角色人设 prompt + 当前情境（时间/状态/活动/好感度等级/最近话题/触发方式）",
    "messages[user] = 一句短台词生成指令",
    "max_tokens",
    "temperature",
    "stream=false",
  ]

  static func configError(baseURL: String, model: String) -> String? {
    let base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
    let m = model.trimmingCharacters(in: .whitespacesAndNewlines)
    if base.isEmpty { return "请先填写 Base URL（OpenAI 兼容接口，例如 https://api.openai.com/v1）" }
    if LLMEndpoint.normalizeBaseURL(base) == nil {
      return "Base URL 需要使用 https://（本地模型可用 http://127.0.0.1 或 http://localhost）"
    }
    if m.isEmpty { return "请填写模型名称（例如 gpt-4o-mini）" }
    if m.count > LLMDefaults.maxModelLength { return "模型名称过长（最多 \(LLMDefaults.maxModelLength) 个字符）" }
    return nil
  }

  static func contextBlock(_ ctx: LLMContext) -> String {
    var lines: [String] = []
    let hh = String(format: "%02d", max(0, min(23, ctx.hour)))
    let mm = String(format: "%02d", max(0, min(59, ctx.minute)))
    lines.append("当前时间：\(hh):\(mm)（\(LLMContextSanitizer.timeOfDayLabel(hour: ctx.hour))）")
    lines.append("你现在的状态：\(LLMContextSanitizer.hostStateLabel(ctx.hostReason))；正在做：\(ctx.activityTitle)")
    lines.append("对用户的好感度：Lv.\(max(1, ctx.affectionLevel))")
    lines.append("最近的话题：\(ctx.recentTopic)")
    lines.append("这次说话的原因：\(LLMContextSanitizer.triggerLabel(ctx.trigger))")
    return lines.joined(separator: "\n")
  }

  private static func makeHeaders(key: String?) -> [LLMHeader] {
    var headers = [
      LLMHeader(name: "Content-Type", value: "application/json"),
      LLMHeader(name: "Accept", value: "application/json"),
    ]
    let k = (key ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    if !k.isEmpty {
      headers.append(LLMHeader(name: "Authorization", value: "Bearer \(k)"))
    }
    return headers
  }

  private static func encodeBody(model: String, system: String, user: String, maxTokens: Int, temperature: Double) -> Data? {
    let payload: [String: Any] = [
      "model": model,
      "messages": [
        ["role": "system", "content": system],
        ["role": "user", "content": user],
      ],
      "max_tokens": maxTokens,
      "temperature": temperature,
      "stream": false,
    ]
    return try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
  }

  static func buildChat(baseURL: String, model: String, persona: String?, temperature: Double, key: String?, context: LLMContext) -> LLMBuiltRequest? {
    guard let url = LLMEndpoint.endpointURL(forBase: baseURL) else { return nil }
    let m = model.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !m.isEmpty, m.count <= LLMDefaults.maxModelLength else { return nil }
    let personaText = (persona ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let effectivePersona = personaText.isEmpty ? LLMDefaults.defaultPersona : String(personaText.prefix(LLMDefaults.maxPersonaLength))
    let system = effectivePersona + "\n\n【当前情境（由壁纸宿主在本地整理，只含以下字段）】\n" + contextBlock(context)
    let user = "请以角色身份，针对上面的情境说一句自然、简短、口语化的中文台词。只输出这一句话（不超过 30 个字），不要加引号、说话人前缀、括号动作或 Markdown，也不要重复你刚才说过的话。"
    guard let body = encodeBody(model: m, system: system, user: user, maxTokens: LLMDefaults.maxTokens, temperature: max(0.0, min(2.0, temperature))) else { return nil }
    return LLMBuiltRequest(url: url, headers: makeHeaders(key: key), body: body, timeoutSec: LLMDefaults.requestTimeoutSec, model: m, maxTokens: LLMDefaults.maxTokens)
  }

  static func buildTest(baseURL: String, model: String, key: String?) -> LLMBuiltRequest? {
    guard let url = LLMEndpoint.endpointURL(forBase: baseURL) else { return nil }
    let m = model.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !m.isEmpty, m.count <= LLMDefaults.maxModelLength else { return nil }
    let system = "你是一个用于测试 API 连接是否正常的助手，只回复用户要求的短句。"
    let user = "请只回复：连接成功"
    guard let body = encodeBody(model: m, system: system, user: user, maxTokens: 24, temperature: 0.0) else { return nil }
    return LLMBuiltRequest(url: url, headers: makeHeaders(key: key), body: body, timeoutSec: LLMDefaults.testTimeoutSec, model: m, maxTokens: 24)
  }
}

// MARK: - 响应解析与错误映射

enum LLMError: Error, Equatable {
  case invalidConfig(String)
  case invalidKey(Int)
  case notFound(Int)
  case rateLimited
  case server(Int)
  case http(Int)
  case network
  case timeout
  case invalidResponse
  case cancelled

  var code: String {
    switch self {
    case .invalidConfig: return "invalid_config"
    case .invalidKey: return "invalid_key"
    case .notFound: return "not_found"
    case .rateLimited: return "rate_limited"
    case .server: return "server_error"
    case .http: return "http_error"
    case .network: return "network"
    case .timeout: return "timeout"
    case .invalidResponse: return "invalid_response"
    case .cancelled: return "cancelled"
    }
  }

  var humanMessage: String {
    switch self {
    case .invalidConfig(let m): return m
    case .invalidKey(let c): return "API Key 无效或无权限（\(c)），请检查填写的 Key 是否正确"
    case .notFound(let c): return "端点不存在（\(c)），请检查 Base URL 是否指向 OpenAI 兼容的 /v1 接口"
    case .rateLimited: return "请求过于频繁或额度不足（429），请稍后再试"
    case .server(let c): return "服务暂时不可用（\(c)），请稍后再试"
    case .http(let c): return "请求失败（HTTP \(c)）"
    case .network: return "无法连接到该地址，请检查 Base URL 与网络连接"
    case .timeout: return "连接超时，请检查端点响应速度或稍后再试"
    case .invalidResponse: return "返回内容无法解析为对话回复，请确认该端点兼容 /v1/chat/completions"
    case .cancelled: return "请求已取消"
    }
  }

  static func fromStatus(_ status: Int) -> LLMError? {
    if (200..<300).contains(status) { return nil }
    switch status {
    case 401, 403: return .invalidKey(status)
    case 404: return .notFound(status)
    case 429: return .rateLimited
    case 500...599: return .server(status)
    default: return .http(status)
    }
  }

  static func fromURLError(_ error: Error) -> LLMError {
    if let u = error as? URLError {
      switch u.code {
      case .timedOut: return .timeout
      case .cancelled: return .cancelled
      case .notConnectedToInternet, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .networkConnectionLost, .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid, .clientCertificateRejected:
        return .network
      default: return .network
      }
    }
    return .network
  }
}

enum LLMResponseParser {
  /// 清理模型回复：去掉控制字符、折叠换行/空白为单空格、限制长度（气泡保持单句、不撑爆）。
  static func sanitize(_ raw: String) -> String {
    let cleaned = raw.unicodeScalars.map { scalar -> Character in
      if scalar.value < 0x20 || scalar.value == 0x7F { return " " }
      return Character(scalar)
    }
    let joined = String(cleaned)
      .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
      .joined(separator: " ")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    if joined.count > LLMDefaults.maxReplyLength {
      return String(joined.prefix(LLMDefaults.maxReplyLength))
    }
    return joined
  }

  static func parseContent(_ data: Data) -> Result<String, LLMError> {
    guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
      return .failure(.invalidResponse)
    }
    if let err = obj["error"] as? [String: Any] {
      let code = [err["code"], err["type"]].compactMap { $0 as? String }.joined(separator: " ").lowercased()
      if code.contains("invalid_api_key") || code.contains("unauthorized") || code.contains("authentication") {
        return .failure(.invalidKey(401))
      }
      if code.contains("insufficient_quota") || code.contains("rate_limit") {
        return .failure(.rateLimited)
      }
      return .failure(.invalidResponse)
    }
    guard let choices = obj["choices"] as? [[String: Any]], let first = choices.first else {
      return .failure(.invalidResponse)
    }
    var raw: String?
    if let message = first["message"] as? [String: Any] {
      if let content = message["content"] as? String {
        raw = content
      } else if let parts = message["content"] as? [[String: Any]] {
        raw = parts.compactMap { $0["text"] as? String }.joined(separator: " ")
      }
    } else if let text = first["text"] as? String {
      raw = text
    }
    guard let content = raw else { return .failure(.invalidResponse) }
    let cleaned = sanitize(content)
    return cleaned.isEmpty ? .failure(.invalidResponse) : .success(cleaned)
  }
}

// MARK: - HTTP 传输（宿主 URLSession；渲染层 CSP connect-src 'none' 不联网）

struct LLMHTTPResponse {
  let status: Int
  let data: Data
}

protocol LLMTransport: AnyObject {
  func send(_ request: URLRequest, timeout: TimeInterval, completion: @escaping (Result<LLMHTTPResponse, LLMError>) -> Void)
  func cancel()
}

/// 真实宿主请求：每次请求独立 ephemeral URLSession（无 Cookie/缓存/磁盘痕迹），严格超时 + 响应大小上限。
final class URLSessionLLMTransport: LLMTransport {
  private let lock = NSLock()
  private var task: URLSessionDataTask?
  private var session: URLSession?
  private var timeoutWork: DispatchWorkItem?
  private var completed = false

  private func configureSession(timeout: TimeInterval) -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = timeout
    config.timeoutIntervalForResource = timeout
    config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
    config.urlCache = nil
    config.httpCookieStorage = nil
    config.httpShouldSetCookies = false
    config.waitsForConnectivity = false
    return URLSession(configuration: config)
  }

  func send(_ request: URLRequest, timeout: TimeInterval, completion: @escaping (Result<LLMHTTPResponse, LLMError>) -> Void) {
    lock.lock()
    if completed {
      // 上一次请求已结束：清理后开启新请求
      timeoutWork?.cancel()
      timeoutWork = nil
      session?.invalidateAndCancel()
      session = nil
      task = nil
    }
    completed = false
    lock.unlock()

    let session = configureSession(timeout: timeout)
    let task = session.dataTask(with: request) { [weak self] data, response, error in
      guard let self = self else { return }
      if let error = error {
        let mapped = LLMError.fromURLError(error)
        self.finish(.failure(mapped), session: session, completion: completion)
        return
      }
      guard let http = response as? HTTPURLResponse else {
        self.finish(.failure(.network), session: session, completion: completion)
        return
      }
      let body = data ?? Data()
      if body.count > LLMDefaults.maxResponseBytes {
        self.finish(.failure(.invalidResponse), session: session, completion: completion)
        return
      }
      self.finish(.success(LLMHTTPResponse(status: http.statusCode, data: body)), session: session, completion: completion)
    }
    let work = DispatchWorkItem { [weak self] in
      self?.finish(.failure(.timeout), session: session, completion: completion)
    }
    lock.lock()
    self.session = session
    self.task = task
    self.timeoutWork = work
    lock.unlock()
    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout + 0.25, execute: work)
    task.resume()
  }

  private func finish(_ result: Result<LLMHTTPResponse, LLMError>, session: URLSession, completion: @escaping (Result<LLMHTTPResponse, LLMError>) -> Void) {
    lock.lock()
    if completed || session !== self.session {
      lock.unlock()
      return
    }
    completed = true
    timeoutWork?.cancel()
    timeoutWork = nil
    task = nil
    self.session = nil
    lock.unlock()
    session.invalidateAndCancel()
    completion(result)
  }

  func cancel() {
    lock.lock()
    guard !completed else { lock.unlock(); return }
    completed = true
    let work = timeoutWork
    timeoutWork = nil
    let t = task
    task = nil
    let s = session
    session = nil
    lock.unlock()
    work?.cancel()
    t?.cancel()
    s?.invalidateAndCancel()
  }
}

final class LLMClient {
  var transport: LLMTransport
  init(transport: LLMTransport) { self.transport = transport }

  static func urlRequest(_ built: LLMBuiltRequest) -> URLRequest {
    var r = URLRequest(url: built.url)
    r.httpMethod = "POST"
    r.timeoutInterval = built.timeoutSec
    r.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
    r.httpShouldHandleCookies = false
    for h in built.headers { r.setValue(h.value, forHTTPHeaderField: h.name) }
    r.httpBody = built.body
    return r
  }

  func complete(built: LLMBuiltRequest, completion: @escaping (Result<String, LLMError>) -> Void) {
    let req = Self.urlRequest(built)
    transport.send(req, timeout: built.timeoutSec) { result in
      switch result {
      case .failure(let err):
        completion(.failure(err))
      case .success(let resp):
        if let err = LLMError.fromStatus(resp.status) {
          completion(.failure(err))
          return
        }
        completion(LLMResponseParser.parseContent(resp.data))
      }
    }
  }

  func cancel() { transport.cancel() }
}

/// 可注入 Mock 传输：单测与设置自检使用（不发起真实网络请求）。
final class LLMMockTransport: LLMTransport {
  enum Behavior {
    case respond(status: Int, body: Data)
    case failure(LLMError)
  }

  private(set) var behaviors: [Behavior]
  private(set) var requests: [URLRequest] = []
  private(set) var requestBodies: [Data] = []
  private(set) var requestHeaders: [[String: String]] = []
  var onSend: (() -> Void)?

  init(behaviors: [Behavior]) { self.behaviors = behaviors }

  convenience init(status: Int = 200, json: String) {
    self.init(behaviors: [.respond(status: status, body: Data(json.utf8))])
  }

  convenience init(error: LLMError) {
    self.init(behaviors: [.failure(error)])
  }

  func send(_ request: URLRequest, timeout: TimeInterval, completion: @escaping (Result<LLMHTTPResponse, LLMError>) -> Void) {
    requests.append(request)
    requestBodies.append(request.httpBody ?? Data())
    requestHeaders.append(request.allHTTPHeaderFields ?? [:])
    onSend?()
    let behavior: Behavior
    if behaviors.count > 1 {
      behavior = behaviors.removeFirst()
    } else {
      behavior = behaviors.first ?? .failure(.network)
    }
    switch behavior {
    case .respond(let status, let body):
      completion(.success(LLMHTTPResponse(status: status, data: body)))
    case .failure(let err):
      completion(.failure(err))
    }
  }

  func cancel() {}
}

// MARK: - 限流 / 单飞 / 失败退避（纯逻辑，可单测）

enum LLMGateDecision: Equatable {
  case allowed
  case disabled
  case invalidConfig
  case busy
  case cooldown
  case hourlyLimit
  case backoff
}

struct LLMRateLimiter {
  private(set) var callTimes: [TimeInterval] = []
  private(set) var lastCallAt: TimeInterval = -1e12
  private(set) var backoffUntil: TimeInterval = -1e12
  private(set) var inFlight = false

  mutating func check(now: TimeInterval, enabled: Bool, configValid: Bool = true, cooldownSec: Double, maxPerHour: Int) -> LLMGateDecision {
    if !enabled { return .disabled }
    if !configValid { return .invalidConfig }
    if inFlight { return .busy }
    if now < backoffUntil { return .backoff }
    callTimes.removeAll { now - $0 >= LLMDefaults.hourlyWindowSec }
    if callTimes.count >= max(1, maxPerHour) { return .hourlyLimit }
    if now - lastCallAt < max(0, cooldownSec) { return .cooldown }
    return .allowed
  }

  mutating func begin(now: TimeInterval) {
    inFlight = true
    lastCallAt = now
    callTimes.append(now)
  }

  mutating func finish(now: TimeInterval, success: Bool) {
    inFlight = false
    if !success { backoffUntil = now + LLMDefaults.failureBackoffSec }
  }

  mutating func resetBackoff() { backoffUntil = -1e12 }
  mutating func resetAll() {
    callTimes = []
    lastCallAt = -1e12
    backoffUntil = -1e12
    inFlight = false
  }
}

// MARK: - 编排器（宿主无 UI 依赖，可注入 mock 传输测试）

struct LLMTestOutcome: Equatable {
  let text: String
  let latencyMs: Int
}

final class LLMOrchestrator {
  private let lock = NSLock()
  private var configStorage: LLMUserConfig?
  var bubbleCooldownSec: Double
  var keyProvider: () -> String?
  var contextProvider: (String, String) -> LLMContext
  var nowProvider: () -> TimeInterval
  var onReply: (String, String) -> Void = { _, _ in }
  var onFallback: (String, String) -> Void = { _, _ in }
  var onLog: (String, [String: Any]) -> Void = { _, _ in }
  var testLogEnabled = true

  let client: LLMClient
  let testClient: LLMClient
  private var limiter = LLMRateLimiter()
  private var statsCalls = 0
  private var statsReplies = 0
  private var statsFallbacks = 0
  private var testInFlight = false
  private var shutdownFlag = false

  init(
    transport: LLMTransport,
    testTransport: LLMTransport? = nil,
    config: LLMUserConfig?,
    keyProvider: @escaping () -> String?,
    bubbleCooldownSec: Double = 6,
    contextProvider: @escaping (String, String) -> LLMContext,
    nowProvider: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 }
  ) {
    self.client = LLMClient(transport: transport)
    self.testClient = LLMClient(transport: testTransport ?? transport)
    self.configStorage = config
    self.keyProvider = keyProvider
    self.bubbleCooldownSec = bubbleCooldownSec
    self.contextProvider = contextProvider
    self.nowProvider = nowProvider
  }

  var config: LLMUserConfig? {
    get { lock.lock(); defer { lock.unlock() }; return configStorage }
    set { lock.lock(); configStorage = newValue; lock.unlock() }
  }

  var testTransportOverride: LLMTransport? {
    get { nil }
    set { if let t = newValue { testClient.transport = t } else { testClient.transport = URLSessionLLMTransport() } }
  }

  func statsSnapshot() -> [String: Any] {
    lock.lock(); defer { lock.unlock() }
    return ["calls": statsCalls, "replies": statsReplies, "fallbacks": statsFallbacks, "inFlight": limiter.inFlight]
  }

  private static func reasonCode(_ decision: LLMGateDecision) -> String {
    switch decision {
    case .allowed: return "allowed"
    case .disabled: return "disabled"
    case .invalidConfig: return "invalid_config"
    case .busy: return "busy"
    case .cooldown: return "cooldown"
    case .hourlyLimit: return "hourly_limit"
    case .backoff: return "backoff"
    }
  }

  /// 处理渲染层发来的「这次说话想请 AI 生成」请求；任何不满足条件/失败都立即回退本地台词（onFallback）。
  /// 只接受 occasional / click 两种触发；单飞（同时只发一个请求）；沿用气泡冷却 + 每小时上限；失败后退避 30s。
  func handleRequest(requestId: String, trigger: String, category: String) {
    let sanitizedTrigger = trigger.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard LLMContextSanitizer.triggers.contains(sanitizedTrigger) else {
      fallback(requestId: requestId, reason: "unsupported_trigger", trigger: sanitizedTrigger, extra: [:])
      return
    }
    let now = nowProvider()
    let cfg = config
    let enabled = cfg?.enabled == true
    let baseURL = (cfg?.baseURL ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let model = (cfg?.model ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let configValid = LLMEndpoint.endpointURL(forBase: baseURL) != nil && !model.isEmpty
    let cooldown = bubbleCooldownSec
    let maxPerHour = LLMConfigNormalizer.maxCallsPerHour(cfg)

    lock.lock()
    let decision = limiter.check(now: now, enabled: enabled, configValid: configValid, cooldownSec: cooldown, maxPerHour: maxPerHour)
    if decision == .allowed {
      limiter.begin(now: now)
      statsCalls += 1
    }
    lock.unlock()

    guard decision == .allowed else {
      fallback(requestId: requestId, reason: Self.reasonCode(decision), trigger: sanitizedTrigger, extra: [:])
      return
    }

    let key = keyProvider()?.trimmingCharacters(in: .whitespacesAndNewlines)
    let ctx = contextProvider(sanitizedTrigger, LLMContextSanitizer.sanitizeCategory(category))
    guard let built = LLMPromptBuilder.buildChat(
      baseURL: baseURL,
      model: model,
      persona: LLMConfigNormalizer.persona(cfg),
      temperature: LLMConfigNormalizer.temperature(cfg),
      key: key,
      context: ctx
    ) else {
      lock.lock(); limiter.finish(now: now, success: true); lock.unlock()
      fallback(requestId: requestId, reason: "invalid_config", trigger: sanitizedTrigger, extra: [:])
      return
    }

    onLog("llm-request", [
      "trigger": sanitizedTrigger,
      "topic": ctx.recentTopic,
      "model": model,
      "endpointHost": built.url.host ?? "",
      "endpointPath": built.url.path,
      "keyPresent": !(key?.isEmpty ?? true),
      "bodyBytes": built.body.count,
      "fields": LLMPromptBuilder.sentFieldNames,
    ])

    client.complete(built: built) { [weak self] result in
      guard let self = self else { return }
      let endAt = self.nowProvider()
      let latencyMs = Int(max(0, (endAt - now) * 1000).rounded())
      self.lock.lock()
      let dead = self.shutdownFlag
      if !dead {
        switch result {
        case .success:
          self.limiter.finish(now: endAt, success: true)
          self.statsReplies += 1
        case .failure(let err):
          self.limiter.finish(now: endAt, success: err == .cancelled)
          self.statsFallbacks += 1
        }
      }
      self.lock.unlock()
      if dead { return }
      switch result {
      case .success(let text):
        self.onLog("llm-reply", ["latencyMs": latencyMs, "chars": text.count, "model": model, "trigger": sanitizedTrigger])
        self.onReply(requestId, text)
      case .failure(let err):
        self.onLog("llm-fallback", ["reason": err.code, "latencyMs": latencyMs, "model": model, "trigger": sanitizedTrigger])
        self.onFallback(requestId, err.code)
      }
    }
  }

  private func fallback(requestId: String, reason: String, trigger: String, extra: [String: Any]) {
    lock.lock()
    statsFallbacks += 1
    lock.unlock()
    var fields = extra
    fields["reason"] = reason
    fields["trigger"] = trigger
    onLog("llm-fallback", fields)
    onFallback(requestId, reason)
  }

  /// 设置页「测试连接」：使用当前表单值（未保存也可测）；keyInput 为空时回退钥匙串里已保存的 Key。
  func testConnection(baseURL: String, model: String, keyInput: String?, completion: @escaping (Result<LLMTestOutcome, LLMError>) -> Void) {
    if let err = LLMPromptBuilder.configError(baseURL: baseURL, model: model) {
      completion(.failure(.invalidConfig(err)))
      return
    }
    let trimmedInput = keyInput?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let key = trimmedInput.isEmpty ? keyProvider() : trimmedInput
    guard let built = LLMPromptBuilder.buildTest(baseURL: baseURL, model: model, key: key) else {
      completion(.failure(.invalidConfig("请求配置无效，请检查 Base URL 与模型名")))
      return
    }
    lock.lock()
    if testInFlight {
      lock.unlock()
      return
    }
    testInFlight = true
    lock.unlock()
    let started = nowProvider()
    testClient.complete(built: built) { [weak self] result in
      guard let self = self else { return }
      let latency = Int(max(0, (self.nowProvider() - started) * 1000).rounded())
      self.lock.lock()
      self.testInFlight = false
      self.lock.unlock()
      switch result {
      case .success(let text):
        if self.testLogEnabled { self.onLog("llm-test", ["ok": true, "latencyMs": latency, "chars": text.count]) }
        completion(.success(LLMTestOutcome(text: text, latencyMs: latency)))
      case .failure(let err):
        if self.testLogEnabled { self.onLog("llm-test", ["ok": false, "reason": err.code, "latencyMs": latency]) }
        completion(.failure(err))
      }
    }
  }

  func shutdown() {
    lock.lock()
    shutdownFlag = true
    limiter.resetAll()
    lock.unlock()
    client.cancel()
    testClient.cancel()
  }
}

// MARK: - 设置页展示用的测试连接状态

enum LLMTestState: Equatable {
  case idle
  case testing
  case success(reply: String, latencyMs: Int)
  case failure(message: String)

  var isTesting: Bool {
    if case .testing = self { return true }
    return false
  }
}
