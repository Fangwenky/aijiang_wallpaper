import Foundation

/// 迭代 10：LLM 对话增强宿主侧协调（配置/Keychain/上下文/桥接事件）。
/// 渲染层 CSP connect-src 'none' 不能联网：由宿主 URLSession 请求用户配置的端点，再把生成的台词经既有白名单事件送回渲染层显示。
/// 默认关闭；关闭时不构造任何网络会话、不发任何请求。日志只记录配置摘要/长度/耗时/原因码，绝不记录 Key 或回复正文。
extension StageController {

  // MARK: - 启动 / 清理 / 配置同步

  func setupLLM() {
    let orchestrator = LLMOrchestrator(
      transport: URLSessionLLMTransport(),
      testTransport: URLSessionLLMTransport(),
      config: userConfig.llm,
      keyProvider: { [weak self] in self?.llmKeychain.read() ?? nil },
      bubbleCooldownSec: Double(userConfig.bubble?.cooldownSec ?? 6),
      contextProvider: { [weak self] trigger, category in
        guard let self = self else {
          return LLMContext(trigger: trigger, category: category, hour: 12, minute: 0, hostReason: "standby", activityTitle: "待机", affectionLevel: 1, recentTopic: "日常闲聊")
        }
        return self.makeLLMContext(trigger: trigger, category: category)
      },
      nowProvider: { Date().timeIntervalSince1970 }
    )
    orchestrator.onReply = { [weak self] requestId, text in
      DispatchQueue.main.async {
        guard let self = self else { return }
        for s in self.stages.values {
          s.sendHostEvent(["type": "llm-reply", "requestId": requestId, "text": text])
        }
      }
    }
    orchestrator.onFallback = { [weak self] requestId, reason in
      DispatchQueue.main.async {
        guard let self = self else { return }
        for s in self.stages.values {
          s.sendHostEvent(["type": "llm-fallback", "requestId": requestId, "reason": reason])
        }
      }
    }
    orchestrator.onLog = { [weak self] event, fields in
      DispatchQueue.main.async {
        self?.logEvent(event, fields)
      }
    }
    llmOrchestrator = orchestrator
    applyLLMConfigChange()
    logEvent("llm-ready", llmConfigSummaryForLog())
  }

  func cleanupLLM() {
    llmOrchestrator?.shutdown()
    llmOrchestrator = nil
  }

  func applyLLMConfigChange() {
    llmOrchestrator?.config = userConfig.llm
    llmOrchestrator?.bubbleCooldownSec = Double(userConfig.bubble?.cooldownSec ?? 6)
  }

  /// 渲染层是否把「偶尔说话 / 点击」交给 LLM：只有显式开启且端点/模型合法时为 true（否则保持本地台词零延迟）。
  func llmEnabledForRenderer() -> Bool {
    LLMConfigNormalizer.isActive(userConfig.llm)
  }

  /// 发给端点的本地上下文（与设置页「会发送的字段」一一对应；不含 Agent 内容/文件路径/项目名/聊天记录）。
  func makeLLMContext(trigger: String, category: String) -> LLMContext {
    let now = Date()
    let cal = Calendar.current
    return LLMContext(
      trigger: trigger,
      category: category,
      hour: cal.component(.hour, from: now),
      minute: cal.component(.minute, from: now),
      hostReason: reason,
      activityTitle: ActivityCatalog.title(activityCurrent),
      affectionLevel: affectionStore?.state.level ?? 1,
      recentTopic: llmLastTopicLabel
    )
  }

  /// 配置摘要（日志/诊断用）：只含非敏感项，不含 Key / 人设正文 / URL query。
  func llmConfigSummaryForLog() -> [String: Any] {
    let cfg = userConfig.llm
    let endpoint = LLMEndpoint.endpointURL(forBase: cfg?.baseURL ?? "")
    return [
      "enabled": cfg?.enabled ?? false,
      "active": LLMConfigNormalizer.isActive(cfg),
      "endpointHost": endpoint?.host ?? "",
      "endpointPath": endpoint?.path ?? "",
      "model": cfg?.model ?? "",
      "maxCallsPerHour": LLMConfigNormalizer.maxCallsPerHour(cfg),
      "temperature": LLMConfigNormalizer.temperature(cfg),
      "personaChars": LLMConfigNormalizer.persona(cfg).count,
      "keyInKeychain": (cfg?.enabled ?? false) ? llmKeychain.hasKey : false,
      "keychainService": llmKeychain.service,
    ]
  }

  // MARK: - 渲染层桥接（白名单消息 llm-request → 宿主请求 → llm-reply / llm-fallback）

  /// 渲染层气泡上报：只用白名单分类映射「最近话题」中文标签，不保存/不发送台词文本。
  func stageDidReportBubble(category: String, trigger: String) {
    if category == "llm" || category.hasPrefix("llm_") {
      llmLastTopicLabel = "聊天"
    } else {
      llmLastTopicLabel = LLMContextSanitizer.topicLabel(category: category)
    }
  }

  func stageDidReceiveLLMRequest(_ stage: StageView, requestId: String, trigger: String, category: String) {
    guard let orchestrator = llmOrchestrator else {
      stage.sendHostEvent(["type": "llm-fallback", "requestId": requestId, "reason": "unavailable"])
      return
    }
    orchestrator.handleRequest(requestId: requestId, trigger: trigger, category: category)
  }

  /// 设置页「测试连接」。keyInput 为空时使用钥匙串里已保存的 Key；显式用户动作，不受聊天限流计数影响。
  func testLLMConnection(baseURL: String, model: String, keyInput: String?, completion: @escaping (Result<LLMTestOutcome, LLMError>) -> Void) {
    guard let orchestrator = llmOrchestrator else {
      completion(.failure(.invalidConfig("AI 对话尚未就绪")))
      return
    }
    orchestrator.testConnection(baseURL: baseURL, model: model, keyInput: keyInput, completion: completion)
  }

  /// 仅用于设置自检/单测：注入 mock 传输，不发起真实网络请求。
  var llmTestTransportOverride: LLMTransport? {
    get { llmOrchestrator?.testTransportOverride }
    set { llmOrchestrator?.testTransportOverride = newValue }
  }
}
