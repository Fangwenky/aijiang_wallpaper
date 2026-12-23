import Cocoa
import SwiftUI
import ConnectorCore

/// 设置窗口：普通 level 0 窗口（不置顶、不常驻），内容为 SwiftUI 的深色玻璃界面（夜航玻璃）。
/// 所有配置读写经 SettingsViewModel → StageController → ConfigStore（schema v3 保持不变）。
final class SettingsWindowController: NSObject, NSWindowDelegate {
  weak var controller: StageController?
  let vm: SettingsViewModel
  private(set) var window: NSWindow!
  private var hosting: NSHostingController<SettingsRootView>!
  private var didPosition = false
  private var didApplyLaunchPage = false

  init(controller: StageController) {
    self.controller = controller
    self.vm = SettingsViewModel(controller: controller)
    super.init()
    buildWindow()
    vm.refresh()
  }

  deinit {
    vm.stopPreview()
    window?.delegate = nil
  }

  // MARK: - Window

  private func buildWindow() {
    let w = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 920, height: 620),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered,
      defer: false
    )
    w.title = "AI 酱 · 设置"
    w.level = .normal // 普通窗口，绝不置顶
    w.collectionBehavior = [.managed]
    w.isReleasedWhenClosed = false
    w.hidesOnDeactivate = false
    w.minSize = NSSize(width: 820, height: 560)
    w.titleVisibility = .hidden
    w.titlebarAppearsTransparent = true
    w.isMovableByWindowBackground = true
    w.appearance = NSAppearance(named: .darkAqua)
    w.isOpaque = false
    w.backgroundColor = .clear
    w.delegate = self
    window = w

    hosting = NSHostingController(rootView: SettingsRootView(vm: vm))
    hosting.sizingOptions = []
    hosting.view.wantsLayer = true
    w.contentViewController = hosting
    // NSHostingController 会把窗口收拢到 SwiftUI 理想尺寸，这里恢复设计稿窗口尺寸并重新约束最小尺寸。
    w.minSize = NSSize(width: 820, height: 560)
    w.setFrame(NSRect(x: 0, y: 0, width: 920, height: 620), display: false)
    vm.hostWindow = w
  }

  func show() {
    vm.refresh()
    if !didApplyLaunchPage {
      if let raw = controller?.options.settingsPage, let p = SettingsPage(rawValue: raw) {
        vm.page = p
      }
      if controller?.options.settingsExpandPrivacy == true {
        vm.showFullPrivacy = true
      }
      didApplyLaunchPage = true
    }
    if !didPosition, let screen = controller?.preferredWindowScreen() {
      let vf = screen.visibleFrame
      var wf = window.frame
      let maxW = max(820, vf.width - 32)
      let maxH = max(560, vf.height - 32)
      if wf.width > maxW { wf.size.width = maxW }
      if wf.height > maxH { wf.size.height = maxH }
      if let h = controller?.options.settingsWindowHeight {
        wf.size.height = max(560, min(maxH, CGFloat(h)))
      }
      let x = vf.midX - wf.width / 2
      let y = vf.midY - wf.height / 2
      window.setFrame(NSRect(x: round(x), y: round(y), width: wf.width, height: wf.height), display: false)
      didPosition = true
    }
    window.minSize = NSSize(width: 820, height: 560)
    vm.windowVisible = true
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    vm.syncPreviewIfNeeded(force: true)
  }

  func closeWindow() {
    vm.windowVisible = false
    vm.stopPreview()
    window?.orderOut(nil)
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    vm.windowVisible = false
    vm.stopPreview()
    sender.orderOut(nil)
    return false
  }

  // MARK: - Refresh（由 StageController 调用）

  func refresh() {
    vm.refresh()
  }

  func refreshAffection() {
    vm.refreshAffection()
  }

  func refreshLive() {
    vm.refreshLive()
  }

  func refreshScheduleLive() {
    vm.refreshScheduleLive()
  }

  // MARK: - 应用内自检（--settings-selftest；不使用任何 OS 鼠标/键盘注入）

  private func snapshotPasteboard(_ pb: NSPasteboard) -> [[(NSPasteboard.PasteboardType, Data)]] {
    (pb.pasteboardItems ?? []).map { item in
      item.types.compactMap { t in item.data(forType: t).map { (t, $0) } }
    }
  }

  private func restorePasteboard(_ pb: NSPasteboard, _ saved: [[(NSPasteboard.PasteboardType, Data)]]) {
    pb.clearContents()
    guard !saved.isEmpty else { return }
    let items: [NSPasteboardItem] = saved.map { pairs in
      let it = NSPasteboardItem()
      for (t, d) in pairs { it.setData(d, forType: t) }
      return it
    }
    pb.writeObjects(items)
  }

  func runSelfTest() {
    guard let c = controller else { return }
    let vm = self.vm
    func log(_ event: String, _ fields: [String: Any]) { c.logEvent(event, fields) }
    let pid = ProcessInfo.processInfo.processIdentifier

    vm.page = .appearance
    vm.refresh()
    vm.syncPreviewIfNeeded(force: true)
    let startCfg = c.userConfig
    let startTheme = c.settingsThemeID()
    let startPack = c.activePack?.id ?? ""
    let startPage = SettingsPage.appearance

    // 1) 窗口属性与页面结构
    let pages = SettingsPage.allCases.map { $0.title }
    let levelOK = window.level == .normal && window.level.rawValue == 0
    let behaviorOK = window.collectionBehavior.contains(.managed) && !window.hidesOnDeactivate
    let sizeOK = window.frame.width >= 900 && window.frame.width <= 980 && window.frame.height >= 600 && window.frame.height <= 680
    let minOK = window.minSize == NSSize(width: 820, height: 560)
    let titleOK = window.title == "AI 酱 · 设置"
    let darkOK = window.appearance?.name == .darkAqua
    let screenOK = window.screen != nil && window.screen == c.preferredWindowScreen()
    let pagesOK = pages == ["外观", "陪伴", "日程", "Agent 联动", "隐私与数据", "关于"]
    let visibleOK = window.isVisible
    let st = c.connectorHost?.status()
    let connectorOK = vm.connectorHasHost && vm.socketPath == (st?.socketPath ?? "") && vm.agentsDir.hasPrefix(st?.agentsDir ?? "??")
    log("settings-selftest-window", [
      "ok": levelOK && behaviorOK && sizeOK && minOK && titleOK && darkOK && visibleOK && pagesOK && connectorOK && screenOK,
      "level": Int(window.level.rawValue),
      "levelOK": levelOK,
      "behaviorOK": behaviorOK,
      "sizeOK": sizeOK,
      "minOK": minOK,
      "titleOK": titleOK,
      "darkOK": darkOK,
      "visible": visibleOK,
      "screenOK": screenOK,
      "width": Int(window.frame.width),
      "height": Int(window.frame.height),
      "minWidth": Int(window.minSize.width),
      "minHeight": Int(window.minSize.height),
      "pages": pages,
      "pagesOK": pagesOK,
      "connectorOK": connectorOK,
      "connectorStatus": vm.connectorListening ? "listening" : "degraded",
      "socketShown": vm.socketPath,
      "agentsShown": vm.agentsDir,
    ])

    // 2) 侧栏 6 页可切换 + 页面切换时停止/恢复预览动画
    var pageSwitchOK = true
    for p in SettingsPage.allCases {
      vm.page = p
      if vm.page != p { pageSwitchOK = false }
    }
    vm.page = .companion
    vm.syncPreviewIfNeeded()
    let stoppedOnOtherPage = !(vm.previewView?.isAnimating ?? true)
    vm.page = .appearance
    vm.syncPreviewIfNeeded(force: true)
    let resumedOnAppearance = (vm.previewView?.isAnimating ?? false)

    // 3) 主题切换（卡片动作 → 配置/舞台/预览/Toast）
    let preview = vm.previewView
    let previewOK = preview != nil && preview!.themeID == startTheme && preview!.characterPackID == startPack && preview!.characterLayerCount > 0 && preview!.isAnimating
    let other = WallpaperTheme.all.first(where: { $0.id != startTheme }) ?? WallpaperTheme.all[0]
    vm.selectTheme(other.id)
    let switchedTheme = c.settingsThemeID()
    let switchedConfig = c.userConfig.wallpaperTheme
    let switchedStage = !c.stages.isEmpty && c.stages.values.allSatisfy { $0.backgroundThemeID == other.id && $0.window.isOpaque }
    let switchedPreview = (vm.previewView?.themeID ?? "") == other.id
    let themePersisted = c.configStore.load().wallpaperTheme == other.id
    let themeToastOK = (vm.toast?.text ?? "").contains("已切换壁纸主题") && (vm.toast?.text ?? "").contains(other.name)
    vm.selectTheme(startTheme)
    let restoredTheme = c.settingsThemeID()
    let restoredPreview = (vm.previewView?.themeID ?? "") == startTheme
    let themeOK = switchedTheme == other.id && switchedConfig == other.id && themePersisted && switchedStage && switchedPreview && themeToastOK && restoredTheme == startTheme && restoredPreview
    log("settings-selftest-wallpaper", [
      "ok": previewOK && themeOK && c.settingsWallpaperMode() == "self-drawn" && preview?.characterLayerCount ?? 0 > 0,
      "mode": c.settingsWallpaperMode(),
      "previewOK": previewOK,
      "themeCount": WallpaperTheme.all.count,
      "startTheme": startTheme,
      "switchedTheme": switchedTheme,
      "switchedStage": switchedStage,
      "switchedPreview": switchedPreview,
      "restoredTheme": restoredTheme,
      "themeOK": themeOK,
      "themeToastOK": themeToastOK,
      "previewThemeId": vm.previewView?.themeID ?? "",
      "previewPackId": vm.previewView?.characterPackID ?? "",
      "previewLayers": vm.previewView?.characterLayerCount ?? 0,
      "previewAnimating": vm.previewView?.isAnimating ?? false,
    ])

    // 4) 角色卡片选择 + 持久化 + 菜单恢复
    let charCount = vm.packs.count
    let activeShort = vm.activePackShortName
    let charTarget = vm.packs.first(where: { $0.id != startPack && $0.source == "builtin" }) ?? vm.packs.first(where: { $0.id != startPack })
    if let target = charTarget {
      vm.selectCharacter(target.id)
      let switchedActive = c.activePack?.id == target.id
      let switchedCfg = c.userConfig.characterPack == target.id
      let persisted = c.configStore.load().characterPack == target.id
      let stagePackOK = !c.stages.isEmpty && c.stages.values.allSatisfy { $0.packID == target.id }
      let toastOK = (vm.toast?.text ?? "").contains("已换成")
      var restoredByMenu = false
      if let item = c.characterMenu?.items.first(where: { ($0.representedObject as? String) == startPack }), let action = item.action {
        _ = NSApp.sendAction(action, to: item.target, from: item)
        restoredByMenu = c.activePack?.id == startPack && c.userConfig.characterPack == startPack && c.configStore.load().characterPack == startPack
      }
      if !restoredByMenu { vm.selectCharacter(startPack) }
      vm.refresh()
      let restored = c.activePack?.id == startPack
      log("settings-selftest-character", [
        "ok": charCount >= 1 && !activeShort.isEmpty && switchedActive && switchedCfg && persisted && stagePackOK && toastOK && restoredByMenu && restored,
        "count": charCount,
        "selected": activeShort,
        "target": target.id,
        "switchedActive": switchedActive,
        "switchedConfig": switchedCfg,
        "persisted": persisted,
        "stagePackOK": stagePackOK,
        "toastOK": toastOK,
        "restoredByMenu": restoredByMenu,
        "restored": restored,
      ])
    } else {
      log("settings-selftest-character", ["ok": charCount >= 1, "count": charCount, "selected": activeShort])
    }

    // 5) 本地角色包：卡片可选并持久化，菜单「角色」子菜单可切回
    let localPacks = vm.packs.filter { $0.source == "local" }
    let originalId = c.activePack?.id ?? ""
    if let local = localPacks.first(where: { $0.id != originalId }) {
      let cardHasLocal = vm.packs.contains(where: { $0.id == local.id && $0.source == "local" })
      vm.selectCharacter(local.id)
      let switchedActive = c.activePack?.id == local.id
      let switchedConfig = c.userConfig.characterPack == local.id
      let persisted = c.configStore.load().characterPack == local.id
      let stagePackOK = !c.stages.isEmpty && c.stages.values.allSatisfy { $0.packID == local.id }
      let menuHasLocal = c.characterMenu?.items.contains(where: { ($0.representedObject as? String) == local.id && $0.action != nil }) ?? false
      let toastOK = (vm.toast?.text ?? "").contains("已换成")
      var restoredByMenu = false
      if let item = c.characterMenu?.items.first(where: { ($0.representedObject as? String) == originalId }), let action = item.action {
        _ = NSApp.sendAction(action, to: item.target, from: item)
        restoredByMenu = c.activePack?.id == originalId && c.userConfig.characterPack == originalId && c.configStore.load().characterPack == originalId
      }
      if !restoredByMenu { vm.selectCharacter(originalId) }
      vm.refresh()
      let restored = c.activePack?.id == originalId && c.userConfig.characterPack == originalId && c.configStore.load().characterPack == originalId
      log("settings-selftest-local-character", [
        "ok": cardHasLocal && switchedActive && switchedConfig && persisted && stagePackOK && menuHasLocal && toastOK && restoredByMenu && restored,
        "selected": local.id,
        "original": originalId,
        "localCount": localPacks.count,
        "cardHasLocal": cardHasLocal,
        "switchedActive": switchedActive,
        "switchedConfig": switchedConfig,
        "persisted": persisted,
        "stagePackOK": stagePackOK,
        "menuHasLocal": menuHasLocal,
        "restoredByMenu": restoredByMenu,
        "restored": restored,
      ])
    } else {
      log("settings-selftest-local-character", ["ok": true, "skipped": "no-local-packs", "localCount": 0])
    }

    // 6) 高级折叠：渲染方式 / 待机流畅度（不占首屏）
    vm.showAdvanced = true
    let advancedExpandedOK = vm.showAdvanced
    let startRendererRaw = startCfg.renderer
    let startFPSRaw = startCfg.fps
    vm.setRenderer("canvas")
    let rCanvas = c.settingsRendererSetting() == "canvas" && vm.renderer == "canvas"
    vm.setRenderer("css")
    let rCss = c.settingsRendererSetting() == "css" && vm.renderer == "css"
    vm.setFPS(15)
    let f15 = c.settingsFPS() == 15 && vm.fps == 15
    vm.setFPS(30)
    let f30 = c.settingsFPS() == 30 && vm.fps == 30
    c.updateUserConfig { $0.renderer = startRendererRaw; $0.fps = startFPSRaw }
    vm.refresh()
    vm.showAdvanced = false
    log("settings-selftest-renderer", ["ok": rCanvas && rCss && advancedExpandedOK, "set": "canvas", "restored": "css"])
    log("settings-selftest-fps", ["ok": f15 && f30, "set15": f15, "restored30": f30])

    // 7) 气泡：开关 / 分段预设 / 显示时长 / 自定义校验
    vm.setBubbleEnabled(false)
    let offOK = c.userConfig.bubble?.enabled == false && vm.bubbleEnabled == false
    vm.setBubbleEnabled(true)
    let onOK = c.userConfig.bubble?.enabled == true && vm.bubbleEnabled == true
    vm.setBubblePreset(.high)
    let highOK = c.userConfig.bubble?.minIntervalSec == 15 && c.userConfig.bubble?.maxIntervalSec == 40 && vm.bubblePreset == .high
    let presetToastOK = (vm.toast?.text ?? "").contains("偶尔说说话 · 多")
    vm.setBubblePreset(.balanced)
    let balOK = c.userConfig.bubble?.minIntervalSec == 28 && c.userConfig.bubble?.maxIntervalSec == 70 && vm.bubblePreset == .balanced
    let invalidOK = vm.setCustomBubble(min: 50, max: 20, cooldown: 5) == false && vm.bubbleInlineError == "最小间隔不能大于最大间隔" && c.userConfig.bubble?.minIntervalSec == 28
    vm.previewBubbleDuration(5.0)
    vm.commitBubbleDuration()
    let durOK = c.userConfig.bubble?.durationMs == 5000 && (vm.toast?.text ?? "").contains("显示时长 5.0 秒")
    c.updateUserConfig { $0.bubble = startCfg.bubble }
    vm.refresh()
    let bubbleRestored = (c.userConfig.bubble?.minIntervalSec ?? 28) == (startCfg.bubble?.minIntervalSec ?? 28) && (c.userConfig.bubble?.maxIntervalSec ?? 70) == (startCfg.bubble?.maxIntervalSec ?? 70)
    log("settings-selftest-bubble", [
      "ok": offOK && onOK && highOK && presetToastOK && balOK && invalidOK && durOK && bubbleRestored,
      "offOK": offOK, "onOK": onOK, "highOK": highOK, "presetToastOK": presetToastOK,
      "balancedOK": balOK, "invalidOK": invalidOK, "durationOK": durOK, "restoredOK": bubbleRestored,
    ])

    // 7b) 日程页：活动开关/权重、番茄钟、提醒增删改、系统通知默认关闭（不触发系统授权弹窗）
    vm.page = .schedule
    let startSchedule = startCfg.schedule
    vm.setActivitiesEnabled(false)
    let scheduleActOff = vm.activitiesEnabled == false && c.userConfig.schedule?.activities?.enabled == false
    vm.setActivitiesEnabled(true)
    let scheduleActOn = vm.activitiesEnabled == true && ((c.userConfig.schedule?.activities?.enabled ?? true) == true)
    let originalReadingWeight = vm.activityWeight("reading")
    vm.setActivityWeight("reading", 7)
    let scheduleWeightOK = vm.activityWeight("reading") == 7 && c.userConfig.schedule?.activities?.weights?["reading"] == 7
    vm.setActivityWeight("reading", originalReadingWeight)
    vm.setRestAtNight(false)
    let scheduleNightOK = vm.restAtNight == false && c.userConfig.schedule?.activities?.restAtNight == false
    vm.setRestAtNight(true)
    vm.setPomodoroFocusMin(25)
    vm.setPomodoroRestMin(5)
    vm.setPomodoroEnabled(true)
    let schedulePomoStart = c.pomodoroState.phase == .focus && c.pomodoroState.remainingSec > 1490 && c.pomodoroState.remainingSec <= 1500 && vm.pomodoroEnabled && vm.pomodoroPhaseKind == "focus"
    let scheduleHudText = vm.pomodoroRemainingText
    let scheduleHudOK = scheduleHudText.hasPrefix("25:") || scheduleHudText.hasPrefix("24:")
    vm.setPomodoroEnabled(false)
    let schedulePomoStop = c.pomodoroState.phase == .off && vm.pomodoroEnabled == false
    let scheduleAdd = vm.addReminder(time: "09:30", text: "自检提醒 · 喝水", repeatRule: "daily", date: nil)
    let schedulePersisted = c.configStore.load().schedule?.reminders?.contains(where: { $0.text == "自检提醒 · 喝水" }) == true
    let scheduleBad = vm.addReminder(time: "25:99", text: "   ", repeatRule: "once", date: nil) == false && (vm.reminderInlineError?.isEmpty == false)
    let scheduleRid = c.userConfig.schedule?.reminders?.first(where: { $0.text == "自检提醒 · 喝水" })?.id ?? ""
    vm.setReminderEnabled(scheduleRid, false)
    let scheduleToggle = c.userConfig.schedule?.reminders?.first(where: { $0.id == scheduleRid })?.enabled == false
    vm.setReminderEnabled(scheduleRid, true)
    vm.removeReminder(scheduleRid)
    let scheduleRemoved = !(c.userConfig.schedule?.reminders?.contains(where: { $0.id == scheduleRid }) ?? false)
    let scheduleNotifyDefault = vm.systemNotifications == (startSchedule?.systemNotifications ?? false) && !vm.notificationStatusText.isEmpty
    c.updateUserConfig(rebuild: false) { $0.schedule = startSchedule }
    vm.refresh()
    let scheduleRestored = (c.userConfig.schedule?.reminders?.count ?? 0) == (startSchedule?.reminders?.count ?? 0)
      && (c.userConfig.schedule?.pomodoroEnabled ?? false) == (startSchedule?.pomodoroEnabled ?? false)
    let scheduleOK = scheduleActOff && scheduleActOn && scheduleWeightOK && scheduleNightOK
      && schedulePomoStart && scheduleHudOK && schedulePomoStop
      && scheduleAdd && schedulePersisted && scheduleBad && scheduleToggle && scheduleRemoved && scheduleNotifyDefault && scheduleRestored
    log("settings-selftest-schedule", [
      "ok": scheduleOK,
      "actOff": scheduleActOff,
      "actOn": scheduleActOn,
      "weightOK": scheduleWeightOK,
      "nightOK": scheduleNightOK,
      "pomoStart": schedulePomoStart,
      "pomoStop": schedulePomoStop,
      "hudText": scheduleHudText,
      "addOK": scheduleAdd,
      "persisted": schedulePersisted,
      "badOK": scheduleBad,
      "toggleOK": scheduleToggle,
      "removed": scheduleRemoved,
      "notifyDefault": scheduleNotifyDefault,
      "restored": scheduleRestored,
    ])

    // 7c) AI 对话（实验）：默认关闭 / 校验 / 配置保存（schema v5）/ Keychain 隔离读写 / mock 测试连接 / 配置与日志无 Key
    vm.page = .companion
    let startLLM = startCfg.llm
    let origKeychain = c.llmKeychain
    let testService = "org.aijiang.wallpaper.llm.selftest-\(pid)"
    c.llmKeychain = LLMKeychain(service: testService)
    _ = c.llmKeychain.delete()
    vm.refresh()
    let llmDefaultOff = vm.llmEnabled == false && (c.userConfig.llm?.enabled ?? false) == false && (c.currentStateDict()["llmEnabled"] as? Bool) == false
    vm.llmBaseURL = "http://example.com/v1"
    vm.llmModel = "gpt-selftest"
    let llmBadURL = vm.saveLLMSettings() == false && (vm.llmInlineError ?? "").contains("https://")
    vm.llmBaseURL = "https://api.openai.com/v1"
    vm.llmModel = "gpt-4o-mini"
    vm.llmPersona = "自检人设：温柔、机灵的小酱"
    vm.llmTemperature = 0.7
    vm.llmMaxPerHour = 12
    vm.setLLMEnabled(true)
    let llmSaved = vm.llmEnabled && c.userConfig.llm?.enabled == true
      && c.userConfig.llm?.baseURL == "https://api.openai.com/v1"
      && c.userConfig.llm?.model == "gpt-4o-mini"
      && c.userConfig.llm?.temperature == 0.7
      && c.userConfig.llm?.maxCallsPerHour == 12
      && c.configStore.load().llm?.enabled == true
      && (c.currentStateDict()["llmEnabled"] as? Bool) == true
    let selftestKey = "sk-selftest-not-real-\(pid)"
    vm.llmKeyInput = selftestKey
    let llmKeySaved = vm.saveLLMKey() && vm.llmHasKey && c.llmKeychain.read() == selftestKey && vm.llmKeyInput.isEmpty
    let rawConfigLLM = (try? String(contentsOf: c.configStore.fileURL, encoding: .utf8)) ?? ""
    let rawUIStateLLM = (try? String(contentsOf: UIStateStore(configStore: c.configStore).fileURL, encoding: .utf8)) ?? ""
    let llmKeyNotInConfig = !rawConfigLLM.contains(selftestKey) && !rawConfigLLM.contains("sk-selftest") && !rawUIStateLLM.contains(selftestKey)
    let llmConfigV5 = rawConfigLLM.contains("\"configVersion\" : 5") || rawConfigLLM.contains("\"configVersion\":5")
    let llmConfigNoKeyField = !rawConfigLLM.lowercased().contains("\"apikey\"") && !rawConfigLLM.contains("Authorization")
    let okJSON = "{\"choices\":[{\"message\":{\"content\":\"连接成功\"}}]}"
    let okMock = LLMMockTransport(status: 200, json: okJSON)
    c.llmTestTransportOverride = okMock
    vm.testLLMConnection()
    let llmTestOK: Bool = {
      if case .success(let reply, _) = vm.llmTestState { return reply.contains("连接成功") }
      return false
    }()
    let mockReqAuth = (okMock.requests.first?.value(forHTTPHeaderField: "Authorization") ?? "") == "Bearer \(selftestKey)"
    let mockReqBody = String(data: okMock.requestBodies.first ?? Data(), encoding: .utf8) ?? ""
    let mockReqOK = mockReqAuth && mockReqBody.contains("gpt-4o-mini")
      && okMock.requests.first?.url?.absoluteString == "https://api.openai.com/v1/chat/completions"
    c.llmTestTransportOverride = LLMMockTransport(status: 401, json: "{\"error\":{\"code\":\"invalid_api_key\"}}")
    vm.testLLMConnection()
    let llmTestFail: Bool = {
      if case .failure(let msg) = vm.llmTestState { return msg.contains("API Key 无效") }
      return false
    }()
    c.llmTestTransportOverride = nil
    vm.clearLLMKey()
    let llmKeyCleared = !vm.llmHasKey && c.llmKeychain.read() == nil && (vm.toast?.text ?? "").contains("已清除")
    _ = c.llmKeychain.delete()
    c.llmKeychain = origKeychain
    c.updateUserConfig(rebuild: false) { $0.llm = startLLM }
    vm.refresh()
    let llmRestored = (c.userConfig.llm?.enabled ?? false) == (startLLM?.enabled ?? false)
      && (c.userConfig.llm?.model ?? "") == (startLLM?.model ?? "")
    let llmSelftestOK = llmDefaultOff && llmBadURL && llmSaved && llmKeySaved && llmKeyNotInConfig && llmConfigV5
      && llmConfigNoKeyField && llmTestOK && mockReqOK && llmTestFail && llmKeyCleared && llmRestored
    log("settings-selftest-llm", [
      "ok": llmSelftestOK,
      "defaultOff": llmDefaultOff,
      "badURLRejected": llmBadURL,
      "saved": llmSaved,
      "configV5": llmConfigV5,
      "keySaved": llmKeySaved,
      "keyNotInConfig": llmKeyNotInConfig,
      "configNoKeyField": llmConfigNoKeyField,
      "mockTestOK": llmTestOK,
      "mockReqOK": mockReqOK,
      "mockAuth": mockReqAuth,
      "mockTestInvalidKey": llmTestFail,
      "keyCleared": llmKeyCleared,
      "restored": llmRestored,
    ])

    // 8) summary 开关（默认关闭 → 开 → 关 → 恢复原值）
    let startSummary = startCfg.agentConnector?.captureSummary ?? false
    vm.setSummary(true)
    let summaryOn = c.userConfig.agentConnector?.captureSummary == true && (c.connectorHost?.status().captureSummary ?? false) && vm.captureSummary
    vm.setSummary(false)
    let summaryOff = c.userConfig.agentConnector?.captureSummary != true && !(c.connectorHost?.status().captureSummary ?? true) && !vm.captureSummary
    if startSummary { vm.setSummary(true) } else { vm.setSummary(false) }
    let summaryRestored = (c.userConfig.agentConnector?.captureSummary ?? false) == startSummary
    log("settings-selftest-summary", ["ok": summaryOn && summaryOff && summaryRestored, "onOK": summaryOn, "offOK": summaryOff, "restored": summaryRestored])

    // 9) 台词包覆盖：有效文件 → 显示文件名 → 无效文件内联错误 → 清除覆盖 → 恢复原值
    let startDialogue = startCfg.dialoguePath
    let tmp = NSTemporaryDirectory() + "aijiang-dialogue-selftest-\(pid).json"
    let fixture = "{\"format\":\"aijiang-dialogue\",\"version\":1,\"options\":{\"enabled\":true},\"lines\":{}}"
    try? fixture.write(toFile: tmp, atomically: true, encoding: .utf8)
    let validOK = vm.setDialoguePath(tmp) && c.userConfig.dialoguePath == tmp && vm.dialogueDisplayName.contains("aijiang-dialogue-selftest")
    let badTmp = NSTemporaryDirectory() + "aijiang-dialogue-selftest-bad-\(pid).json"
    try? "{}".write(toFile: badTmp, atomically: true, encoding: .utf8)
    let badOK = vm.setDialoguePath(badTmp) == false && (vm.dialogueError ?? "").contains("缺少 lines 字段") && c.userConfig.dialoguePath == tmp
    vm.clearDialogue()
    let cleared = c.userConfig.dialoguePath == nil && vm.dialogueDisplayName == "使用角色自带台词"
    try? FileManager.default.removeItem(atPath: tmp)
    try? FileManager.default.removeItem(atPath: badTmp)
    if let d = startDialogue {
      c.updateUserConfig { $0.dialoguePath = d }
    }
    vm.refresh()
    let dialogueRestored = c.userConfig.dialoguePath == startDialogue
    log("settings-selftest-dialogue", [
      "ok": validOK && badOK && cleared && dialogueRestored,
      "saved": validOK, "labelShows": validOK, "invalidInline": badOK, "cleared": cleared, "restored": dialogueRestored,
    ])

    // 10) 一键复制接入指引（临时使用剪贴板后恢复原内容）
    let pb = NSPasteboard.general
    let savedPB = snapshotPasteboard(pb)
    vm.copyClaudeCommand()
    let guide = pb.string(forType: .string) ?? ""
    restorePasteboard(pb, savedPB)
    let copyOK = guide.contains("Claude Code 接入（3 步）") && guide.contains("PreToolUse") && guide.contains("aijiang-agent") && guide.contains("settings.json")
    let copyFeedback = vm.toast?.text ?? ""
    let copyToastOK = copyFeedback.contains("命令已复制") && vm.copiedFlash
    log("settings-selftest-copy", [
      "ok": copyOK && copyToastOK, "length": guide.count, "feedback": copyFeedback,
      "hasGuide": guide.contains("Claude Code 接入（3 步）"), "hasHook": guide.contains("PreToolUse"), "toastOK": copyToastOK,
    ])

    // 10b) 一键复制 Codex 接入指引（notify + 可选 hooks.json）
    vm.copyCodexCommand()
    let codexGuide = pb.string(forType: .string) ?? ""
    restorePasteboard(pb, savedPB)
    let codexCopyOK = codexGuide.contains("Codex 接入（3 步）") && codexGuide.contains("notify = [")
      && codexGuide.contains("config.toml") && codexGuide.contains("hooks codex")
      && codexGuide.contains("agent-turn-complete") && codexGuide.contains("~/.codex/hooks.json")
    let codexFeedback = vm.toast?.text ?? ""
    let codexToastOK = codexFeedback.contains("Codex") && vm.codexCopiedFlash
    log("settings-selftest-copy-codex", [
      "ok": codexCopyOK && codexToastOK, "length": codexGuide.count, "feedback": codexFeedback,
      "hasGuide": codexGuide.contains("Codex 接入（3 步）"), "hasNotify": codexGuide.contains("notify = ["),
      "hasHooks": codexGuide.contains("~/.codex/hooks.json"), "toastOK": codexToastOK,
    ])

    // 10c) 一键复制通用 MCP / CLI 配置
    vm.copyMCPConfig()
    let mcpGuide = pb.string(forType: .string) ?? ""
    restorePasteboard(pb, savedPB)
    let mcpCopyOK = mcpGuide.contains("\"mcpServers\"") && mcpGuide.contains("\"args\": [\"mcp\"]")
      && mcpGuide.contains("aijiang_report_status") && mcpGuide.contains("aijiang_notify_done")
      && mcpGuide.contains("emit --source my-tool")
    let mcpFeedback = vm.toast?.text ?? ""
    let mcpToastOK = mcpFeedback.contains("MCP") && vm.mcpCopiedFlash
    log("settings-selftest-copy-mcp", [
      "ok": mcpCopyOK && mcpToastOK, "length": mcpGuide.count, "feedback": mcpFeedback,
      "hasServers": mcpGuide.contains("mcpServers"), "hasTools": mcpGuide.contains("aijiang_report_status"), "toastOK": mcpToastOK,
    ])

    // 11) 重置好感度：菜单项 action 分发 + 设置按钮，确认弹窗内容经 override 检查（不弹真实模态框）
    var seenAlerts: [[String: Any]] = []
    c.resetConfirmOverride = { alert in
      let buttons = alert.buttons.map { $0.title }
      seenAlerts.append(["message": alert.messageText, "info": alert.informativeText, "buttons": buttons])
      return true
    }
    _ = c.affectionStore?.addAgentDone()
    let menuBefore = c.affectionStore?.state.totalXP ?? 0
    if let item = c.resetAffectionItem, let action = item.action {
      _ = NSApp.sendAction(action, to: item.target, from: item)
    }
    let menuAfter = c.affectionStore?.state.totalXP ?? -1
    let menuAlert = seenAlerts.last ?? [:]
    _ = c.affectionStore?.addAgentDone()
    let setBefore = c.affectionStore?.state.totalXP ?? 0
    vm.resetAffection()
    let setAfter = c.affectionStore?.state.totalXP ?? -1
    let setAlert = seenAlerts.last ?? [:]
    c.resetConfirmOverride = nil
    let menuButtons = (menuAlert["buttons"] as? [String]) ?? []
    let alertOK = (menuAlert["message"] as? String) == "重置好感度？" && menuButtons.joined(separator: ",") == "重置,取消" && (setAlert["message"] as? String) == "重置好感度？"
    log("settings-selftest-reset", [
      "ok": alertOK && menuBefore > 0 && menuAfter == 0 && setBefore > 0 && setAfter == 0,
      "alertOK": alertOK, "menuBefore": menuBefore, "menuAfter": menuAfter,
      "setBefore": setBefore, "setAfter": setAfter,
      "menuMessage": (menuAlert["message"] as? String) ?? "",
      "menuButtons": menuButtons.joined(separator: " / "),
    ])

    // 12) 空状态 / 被拒绝角色包（临时角色目录，验证完恢复真实目录并重新扫描）
    let origCharsDir = c.charactersDir
    let tmpChars = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("aijiang-selftest-chars-\(pid)", isDirectory: true)
    try? FileManager.default.removeItem(at: tmpChars)
    try? FileManager.default.createDirectory(at: tmpChars, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    c.charactersDir = tmpChars
    c.rescanCharacterPacks()
    vm.refresh()
    let emptyOK = vm.showEmptyLocalState && vm.localPackCount == 0 && vm.builtinPackCount >= 1
    let charsDirPrepared = vm.prepareCharactersDirectory()?.path == tmpChars.path
    let badDir = tmpChars.appendingPathComponent("badpack", isDirectory: true)
    try? FileManager.default.createDirectory(at: badDir, withIntermediateDirectories: true)
    try? "{not-json".write(to: badDir.appendingPathComponent("character.json"), atomically: true, encoding: .utf8)
    c.rescanCharacterPacks()
    vm.refresh()
    let rejectedDirOK = vm.rejectedPacks.contains(where: { $0.dir == "badpack" })
    let rejectedReason = vm.rejectedPacks.first?.reason ?? ""
    let rejectedOK = rejectedDirOK && !rejectedReason.isEmpty
    c.charactersDir = origCharsDir
    c.rescanCharacterPacks()
    vm.refresh()
    let restoredCharsOK = c.activePack?.id == startPack
    try? FileManager.default.removeItem(at: tmpChars)

    // 13) 无障碍状态 + 设置窗口自检汇总
    let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency

    // 14) Toast 自动消失（固定底部 2.4s）
    vm.showToast("自检完成")
    let toastShownOK = vm.toast?.text == "自检完成"
    let toastID = vm.toast?.id
    let redesignOK = pageSwitchOK && stoppedOnOtherPage && resumedOnAppearance && advancedExpandedOK && emptyOK && rejectedOK && restoredCharsOK && toastShownOK
    log("settings-selftest-pages", [
      "ok": pageSwitchOK && stoppedOnOtherPage && resumedOnAppearance,
      "pages": pages,
      "switchOK": pageSwitchOK,
      "stoppedOnOtherPage": stoppedOnOtherPage,
      "resumedOnAppearance": resumedOnAppearance,
    ])
    log("settings-selftest-redesign", [
      "ok": redesignOK,
      "pageSwitchOK": pageSwitchOK,
      "previewStopOK": stoppedOnOtherPage,
      "previewResumeOK": resumedOnAppearance,
      "advancedExpandedOK": advancedExpandedOK,
      "emptyStateOK": emptyOK,
      "localCountAfterRestore": vm.localPackCount,
      "charsDirPrepared": charsDirPrepared,
      "rejectedOK": rejectedOK,
      "rejectedReason": rejectedReason,
      "restoredCharsOK": restoredCharsOK,
      "reduceMotion": reduceMotion,
      "reduceTransparency": reduceTransparency,
      "toastShownOK": toastShownOK,
      "version": StageInfo.version,
    ])

    vm.page = startPage
    vm.syncPreviewIfNeeded(force: true)

    DispatchQueue.main.asyncAfter(deadline: .now() + 2.7) { [weak self] in
      let cleared = self?.vm.toast == nil || self?.vm.toast?.id != toastID
      c.logEvent("settings-selftest-toast", ["ok": toastShownOK && cleared, "shownOK": toastShownOK, "cleared": cleared])
      c.logEvent("settings-selftest-done", ["ok": true])
    }
  }
}
