import Foundation
import Security
import Testing
@testable import AijiangStage

// MARK: - 测试辅助

private func llmTempDir(_ name: String) -> URL {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent("aijiang-llm-tests-\(name)-\(UUID().uuidString)", isDirectory: true)
  try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  return url
}

private func llmMode(_ path: String) -> Int {
  ((try? FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber)?.intValue) ?? -1
}

private func makeLLMKeychainService() -> String {
  let suffix = UUID().uuidString.prefix(8)
  return "org.aijiang.wallpaper.llm.test.\(suffix)"
}

private func sampleContext(trigger: String = "click", category: String = "click") -> LLMContext {
  LLMContext(
    trigger: trigger,
    category: category,
    hour: 9,
    minute: 30,
    hostReason: "standby",
    activityTitle: "发呆",
    affectionLevel: 2,
    recentTopic: "日常闲聊"
  )
}

private func okJSON(_ content: String) -> Data {
  let obj: [String: Any] = ["choices": [["message": ["role": "assistant", "content": content]]]]
  return try! JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
}

private final class LLMTestRecorder {
  var replies: [(String, String)] = []
  var fallbacks: [(String, String)] = []
  var logs: [(String, [String: Any])] = []
  var now: TimeInterval = 0

  func logsJSON() -> String {
    let arr: [[String: Any]] = logs.map { ["event": $0.0, "fields": $0.1] }
    let data = try? JSONSerialization.data(withJSONObject: arr, options: [.sortedKeys])
    return data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
  }
}

private func makeOrchestrator(
  transport: LLMTransport,
  config: LLMUserConfig?,
  key: String? = "sk-test-key",
  cooldownSec: Double = 6,
  maxPerHour: Int? = 20,
  recorder: LLMTestRecorder
) -> LLMOrchestrator {
  var cfg = config
  if cfg?.maxCallsPerHour == nil, let m = maxPerHour { cfg?.maxCallsPerHour = m }
  let orch = LLMOrchestrator(
    transport: transport,
    testTransport: transport,
    config: cfg,
    keyProvider: { key },
    bubbleCooldownSec: cooldownSec,
    contextProvider: { trigger, category in sampleContext(trigger: trigger, category: category) },
    nowProvider: { recorder.now }
  )
  orch.onReply = { recorder.replies.append(($0, $1)) }
  orch.onFallback = { recorder.fallbacks.append(($0, $1)) }
  orch.onLog = { recorder.logs.append(($0, $1)) }
  return orch
}

private final class DeferredTransport: LLMTransport {
  private(set) var sent: [URLRequest] = []
  private(set) var bodies: [Data] = []
  private var pending: [(Result<LLMHTTPResponse, LLMError>) -> Void] = []
  var cancelled = false

  func send(_ request: URLRequest, timeout: TimeInterval, completion: @escaping (Result<LLMHTTPResponse, LLMError>) -> Void) {
    sent.append(request)
    bodies.append(request.httpBody ?? Data())
    pending.append(completion)
  }

  func resolveNext(status: Int = 200, data: Data) {
    guard !pending.isEmpty else { return }
    let cb = pending.removeFirst()
    cb(.success(LLMHTTPResponse(status: status, data: data)))
  }

  func cancel() { cancelled = true }
}

// MARK: - 配置 / 端点 / Keychain

@Suite struct LLMConfigTests {
  @Test func configMigratesToV5AndNormalizesLLMFields() {
    let dir = llmTempDir("migrate")
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = ConfigStore(dir: dir)
    store.ensureDirPermissions()
    let v4 = """
    {
      "configVersion" : 4,
      "wallpaperTheme" : "sakura-dawn",
      "fps" : 30,
      "bubble" : { "enabled" : true, "minIntervalSec" : 20 },
      "schedule" : { "pomodoro" : { "enabled" : false, "focusMin" : 30 } }
    }
    """
    try! v4.write(to: store.fileURL, atomically: true, encoding: .utf8)
    let loaded = store.load()
    #expect(store.migratedOnLoad)
    #expect(loaded.configVersion == 5)
    #expect(loaded.llm == nil)
    #expect(loaded.wallpaperTheme == "sakura-dawn")
    #expect(loaded.fps == 30)
    #expect(loaded.bubble?.enabled == true)
    #expect(loaded.schedule?.pomodoro?.focusMin == 30)
    let raw = (try? String(contentsOf: store.fileURL, encoding: .utf8)) ?? ""
    #expect(raw.contains("\"configVersion\" : 5"))
    #expect(!raw.contains("onboardingVersion"))

    let normalized = LLMConfigNormalizer.normalize(LLMUserConfig(
      enabled: true,
      baseURL: "  https://api.openai.com/v1  ",
      model: "  gpt-4o-mini  ",
      persona: String(repeating: "人", count: 1200),
      temperature: 9,
      maxCallsPerHour: 999
    ))
    #expect(normalized?.enabled == true)
    #expect(normalized?.baseURL == "https://api.openai.com/v1")
    #expect(normalized?.model == "gpt-4o-mini")
    #expect(normalized?.persona?.count == LLMDefaults.maxPersonaLength)
    #expect(normalized?.temperature == 2.0)
    #expect(normalized?.maxCallsPerHour == 120)
    let low = LLMConfigNormalizer.normalize(LLMUserConfig(enabled: false, baseURL: "http://example.com/v1", model: "   ", persona: "  ", temperature: -3, maxCallsPerHour: 0))
    #expect(low?.baseURL == nil)
    #expect(low?.model == nil)
    #expect(low?.persona == nil)
    #expect(low?.temperature == 0)
    #expect(low?.maxCallsPerHour == 1)
    #expect(LLMConfigNormalizer.normalize(nil) == nil)

    // schema v5 持久化：只含非敏感字段，不含 Key
    let dir2 = llmTempDir("save")
    defer { try? FileManager.default.removeItem(at: dir2) }
    let store2 = ConfigStore(dir: dir2)
    var cfg = store2.load()
    cfg.llm = LLMUserConfig(enabled: true, baseURL: "https://api.openai.com/v1", model: "gpt-4o-mini", persona: "温柔的小酱", temperature: 0.7, maxCallsPerHour: 12)
    let saved = store2.save(cfg)
    #expect(saved.llm?.enabled == true)
    #expect(llmMode(store2.fileURL.path) == 0o600)
    #expect(llmMode(dir2.path) == 0o700)
    let raw2 = (try? String(contentsOf: store2.fileURL, encoding: .utf8)) ?? ""
    #expect(raw2.contains("\"configVersion\" : 5"))
    #expect(raw2.contains("gpt-4o-mini"))
    #expect(!raw2.lowercased().contains("apikey"))
    #expect(!raw2.contains("Authorization"))
    #expect(!raw2.contains("sk-"))
  }

  @Test func endpointValidationAllowsHttpsAndLocalLoopbackOnly() {
    #expect(LLMEndpoint.normalizeBaseURL("https://api.openai.com/v1") == "https://api.openai.com/v1/chat/completions")
    #expect(LLMEndpoint.normalizeBaseURL("https://api.openai.com/v1/") == "https://api.openai.com/v1/chat/completions")
    #expect(LLMEndpoint.normalizeBaseURL("https://api.openai.com/v1/chat/completions") == "https://api.openai.com/v1/chat/completions")
    #expect(LLMEndpoint.normalizeBaseURL("https://example.com") == "https://example.com/chat/completions")
    #expect(LLMEndpoint.normalizeBaseURL("http://127.0.0.1:18080/v1") == "http://127.0.0.1:18080/v1/chat/completions")
    #expect(LLMEndpoint.normalizeBaseURL("http://localhost:11434/v1/") == "http://localhost:11434/v1/chat/completions")
    #expect(LLMEndpoint.normalizeBaseURL("https://proxy.example/v1?api-version=2024") == "https://proxy.example/v1/chat/completions?api-version=2024")

    // 非本机 http 一律拒绝（默认不向任意明文端点发 Key）
    #expect(LLMEndpoint.normalizeBaseURL("http://api.openai.com/v1") == nil)
    #expect(LLMEndpoint.normalizeBaseURL("http://192.168.1.10:8080/v1") == nil)
    #expect(LLMEndpoint.normalizeBaseURL("ftp://api.openai.com/v1") == nil)
    #expect(LLMEndpoint.normalizeBaseURL("javascript:alert(1)") == nil)
    #expect(LLMEndpoint.normalizeBaseURL("api.openai.com/v1") == nil)
    #expect(LLMEndpoint.normalizeBaseURL("https://user:pass@api.openai.com/v1") == nil)
    #expect(LLMEndpoint.normalizeBaseURL("https://api.openai.com/v1\nX-Evil: 1") == nil)
    #expect(LLMEndpoint.normalizeBaseURL("") == nil)
    #expect(LLMEndpoint.normalizeBaseURL(String(repeating: "a", count: 600)) == nil)
    #expect(LLMEndpoint.endpointURL(forBase: "") == nil)

    // isActive：必须显式开启 + 端点/模型合法
    #expect(!LLMConfigNormalizer.isActive(nil))
    #expect(!LLMConfigNormalizer.isActive(LLMUserConfig(enabled: false, baseURL: "https://api.openai.com/v1", model: "m", persona: nil, temperature: nil, maxCallsPerHour: nil)))
    #expect(!LLMConfigNormalizer.isActive(LLMUserConfig(enabled: true, baseURL: nil, model: "m", persona: nil, temperature: nil, maxCallsPerHour: nil)))
    #expect(!LLMConfigNormalizer.isActive(LLMUserConfig(enabled: true, baseURL: "https://api.openai.com/v1", model: nil, persona: nil, temperature: nil, maxCallsPerHour: nil)))
    #expect(LLMConfigNormalizer.isActive(LLMUserConfig(enabled: true, baseURL: "https://api.openai.com/v1", model: "m", persona: nil, temperature: nil, maxCallsPerHour: nil)))
    #expect(LLMConfigNormalizer.persona(nil) == LLMDefaults.defaultPersona)
    #expect(LLMConfigNormalizer.temperature(nil) == LLMDefaults.temperature)
    #expect(LLMConfigNormalizer.maxCallsPerHour(nil) == LLMDefaults.maxCallsPerHour)
  }

  @Test func keychainRoundTripsInIsolatedService() {
    let service = makeLLMKeychainService()
    let kc = LLMKeychain(service: service)
    #expect(kc.service == service)
    #expect(LLMKeychain.defaultService.hasPrefix("org.aijiang"))
    #expect(LLMKeychain(service: "evil.service").service == LLMKeychain.defaultService)
    defer { _ = kc.delete() }

    _ = kc.delete()
    #expect(kc.read() == nil)
    #expect(!kc.hasKey)
    #expect(kc.save("ks-invalid-empty-will-not-work-because-short-is-allowed") == true)
    _ = kc.delete()
    #expect(kc.save("   ") == false)
    #expect(kc.save(String(repeating: "k", count: LLMDefaults.maxKeyLength + 1)) == false)
    #expect(kc.save("  sk-test-123  "))
    #expect(kc.read() == "sk-test-123")
    #expect(kc.hasKey)
    // 覆盖更新
    #expect(kc.save("sk-test-456"))
    #expect(kc.read() == "sk-test-456")
    #expect(kc.delete())
    #expect(kc.read() == nil)
    #expect(!kc.hasKey)
    #expect(kc.delete()) // 幂等：不存在也算成功
  }
}

// MARK: - 请求构造 / 响应解析 / 错误映射

@Suite struct LLMPromptTests {
  @Test func requestCarriesPersonaContextAndKeyOnlyInHeader() throws {
    let ctx = sampleContext(trigger: "click", category: "click")
    let built = LLMPromptBuilder.buildChat(
      baseURL: "https://api.openai.com/v1",
      model: "gpt-4o-mini",
      persona: "傲娇小助手，说话简短",
      temperature: 0.7,
      key: "sk-secret-value",
      context: ctx
    )
    let req = try #require(built)
    #expect(req.url.absoluteString == "https://api.openai.com/v1/chat/completions")
    #expect(req.timeoutSec == LLMDefaults.requestTimeoutSec)
    #expect(req.headerValue("Authorization") == "Bearer sk-secret-value")
    #expect(req.headerValue("Content-Type") == "application/json")
    #expect(req.headerValue("Accept") == "application/json")

    let obj = try #require(try JSONSerialization.jsonObject(with: req.body) as? [String: Any])
    #expect(obj["model"] as? String == "gpt-4o-mini")
    #expect((obj["temperature"] as? NSNumber)?.doubleValue == 0.7)
    #expect((obj["max_tokens"] as? NSNumber)?.intValue == LLMDefaults.maxTokens)
    #expect((obj["stream"] as? Bool) == false)
    let messages = try #require(obj["messages"] as? [[String: Any]])
    #expect(messages.count == 2)
    #expect(messages[0]["role"] as? String == "system")
    #expect(messages[1]["role"] as? String == "user")
    let system = try #require(messages[0]["content"] as? String)
    #expect(system.contains("傲娇小助手，说话简短"))
    #expect(system.contains("09:30"))
    #expect(system.contains("上午"))
    #expect(system.contains("在桌面待机陪伴"))
    #expect(system.contains("发呆"))
    #expect(system.contains("Lv.2"))
    #expect(system.contains("最近的话题：日常闲聊"))
    #expect(system.contains("被用户轻轻戳了一下"))
    let user = try #require(messages[1]["content"] as? String)
    #expect(user.contains("只输出这一句话"))
    // Key 只在 Authorization 头，不在请求体
    let bodyText = String(data: req.body, encoding: .utf8) ?? ""
    #expect(!bodyText.contains("sk-secret-value"))
    #expect(!bodyText.contains("Authorization"))
    // 不含任何 Agent/文件/路径/项目/聊天记录字段
    let all = system + user + bodyText
    for forbidden in ["agent", "Agent", "summary", "Summary", "project", "Project", "/Users/", ".txt", "路径", "项目", "聊天记录"] {
      #expect(!all.contains(forbidden))
    }
    for field in LLMPromptBuilder.sentFieldNames {
      let lower = field.lowercased()
      #expect(!lower.contains("agent"))
      #expect(!lower.contains("path"))
      #expect(!lower.contains("project"))
      #expect(!lower.contains("history"))
    }

    // 无 Key：不发 Authorization（兼容本地无鉴权模型）；无人设：用默认人设
    let noKey = try #require(LLMPromptBuilder.buildChat(
      baseURL: "http://127.0.0.1:11434/v1",
      model: "llama3.1",
      persona: "   ",
      temperature: 0.8,
      key: nil,
      context: sampleContext()
    ))
    #expect(noKey.headerValue("Authorization") == nil)
    #expect(noKey.url.absoluteString == "http://127.0.0.1:11434/v1/chat/completions")
    let noKeyObj = try #require(try JSONSerialization.jsonObject(with: noKey.body) as? [String: Any])
    let noKeyMessages = try #require(noKeyObj["messages"] as? [[String: Any]])
    #expect((noKeyMessages[0]["content"] as? String)?.contains(LLMDefaults.defaultPersona) == true)

    // 非法配置返回 nil
    #expect(LLMPromptBuilder.buildChat(baseURL: "http://api.openai.com/v1", model: "m", persona: nil, temperature: 0.8, key: nil, context: ctx) == nil)
    #expect(LLMPromptBuilder.buildChat(baseURL: "https://api.openai.com/v1", model: "  ", persona: nil, temperature: 0.8, key: nil, context: ctx) == nil)
    #expect(LLMPromptBuilder.configError(baseURL: "", model: "m")?.contains("Base URL") == true)
    #expect(LLMPromptBuilder.configError(baseURL: "http://example.com/v1", model: "m")?.contains("https://") == true)
    #expect(LLMPromptBuilder.configError(baseURL: "https://api.openai.com/v1", model: "")?.contains("模型名称") == true)
    #expect(LLMPromptBuilder.configError(baseURL: "https://api.openai.com/v1", model: "m") == nil)
  }

  @Test func responseParsingSanitizesAndMapsErrors() {
    let ok = LLMResponseParser.parseContent(okJSON("  你好\n世界\t呀  "))
    #expect(ok == .success("你好 世界 呀"))
    let parts: [String: Any] = ["choices": [["message": ["content": [["type": "text", "text": "第一段"], ["type": "text", "text": "第二段"]]]]]]
    let partsData = try! JSONSerialization.data(withJSONObject: parts)
    #expect(LLMResponseParser.parseContent(partsData) == .success("第一段 第二段"))
    let legacy: [String: Any] = ["choices": [["text": "旧版格式"]]]
    #expect(LLMResponseParser.parseContent(try! JSONSerialization.data(withJSONObject: legacy)) == .success("旧版格式"))
    #expect(LLMResponseParser.parseContent(okJSON("   ")) == .failure(.invalidResponse))
    #expect(LLMResponseParser.parseContent(Data("not json".utf8)) == .failure(.invalidResponse))
    #expect(LLMResponseParser.parseContent(Data("{}".utf8)) == .failure(.invalidResponse))
    #expect(LLMResponseParser.parseContent(okJSON(String(repeating: "长", count: 300))) == .success(String(repeating: "长", count: LLMDefaults.maxReplyLength)))
    let authErr: [String: Any] = ["error": ["code": "invalid_api_key", "message": "Incorrect API key provided: sk-secret"]]
    #expect(LLMResponseParser.parseContent(try! JSONSerialization.data(withJSONObject: authErr)) == .failure(.invalidKey(401)))
    let quotaErr: [String: Any] = ["error": ["code": "insufficient_quota", "message": "quota"]]
    #expect(LLMResponseParser.parseContent(try! JSONSerialization.data(withJSONObject: quotaErr)) == .failure(.rateLimited))

    #expect(LLMError.fromStatus(200) == nil)
    #expect(LLMError.fromStatus(401) == .invalidKey(401))
    #expect(LLMError.fromStatus(403) == .invalidKey(403))
    #expect(LLMError.fromStatus(404) == .notFound(404))
    #expect(LLMError.fromStatus(429) == .rateLimited)
    #expect(LLMError.fromStatus(500) == .server(500))
    #expect(LLMError.fromStatus(418) == .http(418))
    #expect(LLMError.fromURLError(URLError(.timedOut)) == .timeout)
    #expect(LLMError.fromURLError(URLError(.cannotConnectToHost)) == .network)
    #expect(LLMError.fromURLError(URLError(.notConnectedToInternet)) == .network)
    #expect(LLMError.fromURLError(URLError(.cancelled)) == .cancelled)
    #expect(LLMError.invalidKey(401).humanMessage.contains("API Key 无效"))
    #expect(LLMError.timeout.humanMessage.contains("超时"))
    #expect(LLMError.network.humanMessage.contains("无法连接"))
    #expect(LLMError.notFound(404).humanMessage.contains("端点不存在"))
    #expect(LLMError.rateLimited.humanMessage.contains("429"))
    #expect(LLMError.invalidResponse.humanMessage.contains("无法解析"))
  }
}

// MARK: - 限流 / 单飞 / 编排

@Suite struct LLMRateLimiterTests {
  @Test func limiterGateOrderAndSlidingWindow() {
    var lim = LLMRateLimiter()
    #expect(lim.check(now: 0, enabled: false, cooldownSec: 6, maxPerHour: 10) == .disabled)
    #expect(lim.check(now: 0, enabled: true, configValid: false, cooldownSec: 6, maxPerHour: 10) == .invalidConfig)
    #expect(lim.check(now: 0, enabled: true, cooldownSec: 6, maxPerHour: 10) == .allowed)
    lim.begin(now: 0)
    #expect(lim.check(now: 1, enabled: true, cooldownSec: 6, maxPerHour: 10) == .busy)
    lim.finish(now: 1, success: true)
    #expect(lim.check(now: 5, enabled: true, cooldownSec: 6, maxPerHour: 10) == .cooldown)
    #expect(lim.check(now: 6, enabled: true, cooldownSec: 6, maxPerHour: 10) == .allowed)
    lim.begin(now: 6)
    lim.finish(now: 7, success: true)
    // 每小时上限 2：两次调用已用满
    #expect(lim.check(now: 20, enabled: true, cooldownSec: 6, maxPerHour: 2) == .hourlyLimit)
    // 滑动窗口：3600s 后第一次过期，剩 1 次
    #expect(lim.check(now: 3600, enabled: true, cooldownSec: 6, maxPerHour: 2) == .allowed)
    #expect(lim.callTimes.count == 1)
  }

  @Test func failureTriggersBackoffButSuccessDoesNot() {
    var lim = LLMRateLimiter()
    lim.begin(now: 0)
    lim.finish(now: 1, success: false)
    #expect(lim.check(now: 10, enabled: true, cooldownSec: 0, maxPerHour: 10) == .backoff)
    #expect(lim.check(now: 1 + LLMDefaults.failureBackoffSec - 0.1, enabled: true, cooldownSec: 0, maxPerHour: 10) == .backoff)
    #expect(lim.check(now: 1 + LLMDefaults.failureBackoffSec, enabled: true, cooldownSec: 0, maxPerHour: 10) == .allowed)
    lim.begin(now: 31)
    lim.finish(now: 32, success: true)
    #expect(lim.check(now: 32, enabled: true, cooldownSec: 0, maxPerHour: 10) == .allowed)
  }
}

@Suite struct LLMOrchestratorTests {
  @Test func disabledOrInvalidConfigMakesZeroRequestsAndFallsBack() {
    let recorder = LLMTestRecorder()
    let mock = LLMMockTransport(status: 200, json: "{}")
    let disabled = makeOrchestrator(
      transport: mock,
      config: LLMUserConfig(enabled: false, baseURL: "https://api.openai.com/v1", model: "m", persona: nil, temperature: nil, maxCallsPerHour: nil),
      recorder: recorder
    )
    disabled.handleRequest(requestId: "s1-1", trigger: "click", category: "click")
    #expect(mock.requests.isEmpty)
    #expect(recorder.replies.isEmpty)
    #expect(recorder.fallbacks.last?.0 == "s1-1")
    #expect(recorder.fallbacks.last?.1 == "disabled")
    #expect(!recorder.logs.contains(where: { $0.0 == "llm-request" }))

    // enabled 但端点非法（http 非本机）→ invalid_config，同样零请求
    let recorder2 = LLMTestRecorder()
    let mock2 = LLMMockTransport(status: 200, json: "{}")
    let invalid = makeOrchestrator(
      transport: mock2,
      config: LLMUserConfig(enabled: true, baseURL: "http://evil.example/v1", model: "m", persona: nil, temperature: nil, maxCallsPerHour: nil),
      recorder: recorder2
    )
    invalid.handleRequest(requestId: "s1-2", trigger: "occasional", category: "standby")
    #expect(mock2.requests.isEmpty)
    #expect(recorder2.fallbacks.last?.1 == "invalid_config")

    // 不支持的触发类型（升级/日程/Agent）：不消耗限流、不发请求
    let recorder3 = LLMTestRecorder()
    let mock3 = LLMMockTransport(status: 200, json: "{}")
    let active = makeOrchestrator(
      transport: mock3,
      config: LLMUserConfig(enabled: true, baseURL: "https://api.openai.com/v1", model: "m", persona: nil, temperature: nil, maxCallsPerHour: nil),
      recorder: recorder3
    )
    active.handleRequest(requestId: "s1-3", trigger: "levelup", category: "levelup")
    #expect(mock3.requests.isEmpty)
    #expect(recorder3.fallbacks.last?.1 == "unsupported_trigger")
    #expect((active.statsSnapshot()["calls"] as? Int) == 0)
  }

  @Test func successfulRequestSendsWhitelistedPayloadAndDeliversReplyWithoutLoggingSecrets() throws {
    let recorder = LLMTestRecorder()
    recorder.now = 100
    let mock = LLMMockTransport(status: 200, json: String(data: okJSON("今天也要加油呀～"), encoding: .utf8)!)
    let orch = makeOrchestrator(
      transport: mock,
      config: LLMUserConfig(enabled: true, baseURL: "https://api.openai.com/v1", model: "mock-model", persona: "傲娇小助手", temperature: 0.5, maxCallsPerHour: 10),
      key: "sk-unit-test-secret",
      recorder: recorder
    )
    orch.handleRequest(requestId: "s9-1", trigger: "click", category: "click")
    #expect(recorder.replies.count == 1)
    #expect(recorder.replies.first?.0 == "s9-1")
    #expect(recorder.replies.first?.1 == "今天也要加油呀～")
    #expect(recorder.fallbacks.isEmpty)
    #expect(mock.requests.count == 1)
    let req = try #require(mock.requests.first)
    #expect(req.url?.absoluteString == "https://api.openai.com/v1/chat/completions")
    #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer sk-unit-test-secret")
    let bodyText = String(data: mock.requestBodies[0], encoding: .utf8) ?? ""
    #expect(bodyText.contains("傲娇小助手"))
    #expect(bodyText.contains("09:30"))
    #expect(bodyText.contains("被用户轻轻戳了一下"))
    #expect(bodyText.contains("Lv.2"))
    #expect(bodyText.contains("mock-model"))
    #expect(!bodyText.contains("sk-unit-test-secret"))
    // 日志只记长度/耗时/模型/触发，不记 Key、不记回复正文、不记人设正文
    let logs = recorder.logsJSON()
    #expect(logs.contains("llm-request"))
    #expect(logs.contains("llm-reply"))
    #expect(!logs.contains("sk-unit-test-secret"))
    #expect(!logs.contains("今天也要加油呀"))
    #expect(!logs.contains("傲娇小助手"))
    let requestLog = try #require(recorder.logs.first(where: { $0.0 == "llm-request" })?.1)
    #expect(requestLog["keyPresent"] as? Bool == true)
    #expect(requestLog["endpointHost"] as? String == "api.openai.com")
    #expect(requestLog["endpointPath"] as? String == "/v1/chat/completions")
    #expect((requestLog["fields"] as? [String])?.isEmpty == false)
    let snapshot = orch.statsSnapshot()
    #expect(snapshot["calls"] as? Int == 1)
    #expect(snapshot["replies"] as? Int == 1)
    #expect(snapshot["fallbacks"] as? Int == 0)
  }

  @Test func singleFlightRejectsConcurrentRequestUntilFinished() {
    let recorder = LLMTestRecorder()
    recorder.now = 500
    let deferred = DeferredTransport()
    let orch = makeOrchestrator(
      transport: deferred,
      config: LLMUserConfig(enabled: true, baseURL: "https://api.openai.com/v1", model: "m", persona: nil, temperature: nil, maxCallsPerHour: 10),
      cooldownSec: 3,
      recorder: recorder
    )
    orch.handleRequest(requestId: "s1-1", trigger: "click", category: "click")
    #expect(deferred.sent.count == 1)
    #expect(recorder.replies.isEmpty && recorder.fallbacks.isEmpty)
    // 在途期间第二个请求：直接回退 busy，不产生第二个网络请求
    orch.handleRequest(requestId: "s1-2", trigger: "click", category: "click")
    #expect(recorder.fallbacks.count == 1)
    #expect(recorder.fallbacks.first?.1 == "busy")
    #expect(deferred.sent.count == 1)
    // 第一个请求成功返回
    recorder.now = 501
    deferred.resolveNext(data: okJSON("收到啦"))
    #expect(recorder.replies.count == 1)
    #expect(recorder.replies.first?.1 == "收到啦")
    // 冷却（从首次调用起算 3s）内再请求 → cooldown
    recorder.now = 502
    orch.handleRequest(requestId: "s1-3", trigger: "click", category: "click")
    #expect(recorder.fallbacks.last?.1 == "cooldown")
    #expect(deferred.sent.count == 1)
    // 冷却后可再次请求
    recorder.now = 503
    orch.handleRequest(requestId: "s1-4", trigger: "occasional", category: "standby")
    #expect(deferred.sent.count == 2)
  }

  @Test func failureMapsToFallbackAndBacksOffThenHourlyLimitCaps() {
    // 失败：401 → invalid_key + 30s 退避；退避期内不发请求；恢复后受冷却/上限约束
    let recorder = LLMTestRecorder()
    recorder.now = 0
    let mock = LLMMockTransport(behaviors: [
      .respond(status: 401, body: Data("{\"error\":{\"code\":\"invalid_api_key\"}}".utf8)),
      .respond(status: 200, body: okJSON("恢复啦")),
      .respond(status: 200, body: okJSON("再来一次")),
    ])
    let orch = makeOrchestrator(
      transport: mock,
      config: LLMUserConfig(enabled: true, baseURL: "https://api.openai.com/v1", model: "m", persona: nil, temperature: nil, maxCallsPerHour: 10),
      cooldownSec: 6,
      recorder: recorder
    )
    orch.handleRequest(requestId: "a1", trigger: "click", category: "click")
    #expect(mock.requests.count == 1)
    #expect(recorder.fallbacks.last?.1 == "invalid_key")
    #expect(recorder.replies.isEmpty)
    // 退避期（30s）内：直接回退 backoff，不请求
    recorder.now = 10
    orch.handleRequest(requestId: "a2", trigger: "click", category: "click")
    #expect(recorder.fallbacks.last?.1 == "backoff")
    #expect(mock.requests.count == 1)
    // 退避结束（finish at now=0 → backoffUntil=30）后可请求并成功
    recorder.now = 30
    orch.handleRequest(requestId: "a3", trigger: "click", category: "click")
    #expect(mock.requests.count == 2)
    #expect(recorder.replies.last?.1 == "恢复啦")
    // 冷却 6s 内 → cooldown
    recorder.now = 33
    orch.handleRequest(requestId: "a4", trigger: "click", category: "click")
    #expect(recorder.fallbacks.last?.1 == "cooldown")
    #expect(mock.requests.count == 2)
    recorder.now = 36
    orch.handleRequest(requestId: "a5", trigger: "occasional", category: "standby")
    #expect(mock.requests.count == 3)
    #expect(recorder.replies.last?.1 == "再来一次")

    // 每小时上限：2 次用满后第 3 次直接 hourly_limit（不请求）
    let recorder2 = LLMTestRecorder()
    let mock2 = LLMMockTransport(status: 200, json: String(data: okJSON("好"), encoding: .utf8)!)
    let capped = makeOrchestrator(
      transport: mock2,
      config: LLMUserConfig(enabled: true, baseURL: "https://api.openai.com/v1", model: "m", persona: nil, temperature: nil, maxCallsPerHour: 2),
      cooldownSec: 0,
      recorder: recorder2
    )
    recorder2.now = 0
    capped.handleRequest(requestId: "b1", trigger: "click", category: "click")
    recorder2.now = 1
    capped.handleRequest(requestId: "b2", trigger: "click", category: "click")
    recorder2.now = 2
    capped.handleRequest(requestId: "b3", trigger: "click", category: "click")
    #expect(recorder2.fallbacks.last?.1 == "hourly_limit")
    #expect(mock2.requests.count == 2)
    // 滑窗过期后可再调用
    recorder2.now = 3601
    capped.handleRequest(requestId: "b4", trigger: "click", category: "click")
    #expect(mock2.requests.count == 3)
  }

  @Test func testConnectionUsesFormOrStoredKeyAndMapsErrors() {
    let recorder = LLMTestRecorder()
    let mock = LLMMockTransport(status: 200, json: String(data: okJSON("连接成功"), encoding: .utf8)!)
    let orch = makeOrchestrator(
      transport: mock,
      config: LLMUserConfig(enabled: true, baseURL: "https://api.openai.com/v1", model: "mock-model", persona: nil, temperature: nil, maxCallsPerHour: nil),
      key: "sk-stored-key",
      recorder: recorder
    )
    var result: Result<LLMTestOutcome, LLMError>?
    orch.testConnection(baseURL: "https://api.openai.com/v1", model: "mock-model", keyInput: "sk-form-key") { result = $0 }
    if case .success(let outcome)? = result {
      #expect(outcome.text == "连接成功")
      #expect(outcome.latencyMs >= 0)
    } else {
      Issue.record("testConnection should succeed")
    }
    #expect(mock.requests.count == 1)
    #expect(mock.requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer sk-form-key")
    #expect(mock.requests[0].url?.absoluteString == "https://api.openai.com/v1/chat/completions")
    let bodyText = String(data: mock.requestBodies[0], encoding: .utf8) ?? ""
    #expect(bodyText.contains("连接成功"))
    #expect(bodyText.contains("mock-model"))
    #expect(!bodyText.contains("sk-form-key"))

    // 输入为空 → 使用钥匙串里已保存的 Key
    var result2: Result<LLMTestOutcome, LLMError>?
    orch.testConnection(baseURL: "https://api.openai.com/v1", model: "mock-model", keyInput: "") { result2 = $0 }
    if case .success? = result2 {} else { Issue.record("stored key path should succeed") }
    #expect(mock.requests.count == 2)
    #expect(mock.requests[1].value(forHTTPHeaderField: "Authorization") == "Bearer sk-stored-key")

    // 密钥无效
    let mock401 = LLMMockTransport(status: 401, json: "{\"error\":{\"code\":\"invalid_api_key\"}}")
    let orch401 = makeOrchestrator(
      transport: mock401,
      config: LLMUserConfig(enabled: true, baseURL: "https://api.openai.com/v1", model: "m", persona: nil, temperature: nil, maxCallsPerHour: nil),
      recorder: recorder
    )
    var result3: Result<LLMTestOutcome, LLMError>?
    orch401.testConnection(baseURL: "https://api.openai.com/v1", model: "m", keyInput: "bad") { result3 = $0 }
    if case .failure(let err)? = result3 {
      #expect(err == .invalidKey(401))
      #expect(err.humanMessage.contains("API Key 无效"))
    } else {
      Issue.record("401 should map to invalidKey")
    }

    // 超时 / 网络失败
    let mockTimeout = LLMMockTransport(error: .timeout)
    let orchTimeout = makeOrchestrator(
      transport: mockTimeout,
      config: LLMUserConfig(enabled: true, baseURL: "https://api.openai.com/v1", model: "m", persona: nil, temperature: nil, maxCallsPerHour: nil),
      recorder: recorder
    )
    var result4: Result<LLMTestOutcome, LLMError>?
    orchTimeout.testConnection(baseURL: "https://api.openai.com/v1", model: "m", keyInput: "k") { result4 = $0 }
    if case .failure(let err)? = result4 {
      #expect(err == .timeout)
      #expect(err.humanMessage.contains("超时"))
    } else {
      Issue.record("timeout should surface as .timeout")
    }

    // 表单不合法 → 不发起请求
    let mock5 = LLMMockTransport(status: 200, json: "{}")
    let orch5 = makeOrchestrator(
      transport: mock5,
      config: LLMUserConfig(enabled: true, baseURL: "https://api.openai.com/v1", model: "m", persona: nil, temperature: nil, maxCallsPerHour: nil),
      recorder: recorder
    )
    var result5: Result<LLMTestOutcome, LLMError>?
    orch5.testConnection(baseURL: "http://evil.example/v1", model: "m", keyInput: "k") { result5 = $0 }
    if case .failure(let err)? = result5 {
      #expect(err.code == "invalid_config")
    } else {
      Issue.record("invalid base URL should fail config validation")
    }
    #expect(mock5.requests.isEmpty)
  }

  @Test func bridgeRequestIdValidationRejectsInjection() {
    #expect(StageView.isValidLLMRequestId("s1a2b-12"))
    #expect(StageView.isValidLLMRequestId("abc-DEF-123"))
    #expect(!StageView.isValidLLMRequestId(""))
    #expect(!StageView.isValidLLMRequestId(String(repeating: "a", count: 41)))
    #expect(!StageView.isValidLLMRequestId("a b"))
    #expect(!StageView.isValidLLMRequestId("a_b"))
    #expect(!StageView.isValidLLMRequestId("a;alert(1)"))
    #expect(!StageView.isValidLLMRequestId("中文-1"))
  }
}
