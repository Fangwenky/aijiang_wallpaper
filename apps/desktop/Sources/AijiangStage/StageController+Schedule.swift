import Cocoa
import Foundation

/// 迭代 8：日程（待机活动 / 番茄钟 / 定时提醒）宿主侧协调。
/// 纯逻辑在 Schedule.swift；这里只负责与现有 1s stateTick/idleTick、用户配置、舞台状态与菜单栏联动。
/// 不新建窗口/进程/计时器（复用现有 1s tick），不联网，不进入命中掩码。
extension StageController {

  // MARK: - 启动 / 清理

  func setupSchedule() {
    systemNotifier.configure()
    systemNotifier.onStatusChange = { [weak self] _ in
      self?.settingsController?.refreshScheduleLive()
    }
    let now = Date()
    pomodoroState = PomodoroState()
    pomodoroLastTickAt = nil
    activityCurrent = "idle"
    activityAmbient = "idle"
    activitySeq = 0
    forcedActivity = nil
    nextAmbientSwitchAt = now.addingTimeInterval(Double(ActivityEngine.nextSwitchDelay(
      minSec: ActivityEnv.from(userConfig.schedule).switchMinSec,
      maxSec: ActivityEnv.from(userConfig.schedule).switchMaxSec,
      rng: { Double.random(in: 0..<1) })))
    lastScheduleSignature = ""
    applyScheduleConfigChange(now: now)
    logEvent("schedule-ready", scheduleConfigSummaryForLog())
  }

  func cleanupSchedule() {
    systemNotifier.onStatusChange = nil
  }

  func scheduleConfigSummaryForLog() -> [String: Any] {
    let cfg = userConfig.schedule
    let env = ActivityEnv.from(cfg)
    let settings = PomodoroSettings.from(cfg)
    return [
      "activityEnabled": env.enabled,
      "activityWeights": env.weights,
      "restAtNight": env.restAtNight,
      "restWhenIdle": env.restWhenIdle,
      "switchMinSec": env.switchMinSec,
      "switchMaxSec": env.switchMaxSec,
      "activityCurrent": activityCurrent,
      "pomodoroEnabled": cfg?.pomodoroEnabled ?? false,
      "pomodoroPhase": pomodoroState.phase.wire,
      "pomodoroRemainingSec": pomodoroState.remainingSec,
      "pomodoroFocusMin": settings.focusSec / 60,
      "pomodoroBreakMin": settings.restSec / 60,
      "pomodoroAutoCycle": settings.autoCycle,
      "reminderCount": cfg?.reminderList.count ?? 0,
      "reminderEnabledCount": cfg?.reminderList.filter { ReminderEngine.isEnabled($0) }.count ?? 0,
      "systemNotifications": cfg?.notificationsEnabled ?? false,
      "notifierStatus": systemNotifier.status.rawValue,
    ]
  }

  // MARK: - 配置变更

  /// 配置里的番茄钟开关与运行时状态对齐（开启即开始专注；关闭即停止）。
  func applyScheduleConfigChange(now: Date = Date()) {
    let cfg = userConfig.schedule
    let settings = PomodoroSettings.from(cfg)
    let wantEnabled = cfg?.pomodoroEnabled ?? false
    if wantEnabled && pomodoroState.phase == .off {
      pomodoroState = PomodoroEngine.start(settings: settings, previousSeq: pomodoroState.seq)
      pomodoroLastTickAt = now
      logEvent("pomodoro-phase", [
        "phase": pomodoroState.phase.wire,
        "round": pomodoroState.round,
        "remainingSec": pomodoroState.remainingSec,
        "focusMin": settings.focusSec / 60,
        "breakMin": settings.restSec / 60,
        "source": "config",
      ])
      speakSchedule(ActivityCatalog.line("focus"), variant: "pomodoro", force: true, durationMs: 3400)
    } else if !wantEnabled && pomodoroState.phase != .off {
      let prev = pomodoroState.phase.wire
      let (next, _) = PomodoroEngine.stop(pomodoroState)
      pomodoroState = next
      pomodoroLastTickAt = nil
      logEvent("pomodoro-phase", ["phase": "off", "previous": prev, "source": "config"])
    }
    tickSchedule(now: now, forcePush: true)
  }

  private func persistPomodoroEnabled(_ on: Bool) {
    if (userConfig.schedule?.pomodoro?.enabled ?? false) == on { return }
    var cfg = userConfig.schedule ?? ScheduleUserConfig()
    if cfg.pomodoro == nil { cfg.pomodoro = PomodoroUserConfig() }
    cfg.pomodoro?.enabled = on
    userConfig.schedule = cfg
    userConfig = configStore.save(userConfig)
    settingsController?.refresh()
  }

  // MARK: - 每秒 tick（由 stateTick 调用；无新增定时器）

  func tickSchedule(now: Date = Date(), forcePush: Bool = false) {
    let cfg = userConfig.schedule
    let env = ActivityEnv.from(cfg)
    let settings = PomodoroSettings.from(cfg)

    // 1) 番茄钟推进
    var pomodoroEvents: [PomodoroEvent] = []
    if pomodoroState.phase != .off {
      if let last = pomodoroLastTickAt {
        let elapsed = now.timeIntervalSince(last)
        if elapsed >= 1 {
          let step = max(1, min(60, Int(elapsed.rounded(.down))))
          let (next, events) = PomodoroEngine.advance(pomodoroState, settings: settings, seconds: step)
          pomodoroState = next
          pomodoroEvents = events
          pomodoroLastTickAt = last.addingTimeInterval(Double(step))
        }
      } else {
        pomodoroLastTickAt = now
      }
    } else {
      pomodoroLastTickAt = nil
    }
    for event in pomodoroEvents { handlePomodoroEvent(event, settings: settings) }

    // 2) 待机活动：按权重 + 时段抽取，固定节奏切换（不打扰）
    let hour = Calendar.current.component(.hour, from: now)
    if now >= nextAmbientSwitchAt {
      if let picked = ActivityEngine.pickWeighted(weights: env.weights, hour: hour, rng: { Double.random(in: 0..<1) }) {
        if picked != activityAmbient {
          activityAmbient = picked
          logEvent("schedule-ambient-picked", ["id": picked, "hour": hour])
        }
      }
      nextAmbientSwitchAt = now.addingTimeInterval(Double(ActivityEngine.nextSwitchDelay(
        minSec: env.switchMinSec, maxSec: env.switchMaxSec, rng: { Double.random(in: 0..<1) })))
    }

    // 3) 解析视觉状态：空闲休息 > 番茄钟 > 夜间打瞌睡 > 待机活动
    var resolved = ActivityEngine.resolvedId(
      env: env,
      hour: hour,
      idle: idle,
      pomodoroPhase: pomodoroState.phase,
      currentAmbient: activityAmbient
    )
    if let forced = forcedActivity { resolved = forced }
    if resolved != activityCurrent {
      let prev = activityCurrent
      activityCurrent = resolved
      activitySeq += 1
      logEvent("schedule-activity", [
        "id": resolved,
        "prev": prev,
        "seq": activitySeq,
        "hour": hour,
        "idle": idle,
        "pomodoro": pomodoroState.phase.wire,
        "activityEnabled": env.enabled,
        "source": forcedActivity != nil ? "simulate" : "auto",
      ])
      // 番茄钟进入/离开由番茄钟事件负责台词，避免重复；其余活动切换给一句温和的小气泡
      if resolved != "focus" && resolved != "break" {
        let line = ActivityCatalog.line(resolved)
        if !line.isEmpty {
          speakSchedule(line, variant: "activity", force: false, durationMs: 3200)
        }
      }
    }

    // 4) 定时提醒到点（1 分钟窗口，lastFiredKey 去重）
    let calendar = Calendar.current
    let due = ReminderEngine.dueReminders(cfg?.reminderList ?? [], now: now, calendar: calendar)
    for item in due {
      fireReminder(item, now: now, simulated: false, calendar: calendar)
    }

    // 5) 仅在日程字段变化时推送状态（空闲/无番茄钟时几乎零额外开销）
    let signature = "\(activityCurrent)|\(activitySeq)|\(pomodoroState.phase.wire)|\(pomodoroState.remainingSec)|\(pomodoroState.totalSec)|\(pomodoroState.round)"
    if forcePush || signature != lastScheduleSignature {
      lastScheduleSignature = signature
      let dict = currentStateDict()
      for stage in stages.values { stage.pushState(dict) }
      updatePomodoroMenuTitle()
      settingsController?.refreshScheduleLive()
    }
  }

  func handlePomodoroEvent(_ event: PomodoroEvent, settings: PomodoroSettings) {
    switch event {
    case .focusFinished(let nextRestSec):
      let mins = max(1, nextRestSec / 60)
      logEvent("pomodoro-phase", [
        "phase": "break",
        "round": pomodoroState.round,
        "remainingSec": pomodoroState.remainingSec,
        "source": "timer",
      ])
      speakSchedule("专注结束啦，休息 \(mins) 分钟吧～", variant: "pomodoro", force: true, durationMs: 5600)
      notifySchedule(title: "番茄钟 · 专注结束", body: "休息 \(mins) 分钟，起来活动一下吧。")
    case .breakFinished(let nextFocusSec, let round):
      let mins = max(1, nextFocusSec / 60)
      logEvent("pomodoro-phase", [
        "phase": "focus",
        "round": round,
        "remainingSec": pomodoroState.remainingSec,
        "source": "timer",
      ])
      speakSchedule("休息结束，开始新一轮专注（\(mins) 分钟）。", variant: "pomodoro", force: true, durationMs: 4400)
      notifySchedule(title: "番茄钟 · 休息结束", body: "开始第 \(round) 轮专注。")
    case .cycleCompleted(let rounds):
      logEvent("pomodoro-phase", ["phase": "off", "rounds": rounds, "source": "timer"])
      speakSchedule("这一轮专注完成啦，辛苦了～", variant: "pomodoro", force: true, durationMs: 4600)
      notifySchedule(title: "番茄钟 · 完成", body: "已完成 \(rounds) 轮专注，辛苦了。")
    case .stopped:
      logEvent("pomodoro-phase", ["phase": "off", "source": "stop"])
    }
    if pomodoroState.phase == .off {
      persistPomodoroEnabled(false)
    }
  }

  // MARK: - 台词 / 通知

  /// 向所有舞台发送一句日程气泡（复用气泡层；不新建窗口/不抢焦点）。
  func speakSchedule(_ text: String, variant: String, force: Bool, durationMs: Int) {
    let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !cleaned.isEmpty else { return }
    let evt: [String: Any] = [
      "type": "schedule-say",
      "text": String(cleaned.prefix(160)),
      "variant": variant,
      "force": force,
      "durationMs": durationMs,
    ]
    lastScheduleSay = evt
    for stage in stages.values { stage.sendHostEvent(evt) }
    logEvent("schedule-say", [
      "variant": variant,
      "force": force,
      "textLength": cleaned.count,
      "windows": stages.count,
    ])
  }

  func notifySchedule(title: String, body: String) {
    let global = userConfig.schedule?.notificationsEnabled ?? false
    guard global else { return }
    let ok = systemNotifier.notify(title: title, body: body)
    logEvent("schedule-notify", ["ok": ok, "status": systemNotifier.status.rawValue, "title": title])
  }

  func requestSystemNotificationAuthorization(completion: @escaping (SystemNotifier.Status) -> Void) {
    systemNotifier.requestAuthorization { [weak self] status in
      self?.logEvent("schedule-notify-auth", ["status": status.rawValue])
      completion(status)
    }
  }

  // MARK: - 提醒触发与标记

  func fireReminder(_ item: ReminderItem, now: Date = Date(), simulated: Bool, calendar: Calendar = .current) {
    let text = item.text
    let scheduled = ReminderEngine.scheduledDate(for: item, on: now, calendar: calendar)
    let key = scheduled.map { ReminderEngine.fireKey(for: $0, calendar: calendar) } ?? ReminderEngine.fireKey(for: now, calendar: calendar)
    if !simulated {
      markReminderFired(id: item.id, key: key, disable: ReminderEngine.repeatRule(of: item) == .once)
    }
    speakSchedule(text, variant: "reminder", force: true, durationMs: 6500)
    let globalNotify = userConfig.schedule?.notificationsEnabled ?? false
    let itemNotify = item.notify ?? true
    var notified = false
    if globalNotify && itemNotify {
      notified = systemNotifier.notify(title: "AI 酱提醒", body: text, now: now)
    }
    logEvent("reminder-fired", [
      "id": item.id,
      "repeat": ReminderEngine.repeatRule(of: item).rawValue,
      "simulated": simulated,
      "textLength": text.count,
      "notified": notified,
      "windows": stages.count,
      "time": item.time,
    ])
  }

  func markReminderFired(id: String, key: String, disable: Bool) {
    guard var cfg = userConfig.schedule, var list = cfg.reminders, let idx = list.firstIndex(where: { $0.id == id }) else { return }
    list[idx].lastFiredKey = key
    if disable { list[idx].enabled = false }
    cfg.reminders = list
    userConfig.schedule = cfg
    userConfig = configStore.save(userConfig)
    settingsController?.refresh()
  }

  // MARK: - 菜单栏状态

  func updatePomodoroMenuTitle() {
    guard let item = pomodoroStatusItem else { return }
    let title: String
    switch pomodoroState.phase {
    case .focus:
      title = "番茄钟 · 专注中 \(SchedulePresentation.remainingText(pomodoroState.remainingSec))"
    case .rest:
      title = "番茄钟 · 休息中 \(SchedulePresentation.remainingText(pomodoroState.remainingSec))"
    case .off:
      title = "番茄钟：未开启"
    }
    if item.title != title {
      item.title = title
      item.attributedTitle = NSAttributedString(string: title, attributes: [
        .font: NSFont.systemFont(ofSize: 11.5, weight: .regular),
        .foregroundColor: NSColor.secondaryLabelColor,
      ])
      item.isEnabled = false
    }
  }

  // MARK: - 测试钩子（仅显式参数触发，不注入 OS 输入）

  func injectSimulatedActivity(_ raw: String) {
    let id: String
    switch raw.lowercased() {
    case "break": id = "break"
    case "idle": id = "idle"
    default: id = ActivityID(rawValue: raw.lowercased())?.rawValue ?? "idle"
    }
    forcedActivity = id
    let prev = activityCurrent
    activityCurrent = id
    activitySeq += 1
    logEvent("simulate-activity", ["id": id, "prev": prev, "seq": activitySeq])
    let line = ActivityCatalog.line(id)
    if !line.isEmpty {
      speakSchedule(line, variant: "activity", force: false, durationMs: 3800)
    }
    tickSchedule(now: Date(), forcePush: true)
  }

  func injectSimulatedPomodoro(_ raw: String) {
    let settings = PomodoroSettings.from(userConfig.schedule)
    let mode = raw.lowercased()
    switch mode {
    case "focus":
      pomodoroState = PomodoroEngine.start(settings: settings, previousSeq: pomodoroState.seq)
      pomodoroLastTickAt = Date()
      logEvent("simulate-pomodoro", ["mode": "focus", "remainingSec": pomodoroState.remainingSec])
      speakSchedule(ActivityCatalog.line("focus"), variant: "pomodoro", force: true, durationMs: 3600)
    case "break", "rest":
      pomodoroState = PomodoroState(
        phase: .rest,
        remainingSec: settings.restSec,
        totalSec: settings.restSec,
        round: max(1, pomodoroState.round),
        seq: pomodoroState.seq + 1
      )
      pomodoroLastTickAt = Date()
      let mins = max(1, settings.restSec / 60)
      logEvent("simulate-pomodoro", ["mode": "break", "remainingSec": pomodoroState.remainingSec])
      speakSchedule("专注结束啦，休息 \(mins) 分钟吧～", variant: "pomodoro", force: true, durationMs: 5600)
    case "focus-end":
      pomodoroState = PomodoroState(phase: .focus, remainingSec: 2, totalSec: settings.focusSec, round: 1, seq: pomodoroState.seq + 1)
      pomodoroLastTickAt = Date()
      logEvent("simulate-pomodoro", ["mode": "focus-end", "remainingSec": 2])
    case "break-end":
      pomodoroState = PomodoroState(phase: .rest, remainingSec: 2, totalSec: settings.restSec, round: 1, seq: pomodoroState.seq + 1)
      pomodoroLastTickAt = Date()
      logEvent("simulate-pomodoro", ["mode": "break-end", "remainingSec": 2])
    default:
      logEvent("simulate-pomodoro-invalid", ["mode": raw])
      return
    }
    tickSchedule(now: Date(), forcePush: true)
  }

  func injectSimulatedReminder(_ rawText: String) {
    let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
    let safe = text.isEmpty ? "该喝水啦，起来活动一下吧～" : String(text.prefix(ScheduleDefaults.maxReminderText))
    let now = Date()
    let cal = Calendar.current
    let comps = cal.dateComponents([.hour, .minute], from: now)
    let item = ReminderItem(
      id: "simulated",
      text: safe,
      time: ReminderEngine.formatTime(hour: comps.hour ?? 0, minute: comps.minute ?? 0),
      repeatRule: "once",
      date: nil,
      enabled: true,
      notify: true,
      lastFiredKey: nil
    )
    logEvent("simulate-reminder", ["textLength": safe.count])
    fireReminder(item, now: now, simulated: true, calendar: cal)
  }

  // MARK: - 应用内自检（--schedule-selftest；不弹系统通知授权、不注入 OS 输入）

  func runScheduleSelfTest() {
    guard let settings = settingsController else {
      logEvent("schedule-selftest", ["ok": false, "reason": "settings-not-open"])
      return
    }
    let vm = settings.vm
    let startSchedule = userConfig.schedule
    let startPage = vm.page
    vm.page = .schedule
    vm.refresh()
    let pageOK = vm.page == .schedule
    let levelOK = settings.window.level == .normal && settings.window.level.rawValue == 0

    // 活动开关 / 权重
    vm.setActivitiesEnabled(false)
    let actOff = vm.activitiesEnabled == false && userConfig.schedule?.activities?.enabled == false
    tickSchedule(now: Date())
    let actOffIdle = activityCurrent == "idle" || pomodoroState.phase != .off
    vm.setActivitiesEnabled(true)
    let actOn = vm.activitiesEnabled == true && ((userConfig.schedule?.activities?.enabled ?? true) == true)
    let originalReading = vm.activityWeight("reading")
    vm.setActivityWeight("reading", 6)
    let weightSaved = vm.activityWeight("reading") == 6 && userConfig.schedule?.activities?.weights?["reading"] == 6
    vm.setActivityWeight("reading", originalReading)
    vm.setRestAtNight(false)
    let nightOffSaved = vm.restAtNight == false && userConfig.schedule?.activities?.restAtNight == false
    vm.setRestAtNight(true)

    // 活动切换（模拟注入，验证状态 + 气泡事件）
    injectSimulatedActivity("tea")
    let activitySimOK = activityCurrent == "tea" && (lastScheduleSay?["variant"] as? String) == "activity" && (lastScheduleSay?["text"] as? String) == ActivityCatalog.line("tea")
    forcedActivity = nil
    tickSchedule(now: Date(), forcePush: true)

    // 番茄钟：开启 → 专注 → 3s 后自然转入休息 → 3s 后进入下一轮 → 关闭
    vm.setPomodoroEnabled(true)
    let settings0 = PomodoroSettings.from(userConfig.schedule)
    let pomoStartOK = pomodoroState.phase == .focus
      && pomodoroState.remainingSec <= settings0.focusSec
      && pomodoroState.remainingSec >= settings0.focusSec - 2
      && (lastScheduleSay?["variant"] as? String) == "pomodoro"
    let focusHudOK = vm.pomodoroEnabled && vm.pomodoroPhaseKind == "focus" && vm.pomodoroRemainingText.hasPrefix("2")
    pomodoroState.remainingSec = 2
    pomodoroLastTickAt = Date().addingTimeInterval(-3)
    tickSchedule(now: Date())
    let pomoBreakOK = pomodoroState.phase == .rest
      && (lastScheduleSay?["variant"] as? String) == "pomodoro"
      && ((lastScheduleSay?["text"] as? String) ?? "").contains("休息")
    pomodoroState.remainingSec = 2
    pomodoroLastTickAt = Date().addingTimeInterval(-3)
    tickSchedule(now: Date())
    let pomoNextOK = pomodoroState.phase == .focus && pomodoroState.round == 2
      && ((lastScheduleSay?["text"] as? String) ?? "").contains("新一轮")
    vm.setPomodoroEnabled(false)
    let pomoStopOK = pomodoroState.phase == .off && vm.pomodoroEnabled == false

    // 定时提醒：添加 / 校验 / 启停 / 删除 / 触发失败路径
    let addOK = vm.addReminder(time: "09:30", text: "自检提醒 · 喝水", repeatRule: "daily", date: nil)
    let addedPersisted = configStore.load().schedule?.reminders?.contains(where: { $0.text == "自检提醒 · 喝水" }) == true
    let badOK = vm.addReminder(time: "25:99", text: "   ", repeatRule: "once", date: nil) == false && (vm.reminderInlineError?.isEmpty == false)
    let badOnceOK = vm.addReminder(time: "10:00", text: "缺日期", repeatRule: "once", date: nil) == false
    let rid = userConfig.schedule?.reminders?.first(where: { $0.text == "自检提醒 · 喝水" })?.id ?? ""
    vm.setReminderEnabled(rid, false)
    let toggleOK = userConfig.schedule?.reminders?.first(where: { $0.id == rid })?.enabled == false
    vm.setReminderEnabled(rid, true)
    vm.removeReminder(rid)
    let removeOK = !(userConfig.schedule?.reminders?.contains(where: { $0.id == rid }) ?? false)
    injectSimulatedReminder("自检提醒内容")
    let reminderFireOK = (lastScheduleSay?["variant"] as? String) == "reminder" && (lastScheduleSay?["text"] as? String) == "自检提醒内容"
    let notifyOffByDefaultOK = (userConfig.schedule?.notificationsEnabled ?? false) == (startSchedule?.notificationsEnabled ?? false)
      && !vm.notificationStatusText.isEmpty

    // 恢复原配置（不重建窗口）
    updateUserConfig(rebuild: false) { $0.schedule = startSchedule }
    tickSchedule(now: Date(), forcePush: true)
    vm.page = startPage == .schedule ? .schedule : startPage
    vm.refresh()
    let restored = ((userConfig.schedule?.reminders?.count ?? 0) == (startSchedule?.reminders?.count ?? 0))
      && ((userConfig.schedule?.pomodoroEnabled ?? false) == (startSchedule?.pomodoroEnabled ?? false))
      && ((userConfig.schedule?.activities?.enabled) == (startSchedule?.activities?.enabled))

    let ok = pageOK && levelOK && actOff && actOffIdle && actOn && weightSaved && nightOffSaved && activitySimOK
      && pomoStartOK && focusHudOK && pomoBreakOK && pomoNextOK && pomoStopOK
      && addOK && addedPersisted && badOK && badOnceOK && toggleOK && removeOK && reminderFireOK
      && notifyOffByDefaultOK && restored
    logEvent("schedule-selftest", [
      "ok": ok,
      "pageOK": pageOK,
      "level": Int(settings.window.level.rawValue),
      "actOff": actOff,
      "actOffIdle": actOffIdle,
      "actOn": actOn,
      "weightSaved": weightSaved,
      "nightSaved": nightOffSaved,
      "activitySimOK": activitySimOK,
      "pomoStartOK": pomoStartOK,
      "focusHudOK": focusHudOK,
      "pomoBreakOK": pomoBreakOK,
      "pomoNextOK": pomoNextOK,
      "pomoStopOK": pomoStopOK,
      "addOK": addOK,
      "addedPersisted": addedPersisted,
      "badOK": badOK,
      "badOnceOK": badOnceOK,
      "toggleOK": toggleOK,
      "removeOK": removeOK,
      "reminderFireOK": reminderFireOK,
      "notifyOffByDefaultOK": notifyOffByDefaultOK,
      "restored": restored,
      "reminderCount": userConfig.schedule?.reminders?.count ?? 0,
    ])
  }
}
