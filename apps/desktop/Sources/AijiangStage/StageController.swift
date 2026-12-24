import Cocoa
import Carbon.HIToolbox
import ConnectorCore

/// 舞台总控：每显示器窗口生命周期、状态机（待机/空闲/遮挡/锁屏/电池/暂停/停用）、
/// 光标命中穿透、菜单栏与全局快捷键、显示器变化去抖、退出/停用清理。
struct RejectedLocalPack {
  let dir: String
  let reason: String
}

final class StageController: NSObject, NSApplicationDelegate, NSMenuDelegate {
  let options: LaunchOptions
  let configStore: ConfigStore
  var userConfig: UserConfig
  let stats: StatsLogger
  let wallpaperMode: String
  var activeTheme: WallpaperTheme
  var themeMenu: NSMenu?
  var wallpaperSelftestTimer: Timer?

  var stageDir: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
  var packs: [CharacterPackInfo] = []
  var activePack: CharacterPackInfo?
  // 迭代 5：用户本地角色包目录（默认 ~/Library/Application Support/Aijiang/characters/）与大图预缩放缓存
  var charactersDir: URL?
  var localPackCache: CharacterPackCache?
  var packCacheDirs: [String: URL] = [:]
  var packCachePrepared = Set<String>()
  var rejectedLocalPacks: [RejectedLocalPack] = []
  var agentLastUpdateAt: Date?

  var stages: [CGDirectDisplayID: StageView] = [:]
  var stageOrder: [CGDirectDisplayID] = []
  var screenSignature = ""
  var debounceWork: DispatchWorkItem?
  var snapshotTimer: Timer?

  // 状态位
  var disabled = false
  var paused = false
  var locked = false
  var simulatedLock = false
  var sleeping = false
  var idle = false
  var simulatedBattery = false
  var battery = false
  var lowPowerMode = false
  var batteryPercent: Int?
  var boostUntil = Date.distantPast
  var reason = "standby"
  var targetFps = 30
  var lastStateLoggedKey = ""

  // 定时器
  var hitTimer: Timer?
  var stateTimer: Timer?
  var idleTimer: Timer?
  var durationTimer: Timer?
  var simClickTimer: Timer?
  var simClickRemaining = 0
  var simulateAgentTimer: Timer?
  var simulateBubbleTimer: Timer?
  var remoteNavTimer: Timer?
  var hitTickCounter = 0
  var stateTickCounter = 0
  var mouseMonitor: Any?
  var lastCursorLocation = CGPoint(x: -1e9, y: -1e9)
  var lastHitFps = -1

  // 菜单栏 / 快捷键 / 通知
  var statusItem: NSStatusItem?
  var statusSummaryItem: NSMenuItem?
  var statusDetailItem: NSMenuItem?
  var affectionSummaryItem: NSMenuItem?
  var affectionDetailItem: NSMenuItem?
  var affectionStatsItem: NSMenuItem?
  var resetAffectionItem: NSMenuItem?
  var pauseItem: NSMenuItem?
  var disableItem: NSMenuItem?
  var characterMenu: NSMenu?
  var affectionStore: AffectionStore?
  var companionAccum = 0
  var dialogueOverride: Any?
  // 迭代 3：Agent 连接器、设置窗口、配置生效值
  var connectorHost: ConnectorHost?
  var settingsController: SettingsWindowController?
  var onboardingController: OnboardingWindowController?
  var agentAggregate = AggregatedAgentState()
  var agentSeq = 0
  var fpsSetting = 30
  var idleSecSetting = 60
  var configAppliedAtRuntime = false
  var settingsItem: NSMenuItem?
  let hotKeys = HotKeyManager()
  var signalSources: [DispatchSourceSignal] = []
  var occlusionObservers: [NSObjectProtocol] = []
  var workspaceObservers: [NSObjectProtocol] = []
  var lockObservers: [NSObjectProtocol] = []
  var cleanedUp = false
  var isQuitting = false

  // 迭代 8：日程（活动/番茄钟/定时提醒）。全部复用现有 1s stateTick/idleTick，不新增周期定时器。
  var activityCurrent = "idle"
  var activityAmbient = "idle"
  var activitySeq = 0
  var nextAmbientSwitchAt = Date.distantFuture
  var forcedActivity: String?
  var pomodoroState = PomodoroState()
  var pomodoroLastTickAt: Date?
  var lastScheduleSignature = ""
  var lastScheduleSay: [String: Any]?
  let systemNotifier = SystemNotifier()
  var simulateActivityTimer: Timer?
  var simulatePomodoroTimer: Timer?
  var simulateReminderTimer: Timer?
  var scheduleSelftestTimer: Timer?
  var pomodoroStatusItem: NSMenuItem?

  // 迭代 10：LLM 对话增强（默认关闭；API Key 只存 macOS 钥匙串，不写入 config/日志）
  var llmOrchestrator: LLMOrchestrator?
  var llmKeychain: LLMKeychain
  var llmLastTopicLabel = "日常闲聊"

  init(options: LaunchOptions) {
    self.options = options
    let store: ConfigStore
    if let dir = options.configDir, !dir.isEmpty {
      let url = URL(fileURLWithPath: (dir as NSString).expandingTildeInPath, isDirectory: true).standardizedFileURL
      store = ConfigStore(dir: url)
    } else {
      store = ConfigStore()
    }
    self.configStore = store
    let requestedLLMService = (options.llmKeychainService ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    self.llmKeychain = LLMKeychain(service: requestedLLMService.isEmpty ? LLMKeychain.defaultService : requestedLLMService)
    let loaded = store.load()
    self.userConfig = loaded
    self.wallpaperMode = options.wallpaperMode == "overlay" ? "overlay" : "self-drawn"
    let requestedTheme = options.wallpaperTheme ?? loaded.wallpaperTheme
    self.activeTheme = WallpaperTheme.find(requestedTheme)
    self.stats = StatsLogger(path: options.statsPath)
    super.init()
  }

  // MARK: - 启动

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.accessory)
    stageDir = resolveStageDir()
    guard FileManager.default.fileExists(atPath: stageDir.appendingPathComponent("renderer/index.html").path) else {
      FileHandle.standardError.write("stage dir missing renderer/index.html: \(stageDir.path)\n".data(using: .utf8)!)
      exit(2)
    }
    discoverPacks()
    guard let pack = resolveActivePack() else {
      FileHandle.standardError.write("no character packs found in \(stageDir.appendingPathComponent("characters").path)\n".data(using: .utf8)!)
      exit(2)
    }
    activePack = pack

    configStore.ensureDirPermissions()
    applyInitialConfigValues()
    loadDialogueOverride()
    setupAffection()
    setupConnector()
    setupSchedule()
    setupLLM()
    if options.level == "floating" {
      logEvent("warning", ["message": "--level floating 仅用于测量/对照，不是默认桌面壁纸形态；默认启动为 desktop 层级"])
      if options.verbose { print("[stage] WARNING: --level floating is measurement-only; default is desktop layer") }
    }
    if wallpaperMode == "overlay" {
      logEvent("warning", ["message": "--wallpaper-mode overlay 仅用于内部对照，默认是 self-drawn 自绘壁纸层"])
      if options.verbose { print("[stage] WARNING: --wallpaper-mode overlay is internal comparison only; default is self-drawn") }
    }
    if let requested = options.wallpaperTheme, !WallpaperTheme.isValid(requested) {
      logEvent("wallpaper-theme-invalid", ["requested": requested, "fallback": activeTheme.id])
    }
    if let raw = options.wallpaperTheme?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
       let migrated = WallpaperTheme.legacyAliases[raw] {
      logEvent("wallpaper-theme-migrated", ["from": raw, "to": migrated, "source": "cli"])
    }
    logEvent("wallpaper-config", [
      "mode": wallpaperMode,
      "themeId": activeTheme.id,
      "themeName": activeTheme.name,
      "windowOpaque": wallpaperMode != "overlay",
      "sceneEngine": options.sceneEngine ?? "auto",
      "sceneQuality": options.sceneQuality ?? "S0",
      "sceneTime": options.sceneTime ?? -1,
      "simulateHour": options.simulateHour ?? -1,
      "simulateReduceMotion": options.simulateReduceMotion,
    ])

    let power = currentPowerInfo()
    battery = power.onBattery
    lowPowerMode = power.lowPowerMode
    batteryPercent = power.percent
    simulatedBattery = options.simulateBattery
    simulatedLock = options.simulateLock
    disabled = options.startDisabled

    writeMeta()
    setupSignals()
    setupObservers()
    setupTimers()
    if !options.noTray { setupMenuBar() }
    if !options.noHotkeys { setupHotKeys() }

    if disabled {
      logEvent("start-disabled")
    } else {
      createAllWindows()
    }
    updateMenu()

    if let d = options.duration {
      durationTimer = Timer.scheduledTimer(withTimeInterval: max(0.5, d), repeats: false) { [weak self] _ in
        self?.logEvent("duration-reached", ["seconds": d])
        self?.quitGracefully()
      }
    }
    if options.wallpaperSnapshot != nil {
      let delay = options.sceneTime != nil ? 1.6 : 2.6
      snapshotTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
        self?.writeWallpaperSnapshotIfRequested()
      }
    }
    if let d = options.simClickDelay {
      simClickRemaining = max(1, options.simClickCount)
      simClickTimer = Timer.scheduledTimer(withTimeInterval: max(0.05, d), repeats: false) { [weak self] _ in
        self?.fireSimClick()
      }
    }
    if let d = options.remoteNavTestDelay {
      remoteNavTimer = Timer.scheduledTimer(withTimeInterval: max(0.5, d), repeats: false) { [weak self] _ in
        self?.stages.values.first?.attemptRemoteNavigationForTest()
      }
    }
    // 迭代 7：壁纸视觉层测试钩子（模拟 Agent 状态 / 模拟气泡分类），不经过 socket、不注入 OS 输入
    if options.simulateAgentState != nil {
      simulateAgentTimer = Timer.scheduledTimer(withTimeInterval: max(0.2, options.simulateAgentDelay), repeats: false) { [weak self] _ in
        self?.injectSimulatedAgent()
      }
    }
    if let cat = options.simulateBubbleCategory {
      simulateBubbleTimer = Timer.scheduledTimer(withTimeInterval: max(0.2, options.simulateBubbleDelay), repeats: false) { [weak self] _ in
        guard let self = self else { return }
        self.logEvent("simulate-bubble", ["category": cat, "windows": self.stages.count])
        for s in self.stages.values { s.sendHostEvent(["type": "simulate-bubble", "category": cat]) }
      }
    }
    // 迭代 8：日程测试钩子（活动切换 / 番茄钟专注·休息·结束 / 定时提醒），全部应用内，不注入 OS 输入
    if let act = options.simulateActivity {
      simulateActivityTimer = Timer.scheduledTimer(withTimeInterval: max(0.2, options.simulateActivityDelay), repeats: false) { [weak self] _ in
        self?.injectSimulatedActivity(act)
      }
    }
    if let mode = options.simulatePomodoro {
      simulatePomodoroTimer = Timer.scheduledTimer(withTimeInterval: max(0.2, options.simulatePomodoroDelay), repeats: false) { [weak self] _ in
        self?.injectSimulatedPomodoro(mode)
      }
    }
    if let text = options.simulateReminderText {
      simulateReminderTimer = Timer.scheduledTimer(withTimeInterval: max(0.2, options.simulateReminderDelay), repeats: false) { [weak self] _ in
        self?.injectSimulatedReminder(text)
      }
    }
    if options.openSettings || options.settingsSelfTest || options.scheduleSelfTest {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.openSettingsAction() }
    }
    if options.settingsSelfTest {
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in self?.runSettingsSelfTest() }
    }
    if options.scheduleSelfTest {
      scheduleSelftestTimer = Timer.scheduledTimer(withTimeInterval: 1.6, repeats: false) { [weak self] _ in
        self?.runScheduleSelfTest()
      }
    }
    if options.wallpaperSelfTest {
      wallpaperSelftestTimer = Timer.scheduledTimer(withTimeInterval: 2.2, repeats: false) { [weak self] _ in
        self?.runWallpaperSelfTest()
      }
    }
    // 迭代 6：首次启动引导（可跳过、写入 ui-state.json、可在设置里重看）
    if options.showOnboarding || options.onboardingSelfTest {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.showOnboarding(force: true) }
    } else if !options.noOnboarding && !options.settingsSelfTest && !options.wallpaperSelfTest && !options.menuSelfTest && !options.scheduleSelfTest && !options.openSettings {
      let store = UIStateStore(configStore: configStore)
      if store.needsOnboarding {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
          self?.showOnboarding(force: false)
        }
      }
    }
    if options.onboardingSelfTest {
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in self?.runOnboardingSelfTest() }
    }
    if options.menuSelfTest {
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in self?.runMenuSelfTest() }
    }
    if options.showMenu {
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.popupMenuForScreenshot() }
    }
  }

  // MARK: - 迭代 3：配置生效值 / Agent 连接器

  private func clampFPS(_ v: Int) -> Int { max(1, min(60, v)) }

  private func applyInitialConfigValues() {
    fpsSetting = options.fpsExplicit ? clampFPS(options.fps) : clampFPS(userConfig.fps ?? options.fps)
    idleSecSetting = options.idleSecExplicit ? max(1, options.idleSec) : max(1, min(86400, userConfig.idleSec ?? options.idleSec))
  }

  private func applyConfigValuesForSettings() {
    configAppliedAtRuntime = true
    if let f = userConfig.fps { fpsSetting = clampFPS(f) }
    if let i = userConfig.idleSec { idleSecSetting = max(1, min(86400, i)) }
    if let requested = userConfig.characterPack,
       let hit = packs.first(where: { $0.id == requested || $0.dirName == requested }) {
      // 本地存在角色包时忽略未显式选择的内置占位默认值，保持自动选中的本地 AI 娘，不写回 config.json
      if !placeholderOverriddenByLocal(hit) {
        activePack = hit
      }
    }
  }

  private func setupConnector() {
    let home: URL
    if let h = options.agentHome, !h.isEmpty {
      home = URL(fileURLWithPath: (h as NSString).expandingTildeInPath, isDirectory: true).standardizedFileURL
    } else {
      home = ConnectorPaths.defaultHome()
    }
    let host = ConnectorHost(paths: ConnectorPaths(home: home), captureSummary: userConfig.agentConnector?.captureSummary ?? false)
    host.onLog = { [weak self] event, fields in self?.logEvent(event, fields) }
    host.onEventAccepted = { [weak self] event, origin in
      self?.logEvent("agent-event-received", [
        "origin": origin,
        "source": event.source,
        "state": event.state.rawValue,
        "tool": event.toolName ?? "",
        "project": event.project,
        "receivedAtMs": Int(Date().timeIntervalSince1970 * 1000),
      ])
    }
    host.onDone = { [weak self] _ in self?.handleAgentDone() }
    host.onChange = { [weak self] agg in self?.handleAgentAggregate(agg) }
    connectorHost = host
    if !host.start() {
      logEvent("connector-start-failed", ["socket": host.paths.socketURL.path])
    }
    agentAggregate = host.currentAggregate()
  }

  /// 测试钩子（--simulate-agent）：向聚合状态注入模拟 Agent 状态（应用内状态，不经过 socket/文件、不注入 OS 输入）。
  private func injectSimulatedAgent() {
    guard let raw = options.simulateAgentState else { return }
    let state = AgentState(rawValue: raw) ?? .idle
    let count = max(1, min(99, options.simulateAgentCount))
    let sessions = max(1, min(99, options.simulateAgentSessions ?? count))
    let label = options.simulateAgentLabel
    let agg: AggregatedAgentState
    if state == .idle {
      agg = AggregatedAgentState()
    } else {
      agg = AggregatedAgentState(
        state: state,
        activeCount: count,
        sessionCount: sessions,
        label: label,
        summary: nil,
        updatedAt: Int(Date().timeIntervalSince1970 * 1000),
        topSource: options.simulateAgentSource,
        topSession: "simulated",
        topProject: "demo",
        topTool: state == .running_tool ? label : nil
      )
    }
    logEvent("simulate-agent", ["state": state.rawValue, "count": count, "sessions": sessions, "label": label, "source": options.simulateAgentSource])
    handleAgentAggregate(agg)
  }

  private func handleAgentAggregate(_ agg: AggregatedAgentState) {
    let prev = agentAggregate
    agentAggregate = agg
    let visualChanged = prev.state != agg.state || prev.label != agg.label || prev.activeCount != agg.activeCount || prev.sessionCount != agg.sessionCount || prev.summary != agg.summary
    guard visualChanged else { return }
    agentSeq += 1
    agentLastUpdateAt = Date()
    logEvent("agent-state", [
      "state": agg.state.rawValue,
      "activeCount": agg.activeCount,
      "sessionCount": agg.sessionCount,
      "label": agg.label,
      "hasSummary": agg.summary != nil,
      "seq": agentSeq,
    ])
    let dict = currentStateDict()
    for stage in stages.values { stage.pushState(dict) }
    if prev.state != agg.state {
      switch agg.state {
      case .done:
        for stage in stages.values { stage.triggerScenePulse(.agentDone) }
      case .error:
        for stage in stages.values { stage.triggerScenePulse(.agentError) }
      default:
        break
      }
    }
    updateMenu()
  }

  private func handleAgentDone() {
    guard let store = affectionStore else { return }
    if let gain = store.addAgentDone() {
      logAffectionGain(gain)
      if gain.leveledUp { handleLevelUp(gain) }
      updateMenu()
      settingsController?.refreshAffection()
    }
  }

  func updateUserConfig(rebuild: Bool = true, _ mutate: (inout UserConfig) -> Void) {
    var cfg = userConfig
    mutate(&cfg)
    userConfig = configStore.save(cfg)
    applyConfigValuesForSettings()
    connectorHost?.setCaptureSummary(userConfig.agentConnector?.captureSummary ?? false)
    loadDialogueOverride()
    applyScheduleConfigChange(now: Date())
    applyLLMConfigChange()
    if rebuild && !disabled { rebuildAllWindows() }
    updateState(force: true)
    updateMenu()
    logEvent("config-updated", [
      "characterPack": activePack?.id ?? "",
      "renderer": rendererSetting(),
      "fps": fpsSetting,
      "bubble": bubbleConfigDict(),
      "captureSummary": userConfig.agentConnector?.captureSummary ?? false,
      "dialogueOverride": userConfig.dialoguePath != nil || options.dialoguePath != nil,
      "schedule": scheduleConfigSummaryForLog(),
      "llm": llmConfigSummaryForLog(),
    ])
  }

  /// 切换壁纸主题：原地更新所有舞台背景（不重建窗口/WebView），写回 config.json（schema v3）。
  func updateWallpaperTheme(_ id: String) {
    let theme = WallpaperTheme.find(id)
    if theme.id == activeTheme.id { return }
    activeTheme = theme
    var cfg = userConfig
    cfg.wallpaperTheme = theme.id
    userConfig = configStore.save(cfg)
    for stage in stages.values { stage.applyTheme(theme) }
    // 主题强调色联动：向渲染层推送新的 themeAccent（气泡/HUD/升级卡/爱心 200ms 过渡）
    let themeState = currentStateDict()
    for stage in stages.values { stage.pushState(themeState) }
    logEvent("wallpaper-theme-changed", [
      "themeId": theme.id,
      "themeName": theme.name,
      "windows": stages.count,
      "backgroundViews": stages.values.filter { $0.hasBackground }.count,
    ])
    updateMenu()
  }

  func settingsThemeID() -> String { activeTheme.id }
  func settingsWallpaperMode() -> String { wallpaperMode }

  @objc private func selectWallpaperTheme(_ sender: NSMenuItem) {
    guard let id = sender.representedObject as? String else { return }
    updateWallpaperTheme(id)
    settingsController?.refresh()
  }

  @objc func openSettingsAction() {
    if settingsController == nil {
      settingsController = SettingsWindowController(controller: self)
    }
    settingsController?.show()
  }

  func preferredWindowScreen() -> NSScreen? {
    if let first = stageOrder.first, let stage = stages[first] { return stage.screen }
    return NSScreen.main ?? NSScreen.screens.first
  }

  func settingsRendererSetting() -> String { rendererSetting() }
  func settingsFPS() -> Int { fpsSetting }

  /// 随 App 分发的 aijiang-agent 绝对路径（不存在时退回 PATH 命令名）。
  func agentExecutablePath() -> String {
    if let dir = Bundle.main.executableURL?.deletingLastPathComponent() {
      let bundled = dir.appendingPathComponent("aijiang-agent")
      if FileManager.default.isExecutableFile(atPath: bundled.path) { return bundled.path }
    }
    return "aijiang-agent"
  }

  private func fireSimClick() {
    guard let stage = stages.values.first else {
      simClickRemaining = 0
      return
    }
    let cssX = (stage.hitMask?.x ?? 0) + (stage.hitMask?.w ?? 200) / 2
    let cssY = (stage.hitMask?.y ?? 0) + (stage.hitMask?.h ?? 200) * 0.45
    stage.sendSyntheticClick(cssX: cssX, cssY: cssY)
    simClickRemaining -= 1
    if simClickRemaining > 0 {
      simClickTimer = Timer.scheduledTimer(withTimeInterval: max(0.05, options.simClickInterval), repeats: false) { [weak self] _ in
        self?.fireSimClick()
      }
    }
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    .terminateNow
  }

  func applicationWillTerminate(_ notification: Notification) {
    logEvent("will-terminate")
    cleanup()
  }

  // MARK: - 路径与角色包

  private func resolveStageDir() -> URL {
    let fm = FileManager.default
    if let s = options.stageDir { return URL(fileURLWithPath: s, isDirectory: true) }
    if let env = ProcessInfo.processInfo.environment["AIJIANG_STAGE_DIR"], !env.isEmpty {
      return URL(fileURLWithPath: env, isDirectory: true)
    }
    if let res = Bundle.main.resourceURL {
      let bundled = res.appendingPathComponent("stage", isDirectory: true)
      if fm.fileExists(atPath: bundled.appendingPathComponent("renderer/index.html").path) { return bundled }
    }
    var candidates: [URL] = []
    let cwd = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
    candidates.append(cwd.appendingPathComponent("build/stage", isDirectory: true))
    let exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    var cur = exe.deletingLastPathComponent()
    for _ in 0..<8 {
      candidates.append(cur.appendingPathComponent("build/stage", isDirectory: true))
      cur = cur.deletingLastPathComponent()
    }
    let srcDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    candidates.append(srcDir.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("build/stage", isDirectory: true))
    for c in candidates where fm.fileExists(atPath: c.appendingPathComponent("renderer/index.html").path) {
      return c
    }
    return candidates[0]
  }

  private func resolveCharactersDir() -> URL {
    if let s = options.charactersDir, !s.isEmpty {
      return URL(fileURLWithPath: (s as NSString).expandingTildeInPath, isDirectory: true).standardizedFileURL
    }
    if let env = ProcessInfo.processInfo.environment["AIJIANG_CHARACTERS_DIR"], !env.isEmpty {
      return URL(fileURLWithPath: (env as NSString).expandingTildeInPath, isDirectory: true).standardizedFileURL
    }
    return configStore.charactersDirURL
  }

  private func resolveCharactersCacheDir() -> URL {
    if let s = options.charactersCacheDir, !s.isEmpty {
      return URL(fileURLWithPath: (s as NSString).expandingTildeInPath, isDirectory: true).standardizedFileURL
    }
    if let env = ProcessInfo.processInfo.environment["AIJIANG_CHARACTERS_CACHE_DIR"], !env.isEmpty {
      return URL(fileURLWithPath: (env as NSString).expandingTildeInPath, isDirectory: true).standardizedFileURL
    }
    return configStore.charactersCacheDirURL
  }

  private func discoverBuiltinPacks() -> [CharacterPackInfo] {
    let charsDir = stageDir.appendingPathComponent("characters", isDirectory: true)
    guard let entries = try? FileManager.default.contentsOfDirectory(at: charsDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return [] }
    var found: [CharacterPackInfo] = []
    for dir in entries {
      if PackPaths.isSymlink(dir) {
        logEvent("character-pack-rejected", ["dir": dir.lastPathComponent, "source": "builtin", "reason": "symlink"])
        continue
      }
      guard PackPaths.isDirectory(dir) else { continue }
      let manifestURL = dir.appendingPathComponent("character.json")
      guard let data = try? Data(contentsOf: manifestURL),
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            obj["format"] as? String == "aijiang-character",
            (obj["formatVersion"] as? Int) == 1 else { continue }
      let id = (obj["id"] as? String) ?? dir.lastPathComponent
      let name = (obj["name"] as? String) ?? id
      found.append(CharacterPackInfo(id: id, name: name, dirName: dir.lastPathComponent, manifest: obj, source: "builtin"))
    }
    return found.sorted { $0.id < $1.id }
  }

  private func discoverPacks() {
    let builtin = discoverBuiltinPacks()
    charactersDir = resolveCharactersDir()
    rejectedLocalPacks.removeAll()
    let local = LocalCharacterPackScanner.scan(root: charactersDir!, log: { [weak self] event, fields in
      self?.captureRejected(event: event, fields: fields)
      self?.logEvent(event, fields)
    })
    localPackCache = CharacterPackCache(root: resolveCharactersCacheDir(), maxEdge: options.packCacheEdge)
    packs = CharacterPackCatalog.merge(builtin: builtin, local: local, log: { [weak self] event, fields in
      self?.captureRejected(event: event, fields: fields)
      self?.logEvent(event, fields)
    })
  }

  private func captureRejected(event: String, fields: [String: Any]) {
    guard event == "character-pack-rejected" || event == "character-pack-skipped" else { return }
    guard let dir = fields["dir"] as? String else { return }
    let reason = (fields["reason"] as? String) ?? ""
    if !rejectedLocalPacks.contains(where: { $0.dir == dir && $0.reason == reason }) {
      rejectedLocalPacks.append(RejectedLocalPack(dir: dir, reason: reason))
    }
  }

  /// 重新扫描本地角色包（免重启）；保留当前角色（若仍存在），否则回退默认角色。
  func rescanCharacterPacks() {
    let builtin = discoverBuiltinPacks()
    if charactersDir == nil { charactersDir = resolveCharactersDir() }
    rejectedLocalPacks.removeAll()
    let local = LocalCharacterPackScanner.scan(root: charactersDir!, log: { [weak self] event, fields in
      self?.captureRejected(event: event, fields: fields)
      self?.logEvent(event, fields)
    })
    packCachePrepared.removeAll()
    let prevID = activePack?.id
    packs = CharacterPackCatalog.merge(builtin: builtin, local: local, log: { [weak self] event, fields in
      self?.captureRejected(event: event, fields: fields)
      self?.logEvent(event, fields)
    })
    if let prevID = prevID, let hit = packs.first(where: { $0.id == prevID }), !placeholderOverriddenByLocal(hit) {
      activePack = hit
    } else if let def = CharacterPackCatalog.defaultPack(in: packs) {
      activePack = def
      logEvent("character-auto-selected", [
        "packId": def.id,
        "reason": "rescan-fallback",
        "dynamic": def.isDynamic,
        "source": def.source,
      ])
    }
    logEvent("characters-rescanned", [
      "charsDir": charactersDir?.path ?? "",
      "accepted": packs.count,
      "local": packs.filter { $0.source == "local" }.count,
      "rejected": rejectedLocalPacks.count,
      "active": activePack?.id ?? "",
    ])
    updateMenu()
  }

  /// 准备并返回用户本地角色包目录（目录 0700，不自动打开 Finder）。
  func prepareCharactersDirectory() -> URL? {
    let dir = charactersDir ?? resolveCharactersDir()
    charactersDir = dir
    let ok = LocalCharacterPackScanner.ensureDirectory(dir, log: { [weak self] event, fields in self?.logEvent(event, fields) })
    return ok ? dir : nil
  }

  /// 角色包原始目录（本地包位于用户应用数据目录，内置包位于 stageDir/characters）。
  func originalPackDir(for pack: CharacterPackInfo) -> URL {
    if pack.source == "local", let root = charactersDir {
      return root.appendingPathComponent(pack.dirName, isDirectory: true)
    }
    return stageDir.appendingPathComponent("characters", isDirectory: true).appendingPathComponent(pack.dirName, isDirectory: true)
  }

  /// 渲染层 URL 的相对前缀：内置包仍用 ../characters/<dir>/；本地包经自定义 scheme 映射到 ../local-characters/<pack-id>/。
  func packBase(for pack: CharacterPackInfo) -> String {
    pack.source == "local" ? "../local-characters/\(pack.id)/" : "../characters/\(pack.dirName)/"
  }

  /// 本地角色包大图预缩放缓存目录（按需构建并记忆；内置包返回 nil）。
  func cacheDir(for pack: CharacterPackInfo) -> URL? {
    guard pack.source == "local", let cache = localPackCache else { return nil }
    if packCachePrepared.contains(pack.id) { return packCacheDirs[pack.id] }
    packCachePrepared.insert(pack.id)
    if let dir = cache.prepare(pack: pack, packDir: originalPackDir(for: pack), log: { [weak self] event, fields in
      self?.logEvent(event, fields)
    }) {
      packCacheDirs[pack.id] = dir
      return dir
    }
    return nil
  }

  /// 选择当前角色：
  /// 1) CLI `--character` 显式指定可强制任意角色；
  /// 2) config.json 指向本地包或用户显式选择的角色时尊重配置；
  /// 3) 本地存在角色包时忽略内置占位默认值，自动选本地动态包（priority 高者优先）→ 本地其它包；
  /// 4) 仅在没有任何本地包时回退内置原创占位。自动选择不写回 config.json。
  /// 内置占位默认值在存在本地角色包且用户未显式选回内置占位时，被自动本地角色覆盖。
  /// （用户显式选择内置占位 → characterPackExplicit=true 且配置值为内置占位 id，则保留选择）
  private func placeholderOverriddenByLocal(_ pack: CharacterPackInfo) -> Bool {
    guard pack.source == "builtin", pack.id == CharacterPackCatalog.builtinDefaultID else { return false }
    guard packs.contains(where: { $0.source == "local" }) else { return false }
    if userConfig.characterPackExplicit == true, userConfig.characterPack == CharacterPackCatalog.builtinDefaultID { return false }
    return true
  }

  private func resolveActivePack() -> CharacterPackInfo? {
    if let forced = options.character, !forced.isEmpty {
      if let hit = packs.first(where: { $0.id == forced || $0.dirName == forced }) {
        logEvent("character-selected", ["packId": hit.id, "reason": "cli-override", "dynamic": hit.isDynamic])
        return hit
      }
      logEvent("warning", ["message": "character pack not found", "requested": forced])
    }
    if let req = userConfig.characterPack,
       let hit = packs.first(where: { $0.id == req || $0.dirName == req }) {
      if !placeholderOverriddenByLocal(hit) {
        logEvent("character-selected", ["packId": hit.id, "reason": "config", "dynamic": hit.isDynamic])
        return hit
      }
    } else if let req = userConfig.characterPack {
      logEvent("warning", ["message": "character pack not found, fallback to default", "requested": req])
    }
    if let local = CharacterPackCatalog.defaultLocalPack(in: packs) {
      logEvent("character-auto-selected", [
        "packId": local.id,
        "reason": "local-preferred",
        "dynamic": local.isDynamic,
        "priority": local.dynamicPriority,
      ])
      return local
    }
    if let def = packs.first(where: { $0.id == CharacterPackCatalog.builtinDefaultID }) {
      logEvent("character-auto-selected", ["packId": def.id, "reason": "no-local-packs", "dynamic": false])
      return def
    }
    return packs.first
  }

  private func rendererSetting() -> String {
    let configured = configAppliedAtRuntime ? userConfig.renderer : (options.renderer ?? userConfig.renderer)
    let r = configured ?? "auto"
    let allowed: Set<String> = ["auto", "pixi", "canvas", "css"]
    return allowed.contains(r) ? r : "auto"
  }

  // MARK: - 窗口生命周期

  private func selectedScreens() -> [NSScreen] {
    let all = NSScreen.screens
    guard let filter = options.displayFilter else { return all }
    if filter == "main" {
      if let main = NSScreen.main,
         let id = (main.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value,
         let hit = all.first(where: { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id }) {
        return [hit]
      }
      return Array(all.prefix(1))
    }
    guard let id = UInt32(filter) else { return all }
    let matched = all.filter { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id }
    return matched.isEmpty ? all : matched
  }

  private func screenSignature(_ screens: [NSScreen]) -> String {
    screens.compactMap { s -> String? in
      let id = (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
      return "\(id):\(Int(s.frame.origin.x)),\(Int(s.frame.origin.y)),\(Int(s.frame.width)),\(Int(s.frame.height)):\(s.backingScaleFactor)"
    }.sorted().joined(separator: "|")
  }

  private func createAllWindows() {
    guard !disabled, stages.isEmpty else { return }
    let screens = selectedScreens()
    screenSignature = screenSignature(screens)
    guard let pack = activePack else { return }
    _ = cacheDir(for: pack)
    for screen in screens {
      let stage = StageView(controller: self, screen: screen, stageDir: stageDir, pack: pack,
                            packBase: packBase(for: pack),
                            localCharactersDir: charactersDir, localCacheRoot: localPackCache?.root,
                            rendererSetting: rendererSetting(), fps: fpsSetting, idleSec: idleSecSetting,
                            layout: options.layout, level: options.level, options: options,
                            bubbleConfig: bubbleConfigDict(), dialogueOverride: dialogueOverride, packDialogue: loadPackDialogue(pack),
                            theme: activeTheme, wallpaperMode: wallpaperMode)
      stages[stage.displayID] = stage
      stageOrder.append(stage.displayID)
      let token = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: stage.window, queue: .main) { [weak self, weak stage] _ in
        guard let self = self, let stage = stage else { return }
        if stage.refreshOcclusion() {
          self.logEvent("occlusion", ["visible": stage.occlusionVisible, "display": stage.displayID])
          self.updateState()
        }
      }
      occlusionObservers.append(token)
      logEvent("window-shown", [
        "display": stage.displayID,
        "frame": NSStringFromRect(screen.frame),
        "level": Int(stage.window.level.rawValue),
        "backingScale": screen.backingScaleFactor,
        "pack": pack.id,
        "rendererRequested": rendererSetting(),
        "wallpaperMode": wallpaperMode,
        "wallpaperTheme": activeTheme.id,
        "windowOpaque": stage.window.isOpaque,
        "backgroundView": stage.hasBackground,
      ])
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
      _ = self?.refreshOcclusionAll(log: true, silent: true)
      self?.updateState(force: true)
    }
    updateState(force: true)
  }

  private func destroyAllStages() {
    for token in occlusionObservers { NotificationCenter.default.removeObserver(token) }
    occlusionObservers.removeAll()
    for id in stageOrder {
      if let stage = stages[id] {
        logEvent("window-destroyed", ["display": id])
        stage.destroy()
      }
    }
    stages.removeAll()
    stageOrder.removeAll()
  }

  private func rebuildAllWindows() {
    guard !disabled else { return }
    destroyAllStages()
    createAllWindows()
  }

  private func refreshOcclusionAll(log: Bool, silent: Bool = false) -> Bool {
    if options.ignoreOcclusion {
      for stage in stages.values {
        if !stage.occlusionVisible {
          stage.occlusionVisible = true
          if log && !silent { logEvent("occlusion", ["visible": true, "display": stage.displayID, "forced": true]) }
        }
      }
      return false
    }
    var any = false
    for stage in stages.values {
      if stage.refreshOcclusion() {
        any = true
        if log && !silent {
          logEvent("occlusion", ["visible": stage.occlusionVisible, "display": stage.displayID])
        }
      }
    }
    return any
  }

  // MARK: - 状态机

  private func computeSnapshot() -> (reason: String, fps: Int) {
    if disabled { return ("disabled", 0) }
    if paused { return ("paused", 0) }
    if locked || simulatedLock || sleeping { return ("locked", 0) }
    if !options.ignoreOcclusion && !stages.isEmpty && !stages.values.contains(where: { $0.occlusionVisible }) { return ("occluded", 0) }
    let base = fpsSetting
    let batteryActive = !options.ignoreBattery && (battery || simulatedBattery || lowPowerMode)
    if Date() < boostUntil { return ("standby", base) }
    if idle { return ("idle", 0) }
    // 电池供电：壁纸背景与角色渲染层一起暂停（0fps，静态画面），不保留 15fps 动画解码（ADR-0016）
    if batteryActive { return ("battery", 0) }
    return ("standby", base)
  }

  func currentStateDict() -> [String: Any] {
    var dict: [String: Any] = [
      "targetFps": targetFps,
      "reason": reason,
      "paused": paused,
      "locked": locked || simulatedLock || sleeping,
      "idle": idle,
      "occluded": reason == "occluded",
      "battery": battery || simulatedBattery || lowPowerMode,
      "disabled": disabled,
      "agentState": agentAggregate.state.rawValue,
      "agentActiveCount": agentAggregate.activeCount,
      "agentLabel": agentAggregate.label,
      "agentSeq": agentSeq,
      "agentTool": agentAggregate.topTool ?? "",
      "agentSource": agentAggregate.topSource,
      "agentSessionCount": agentAggregate.sessionCount,
      "themeAccent": String(format: "#%06X", activeTheme.uiAccentHex),
      "localHour": sceneLocalHour(),
      "reduceMotion": options.simulateReduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
      "activityId": activityCurrent,
      "activitySeq": activitySeq,
      "pomodoroPhase": pomodoroState.phase.wire,
      "pomodoroRemainingSec": pomodoroState.remainingSec,
      "pomodoroTotalSec": pomodoroState.totalSec,
      "pomodoroRound": pomodoroState.round,
      "llmEnabled": llmEnabledForRenderer(),
    ]
    if let s = agentAggregate.summary, !s.isEmpty { dict["agentSummary"] = s }
    return dict
  }

  private func updateState(force: Bool = false) {
    let snap = computeSnapshot()
    let key = "\(snap.reason):\(snap.fps)"
    if key != lastStateLoggedKey || force {
      let prev = lastStateLoggedKey
      reason = snap.reason
      targetFps = snap.fps
      lastStateLoggedKey = key
      if targetFps == 0 {
        for stage in stages.values {
          stage.cursorInside = false
          _ = stage.setIgnoresMouse(true)
        }
      }
      if prev != key || force {
        logEvent("state", [
          "reason": reason,
          "targetFps": targetFps,
          "paused": paused,
          "locked": locked || simulatedLock || sleeping,
          "idle": idle,
          "battery": battery || simulatedBattery || lowPowerMode,
          "windows": stages.count,
        ])
      }
      let dict = currentStateDict()
      for stage in stages.values { stage.pushState(dict) }
      updateMenu()
    }
  }

  // MARK: - 定时器

  private func setupTimers() {
    // 命中测试改为事件驱动：全局鼠标事件监听（移动时立即计算）；
    // 原 4Hz hit + 1Hz state + 1Hz idle 三个周期定时器合并为单个 1Hz 家庭定时器，
    // 光标静止时不再 4Hz 唤醒主线程，降低宿主绝对 CPU 与唤醒次数（ADR-0016）。
    mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .leftMouseDown, .rightMouseDown, .scrollWheel]) { [weak self] _ in
      self?.hitTick()
    }
    let housekeeping = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in self?.housekeepingTick() }
    housekeeping.tolerance = 0.15
    stateTimer = housekeeping
    RunLoop.main.add(housekeeping, forMode: .common)
  }

  /// 合并后的 1Hz 家庭定时器：空闲判定 → 光标安全兜底命中测试 → 状态/电源/遮挡/日程/陪伴/采样。
  private func housekeepingTick() {
    let idleSeconds = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    let nowIdle = options.simulateIdle || idleSeconds >= Double(max(1, idleSecSetting))
    if nowIdle != idle {
      idle = nowIdle
      logEvent("idle", ["idle": idle, "idleSeconds": Int(idleSeconds)])
    }
    hitTick()
    stateTick()
  }

  /// 光标命中测试：宿主本地 alpha 掩码查表，只在光标移动/状态变化时计算，不唤醒 WebContent。
  private func hitTick(force: Bool = false) {
    guard !disabled, !stages.isEmpty else { return }
    let snap = computeSnapshot()
    if snap.fps == 0 {
      for stage in stages.values where stage.setIgnoresMouse(true) {
        stage.cursorInside = false
      }
      lastHitFps = 0
      return
    }
    let loc = NSEvent.mouseLocation
    if !force && loc == lastCursorLocation && snap.fps == lastHitFps {
      return
    }
    lastCursorLocation = loc
    lastHitFps = snap.fps
    var anyHitEdge = false
    for stage in stages.values {
      let f = stage.screen.frame
      let cssX = Double(loc.x - f.minX)
      let cssY = Double(f.maxY - loc.y)
      var hit = false
      if cssX >= 0, cssX < Double(f.width), cssY >= 0, cssY < Double(f.height), let mask = stage.hitMask {
        hit = mask.hit(cssX: cssX, cssY: cssY)
      }
      let wasInside = stage.cursorInside
      if hit && !wasInside { anyHitEdge = true }
      let changed = wasInside != hit
      stage.cursorInside = hit
      let ignoreChanged = stage.setIgnoresMouse(!hit)
      if changed {
        logEvent("hit", ["hit": hit, "cssX": Int(cssX), "cssY": Int(cssY), "display": stage.displayID])
      } else if ignoreChanged && options.verbose {
        logEvent("hit-window", ["ignore": !hit, "display": stage.displayID])
      }
    }
    if anyHitEdge {
      // 光标进入角色区域时短暂回到待机帧率（不无限续期，允许静止后正常进入空闲）
      boostUntil = Date().addingTimeInterval(3.0)
      updateState()
    }
  }

  private func stateTick() {
    stateTickCounter += 1
    if stateTickCounter % 5 == 0 {
      let p = currentPowerInfo()
      if p.onBattery != battery || p.lowPowerMode != lowPowerMode || p.percent != batteryPercent {
        battery = p.onBattery
        lowPowerMode = p.lowPowerMode
        batteryPercent = p.percent
        logEvent("power", ["onBattery": battery, "lowPowerMode": lowPowerMode, "percent": batteryPercent ?? -1])
      }
    }
    if refreshOcclusionAll(log: true) { updateState() }
    updateState()
    if stateTickCounter % 60 == 0, !stages.isEmpty {
      let h = sceneLocalHour()
      for stage in stages.values { stage.applySceneHour(h) }
    }
    tickSchedule(now: Date())
    recordCompanionSecondIfActive()
    if stateTickCounter % 5 == 0 {
      for stage in stages.values {
        if let progress = stage.videoProgress() {
          var fields = progress
          fields["display"] = stage.displayID
          logEvent("video-progress", fields)
        }
      }
      let aff = affectionStore?.state
      stats.write("sample", [
        "label": options.label,
        "disabled": disabled,
        "windows": stages.count,
        "targetFps": targetFps,
        "reason": reason,
        "paused": paused,
        "locked": locked || simulatedLock || sleeping,
        "idle": idle,
        "battery": battery || simulatedBattery || lowPowerMode,
        "occludedWindows": stages.values.filter { !$0.occlusionVisible }.count,
        "visibleWindows": stages.values.filter { $0.occlusionVisible }.count,
        "hit": stages.values.contains { $0.cursorInside },
        "renderer": stages.values.first?.rendererKind ?? "none",
        "pack": activePack?.id ?? "",
        "wallpaperMode": wallpaperMode,
        "wallpaperTheme": activeTheme.id,
        "backgroundSpeed": stages.values.first?.backgroundSpeed ?? 0,
        "windowOpaque": stages.values.first?.window.isOpaque ?? false,
        "agentState": agentAggregate.state.rawValue,
        "agentActiveCount": agentAggregate.activeCount,
        "agentSessions": agentAggregate.sessionCount,
        "agentLabel": agentAggregate.label,
        "affectionLevel": aff?.level ?? 1,
        "affectionTotalXp": aff?.totalXP ?? 0,
        "affectionXpInLevel": aff?.xpInLevel ?? 0,
        "affectionXpNeeded": aff?.xpNeeded ?? 60,
        "affectionClicks": aff?.clicks ?? 0,
        "affectionCompanionSeconds": aff?.companionSeconds ?? 0,
      ])
    }
  }

  // MARK: - 通知（显示器 / 睡眠 / 锁屏）

  private func setupObservers() {
    NotificationCenter.default.addObserver(self, selector: #selector(screenParametersChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    let wc = NSWorkspace.shared.notificationCenter
    workspaceObservers.append(wc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
      guard let self = self else { return }
      self.sleeping = true
      self.logEvent("sleep")
      self.updateState(force: true)
    })
    workspaceObservers.append(wc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
      guard let self = self else { return }
      self.sleeping = false
      self.logEvent("wake")
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
        guard let self = self else { return }
        if !self.disabled {
          let sig = self.screenSignature(self.selectedScreens())
          if sig != self.screenSignature {
            self.logEvent("display-metrics-changed", ["source": "wake"])
            self.rebuildAllWindows()
          } else {
            for stage in self.stages.values {
              stage.window.setFrame(stage.screen.frame, display: true)
            }
            _ = self.refreshOcclusionAll(log: true)
          }
        }
        self.updateState(force: true)
      }
    })
    let dc = DistributedNotificationCenter.default()
    lockObservers.append(dc.addObserver(forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
      guard let self = self else { return }
      self.locked = true
      self.logEvent("lock-screen")
      self.updateState(force: true)
    })
    lockObservers.append(dc.addObserver(forName: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
      guard let self = self else { return }
      self.locked = false
      self.logEvent("unlock-screen")
      _ = self.refreshOcclusionAll(log: true)
      self.updateState(force: true)
    })
  }

  @objc private func screenParametersChanged() {
    debounceWork?.cancel()
    let work = DispatchWorkItem { [weak self] in self?.handleScreenParametersChanged() }
    debounceWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
  }

  private func handleScreenParametersChanged() {
    let sig = screenSignature(selectedScreens())
    if sig == screenSignature {
      // M0 坑：创建桌面层窗口会误触发一次 display-metrics-changed，按显示器签名去抖忽略
      if options.verbose { logEvent("display-metrics-ignored") }
      return
    }
    logEvent("display-metrics-changed", ["signature": sig, "disabled": disabled])
    if disabled {
      screenSignature = sig
      return
    }
    rebuildAllWindows()
  }

  // MARK: - Stage 回调

  func stageDidBecomeReady(_ stage: StageView, body: [String: Any]) {
    logEvent("ready", [
      "display": stage.displayID,
      "renderer": body["renderer"] ?? "",
      "packId": body["packId"] ?? "",
      "viewport": body["viewport"] ?? [],
      "dpr": body["dpr"] ?? 0,
      "rect": body["rect"] ?? [:],
      "wallpaperMode": wallpaperMode,
      "wallpaperTheme": activeTheme.id,
      "windowOpaque": stage.window.isOpaque,
      "hasBackground": stage.hasBackground,
      "backgroundAnimatedLayers": stage.backgroundAnimatedLayerCount,
      "backgroundEngine": stage.backgroundEngine,
      "sceneId": stage.backgroundSceneID,
      "sceneTier": stage.backgroundSceneMetrics.tier,
    ])
    if let rect = body["rect"] as? [String: Any],
       let x = (rect["left"] as? NSNumber)?.doubleValue,
       let y = (rect["top"] as? NSNumber)?.doubleValue,
       let w = (rect["width"] as? NSNumber)?.doubleValue,
       let h = (rect["height"] as? NSNumber)?.doubleValue {
      if let pack = activePack {
        let packDir = originalPackDir(for: pack)
        if let mask = HitMaskBuilder.build(pack: pack, packDir: packDir, cacheDir: cacheDir(for: pack), rectX: x, rectY: y, rectW: w, rectH: h) {
          stage.hitMask = mask
          logEvent("hitmask-ready", ["x": x, "y": y, "w": w, "h": h, "maskW": mask.maskW, "maskH": mask.maskH, "display": stage.displayID])
        }
      }
    }
    if let rect = body["rect"] as? [String: Any] {
      stage.videoLayoutDidChange(rect: rect)
    }
    _ = refreshOcclusionAll(log: false)
    stage.pushState(currentStateDict())
    updateState()
    hitTick(force: true)
  }

  func stageDidReportFps(_ stage: StageView, fps: Int, frames: Int, rendererTarget: Int, rendererReason: String, hidden: Bool,
                         rendererEffectiveFps: Int = 0, rendererLevel: Int = 0, rendererWorkMs: Double = 0, rendererClipDecode: Bool = true,
                         rendererDriver: String = "raf") {
    stats.write("fps", [
      "fps": fps,
      "frames": frames,
      "rendererTarget": rendererTarget,
      "rendererEffectiveFps": rendererEffectiveFps,
      "rendererLevel": rendererLevel,
      "rendererWorkMs": rendererWorkMs,
      "rendererClipDecode": rendererClipDecode,
      "rendererDriver": rendererDriver,
      "rendererReason": rendererReason,
      "hidden": hidden,
      "targetFps": targetFps,
      "reason": reason,
      "display": stage.displayID,
      "occluded": !stage.occlusionVisible,
      "windows": stages.count,
      "renderer": stage.rendererKind,
      "sceneFps": stage.backgroundSceneMetrics.fps,
      "sceneTier": stage.backgroundSceneMetrics.tier,
      "sceneEngine": stage.backgroundEngine,
    ])
  }

  func stageDidClick(_ stage: StageView, x: Double, y: Double) {
    boostUntil = Date().addingTimeInterval(5.0)
    logEvent("click", ["x": x, "y": y, "display": stage.displayID])
    if let gain = affectionStore?.addClick() {
      logAffectionGain(gain)
      // 点击涨好感反馈（+N 浮字）与升级卡数据（当前等级进度）随事件推给渲染层
      let gainEvent: [String: Any] = [
        "type": "affection-gain",
        "gained": gain.gained,
        "level": gain.level,
        "xpInLevel": gain.xpInLevel,
        "xpNeeded": gain.xpNeeded,
        "x": x,
        "y": y,
      ]
      for s in stages.values { s.sendHostEvent(gainEvent) }
      if gain.leveledUp { handleLevelUp(gain, stage: stage) }
      updateMenu()
    }
    updateState()
  }

  // MARK: - 暂停 / 停用 / 退出

  @objc func togglePause() {
    paused.toggle()
    logEvent(paused ? "pause" : "resume", ["paused": paused])
    updateState(force: true)
  }

  @objc func toggleDisabledAction() {
    toggleDisabled()
  }

  func toggleDisabled() {
    if disabled {
      disabled = false
      logEvent("enable", ["windows": 0])
      createAllWindows()
    } else {
      disabled = true
      let count = stages.count
      destroyAllStages()
      logEvent("disable", ["windowsDestroyed": count, "windowsRemaining": stages.count])
      paused = false
      updateState(force: true)
    }
    updateMenu()
  }

  func toggleSimulatedLock() {
    simulatedLock.toggle()
    logEvent("simulate-lock", ["locked": simulatedLock])
    updateState(force: true)
  }

  @objc func quitAction() {
    quitGracefully()
  }

  func quitGracefully() {
    guard !isQuitting else { return }
    isQuitting = true
    logEvent("quit", ["graceful": true])
    cleanup()
    NSApp.terminate(nil)
  }

  func cleanup() {
    guard !cleanedUp else { return }
    cleanedUp = true
    connectorHost?.stop()
    connectorHost = nil
    settingsController?.closeWindow()
    settingsController = nil
    onboardingController?.close(skipped: false)
    onboardingController = nil
    durationTimer?.invalidate()
    snapshotTimer?.invalidate()
    snapshotTimer = nil
    wallpaperSelftestTimer?.invalidate()
    wallpaperSelftestTimer = nil
    simClickTimer?.invalidate()
    simulateAgentTimer?.invalidate()
    simulateBubbleTimer?.invalidate()
    simulateActivityTimer?.invalidate()
    simulatePomodoroTimer?.invalidate()
    simulateReminderTimer?.invalidate()
    scheduleSelftestTimer?.invalidate()
    cleanupSchedule()
    cleanupLLM()
    remoteNavTimer?.invalidate()
    hitTimer?.invalidate()
    stateTimer?.invalidate()
    idleTimer?.invalidate()
    if let m = mouseMonitor {
      NSEvent.removeMonitor(m)
      mouseMonitor = nil
    }
    hotKeys.unregisterAll()
    if let item = statusItem {
      NSStatusBar.system.removeStatusItem(item)
      statusItem = nil
    }
    for token in occlusionObservers { NotificationCenter.default.removeObserver(token) }
    occlusionObservers.removeAll()
    for token in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(token) }
    workspaceObservers.removeAll()
    for token in lockObservers { DistributedNotificationCenter.default().removeObserver(token) }
    lockObservers.removeAll()
    NotificationCenter.default.removeObserver(self)
    if let store = affectionStore {
      if companionAccum > 0 {
        let n = companionAccum
        companionAccum = 0
        if let gain = store.addCompanionSeconds(n) {
          logAffectionGain(gain)
        }
      }
      store.close()
      logEvent("affection-closed", ["level": store.state.level, "totalXp": store.state.totalXP])
    }
    writeSceneMetricsIfRequested()
    destroyAllStages()
    for src in signalSources { src.cancel() }
    signalSources.removeAll()
    logEvent("cleanup-done", ["windowsRemaining": stages.count])
    if options.verbose { print("[stage] cleanup done") }
  }

  // MARK: - 信号（自动化测试钩子）

  private func setupSignals() {
    let sigs: [Int32] = [SIGTERM, SIGINT, SIGUSR1, SIGUSR2, SIGHUP]
    for s in sigs {
      signal(s, SIG_IGN)
      let src = DispatchSource.makeSignalSource(signal: s, queue: .main)
      src.setEventHandler { [weak self] in
        guard let self = self else { return }
        switch s {
        case SIGTERM, SIGINT: self.logEvent("signal", ["signal": s]); self.quitGracefully()
        case SIGUSR1: self.logEvent("signal", ["signal": "USR1"]); self.toggleDisabled()
        case SIGUSR2: self.logEvent("signal", ["signal": "USR2"]); self.toggleSimulatedLock()
        case SIGHUP: self.logEvent("signal", ["signal": "HUP"]); self.togglePause()
        default: break
        }
      }
      src.resume()
      signalSources.append(src)
    }
  }

  // MARK: - 菜单栏与全局快捷键

  private func setupMenuBar() {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    if let button = item.button {
      button.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "AI 酱壁纸")
      button.image?.isTemplate = true
      button.toolTip = "AI 酱壁纸引擎"
    }
    let menu = NSMenu()
    menu.autoenablesItems = false

    // 顶部两行：当前状态摘要（禁用项）
    let summary = NSMenuItem(title: "AI 酱壁纸 · 正在运行", action: nil, keyEquivalent: "")
    summary.isEnabled = false
    menu.addItem(summary)
    let summaryLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    summaryLine.isEnabled = false
    menu.addItem(summaryLine)
    let pomoLine = NSMenuItem(title: "番茄钟：未开启", action: nil, keyEquivalent: "")
    pomoLine.isEnabled = false
    menu.addItem(pomoLine)
    pomodoroStatusItem = pomoLine
    menu.addItem(.separator())

    let settings = NSMenuItem(title: "设置…", action: #selector(openSettingsAction), keyEquivalent: ",")
    settings.keyEquivalentModifierMask = [.command]
    settings.target = self
    menu.addItem(settings)
    settingsItem = settings
    menu.addItem(.separator())

    let pause = NSMenuItem(title: "暂停动画", action: #selector(togglePause), keyEquivalent: "p")
    pause.keyEquivalentModifierMask = [.option, .command]
    pause.target = self
    menu.addItem(pause)

    let disable = NSMenuItem(title: "停用壁纸（恢复原壁纸）", action: #selector(toggleDisabledAction), keyEquivalent: "d")
    disable.keyEquivalentModifierMask = [.option, .command]
    disable.target = self
    menu.addItem(disable)
    menu.addItem(.separator())

    let themeItem = NSMenuItem(title: "壁纸主题", action: nil, keyEquivalent: "")
    let themeSub = NSMenu()
    themeSub.autoenablesItems = false
    themeItem.submenu = themeSub
    menu.addItem(themeItem)

    let charItem = NSMenuItem(title: "角色", action: nil, keyEquivalent: "")
    let sub = NSMenu()
    sub.autoenablesItems = false
    charItem.submenu = sub
    menu.addItem(charItem)

    let affItem = NSMenuItem(title: "好感度", action: nil, keyEquivalent: "")
    let affSub = NSMenu()
    affSub.autoenablesItems = false
    let affSummary = NSMenuItem(title: "好感度 Lv.1 · 0/60 XP", action: nil, keyEquivalent: "")
    affSummary.isEnabled = false
    let affDetail = NSMenuItem(title: "Lv.1 · 0/60 XP", action: nil, keyEquivalent: "")
    affDetail.isEnabled = false
    let affStats = NSMenuItem(title: "互动 0 次 · 陪伴 0 分钟", action: nil, keyEquivalent: "")
    affStats.isEnabled = false
    let affReset = NSMenuItem(title: "重置好感度…", action: #selector(resetAffectionAction), keyEquivalent: "")
    affReset.target = self
    affSub.addItem(affDetail)
    affSub.addItem(affStats)
    affSub.addItem(.separator())
    affSub.addItem(affReset)
    affItem.submenu = affSub
    menu.addItem(affItem)
    menu.addItem(.separator())

    let quit = NSMenuItem(title: "退出 AI 酱", action: #selector(quitAction), keyEquivalent: "q")
    quit.keyEquivalentModifierMask = [.command]
    quit.target = self
    menu.addItem(quit)

    item.menu = menu
    statusItem = item
    statusSummaryItem = summary
    statusDetailItem = summaryLine
    affectionSummaryItem = affSummary
    affectionDetailItem = affDetail
    affectionStatsItem = affStats
    resetAffectionItem = affReset
    pauseItem = pause
    disableItem = disable
    characterMenu = sub
    themeMenu = themeSub
    updateMenu()
  }

  private func menuTitle(_ text: String, size: CGFloat, weight: NSFont.Weight, color: NSColor) -> NSAttributedString {
    NSAttributedString(string: text, attributes: [
      .font: NSFont.systemFont(ofSize: size, weight: weight),
      .foregroundColor: color,
    ])
  }

  private func setupHotKeys() {
    hotKeys.onHotKey = { [weak self] id in
      guard let self = self else { return }
      if id == 1 { self.toggleDisabled() } else if id == 2 { self.togglePause() }
    }
    let okDisable = hotKeys.register(id: 1, keyCode: UInt32(kVK_ANSI_D), modifiers: UInt32(cmdKey | optionKey))
    let okPause = hotKeys.register(id: 2, keyCode: UInt32(kVK_ANSI_P), modifiers: UInt32(cmdKey | optionKey))
    logEvent("hotkeys", ["toggleDisable": okDisable ? "Option+Cmd+D" : "failed", "togglePause": okPause ? "Option+Cmd+P" : "failed"])
  }

  @objc private func selectCharacter(_ sender: NSMenuItem) {
    guard let id = sender.representedObject as? String, let pack = packs.first(where: { $0.id == id }) else { return }
    if pack.id == activePack?.id { return }
    logEvent("character-changed", ["packId": pack.id])
    updateUserConfig { $0.characterPack = pack.id; $0.characterPackExplicit = true }
    settingsController?.refresh()
  }

  private func reasonLabel() -> String {
    switch reason {
    case "standby": return "待机"
    case "idle": return "空闲"
    case "occluded": return "被遮挡（已暂停）"
    case "locked": return "锁屏/睡眠（已暂停）"
    case "battery": return "电池供电（已暂停）"
    case "paused": return "已暂停"
    case "disabled": return "已停用"
    default: return reason
    }
  }

  private func updateMenu() {
    let aff = affectionStore?.state
    let lvl = aff?.level ?? 1
    let xp = aff?.xpInLevel ?? 0
    let need = aff?.xpNeeded ?? 60
    let total = aff?.totalXP ?? 0
    let clicks = aff?.clicks ?? 0
    let companion = aff?.companionSeconds ?? 0
    let shortName = activePack.map { CharacterPresentation.shortName(packID: $0.id, name: $0.name) } ?? "小酱"
    let stateText = disabled ? "已停用" : (paused ? "已暂停" : "正在运行")

    // 顶部两行状态摘要（人话，不显示版本号）
    let line1 = "AI 酱壁纸 · \(stateText)"
    statusSummaryItem?.title = line1
    statusSummaryItem?.attributedTitle = menuTitle(line1, size: 13, weight: .semibold, color: .labelColor)
    let agentText = agentAggregate.state.isActive ? " · Agent \(agentAggregate.label.isEmpty ? AgentPresentation.humanState(agentAggregate.state) : agentAggregate.label)" : ""
    let line2: String
    if disabled {
      line2 = "桌面已恢复原壁纸 · 好感度 Lv.\(lvl)\(agentText)"
    } else {
      line2 = "\(activeTheme.name) · \(shortName) · 好感度 Lv.\(lvl)\(agentText)"
    }
    statusDetailItem?.title = line2
    statusDetailItem?.attributedTitle = menuTitle(line2, size: 11.5, weight: .regular, color: .secondaryLabelColor)

    affectionSummaryItem?.title = "好感度 Lv.\(lvl) · \(xp)/\(need) XP（累计 \(total)）"
    affectionDetailItem?.title = "Lv.\(lvl) · \(xp)/\(need) XP · 还差 \(max(0, need - xp)) XP 升级"
    affectionStatsItem?.title = "互动 \(clicks) 次 · 陪伴 \(companion / 60) 分钟"
    resetAffectionItem?.isEnabled = true
    settingsItem?.title = "设置…"
    pauseItem?.title = paused ? "继续动画" : "暂停动画"
    pauseItem?.state = paused ? .on : .off
    pauseItem?.isEnabled = !disabled
    disableItem?.title = disabled ? "启用壁纸" : "停用壁纸（恢复原壁纸）"
    disableItem?.state = disabled ? .on : .off
    if let sub = characterMenu {
      sub.removeAllItems()
      var lastSource: String?
      for pack in packs {
        if let last = lastSource, last != pack.source { sub.addItem(.separator()) }
        lastSource = pack.source
        let short = CharacterPresentation.shortName(packID: pack.id, name: pack.name)
        let mi = NSMenuItem(title: short, action: #selector(selectCharacter(_:)), keyEquivalent: "")
        mi.target = self
        mi.representedObject = pack.id
        mi.state = pack.id == activePack?.id ? .on : .off
        mi.isEnabled = !disabled
        let dynamicTag = pack.isDynamic ? " · 动态" : ""
        mi.toolTip = "\(pack.name)（\(pack.source == "local" ? "本地" : "内置")\(dynamicTag)）"
        sub.addItem(mi)
      }
      sub.addItem(.separator())
      let openFolder = NSMenuItem(title: "打开角色文件夹…", action: #selector(openCharactersFolderAction), keyEquivalent: "")
      openFolder.target = self
      sub.addItem(openFolder)
      let rescan = NSMenuItem(title: "重新扫描角色", action: #selector(rescanCharactersAction), keyEquivalent: "")
      rescan.target = self
      sub.addItem(rescan)
    }
    updatePomodoroMenuTitle()
    if let ts = themeMenu {
      ts.removeAllItems()
      for theme in WallpaperTheme.all {
        let mi = NSMenuItem(title: theme.name, action: #selector(selectWallpaperTheme(_:)), keyEquivalent: "")
        mi.target = self
        mi.representedObject = theme.id
        mi.state = theme.id == activeTheme.id ? .on : .off
        mi.isEnabled = !disabled && wallpaperMode != "overlay"
        ts.addItem(mi)
      }
    }
    settingsController?.refreshLive()
  }

  @objc private func openCharactersFolderAction() {
    guard let dir = prepareCharactersDirectory() else { return }
    NSWorkspace.shared.open(dir)
  }

  @objc private func rescanCharactersAction() {
    rescanCharacterPacks()
    settingsController?.refresh()
  }

  // MARK: - 首次引导 / 菜单自检

  func showOnboarding(force: Bool) {
    let store = UIStateStore(configStore: configStore)
    if !force && !store.needsOnboarding { return }
    if onboardingController == nil {
      onboardingController = OnboardingWindowController(controller: self)
    }
    let step = (options.showOnboarding || options.onboardingSelfTest) ? options.onboardingStep : 0
    onboardingController?.show(startStep: step)
    logEvent("onboarding-shown", [
      "force": force,
      "step": step,
      "needsOnboarding": store.needsOnboarding,
      "level": Int(onboardingController?.window.level.rawValue ?? -1),
      "width": Int(onboardingController?.window.frame.width ?? 0),
      "height": Int(onboardingController?.window.frame.height ?? 0),
    ])
  }

  func finishOnboarding(skipped: Bool) {
    let store = UIStateStore(configStore: configStore)
    let ok = store.markOnboardingCompleted(skipped: skipped)
    let st = store.load()
    logEvent("onboarding-completed", [
      "ok": ok,
      "skipped": skipped,
      "onboardingVersion": st.onboardingVersion ?? 0,
      "file": store.fileURL.path,
      "completedAt": st.completedAt ?? "",
    ])
    onboardingController?.close(skipped: skipped)
    onboardingController = nil
    settingsController?.refresh()
  }

  func runOnboardingSelfTest() {
    guard let ob = onboardingController else {
      logEvent("onboarding-selftest", ["ok": false, "reason": "onboarding-not-open"])
      return
    }
    ob.runSelfTest()
  }

  func runMenuSelfTest() {
    let summaryTitle = statusSummaryItem?.title ?? ""
    let detailTitle = statusDetailItem?.title ?? ""
    let shortName = activePack.map { CharacterPresentation.shortName(packID: $0.id, name: $0.name) } ?? ""
    let summaryOK = summaryTitle == "AI 酱壁纸 · 正在运行" && detailTitle.contains(activeTheme.name) && detailTitle.contains(shortName) && detailTitle.contains("好感度 Lv.")
    let settingsOK = settingsItem?.keyEquivalent == "," && (settingsItem?.keyEquivalentModifierMask.contains(.command) ?? false) && settingsItem?.action == #selector(openSettingsAction)
    let pauseInitialOK = pauseItem?.title == "暂停动画" && pauseItem?.state == .off
    let disableInitialOK = disableItem?.title == "停用壁纸（恢复原壁纸）" && disableItem?.state == .off
    let pauseHotkeyOK = pauseItem?.keyEquivalent == "p" && (pauseItem?.keyEquivalentModifierMask.contains(.option) ?? false) && (pauseItem?.keyEquivalentModifierMask.contains(.command) ?? false)
    let disableHotkeyOK = disableItem?.keyEquivalent == "d" && (disableItem?.keyEquivalentModifierMask.contains(.option) ?? false) && (disableItem?.keyEquivalentModifierMask.contains(.command) ?? false)
    let themeMenuOK = (themeMenu?.items.count ?? 0) == WallpaperTheme.all.count && themeMenu?.items.contains(where: { $0.state == .on && ($0.representedObject as? String) == activeTheme.id }) == true
    let charMenuOK = characterMenu?.items.contains(where: { ($0.representedObject as? String) == activePack?.id && $0.state == .on }) == true && characterMenu?.items.contains(where: { $0.title == "打开角色文件夹…" && $0.action != nil }) == true
    let orderOK = (statusItem?.menu?.items.firstIndex(where: { $0.title == "设置…" }) ?? 99) < (statusItem?.menu?.items.firstIndex(where: { $0.title == "暂停动画" }) ?? -1)
    togglePause()
    let pausedOK = pauseItem?.title == "继续动画" && pauseItem?.state == .on && (statusSummaryItem?.title ?? "").contains("已暂停") && (statusItem?.menu?.items.first(where: { $0.title == "暂停动画" || $0.title == "继续动画" })?.title == "继续动画")
    togglePause()
    let resumedOK = pauseItem?.title == "暂停动画" && pauseItem?.state == .off && (statusSummaryItem?.title ?? "").contains("正在运行")
    toggleDisabled()
    let disabledOK = disableItem?.title == "启用壁纸" && disableItem?.state == .on && (statusSummaryItem?.title ?? "").contains("已停用") && stages.isEmpty && (statusDetailItem?.title ?? "").contains("桌面已恢复原壁纸")
    toggleDisabled()
    let enabledOK = disableItem?.title == "停用壁纸（恢复原壁纸）" && disableItem?.state == .off && !stages.isEmpty && (statusSummaryItem?.title ?? "").contains("正在运行")
    let ok = summaryOK && settingsOK && pauseInitialOK && disableInitialOK && pauseHotkeyOK && disableHotkeyOK && themeMenuOK && charMenuOK && orderOK && pausedOK && resumedOK && disabledOK && enabledOK
    logEvent("menu-selftest", [
      "ok": ok,
      "summary": summaryTitle, "detail": detailTitle,
      "summaryOK": summaryOK, "settingsOK": settingsOK, "orderOK": orderOK,
      "pauseInitialOK": pauseInitialOK, "disableInitialOK": disableInitialOK,
      "pauseHotkeyOK": pauseHotkeyOK, "disableHotkeyOK": disableHotkeyOK,
      "themeMenuOK": themeMenuOK, "charMenuOK": charMenuOK,
      "pausedOK": pausedOK, "resumedOK": resumedOK, "disabledOK": disabledOK, "enabledOK": enabledOK,
      "items": statusItem?.menu?.items.map { $0.title } ?? [],
    ])
  }

  /// 菜单展开截图钩子：仅当虚拟显示器是当前主屏时才弹出菜单（避免在主屏弹窗）。
  func popupMenuForScreenshot() {
    guard let item = statusItem, let menu = item.menu, let button = item.button else { return }
    let preferred = preferredWindowScreen()
    let mainScreen = NSScreen.main
    guard let p = preferred, let m = mainScreen, p == m else {
      logEvent("menu-shot-skipped", [
        "reason": "target-display-not-main",
        "preferred": preferred?.frame.debugDescription ?? "",
        "main": mainScreen?.frame.debugDescription ?? "",
      ])
      return
    }
    logEvent("menu-shown", ["items": menu.items.map { $0.title }])
    let timer = Timer(timeInterval: 2.2, repeats: false) { _ in
      menu.cancelTracking()
    }
    RunLoop.main.add(timer, forMode: .common)
    menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
  }

  // MARK: - 气泡配置 / 台词覆盖 / 好感度

  private func clampInt(_ v: Int, _ lo: Int, _ hi: Int) -> Int { max(lo, min(hi, v)) }

  /// 气泡配置：CLI 覆盖 config.json；未设置的字段留给台词包 options / 渲染层默认值。
  func bubbleConfigDict() -> [String: Any] {
    let cfg = userConfig.bubble
    var enabled = cfg?.enabled ?? true
    if options.noBubble { enabled = false }
    var dict: [String: Any] = ["enabled": enabled]
    if let v = options.bubbleMinSec ?? cfg?.minIntervalSec { dict["minIntervalSec"] = clampInt(v, 1, 3600) }
    if let v = options.bubbleMaxSec ?? cfg?.maxIntervalSec { dict["maxIntervalSec"] = clampInt(v, 1, 7200) }
    if let v = options.bubbleCooldownSec ?? cfg?.cooldownSec { dict["cooldownSec"] = clampInt(v, 0, 3600) }
    if let v = options.bubbleDurationMs ?? cfg?.durationMs { dict["durationMs"] = clampInt(v, 800, 20000) }
    if let v = options.bubbleClickCooldownSec ?? cfg?.clickCooldownSec { dict["clickCooldownSec"] = max(0.0, min(60.0, v)) }
    return dict
  }

  /// 台词覆盖优先级：--dialogue（CLI）> config.json dialoguePath（设置面板）> App Support/dialogue.json（旧版兼容）。
  private func loadDialogueOverride() {
    dialogueOverride = nil
    let url: URL
    let source: String
    if let p = options.dialoguePath, !p.isEmpty {
      url = URL(fileURLWithPath: (p as NSString).expandingTildeInPath)
      source = "cli"
    } else if let p = userConfig.dialoguePath, !p.isEmpty {
      url = URL(fileURLWithPath: (p as NSString).expandingTildeInPath)
      source = "config-settings"
    } else {
      url = configStore.dialogueOverrideURL
      source = "config-dir"
    }
    guard FileManager.default.fileExists(atPath: url.path) else {
      if source != "config-dir" { logEvent("dialogue-override-cleared", ["source": source, "reason": "missing"]) }
      return
    }
    guard let data = try? Data(contentsOf: url), data.count <= 256 * 1024 else {
      logEvent("dialogue-override-invalid", ["source": source, "reason": "unreadable-or-too-large"])
      return
    }
    guard let obj = try? JSONSerialization.jsonObject(with: data), obj is [String: Any] else {
      logEvent("dialogue-override-invalid", ["source": source, "reason": "not-json-object"])
      return
    }
    dialogueOverride = obj
    logEvent("dialogue-override-loaded", ["source": source, "bytes": data.count])
  }

  /// 读取角色包内 dialogue 字段指向的台词包 JSON（严格相对路径 + 大小上限），注入渲染层。
  private func loadPackDialogue(_ pack: CharacterPackInfo) -> Any? {
    guard let rel = pack.manifest["dialogue"] as? String, !rel.isEmpty, rel.count <= 160 else { return nil }
    let segs = rel.split(whereSeparator: { $0 == "/" || $0 == "\\" })
    if rel.hasPrefix("/") || rel.contains("://") || rel.hasPrefix("data:") || segs.contains("..") || (rel as NSString).pathExtension.lowercased() != "json" {
      logEvent("dialogue-pack-invalid", ["reason": "unsafe-path", "pack": pack.id])
      return nil
    }
    let packDir = originalPackDir(for: pack).standardizedFileURL
    let fileURL = packDir.appendingPathComponent(rel).standardizedFileURL
    guard fileURL.path.hasPrefix(packDir.path + "/") else {
      logEvent("dialogue-pack-invalid", ["reason": "path-escape", "pack": pack.id])
      return nil
    }
    guard let data = try? Data(contentsOf: fileURL), data.count <= 256 * 1024 else {
      logEvent("dialogue-pack-invalid", ["reason": "missing-or-too-large", "pack": pack.id])
      return nil
    }
    guard let obj = try? JSONSerialization.jsonObject(with: data), obj is [String: Any] else {
      logEvent("dialogue-pack-invalid", ["reason": "not-json-object", "pack": pack.id])
      return nil
    }
    return obj
  }

  private func setupAffection() {
    var rules = AffectionRules()
    if let v = options.clickXP { rules.clickXP = clampInt(v, 0, 1000) }
    if let v = options.companionXP { rules.companionXPPerInterval = clampInt(v, 0, 1000) }
    if let v = options.companionIntervalSec { rules.companionIntervalSec = clampInt(v, 1, 86400) }
    if let v = userConfig.agentConnector?.doneXp { rules.agentDoneXP = clampInt(v, 0, 100) }
    let dbURL: URL
    if let p = options.affectionDb { dbURL = URL(fileURLWithPath: p) } else { dbURL = configStore.affectionDBURL }
    let store = AffectionStore(dbURL: dbURL, rules: rules)
    affectionStore = store
    let diag = store.diagnostics
    if diag.corruptedMainDB {
      logEvent("affection-corrupt", ["movedTo": diag.corruptMovedTo ?? "", "recoveredFromBackup": diag.recoveredFromBackup, "recreated": diag.recreatedFresh])
    }
    if diag.recoveredFromBackup {
      logEvent("affection-recovered", ["source": "backup", "level": store.state.level, "totalXp": store.state.totalXP, "clicks": store.state.clicks])
    }
    if diag.recreatedFresh {
      logEvent("affection-recreated", ["reason": "main-and-backup-unusable"])
    }
    if let err = diag.error {
      logEvent("affection-error", ["message": err])
    }
    if options.resetAffection {
      let ok = store.reset()
      logEvent("affection-reset", ["ok": ok, "source": "cli", "menuSummary": affectionMenuSummary()])
    }
    logEvent("affection-opened", [
      "menuSummary": affectionMenuSummary(),
      "level": store.state.level,
      "totalXp": store.state.totalXP,
      "xpInLevel": store.state.xpInLevel,
      "xpNeeded": store.state.xpNeeded,
      "clicks": store.state.clicks,
      "companionSeconds": store.state.companionSeconds,
      "clickXp": rules.clickXP,
      "companionXp": rules.companionXPPerInterval,
      "companionIntervalSec": rules.companionIntervalSec,
    ])
  }

  private func affectionMenuSummary() -> String {
    let st = affectionStore?.state ?? AffectionState()
    return "好感度 Lv.\(st.level) · \(st.xpInLevel)/\(st.xpNeeded) XP（累计 \(st.totalXP)）"
  }

  private func logAffectionGain(_ gain: AffectionGain) {
    logEvent("affection-xp", [
      "menuSummary": affectionMenuSummary(),
      "source": gain.source,
      "gained": gain.gained,
      "totalXp": gain.totalXP,
      "level": gain.level,
      "xpInLevel": gain.xpInLevel,
      "xpNeeded": gain.xpNeeded,
      "leveledUp": gain.leveledUp,
      "clicks": gain.state.clicks,
      "companionSeconds": gain.state.companionSeconds,
    ])
  }

  private func handleLevelUp(_ gain: AffectionGain, stage: StageView? = nil) {
    logEvent("affection-levelup", ["menuSummary": affectionMenuSummary(), "level": gain.level, "previousLevel": gain.previousLevel, "totalXp": gain.totalXP])
    for s in stages.values {
      s.sendHostEvent([
        "type": "level-up",
        "level": gain.level,
        "xpInLevel": gain.xpInLevel,
        "xpNeeded": gain.xpNeeded,
        "totalXP": gain.totalXP,
      ])
      s.triggerScenePulse(.levelUp)
    }
  }

  /// 陪伴时长：仅在角色可见待机（targetFps > 0）时累计；空闲/锁屏/遮挡/暂停/停用/电池暂停不计。
  private func recordCompanionSecondIfActive() {
    guard let store = affectionStore else { return }
    let active = !disabled && !paused && !locked && !simulatedLock && !sleeping && !idle && targetFps > 0
      && (reason == "standby" || reason == "battery")
    guard active else { return }
    companionAccum += 1
    let interval = max(1, store.rules.companionIntervalSec)
    if companionAccum >= interval {
      let n = companionAccum
      companionAccum = 0
      if let gain = store.addCompanionSeconds(n) {
        logAffectionGain(gain)
        if gain.leveledUp { handleLevelUp(gain) }
        updateMenu()
      }
    }
  }

  /// 测试钩子：仅在 --settings-selftest 内部使用，替代 NSAlert.runModal 的确认交互（不注入系统输入）。
  var resetConfirmOverride: ((NSAlert) -> Bool)?

  func makeResetAffectionAlert() -> NSAlert {
    let alert = NSAlert()
    alert.messageText = "重置好感度？"
    alert.informativeText = "等级、经验、互动次数与陪伴时长都会清零，此操作不可撤销。"
    alert.addButton(withTitle: "重置")
    alert.addButton(withTitle: "取消")
    return alert
  }

  func performResetAffection(source: String) -> Bool {
    guard let store = affectionStore else { return false }
    let ok = store.reset()
    logEvent("affection-reset", ["ok": ok, "source": source, "menuSummary": affectionMenuSummary()])
    for s in stages.values { s.sendHostEvent(["type": "affection-reset"]) }
    updateMenu()
    settingsController?.refreshAffection()
    return ok
  }

  func confirmAndResetAffection(source: String) {
    guard affectionStore != nil else { return }
    let alert = makeResetAffectionAlert()
    let confirmed = resetConfirmOverride?(alert) ?? (alert.runModal() == .alertFirstButtonReturn)
    if confirmed { _ = performResetAffection(source: source) }
  }

  @objc func resetAffectionAction() {
    confirmAndResetAffection(source: "menu")
  }

  /// 应用内设置面板自检（--settings-selftest）：用 AppKit 控件动作/内部事件验证，不使用任何 OS 鼠标键盘注入。
  func runSettingsSelfTest() {
    guard let settings = settingsController else {
      logEvent("settings-selftest", ["ok": false, "reason": "settings-not-open"])
      return
    }
    // 1) 菜单项 wiring（标题/动作/target/快捷键）与内部 action 分发（等价菜单点击，但不触碰 OS 输入）
    let menu = statusItem?.menu
    let settingsMenuOK: Bool = {
      guard let m = menu, let item = m.items.first(where: { $0.title == "设置…" }) else { return false }
      return item.action == #selector(openSettingsAction) && item.target === self && item.keyEquivalent == "," && item.keyEquivalentModifierMask.contains(.command) && statusItem != nil
    }()
    let affMenu = menu?.items.first(where: { $0.title == "好感度" })?.submenu
    let resetItem = affMenu?.items.first(where: { $0.title == "重置好感度…" })
    let resetWiringOK = resetItem?.action == #selector(resetAffectionAction) && resetItem?.target === self
    let summaryOK = (statusSummaryItem?.title ?? "").hasPrefix("AI 酱壁纸 · ")
    let detailOK = (statusDetailItem?.title ?? "").contains("好感度 Lv.")
    let pauseHotkeyOK = pauseItem?.keyEquivalent == "p" && (pauseItem?.keyEquivalentModifierMask.contains(.option) ?? false) && (pauseItem?.keyEquivalentModifierMask.contains(.command) ?? false)
    let disableHotkeyOK = disableItem?.keyEquivalent == "d" && (disableItem?.keyEquivalentModifierMask.contains(.option) ?? false) && (disableItem?.keyEquivalentModifierMask.contains(.command) ?? false)
    let themeItemOK = menu?.items.contains(where: { $0.title == "壁纸主题" && $0.submenu != nil }) == true
    let charItemOK = menu?.items.contains(where: { $0.title == "角色" && $0.submenu != nil }) == true
    logEvent("settings-selftest-menu", [
      "trayAvailable": statusItem != nil,
      "hasSettingsItem": settingsItem != nil,
      "settingsItemOK": settingsMenuOK,
      "resetItemOK": resetWiringOK,
      "summaryOK": summaryOK,
      "detailOK": detailOK,
      "pauseHotkeyOK": pauseHotkeyOK,
      "disableHotkeyOK": disableHotkeyOK,
      "themeItemOK": themeItemOK,
      "charItemOK": charItemOK,
      "summary": statusSummaryItem?.title ?? "",
      "detail": statusDetailItem?.title ?? "",
      "ok": settingsMenuOK && resetWiringOK && summaryOK && detailOK && pauseHotkeyOK && disableHotkeyOK && themeItemOK && charItemOK,
    ])
    // 通过内部 action 分发模拟菜单点击「设置…」（等价菜单点击，不触碰 OS 输入）
    if let item = settingsItem, let action = item.action {
      _ = NSApp.sendAction(action, to: item.target, from: item)
    }
    logEvent("settings-selftest-menu-dispatch", ["visible": settings.window.isVisible, "level": settings.window.level.rawValue])
    settings.runSelfTest()
  }

  /// 应用内壁纸形态自检（--wallpaper-selftest）：窗口层级/不透明/满屏/鼠标穿透/命中掩码/背景层/图标层顺序，
  /// 不移动系统光标、不注入任何 OS 鼠标键盘事件。
  func runWallpaperSelfTest() {
    guard let stage = stages.values.first else {
      logEvent("wallpaper-selftest", ["ok": false, "reason": "no-stage"])
      return
    }
    let level = Int(stage.window.level.rawValue)
    let wallpaperLevel = Int(CGWindowLevelForKey(.desktopWindow))
    let iconLevel = Int(CGWindowLevelForKey(.desktopIconWindow))
    let sf = stage.screen.frame
    let wf = stage.window.frame
    let frameOK = abs(wf.origin.x - sf.origin.x) < 0.5 && abs(wf.origin.y - sf.origin.y) < 0.5 && abs(wf.width - sf.width) < 0.5 && abs(wf.height - sf.height) < 0.5
    let opaque = stage.window.isOpaque
    let ignoresBlank = stage.window.ignoresMouseEvents
    let noShadow = !stage.window.hasShadow
    let notKey = !stage.window.canBecomeKey && !stage.window.canBecomeMain
    let behaviorOK = stage.window.collectionBehavior.contains(.canJoinAllSpaces) && stage.window.collectionBehavior.contains(.stationary)
    // 命中掩码：角色中心命中、桌面空白角落不命中
    var charHit = false
    var blankHit = true
    var bboxCornerHit = true
    if let m = stage.hitMask {
      charHit = stage.hitAt(cssX: m.x + m.w / 2, cssY: m.y + m.h * 0.45)
      blankHit = stage.hitAt(cssX: 12, cssY: 12)
      bboxCornerHit = stage.hitAt(cssX: m.x + 2, cssY: m.y + 2)
    }
    let hasMask = stage.hitMask != nil
    let bgOK = stage.hasBackground && stage.backgroundThemeID == activeTheme.id && stage.backgroundAnimatedLayerCount > 0
    let bgSpeedBefore = stage.backgroundSpeed
    // 状态联动：冻结 → 恢复（应用内调用，不涉及 OS 事件）
    stage.applyWallpaperPlayback(reason: "paused", targetFps: 0)
    let frozenSpeed = stage.backgroundSpeed
    stage.applyWallpaperPlayback(reason: reason, targetFps: targetFps)
    let resumedSpeed = stage.backgroundSpeed
    // 窗口列表核对：本应用窗口层级与 Finder 桌面图标窗口层级
    var ourLayer: Int?
    var finderIconLayer: Int?
    if let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] {
      let pid = Int(ProcessInfo.processInfo.processIdentifier)
      for win in list {
        let ownerPid = win[kCGWindowOwnerPID as String] as? Int ?? 0
        let layer = win[kCGWindowLayer as String] as? Int ?? 0
        let owner = win[kCGWindowOwnerName as String] as? String ?? ""
        let b = win[kCGWindowBounds as String] as? [String: Any] ?? [:]
        let bw = b["Width"] as? Double ?? 0
        let bh = b["Height"] as? Double ?? 0
        if ownerPid == pid && abs(bw - Double(sf.width)) < 1 && abs(bh - Double(sf.height)) < 1 {
          ourLayer = layer
        }
        if (owner == "访达" || owner == "Finder") && abs(bw - Double(sf.width)) < 1 && abs(bh - Double(sf.height)) < 1 {
          finderIconLayer = layer
        }
      }
    }
    let observedLayer = ourLayer ?? level
    let observedIconLayer = finderIconLayer ?? iconLevel
    let levelOrderOK = observedLayer > wallpaperLevel && observedLayer < observedIconLayer
    // 场景壁纸检查：离屏黄金静帧非黑/非纯色（mean/std 阈值）与渲染器指标（引擎/档位/renderScale/GPU/粒子）
    let scene = stage.backgroundSceneMetrics
    let sceneEngine = stage.backgroundEngine
    let snap: SceneSnapshot? = sceneEngine == "metal" ? stage.sceneSnapshot(time: sceneStudyGoldenTime) : nil
    let snapOK: Bool
    if let s = snap {
      snapOK = s.width == 1600 && s.height == 1000 && s.meanLuma > 0.12 && s.meanLuma < 0.95 && s.stdLuma > 0.03
    } else {
      snapOK = sceneEngine != "metal"
    }
    let sceneOK = sceneEngine == "metal"
      ? (stage.backgroundSceneID == sceneStudyID && snapOK && scene.tier.count > 0 && scene.frames >= 0)
      : true
    let ok = wallpaperMode == "self-drawn" && opaque && frameOK && ignoresBlank && noShadow && notKey && behaviorOK
      && hasMask && charHit && !blankHit && !bboxCornerHit && bgOK && frozenSpeed == 0 && resumedSpeed > 0 && levelOrderOK
      && sceneOK
    logEvent("wallpaper-selftest", [
      "ok": ok,
      "mode": wallpaperMode,
      "themeId": activeTheme.id,
      "windowLevel": level,
      "wallpaperLevel": wallpaperLevel,
      "finderIconLevel": observedIconLayer,
      "observedOwnLayer": observedLayer,
      "levelOrderOK": levelOrderOK,
      "opaque": opaque,
      "frameOK": frameOK,
      "windowFrame": NSStringFromRect(wf),
      "screenFrame": NSStringFromRect(sf),
      "ignoresMouseBlank": ignoresBlank,
      "noShadow": noShadow,
      "notKey": notKey,
      "behaviorOK": behaviorOK,
      "hasHitMask": hasMask,
      "characterHit": charHit,
      "blankHit": blankHit,
      "bboxCornerHit": bboxCornerHit,
      "hasBackground": stage.hasBackground,
      "backgroundThemeId": stage.backgroundThemeID ?? "",
      "backgroundAnimatedLayers": stage.backgroundAnimatedLayerCount,
      "backgroundSpeed": bgSpeedBefore,
      "frozenSpeed": frozenSpeed,
      "resumedSpeed": resumedSpeed,
      "backgroundEngine": sceneEngine,
      "sceneId": stage.backgroundSceneID,
      "sceneTier": scene.tier,
      "artMode": scene.artMode,
      "renderScale": scene.renderScale,
      "renderWidth": scene.renderWidth,
      "renderHeight": scene.renderHeight,
      "drawableWidth": scene.drawableWidth,
      "drawableHeight": scene.drawableHeight,
      "sceneFps": scene.fps,
      "drawCalls": scene.drawCalls,
      "particles": scene.particles,
      "gpuMsAvg": scene.gpuMsAvg,
      "gpuMsP95": scene.gpuMsP95,
      "sceneCpuMsPerFrame": scene.cpuMsPerFrame,
      "sceneCpuMsPerSec": scene.cpuMsPerSec,
      "sceneFrames": scene.frames,
      "foregroundVisible": scene.foregroundVisible,
      "snapshotOk": snapOK,
      "snapshotMeanLuma": snap?.meanLuma ?? -1,
      "snapshotStdLuma": snap?.stdLuma ?? -1,
      "snapshotWidth": snap?.width ?? 0,
      "snapshotHeight": snap?.height ?? 0,
      "sceneOK": sceneOK,
      "windowCount": stages.count,
    ])
    logEvent("wallpaper-selftest-freeze", [
      "ok": frozenSpeed == 0 && resumedSpeed > 0,
      "frozenSpeed": frozenSpeed,
      "resumedSpeed": resumedSpeed,
      "reason": reason,
      "targetFps": targetFps,
    ])
  }

  // MARK: - 场景壁纸测试与指标辅助（v0.3 迭代 2）

  /// 场景本地小时：--simulate-hour 覆盖，否则取系统当前时间的小时+分钟。
  private func sceneLocalHour() -> Double {
    if let h = options.simulateHour { return h }
    let comps = Calendar.current.dateComponents([.hour, .minute], from: Date())
    return Double(comps.hour ?? 12) + Double(comps.minute ?? 0) / 60.0
  }

  private func backgroundImplementationLabel() -> String {
    if let e = stages.values.first?.backgroundEngine {
      if e == "metal" { return "metal-single-pass-scene" }
      if e == "ca-fallback" { return "core-animation-native-fallback" }
      return "core-animation-native"
    }
    let engine = (options.sceneEngine ?? "").lowercased()
    if engine == "ca" || activeTheme.id != sceneStudyID { return "core-animation-native" }
    return "metal-single-pass-scene"
  }

  /// --wallpaper-snapshot <path>：离屏渲染 1600×1000 黄金静帧（与 live 同着色器/后期），写 PNG 并记录统计。
  private func writeWallpaperSnapshotIfRequested() {
    guard let path = options.wallpaperSnapshot, !path.isEmpty else { return }
    let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard let stage = stages.values.first else {
      logEvent("wallpaper-snapshot", ["ok": false, "reason": "no-stage", "path": url.path])
      return
    }
    let t = options.sceneTime ?? sceneStudyGoldenTime
    let snap = stage.writeWallpaperSnapshot(time: t, to: url)
    if let snap = snap {
      logEvent("wallpaper-snapshot", [
        "ok": true,
        "path": url.path,
        "width": snap.width,
        "height": snap.height,
        "meanLuma": snap.meanLuma,
        "stdLuma": snap.stdLuma,
        "time": t,
        "themeId": activeTheme.id,
        "sceneId": stage.backgroundSceneID,
        "engine": stage.backgroundEngine,
        "display": stage.displayID,
      ])
    } else {
      logEvent("wallpaper-snapshot", [
        "ok": false,
        "reason": "snapshot-failed",
        "path": url.path,
        "time": t,
        "themeId": activeTheme.id,
        "engine": stage.backgroundEngine,
        "display": stage.displayID,
      ])
    }
  }

  /// --scene-metrics <path>：退出/清理时写入渲染器指标（引擎/档位/renderScale/GPU 均值与 p95/帧数/粒子/绘制调用）。
  private func writeSceneMetricsIfRequested() {
    guard let path = options.sceneMetrics, !path.isEmpty else { return }
    let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    var payload: [String: Any] = [
      "version": StageInfo.version,
      "wallpaperMode": wallpaperMode,
      "themeId": activeTheme.id,
      "themeName": activeTheme.name,
      "windowOpaque": wallpaperMode != "overlay",
      "timestamp": ISO8601DateFormatter().string(from: Date()),
    ]
    if let stage = stages.values.first {
      let m = stage.backgroundSceneMetrics
      let screen = stage.screen.frame
      let engine = stage.backgroundEngine
      let sceneId = stage.backgroundSceneID
      payload["engine"] = engine
      payload["sceneId"] = sceneId
      payload["tier"] = m.tier
      payload["renderScale"] = m.renderScale
      payload["renderWidth"] = m.renderWidth
      payload["renderHeight"] = m.renderHeight
      payload["drawableWidth"] = m.drawableWidth
      payload["drawableHeight"] = m.drawableHeight
      payload["fps"] = m.fps
      payload["drawCalls"] = m.drawCalls
      payload["particles"] = m.particles
      payload["gpuMsAvg"] = m.gpuMsAvg
      payload["gpuMsP95"] = m.gpuMsP95
      payload["cpuMsPerFrame"] = m.cpuMsPerFrame
      payload["cpuMsPerSec"] = m.cpuMsPerSec
      payload["frames"] = m.frames
      payload["snapshotOk"] = m.snapshotOk
      payload["foregroundVisible"] = m.foregroundVisible
      payload["artMode"] = m.artMode
      payload["screen"] = [
        "width": Double(screen.width),
        "height": Double(screen.height),
        "scale": Double(stage.screen.backingScaleFactor),
        "display": stage.displayID,
      ]
      payload["scene"] = [
        "id": m.sceneID.isEmpty ? sceneId : m.sceneID,
        "engine": m.engine.isEmpty ? engine : m.engine,
        "tier": m.tier,
        "renderScale": m.renderScale,
        "renderWidth": m.renderWidth,
        "renderHeight": m.renderHeight,
        "drawableWidth": m.drawableWidth,
        "drawableHeight": m.drawableHeight,
        "fps": m.fps,
        "drawCalls": m.drawCalls,
        "particles": m.particles,
        "gpuMsAvg": m.gpuMsAvg,
        "gpuMsP95": m.gpuMsP95,
        "cpuMsPerFrame": m.cpuMsPerFrame,
        "cpuMsPerSec": m.cpuMsPerSec,
        "frames": m.frames,
        "snapshotOk": m.snapshotOk,
        "foregroundVisible": m.foregroundVisible,
        "artMode": m.artMode,
      ]
    }
    if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) {
      try? data.write(to: url, options: .atomic)
      logEvent("scene-metrics-written", ["ok": true, "path": url.path])
    } else {
      logEvent("scene-metrics-written", ["ok": false, "path": url.path])
    }
  }

  // MARK: - 统计

  private func writeMeta() {
    let screens: [[String: Any]] = NSScreen.screens.map { s in
      let id = (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
      return ["id": id, "frame": NSStringFromRect(s.frame), "scale": s.backingScaleFactor]
    }
    stats.write("meta", [
      "version": StageInfo.version,
      "shell": "native-swift-wkwebview",
      "label": options.label,
      "pid": ProcessInfo.processInfo.processIdentifier,
      "windowLevel": Int(CGWindowLevelForKey(.desktopWindow)) + 1,
      "desktopWindowLevel": Int(CGWindowLevelForKey(.desktopWindow)),
      "desktopIconLevel": Int(CGWindowLevelForKey(.desktopIconWindow)),
      "screens": screens,
      "stageDir": stageDir.path,
      "charactersDir": charactersDir?.path ?? "",
      "packCacheDir": localPackCache?.root.path ?? "",
      "packCacheEdge": localPackCache?.maxEdge ?? options.packCacheEdge,
      "builtinPacks": packs.filter { $0.source == "builtin" }.map { $0.id },
      "localPacks": packs.filter { $0.source == "local" }.map { $0.id },
      "packId": activePack?.id ?? "",
      "packSource": activePack?.source ?? "",
      "packDynamic": activePack?.isDynamic ?? false,
      "packPriority": activePack?.dynamicPriority ?? 0,
      "dynamicPacks": packs.filter { $0.isDynamic }.map { $0.id },
      "rendererRequested": rendererSetting(),
      "fps": fpsSetting,
      "idleSec": idleSecSetting,
      "pixiResolution": options.pixiResolution ?? 0,
      "canvasResolution": options.canvasResolution ?? 0,
      "os": ProcessInfo.processInfo.operatingSystemVersionString,
      "hitPollHz": 20,
      "wallpaperMode": wallpaperMode,
      "wallpaperTheme": activeTheme.id,
      "windowOpaque": wallpaperMode != "overlay",
      "backgroundImplementation": backgroundImplementationLabel(),
      "backgroundThemes": WallpaperTheme.all.map { $0.id },
      "legacyThemeAliases": WallpaperTheme.legacyAliases,
      "sceneId": activeTheme.id == sceneStudyID ? sceneStudyID : "",
      "sceneEngineRequested": options.sceneEngine ?? "auto",
      "sceneQualityRequested": options.sceneQuality ?? "S0",
      "simulatedBattery": simulatedBattery,
      "simulatedLock": simulatedLock,
      "startDisabled": disabled,
      "ignoreBattery": options.ignoreBattery,
      "ignoreOcclusion": options.ignoreOcclusion,
      "level": options.level,
      "displayFilter": options.displayFilter ?? "all",
      "bubble": bubbleConfigDict(),
      "affectionClickXp": options.clickXP ?? AffectionRules().clickXP,
      "affectionCompanionXp": options.companionXP ?? AffectionRules().companionXPPerInterval,
      "affectionCompanionIntervalSec": options.companionIntervalSec ?? AffectionRules().companionIntervalSec,
      "noVideo": options.noVideo,
      "connectorSocket": connectorHost?.paths.socketURL.path ?? "",
      "connectorAgentsDir": connectorHost?.paths.agentsDir.path ?? "",
      "captureSummary": userConfig.agentConnector?.captureSummary ?? false,
      "schedule": scheduleConfigSummaryForLog(),
      "llm": llmConfigSummaryForLog(),
    ])
  }

  func logEvent(_ event: String, _ fields: [String: Any] = [:]) {
    var dict = fields
    dict["event"] = event
    if dict["display"] == nil, !stages.isEmpty { dict["display"] = stageOrder.first ?? 0 }
    stats.write("event", dict)
    if options.verbose {
      print("[stage] \(event) \(fields)")
    }
  }
}
