import SwiftUI
import AppKit
import ConnectorCore
import UniformTypeIdentifiers

enum SettingsPage: String, CaseIterable, Identifiable {
  case appearance
  case companion
  case schedule
  case agent
  case privacy
  case about

  var id: String { rawValue }

  var title: String {
    switch self {
    case .appearance: return "外观"
    case .companion: return "陪伴"
    case .schedule: return "日程"
    case .agent: return "Agent 联动"
    case .privacy: return "隐私与数据"
    case .about: return "关于"
    }
  }

  var icon: String {
    switch self {
    case .appearance: return "paintpalette"
    case .companion: return "heart"
    case .schedule: return "calendar"
    case .agent: return "sparkles"
    case .privacy: return "lock.shield"
    case .about: return "info.circle"
    }
  }

  var subtitle: String {
    switch self {
    case .appearance: return "换一张壁纸，换一位角色"
    case .companion: return "她偶尔说说话，也会记得你的陪伴"
    case .schedule: return "她有自己的小节奏，也能陪你专注、按时提醒"
    case .agent: return "连接本机 Agent，工作状态在壁纸上一眼可见"
    case .privacy: return PrivacyCopy.subtitle
    case .about: return "AI 酱壁纸引擎"
    }
  }
}

struct RejectedPackDisplay: Identifiable, Equatable {
  let id = UUID()
  let dir: String
  let reason: String
}

/// 设置页视图模型：所有界面动作集中在这里，selftest 通过动作 + 状态断言验证，不依赖控件类型。
final class SettingsViewModel: ObservableObject {
  weak var controller: StageController?
  weak var hostWindow: NSWindow?

  @Published var page: SettingsPage = .appearance
  @Published var packs: [CharacterPackInfo] = []
  @Published var activePackID: String = ""
  @Published var themeID: String = WallpaperTheme.defaultID
  @Published var rejectedPacks: [RejectedPackDisplay] = []
  @Published var thumbnails: [String: NSImage] = [:]
  @Published var rescanning = false
  @Published var switchingPackID: String?

  @Published var affection: AffectionState = AffectionState()

  // 气泡
  @Published var bubbleEnabled = true
  @Published var bubblePreset: BubblePreset = .balanced
  @Published var bubbleMin = 28
  @Published var bubbleMax = 70
  @Published var bubbleCooldown = 6
  @Published var bubbleDurationSec = 4.0
  @Published var bubbleInlineError: String?

  // 台词
  @Published var dialoguePath: String?
  @Published var dialogueError: String?

  // AI 对话（实验；迭代 10）：默认关闭；API Key 只存 Keychain，不在任何 UI 状态/配置/日志中回显
  @Published var llmEnabled = false
  @Published var llmBaseURL = ""
  @Published var llmModel = ""
  @Published var llmPersona = LLMDefaults.defaultPersona
  @Published var llmTemperature = LLMDefaults.temperature
  @Published var llmMaxPerHour = LLMDefaults.maxCallsPerHour
  @Published var llmKeyInput = ""
  @Published var llmRevealKey = false
  @Published var llmHasKey = false
  @Published var llmInlineError: String?
  @Published var llmTestState: LLMTestState = .idle

  // Agent
  @Published var captureSummary = false
  @Published var connectorHasHost = true
  @Published var connectorListening = true
  @Published var agentState: AgentState = .idle
  @Published var agentLabel = ""
  @Published var agentActiveCount = 0
  @Published var agentSessionCount = 0
  @Published var agentSource = ""
  @Published var agentUpdatedAt: Date?
  @Published var socketPath = ""
  @Published var agentsDir = ""
  @Published var socketModeText = "0600"

  // 日程（迭代 8）：待机活动 / 番茄钟 / 定时提醒 / 系统通知
  @Published var activitiesEnabled = ScheduleDefaults.activityEnabled
  @Published var activityWeights: [String: Int] = ScheduleDefaults.weights
  @Published var restAtNight = ScheduleDefaults.restAtNight
  @Published var restWhenIdle = ScheduleDefaults.restWhenIdle
  @Published var pomodoroEnabled = false
  @Published var pomodoroFocusMin = ScheduleDefaults.pomodoroFocusMin
  @Published var pomodoroRestMin = ScheduleDefaults.pomodoroBreakMin
  @Published var pomodoroAutoCycle = ScheduleDefaults.pomodoroAutoCycle
  @Published var reminders: [ReminderItem] = []
  @Published var systemNotifications = false
  @Published var newReminderTime = SettingsViewModel.defaultReminderTime()
  @Published var newReminderText = ""
  @Published var newReminderOnce = false
  @Published var newReminderDate = Date().addingTimeInterval(86_400)
  @Published var reminderInlineError: String?
  @Published var scheduleActivityTitle = "待机"
  @Published var pomodoroPhaseKind = "off"
  @Published var pomodoroRemainingText = "25:00"
  @Published var pomodoroRoundText = ""
  @Published var pomodoroProgress: Double = 0
  @Published var notificationStatusText = "未开启"

  // 高级
  @Published var renderer = "auto"
  @Published var fps = 30
  @Published var idleSec = 60
  @Published var showAdvanced = false
  @Published var showCustomBubble = false
  @Published var showConnectorDetails = false
  @Published var showFullPrivacy = false
  @Published var showRejectedPacks = false

  // 状态与反馈
  @Published var runStateText = "壁纸运行中"
  @Published var toast: ToastMessage?
  @Published var copiedFlash = false
  @Published var codexCopiedFlash = false
  @Published var mcpCopiedFlash = false
  @Published var accentColor: Color = WallpaperTheme.find(nil).accentColor
  let version = StageInfo.version

  private var toastWork: DispatchWorkItem?
  private var copiedWork: DispatchWorkItem?
  private var codexCopiedWork: DispatchWorkItem?
  private var mcpCopiedWork: DispatchWorkItem?
  private weak var previewRef: WallpaperPreviewView?
  var windowVisible = false

  init(controller: StageController) {
    self.controller = controller
  }

  // MARK: - 派生属性

  var theme: WallpaperTheme { WallpaperTheme.find(themeID) }
  var activePack: CharacterPackInfo? { packs.first(where: { $0.id == activePackID }) }
  var localPackCount: Int { packs.filter { $0.source == "local" }.count }
  var builtinPackCount: Int { packs.filter { $0.source == "builtin" }.count }
  var dynamicPackCount: Int { packs.filter { $0.isDynamic }.count }
  var localDynamicPackCount: Int { packs.filter { $0.source == "local" && $0.isDynamic }.count }
  var hasLocalPacks: Bool { localPackCount > 0 }
  var showEmptyLocalState: Bool { !hasLocalPacks }
  var activePackShortName: String {
    if let p = activePack { return shortName(p) }
    return "小酱"
  }

  func shortName(_ pack: CharacterPackInfo) -> String {
    CharacterPresentation.shortName(packID: pack.id, name: pack.name)
  }

  var dialogueDisplayName: String {
    guard let p = dialoguePath, !p.isEmpty else { return "使用角色自带台词" }
    return (p as NSString).lastPathComponent
  }

  var affectionFraction: Double {
    guard affection.xpNeeded > 0 else { return 0 }
    return max(0, min(1, Double(affection.xpInLevel) / Double(affection.xpNeeded)))
  }

  var affectionXpRemaining: Int { max(0, affection.xpNeeded - affection.xpInLevel) }

  var connectorDegraded: Bool { !connectorListening }

  var agentStatusTitle: String {
    if !connectorHasHost { return "尚未启动" }
    if !connectorListening { return "已就绪（备用模式）" }
    if agentState.isActive {
      return AgentPresentation.activeTitle(source: agentSource, state: agentState, label: agentLabel)
    }
    return "已就绪 · 等待 Agent 任务"
  }

  var agentStatusSubtitle: String {
    if !connectorHasHost { return "连接器没有启动" }
    if !connectorListening { return "壁纸上的状态提示仍可正常使用" }
    if agentState.isActive {
      return "\(max(1, agentActiveCount)) 个进行中 · \(max(1, agentSessionCount)) 个会话"
    }
    return "连接着本机 Agent 工具，有任务时壁纸上会出现状态提示"
  }

  var agentStatusColor: Color {
    if !connectorListening { return DS.stateWaiting }
    if agentState.isActive { return DS.stateColor(agentState) }
    return DS.stateIdle
  }

  var agentLegend: [(String, Color)] {
    [("思考中", DS.stateThinking), ("执行工具", DS.stateRunning), ("等待确认", DS.stateWaiting), ("完成", DS.stateDone), ("出错", DS.stateError)]
  }

  private var agentPathQuoted: String {
    HookGenerator.shellQuote(controller?.agentExecutablePath() ?? "aijiang-agent")
  }

  var claudeCommandPreview: String {
    "\(agentPathQuoted) hooks claude-code --target ~/.claude/settings.json --confirm"
  }

  var codexCommandPreview: String {
    "\(agentPathQuoted) hooks codex --target ~/.codex/config.toml --confirm"
  }

  var mcpCommandPreview: String {
    "\(agentPathQuoted) mcp"
  }

  var cliCommandPreview: String {
    "\(agentPathQuoted) emit --source my-tool --state thinking --project demo"
  }

  var appDataPath: String { controller?.configStore.dir.path ?? "" }
  var connectorDataPath: String { controller?.connectorHost?.paths.home.path ?? ConnectorPaths.defaultHome().path }

  // MARK: - 刷新

  func refresh() {
    guard let c = controller else { return }
    packs = CharacterPackCatalog.sortedForDisplay(c.packs)
    activePackID = c.activePack?.id ?? ""
    let t = WallpaperTheme.find(c.settingsThemeID())
    themeID = t.id
    accentColor = t.accentColor
    rejectedPacks = c.rejectedLocalPacks.map { RejectedPackDisplay(dir: $0.dir, reason: RejectedPackReason.human($0.reason)) }
    if rejectedPacks.isEmpty { showRejectedPacks = false }
    runStateText = c.disabled ? "已停用" : (c.paused ? "已暂停" : "壁纸运行中")
    loadThumbnails()

    let cfg = c.userConfig
    bubbleEnabled = cfg.bubble?.enabled ?? true
    bubbleMin = cfg.bubble?.minIntervalSec ?? 28
    bubbleMax = cfg.bubble?.maxIntervalSec ?? 70
    bubbleCooldown = cfg.bubble?.cooldownSec ?? 6
    bubblePreset = BubblePreset.detect(min: bubbleMin, max: bubbleMax)
    let durMs = cfg.bubble?.durationMs ?? 4000
    bubbleDurationSec = max(2.0, min(8.0, (Double(durMs) / 500.0).rounded() * 0.5))
    dialoguePath = cfg.dialoguePath
    if cfg.dialoguePath == nil { dialogueError = nil }
    captureSummary = cfg.agentConnector?.captureSummary ?? false
    renderer = c.settingsRendererSetting()
    fps = c.settingsFPS()
    idleSec = c.idleSecSetting
    loadScheduleFields(cfg)
    loadLLMFields(cfg)
    refreshAffection()
    refreshConnectorStatus()
    syncPreviewIfNeeded(force: false)
  }

  func refreshLive() {
    guard let c = controller else { return }
    let newRun = c.disabled ? "已停用" : (c.paused ? "已暂停" : "壁纸运行中")
    if runStateText != newRun { runStateText = newRun }
    refreshAffection()
    refreshConnectorStatus()
    let t = WallpaperTheme.find(c.settingsThemeID())
    if t.id != themeID {
      themeID = t.id
      accentColor = t.accentColor
      syncPreviewIfNeeded(force: true)
    }
    if c.activePack?.id != activePackID {
      refresh()
    }
    refreshScheduleLive()
  }

  func refreshAffection() {
    guard let store = controller?.affectionStore else { return }
    let st = store.state
    if affection.level != st.level || affection.xpInLevel != st.xpInLevel || affection.xpNeeded != st.xpNeeded || affection.totalXP != st.totalXP || affection.clicks != st.clicks || affection.companionSeconds != st.companionSeconds {
      affection = st
    }
  }

  func refreshConnectorStatus() {
    guard let c = controller else { return }
    guard let host = c.connectorHost else {
      connectorHasHost = false
      connectorListening = false
      socketPath = "—"
      agentsDir = "—"
      socketModeText = "----"
      return
    }
    connectorHasHost = true
    let st = host.status()
    connectorListening = st.listening
    socketPath = st.socketPath
    agentsDir = st.agentsDir
    socketModeText = String(format: "%04o", st.socketMode ?? (st.listening ? 0o600 : 0))
    let agg = st.aggregate
    agentState = agg.state
    agentLabel = agg.label
    agentActiveCount = agg.activeCount
    agentSessionCount = agg.sessionCount
    if !agg.topSource.isEmpty { agentSource = agg.topSource }
    if let d = c.agentLastUpdateAt { agentUpdatedAt = d }
  }

  private func loadThumbnails() {
    guard let c = controller else { return }
    for pack in packs {
      if thumbnails[pack.id] != nil { continue }
      if let hit = CharacterThumbnailLoader.shared.cached(packID: pack.id) {
        thumbnails[pack.id] = hit
        continue
      }
      let pd = c.originalPackDir(for: pack)
      let cd = c.cacheDir(for: pack)
      CharacterThumbnailLoader.shared.load(pack: pack, packDir: pd, cacheDir: cd) { [weak self] img in
        guard let self = self, let img = img, self.thumbnails[pack.id] == nil else { return }
        self.thumbnails[pack.id] = img
      }
    }
  }

  // MARK: - 日程（活动 / 番茄钟 / 提醒）

  static func defaultReminderTime() -> Date {
    var c = Calendar.current.dateComponents([.year, .month, .day], from: Date())
    c.hour = 9
    c.minute = 0
    c.second = 0
    return Calendar.current.date(from: c) ?? Date()
  }

  /// 固定的可调权重活动（顺序：发呆/看书/喝茶/打瞌睡）。
  static let weightedActivityIDs: [String] = ActivityCatalog.weightedIDs

  func activityWeight(_ id: String) -> Int {
    activityWeights[id] ?? 0
  }

  func loadScheduleFields(_ cfg: UserConfig) {
    let sched = cfg.schedule
    activitiesEnabled = sched?.activityEnabled ?? ScheduleDefaults.activityEnabled
    activityWeights = sched?.effectiveWeights ?? ScheduleDefaults.weights
    restAtNight = sched?.activities?.restAtNight ?? ScheduleDefaults.restAtNight
    restWhenIdle = sched?.activities?.restWhenIdle ?? ScheduleDefaults.restWhenIdle
    pomodoroEnabled = sched?.pomodoroEnabled ?? false
    pomodoroFocusMin = max(5, min(120, sched?.pomodoro?.focusMin ?? ScheduleDefaults.pomodoroFocusMin))
    pomodoroRestMin = max(1, min(60, sched?.pomodoro?.breakMin ?? ScheduleDefaults.pomodoroBreakMin))
    pomodoroAutoCycle = sched?.pomodoro?.autoCycle ?? ScheduleDefaults.pomodoroAutoCycle
    reminders = sched?.reminderList ?? []
    systemNotifications = sched?.notificationsEnabled ?? false
    refreshScheduleLive()
  }

  func refreshScheduleLive() {
    guard let c = controller else { return }
    let actTitle = ActivityCatalog.title(c.activityCurrent)
    if scheduleActivityTitle != actTitle { scheduleActivityTitle = actTitle }
    let phase = c.pomodoroState.phase
    if pomodoroPhaseKind != phase.wire { pomodoroPhaseKind = phase.wire }
    let remaining = SchedulePresentation.remainingText(c.pomodoroState.remainingSec)
    if pomodoroRemainingText != remaining { pomodoroRemainingText = remaining }
    let roundText = phase == .off ? "" : "第 \(max(1, c.pomodoroState.round)) 轮"
    if pomodoroRoundText != roundText { pomodoroRoundText = roundText }
    let progress: Double = c.pomodoroState.totalSec > 0
      ? Double(c.pomodoroState.totalSec - c.pomodoroState.remainingSec) / Double(c.pomodoroState.totalSec)
      : 0
    let clamped = max(0, min(1, progress))
    if abs(pomodoroProgress - clamped) > 0.0001 { pomodoroProgress = clamped }
    let status = notificationStatusText(for: c)
    if notificationStatusText != status { notificationStatusText = status }
  }

  private func notificationStatusText(for c: StageController) -> String {
    guard systemNotifications else { return "未开启" }
    switch c.systemNotifier.status {
    case .authorized: return "已授权 · 到点会发送系统通知"
    case .denied: return "未授权 · 仍会用壁纸气泡提醒"
    case .unsupported: return "当前运行方式不支持 · 仍会用气泡提醒"
    case .notDetermined, .unknown: return "等待系统授权 · 仍会用气泡提醒"
    }
  }

  private func writeSchedule(_ mutate: (inout ScheduleUserConfig) -> Void) {
    guard let c = controller else { return }
    c.updateUserConfig(rebuild: false) { cfg in
      var s = cfg.schedule ?? ScheduleUserConfig()
      mutate(&s)
      cfg.schedule = s
    }
    loadScheduleFields(c.userConfig)
  }

  func setActivitiesEnabled(_ on: Bool) {
    guard controller != nil, on != activitiesEnabled else { return }
    writeSchedule { s in
      if s.activities == nil { s.activities = ActivityUserConfig() }
      s.activities?.enabled = on
    }
    showToast(on ? "已开启待机活动" : "已关闭待机活动")
  }

  func setActivityWeight(_ id: String, _ value: Int) {
    guard controller != nil, ActivityCatalog.weightedIDs.contains(id) else { return }
    let v = max(0, min(10, value))
    guard activityWeight(id) != v else { return }
    writeSchedule { s in
      if s.activities == nil { s.activities = ActivityUserConfig() }
      var w = s.activities?.weights ?? ScheduleUserConfig.effectiveActivityWeights(nil)
      w[id] = v
      s.activities?.weights = w
    }
  }

  func setRestAtNight(_ on: Bool) {
    guard on != restAtNight else { return }
    writeSchedule { s in
      if s.activities == nil { s.activities = ActivityUserConfig() }
      s.activities?.restAtNight = on
    }
    showToast(on ? "已开启夜间自动休息（22:00–6:00）" : "已关闭夜间自动休息")
  }

  func setRestWhenIdle(_ on: Bool) {
    guard on != restWhenIdle else { return }
    writeSchedule { s in
      if s.activities == nil { s.activities = ActivityUserConfig() }
      s.activities?.restWhenIdle = on
    }
    showToast(on ? "已开启空闲自动休息" : "已关闭空闲自动休息")
  }

  func setPomodoroEnabled(_ on: Bool) {
    guard controller != nil, on != pomodoroEnabled else { return }
    writeSchedule { s in
      if s.pomodoro == nil { s.pomodoro = PomodoroUserConfig() }
      s.pomodoro?.enabled = on
    }
    showToast(on ? "番茄钟已开启 · 专注 \(pomodoroFocusMin) 分钟" : "已关闭番茄钟")
  }

  func setPomodoroFocusMin(_ value: Int) {
    let v = max(5, min(120, value))
    guard v != pomodoroFocusMin else { return }
    writeSchedule { s in
      if s.pomodoro == nil { s.pomodoro = PomodoroUserConfig() }
      s.pomodoro?.focusMin = v
    }
    showToast("已保存：专注时长 \(v) 分钟（下一轮生效）")
  }

  func setPomodoroRestMin(_ value: Int) {
    let v = max(1, min(60, value))
    guard v != pomodoroRestMin else { return }
    writeSchedule { s in
      if s.pomodoro == nil { s.pomodoro = PomodoroUserConfig() }
      s.pomodoro?.breakMin = v
    }
    showToast("已保存：休息时长 \(v) 分钟")
  }

  func setPomodoroAutoCycle(_ on: Bool) {
    guard on != pomodoroAutoCycle else { return }
    writeSchedule { s in
      if s.pomodoro == nil { s.pomodoro = PomodoroUserConfig() }
      s.pomodoro?.autoCycle = on
    }
    showToast(on ? "已开启自动进入下一轮" : "已关闭自动循环（完成一轮后停止）")
  }

  func setSystemNotifications(_ on: Bool) {
    guard let c = controller, on != systemNotifications else { return }
    writeSchedule { s in s.systemNotifications = on }
    refreshScheduleLive()
    if on {
      showToast("正在向系统申请通知权限…", kind: .info)
      c.requestSystemNotificationAuthorization { [weak self] status in
        guard let self = self else { return }
        self.refreshScheduleLive()
        switch status {
        case .authorized:
          self.showToast("已开启系统通知")
        case .denied:
          self.showToast("未获得系统通知权限，仍会用气泡提醒", kind: .info)
        case .unsupported:
          self.showToast("当前运行方式不支持系统通知，仍会用气泡提醒", kind: .info)
        default:
          self.showToast("系统通知设置已保存", kind: .info)
        }
      }
    } else {
      showToast("已关闭系统通知")
    }
  }

  @discardableResult
  func addReminder(time: String, text: String, repeatRule: String, date: String?) -> Bool {
    guard let c = controller else { return false }
    let cleaned = text
      .replacingOccurrences(of: "\n", with: " ")
      .replacingOccurrences(of: "\r", with: " ")
      .split(separator: " ", omittingEmptySubsequences: true)
      .joined(separator: " ")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard !cleaned.isEmpty else {
      reminderInlineError = "写一句想让她提醒你的话吧"
      return false
    }
    guard cleaned.count <= ScheduleDefaults.maxReminderText else {
      reminderInlineError = "提醒文案请控制在 \(ScheduleDefaults.maxReminderText) 字以内"
      return false
    }
    guard let normalizedTime = ReminderEngine.normalizeTime(time) else {
      reminderInlineError = "请输入有效时间（HH:mm，例如 09:30）"
      return false
    }
    let rule = repeatRule == "once" ? "once" : "daily"
    var normalizedDate: String? = nil
    if rule == "once" {
      guard let rawDate = date, let nd = ReminderEngine.normalizeDate(rawDate) else {
        reminderInlineError = "一次性提醒需要选择有效日期"
        return false
      }
      normalizedDate = nd
    }
    guard (c.userConfig.schedule?.reminderList.count ?? 0) < ScheduleDefaults.maxReminders else {
      reminderInlineError = "最多保存 \(ScheduleDefaults.maxReminders) 条提醒"
      return false
    }
    let id = "r-" + String(UUID().uuidString.prefix(8)).lowercased()
    let item = ReminderItem(
      id: id,
      text: cleaned,
      time: normalizedTime,
      repeatRule: rule,
      date: normalizedDate,
      enabled: true,
      notify: true,
      lastFiredKey: nil
    )
    reminderInlineError = nil
    writeSchedule { s in
      var list = s.reminders ?? []
      list.append(item)
      s.reminders = list
    }
    showToast(rule == "once" ? "已添加一次性提醒 · \(normalizedTime)" : "已添加每日提醒 · \(normalizedTime)")
    return true
  }

  func addReminderFromForm() {
    let cal = Calendar.current
    let tc = cal.dateComponents([.hour, .minute], from: newReminderTime)
    let time = ReminderEngine.formatTime(hour: tc.hour ?? 9, minute: tc.minute ?? 0)
    var dateStr: String? = nil
    if newReminderOnce {
      let dc = cal.dateComponents([.year, .month, .day], from: newReminderDate)
      dateStr = String(format: "%04d-%02d-%02d", dc.year ?? 2026, dc.month ?? 1, dc.day ?? 1)
    }
    if addReminder(time: time, text: newReminderText, repeatRule: newReminderOnce ? "once" : "daily", date: dateStr) {
      newReminderText = ""
    }
  }

  func setReminderEnabled(_ id: String, _ on: Bool) {
    guard let c = controller else { return }
    guard let idx = c.userConfig.schedule?.reminders?.firstIndex(where: { $0.id == id }) else { return }
    writeSchedule { s in
      var list = s.reminders ?? []
      guard idx < list.count else { return }
      list[idx].enabled = on
      s.reminders = list
    }
    showToast(on ? "已开启提醒" : "已关闭提醒")
  }

  func removeReminder(_ id: String) {
    guard let c = controller else { return }
    guard c.userConfig.schedule?.reminders?.contains(where: { $0.id == id }) == true else { return }
    writeSchedule { s in
      s.reminders = (s.reminders ?? []).filter { $0.id != id }
    }
    showToast("已删除提醒")
  }

  func reminderNextText(_ item: ReminderItem) -> String {
    ReminderEngine.nextFireDescription(for: item, now: Date(), calendar: Calendar.current)
  }

  func reminderRepeatText(_ item: ReminderItem) -> String {
    switch ReminderEngine.repeatRule(of: item) {
    case .daily: return "每天"
    case .once: return "仅一次"
    }
  }

  // MARK: - 预览

  func attachPreview(_ view: WallpaperPreviewView) {
    previewRef = view
    syncPreviewIfNeeded(force: true)
  }

  func detachPreview(_ view: WallpaperPreviewView) {
    view.stop()
    if previewRef === view { previewRef = nil }
  }

  var previewView: WallpaperPreviewView? { previewRef }

  func syncPreviewIfNeeded(force: Bool = false) {
    guard let view = previewRef else { return }
    guard windowVisible, page == .appearance, let c = controller else {
      view.stop()
      return
    }
    let needs = force || view.themeID != themeID || view.characterPackID != activePackID || !view.isAnimating
    guard needs else { return }
    let theme = WallpaperTheme.find(themeID)
    if let pack = c.packs.first(where: { $0.id == activePackID }) ?? c.activePack {
      view.configure(theme: theme, pack: pack, packDir: c.originalPackDir(for: pack), cacheDir: c.cacheDir(for: pack))
    } else {
      view.configure(theme: theme, pack: nil, packDir: nil)
    }
  }

  func stopPreview() {
    previewRef?.stop()
  }

  // MARK: - Toast

  func showToast(_ text: String, kind: ToastMessage.Kind = .success) {
    let t = ToastMessage(text: text, kind: kind)
    toastWork?.cancel()
    toast = t
    let work = DispatchWorkItem { [weak self] in
      if self?.toast?.id == t.id { self?.toast = nil }
    }
    toastWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: work)
  }

  // MARK: - 外观：主题 / 角色

  func selectTheme(_ id: String) {
    guard let c = controller else { return }
    let theme = WallpaperTheme.find(id)
    guard theme.id != c.settingsThemeID() else { return }
    c.updateWallpaperTheme(theme.id)
    refresh()
    syncPreviewIfNeeded(force: false)
    showToast("已切换壁纸主题：\(theme.name)")
  }

  func selectCharacter(_ id: String) {
    guard let c = controller, let pack = packs.first(where: { $0.id == id }) else { return }
    guard pack.id != c.activePack?.id else { return }
    switchingPackID = pack.id
    c.updateUserConfig { $0.characterPack = pack.id; $0.characterPackExplicit = true }
    refresh()
    switchingPackID = nil
    syncPreviewIfNeeded(force: false)
    showToast("已换成 \(shortName(pack))")
  }

  func rescanCharacters() {
    guard let c = controller else { return }
    rescanning = true
    c.rescanCharacterPacks()
    refresh()
    rescanning = false
    let n = localPackCount
    showToast(n > 0 ? "已刷新角色列表 · 本地 \(n) 个" : "已刷新角色列表")
  }

  func prepareCharactersDirectory() -> URL? {
    controller?.prepareCharactersDirectory()
  }

  func openCharactersFolder() {
    guard let url = prepareCharactersDirectory() else { return }
    NSWorkspace.shared.open(url)
  }

  // MARK: - 陪伴：气泡

  func setBubbleEnabled(_ on: Bool) {
    guard let c = controller else { return }
    guard on != bubbleEnabled else { return }
    bubbleEnabled = on
    c.updateUserConfig { cfg in
      var b = cfg.bubble ?? BubbleUserConfig()
      b.enabled = on
      cfg.bubble = b
    }
    refresh()
    showToast(on ? "已开启气泡说话" : "已关闭气泡说话")
  }

  func setBubblePreset(_ preset: BubblePreset) {
    guard let range = preset.range, let c = controller else { return }
    bubbleMin = range.min
    bubbleMax = range.max
    bubblePreset = preset
    bubbleInlineError = nil
    c.updateUserConfig { cfg in
      var b = cfg.bubble ?? BubbleUserConfig()
      if b.enabled == nil { b.enabled = self.bubbleEnabled }
      b.minIntervalSec = range.min
      b.maxIntervalSec = range.max
      if b.cooldownSec == nil { b.cooldownSec = 6 }
      cfg.bubble = b
    }
    refresh()
    showToast("已保存：偶尔说说话 · \(preset.title)")
  }

  func previewBubbleDuration(_ sec: Double) {
    bubbleDurationSec = max(2.0, min(8.0, (sec * 2).rounded() / 2))
  }

  func commitBubbleDuration() {
    guard let c = controller else { return }
    let v = max(2.0, min(8.0, bubbleDurationSec))
    bubbleDurationSec = v
    c.updateUserConfig { cfg in
      var b = cfg.bubble ?? BubbleUserConfig()
      b.durationMs = Int((v * 1000).rounded())
      cfg.bubble = b
    }
    showToast("已保存：显示时长 \(String(format: "%.1f", v)) 秒")
  }

  @discardableResult
  func setCustomBubble(min: Int, max: Int, cooldown: Int) -> Bool {
    guard let c = controller else { return false }
    bubbleMin = min
    bubbleMax = max
    bubbleCooldown = cooldown
    if min < 1 || max < 1 || cooldown < 0 {
      bubbleInlineError = "请输入有效的秒数（最小/最大为正整数，冷却不小于 0）"
      return false
    }
    if min > max {
      bubbleInlineError = "最小间隔不能大于最大间隔"
      return false
    }
    bubbleInlineError = nil
    c.updateUserConfig { cfg in
      var b = cfg.bubble ?? BubbleUserConfig()
      if b.enabled == nil { b.enabled = self.bubbleEnabled }
      b.minIntervalSec = min
      b.maxIntervalSec = max
      b.cooldownSec = cooldown
      cfg.bubble = b
    }
    bubblePreset = BubblePreset.detect(min: min, max: max)
    showToast("已保存：说话间隔 \(min)–\(max) 秒")
    return true
  }

  func setCooldown(_ value: Int) {
    let cd = max(0, value)
    bubbleCooldown = cd
    guard let c = controller else { return }
    c.updateUserConfig { cfg in
      var b = cfg.bubble ?? BubbleUserConfig()
      b.cooldownSec = cd
      cfg.bubble = b
    }
  }

  // MARK: - 陪伴：台词

  func validateDialogueFile(_ path: String) -> String? {
    let expanded = (path as NSString).expandingTildeInPath
    guard expanded.hasPrefix("/"), (expanded as NSString).pathExtension.lowercased() == "json" else {
      return "这个文件不是有效的台词包（必须是 JSON 文件）"
    }
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: expanded)), data.count <= 256 * 1024 else {
      return "这个文件不是有效的台词包（无法读取或文件过大）"
    }
    guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      return "这个文件不是有效的台词包（不是 JSON）"
    }
    guard obj["lines"] is [String: Any] else {
      return "这个文件不是有效的台词包（缺少 lines 字段）"
    }
    return nil
  }

  @discardableResult
  func setDialoguePath(_ path: String) -> Bool {
    guard let c = controller else { return false }
    if let err = validateDialogueFile(path) {
      dialogueError = err
      return false
    }
    dialogueError = nil
    c.updateUserConfig { $0.dialoguePath = path }
    refresh()
    showToast("已更换台词包")
    return true
  }

  func clearDialogue() {
    guard let c = controller else { return }
    dialogueError = nil
    c.updateUserConfig { $0.dialoguePath = nil }
    refresh()
    showToast("已恢复角色自带台词")
  }

  func chooseDialogue() {
    guard let window = hostWindow else { return }
    let panel = NSOpenPanel()
    panel.title = "选择台词包 JSON"
    panel.allowedContentTypes = [UTType.json]
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    panel.beginSheetModal(for: window) { [weak self] response in
      guard response == .OK, let url = panel.url else { return }
      _ = self?.setDialoguePath(url.path)
    }
  }

  // MARK: - 陪伴：AI 对话（实验，默认关闭）

  func loadLLMFields(_ cfg: UserConfig) {
    let llm = cfg.llm
    llmEnabled = llm?.enabled ?? LLMDefaults.enabled
    llmBaseURL = llm?.baseURL ?? ""
    llmModel = llm?.model ?? ""
    let savedPersona = (llm?.persona ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    llmPersona = savedPersona.isEmpty ? LLMDefaults.defaultPersona : savedPersona
    llmTemperature = max(0.0, min(2.0, llm?.temperature ?? LLMDefaults.temperature))
    llmMaxPerHour = max(1, min(120, llm?.maxCallsPerHour ?? LLMDefaults.maxCallsPerHour))
    llmHasKey = controller?.llmKeychain.hasKey ?? false
    if llm == nil {
      llmInlineError = nil
      llmTestState = .idle
    }
  }

  var llmKeyStatusText: String {
    llmHasKey ? "已保存到 macOS 钥匙串" : "未保存（部分本地模型可不填 Key）"
  }

  var llmTestStatusMessage: String? {
    switch llmTestState {
    case .idle, .testing: return nil
    case .success(let reply, let ms): return "连接成功 · \(ms) ms · 模型回复：\(reply)"
    case .failure(let message): return message
    }
  }

  /// 校验并保存非敏感配置（Base URL / 模型 / 人设 / 温度 / 频率 / 开关）；不触碰 Keychain。
  @discardableResult
  func saveLLMSettings() -> Bool {
    guard let c = controller else { return false }
    let base = llmBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
    let model = llmModel.trimmingCharacters(in: .whitespacesAndNewlines)
    let persona = llmPersona.trimmingCharacters(in: .whitespacesAndNewlines)
    if !base.isEmpty, LLMEndpoint.normalizeBaseURL(base) == nil {
      llmInlineError = "Base URL 需要使用 https://（本地模型可用 http://127.0.0.1 或 http://localhost）"
      return false
    }
    if llmEnabled {
      if let err = LLMPromptBuilder.configError(baseURL: base, model: model) {
        llmInlineError = err
        return false
      }
    } else if model.count > LLMDefaults.maxModelLength {
      llmInlineError = "模型名称过长（最多 \(LLMDefaults.maxModelLength) 个字符）"
      return false
    }
    if persona.count > LLMDefaults.maxPersonaLength {
      llmInlineError = "人设内容过长（最多 \(LLMDefaults.maxPersonaLength) 字）"
      return false
    }
    llmInlineError = nil
    let temp = max(0.0, min(2.0, (llmTemperature * 10).rounded() / 10))
    let maxPer = max(1, min(120, llmMaxPerHour))
    let enabled = llmEnabled
    c.updateUserConfig(rebuild: false) { cfg in
      cfg.llm = LLMUserConfig(
        enabled: enabled,
        baseURL: base.isEmpty ? nil : base,
        model: model.isEmpty ? nil : model,
        persona: persona.isEmpty ? nil : persona,
        temperature: temp,
        maxCallsPerHour: maxPer
      )
    }
    refresh()
    return true
  }

  @discardableResult
  func commitLLMSettings() -> Bool {
    let ok = saveLLMSettings()
    if ok { showToast("已保存 AI 对话设置") }
    return ok
  }

  /// 开关：开启时必须已填写合法的 Base URL 与模型；校验失败保持原状并内联报错。
  func setLLMEnabled(_ on: Bool) {
    guard let c = controller else { return }
    let prev = c.userConfig.llm?.enabled ?? false
    if on == prev && on == llmEnabled { return }
    llmEnabled = on
    if !saveLLMSettings() {
      llmEnabled = prev
      return
    }
    showToast(on ? "已开启 AI 对话 · 仅请求你配置的端点" : "已关闭 AI 对话 · 不再发送任何请求")
  }

  /// 保存 API Key 到 macOS 钥匙串（保存后立刻清空输入框，不写配置/日志）。
  @discardableResult
  func saveLLMKey() -> Bool {
    guard let c = controller else { return false }
    let key = llmKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
    if key.isEmpty {
      llmInlineError = "请先输入 API Key"
      return false
    }
    if key.count > LLMDefaults.maxKeyLength {
      llmInlineError = "API Key 过长，请检查是否粘贴了错误内容"
      return false
    }
    guard c.llmKeychain.save(key) else {
      llmInlineError = "保存到钥匙串失败，请确认钥匙串已解锁后重试"
      return false
    }
    llmKeyInput = ""
    llmRevealKey = false
    llmHasKey = true
    llmInlineError = nil
    showToast("API Key 已保存到 macOS 钥匙串")
    return true
  }

  func clearLLMKey() {
    guard let c = controller else { return }
    _ = c.llmKeychain.delete()
    llmKeyInput = ""
    llmRevealKey = false
    llmHasKey = c.llmKeychain.hasKey
    llmInlineError = nil
    showToast("已清除钥匙串中的 API Key")
  }

  /// 测试连接：用当前表单值（未保存也可测）；输入框为空时使用钥匙串里已保存的 Key；不会写入配置或日志。
  func testLLMConnection() {
    guard let c = controller else { return }
    if case .testing = llmTestState { return }
    let base = llmBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
    let model = llmModel.trimmingCharacters(in: .whitespacesAndNewlines)
    let keyInput = llmKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
    if let err = LLMPromptBuilder.configError(baseURL: base, model: model) {
      llmTestState = .failure(message: err)
      return
    }
    llmInlineError = nil
    llmTestState = .testing
    c.testLLMConnection(baseURL: base, model: model, keyInput: keyInput.isEmpty ? nil : keyInput) { [weak self] result in
      let apply = {
        guard let self = self else { return }
        switch result {
        case .success(let outcome):
          self.llmTestState = .success(reply: String(outcome.text.prefix(60)), latencyMs: outcome.latencyMs)
        case .failure(let err):
          self.llmTestState = .failure(message: err.humanMessage)
        }
      }
      if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }
  }

  // MARK: - 陪伴：好感度

  func resetAffection() {
    controller?.confirmAndResetAffection(source: "settings")
    refreshAffection()
    refreshConnectorStatus()
  }

  // MARK: - Agent

  func setSummary(_ on: Bool) {
    guard let c = controller, on != captureSummary else { return }
    captureSummary = on
    c.updateUserConfig { cfg in
      var a = cfg.agentConnector ?? AgentConnectorUserConfig()
      a.captureSummary = on
      cfg.agentConnector = a
    }
    refreshConnectorStatus()
    showToast(on ? "已允许摘要显示（只保存在本机）" : "已关闭摘要显示")
  }

  func copyClaudeCommand() {
    guard let c = controller else { return }
    let agentPath = c.agentExecutablePath()
    let snippet = HookGenerator.claudeCodeJSON(agentPath: agentPath)
    let quoted = HookGenerator.shellQuote(agentPath)
    let guide = """
    AI 酱壁纸 · Claude Code 接入（3 步）
    ① 备份现有配置（如文件不存在可跳过）：
       cp ~/.claude/settings.json ~/.claude/settings.json.bak
    ② 把下面的 hooks 配置合并进 ~/.claude/settings.json（保留已有内容）；也可以复制 agent 到 PATH，或直接在终端执行安全写入：
       \(quoted) hooks claude-code --target ~/.claude/settings.json            # 只预览 diff
       \(quoted) hooks claude-code --target ~/.claude/settings.json --confirm  # 确认后先备份再写入
    ③ 重启 Claude Code；执行工具时壁纸角色会在 1 秒内切换状态，TTL 结束自动回落待机。

    \(snippet)
    """
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.setString(guide, forType: .string)
    showToast("命令已复制，到终端粘贴执行即可")
    copiedWork?.cancel()
    copiedFlash = true
    let work = DispatchWorkItem { [weak self] in self?.copiedFlash = false }
    copiedWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: work)
  }

  private func jsonEscape(_ s: String) -> String {
    s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
  }

  func copyCodexCommand() {
    guard let c = controller else { return }
    let agentPath = c.agentExecutablePath()
    let quoted = HookGenerator.shellQuote(agentPath)
    let notify = CodexNotifyMapper.notifyTOML(agentPath: agentPath)
    let hooks = HookGenerator.codexHooksJSON(agentPath: agentPath)
    let guide = """
    AI 酱壁纸 · Codex 接入（3 步）
    ① 备份现有配置（如文件不存在可跳过）：
       cp ~/.codex/config.toml ~/.codex/config.toml.bak
    ② 终端执行安全写入（默认只预览 diff，不改文件；--confirm 才先备份并写入 ~/.codex/config.toml 顶层 notify）：
       \(quoted) hooks codex --target ~/.codex/config.toml            # 只预览 diff
       \(quoted) hooks codex --target ~/.codex/config.toml --confirm  # 备份并写入
    ③ 重启 Codex；每轮结束壁纸角色会显示「完成了」并增加好感度。

    可选：想要「思考 / 执行工具 / 等待确认」等过程状态，写入 ~/.codex/hooks.json，
    然后在 Codex 里输入 /hooks 审阅并信任：
       \(quoted) hooks codex --format hooks --target ~/.codex/hooks.json --confirm

    # ~/.codex/config.toml 顶层（放在所有 [table] 之前）：
    \(notify)

    # 可选 ~/.codex/hooks.json：
    \(hooks)
    """
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.setString(guide, forType: .string)
    showToast("Codex 接入命令已复制，到终端粘贴执行即可")
    codexCopiedWork?.cancel()
    codexCopiedFlash = true
    let work = DispatchWorkItem { [weak self] in self?.codexCopiedFlash = false }
    codexCopiedWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: work)
  }

  func copyMCPConfig() {
    guard let c = controller else { return }
    let agentPath = c.agentExecutablePath()
    let quoted = HookGenerator.shellQuote(agentPath)
    let mcpConfig = """
    {
      "mcpServers": {
        "aijiang": {
          "command": "\(jsonEscape(agentPath))",
          "args": ["mcp"]
        }
      }
    }
    """
    let guide = """
    AI 酱壁纸 · 通用 MCP / CLI 接入
    任何支持 MCP 的 Agent（Claude Code、Codex、Cursor 等）都可以把下面配置加入 MCP 服务器列表：
    \(mcpConfig)

    可用工具：aijiang_report_status(state, tool_name?, project?, summary?)、aijiang_notify_done(summary?)
    状态枚举：thinking / running_tool / waiting_approval / done / error / idle

    命令行（任意脚本）：
       \(quoted) emit --source my-tool --state thinking --project demo
    状态文件（最低门槛）：原子写 JSON 到 ~/.aijiang/agents/<source>-<session>.json
    完整协议与示例脚本见 docs/agent-connector.md。
    """
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.setString(guide, forType: .string)
    showToast("MCP / CLI 配置已复制，粘贴到 Agent 的 MCP 设置即可")
    mcpCopiedWork?.cancel()
    mcpCopiedFlash = true
    let work = DispatchWorkItem { [weak self] in self?.mcpCopiedFlash = false }
    mcpCopiedWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: work)
  }

  func openConnectorDir() {
    let url = URL(fileURLWithPath: connectorDataPath, isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    NSWorkspace.shared.open(url)
  }

  // MARK: - 隐私与关于

  func openAppDataDir() {
    guard let c = controller else { return }
    c.configStore.ensureDirPermissions()
    NSWorkspace.shared.open(c.configStore.dir)
  }

  func openProjectURL() {
    if let url = URL(string: "https://github.com/Fangwenky/aijiang_wallpaper") {
      NSWorkspace.shared.open(url)
    }
  }

  func showOnboardingAgain() {
    controller?.showOnboarding(force: true)
  }

  // MARK: - 高级

  func setRenderer(_ value: String) {
    guard let c = controller else { return }
    let allowed: Set<String> = ["auto", "css", "pixi", "canvas"]
    guard allowed.contains(value) else { return }
    guard value != c.settingsRendererSetting() else { return }
    renderer = value
    c.updateUserConfig { $0.renderer = value }
    refresh()
    showToast("已保存：渲染方式（已重建壁纸）")
  }

  func setFPS(_ value: Int) {
    guard let c = controller else { return }
    let v = max(1, min(60, value))
    guard v != c.settingsFPS() else { return }
    fps = v
    c.updateUserConfig { $0.fps = v }
    refresh()
    showToast("已保存：待机流畅度 \(v) fps")
  }

  func setIdleSec(_ value: Int) {
    guard let c = controller else { return }
    let v = max(1, min(86400, value))
    guard v != c.idleSecSetting else { return }
    idleSec = v
    c.updateUserConfig { $0.idleSec = v }
  }

  func fpsOptions() -> [SegmentedOption<Int>] {
    var opts: [SegmentedOption<Int>] = [
      SegmentedOption(value: 15, title: "省电 15"),
      SegmentedOption(value: 30, title: "标准 30"),
      SegmentedOption(value: 60, title: "流畅 60"),
    ]
    if !opts.contains(where: { $0.value == fps }) {
      opts.append(SegmentedOption(value: fps, title: "当前 \(fps)"))
    }
    return opts
  }

  func rendererOptions() -> [SegmentedOption<String>] {
    [
      SegmentedOption(value: "auto", title: "自动推荐"),
      SegmentedOption(value: "css", title: "CSS 合成"),
      SegmentedOption(value: "pixi", title: "WebGL 实验"),
      SegmentedOption(value: "canvas", title: "Canvas2D 实验"),
    ]
  }
}
