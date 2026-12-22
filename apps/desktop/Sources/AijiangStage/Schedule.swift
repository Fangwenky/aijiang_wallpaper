import Foundation

// MARK: - 迭代 8：日程（活动 / 番茄钟 / 定时提醒）配置模型（config.json schema v4）
// 约束：纯本地、无网络；提醒文案只用于壁纸气泡与可选本地通知，不写日志内容。

struct ActivityUserConfig: Codable, Equatable {
  /// 待机活动总开关（缺省开启）
  var enabled: Bool?
  /// 活动权重（daze/reading/tea/nap，0...10；缺省使用默认权重）
  var weights: [String: Int]?
  /// 夜间（22:00–6:00）自动进入打瞌睡/休息态
  var restAtNight: Bool?
  /// 系统空闲（idle-sec）时自动进入睡眠/休息态
  var restWhenIdle: Bool?
  var switchMinSec: Int?
  var switchMaxSec: Int?
}

struct PomodoroUserConfig: Codable, Equatable {
  /// 番茄钟开关（缺省关闭）
  var enabled: Bool?
  /// 专注分钟（5...120，缺省 25）
  var focusMin: Int?
  /// 休息分钟（1...60，缺省 5）
  var breakMin: Int?
  /// 一轮休息结束后自动开始下一轮（缺省 true）
  var autoCycle: Bool?
}

struct ReminderItem: Codable, Equatable, Identifiable {
  var id: String
  var text: String
  /// "HH:mm"（24 小时制）
  var time: String
  /// "daily" | "once"（缺省 daily）
  var repeatRule: String?
  /// "yyyy-MM-dd"（once 必填）
  var date: String?
  var enabled: Bool?
  var notify: Bool?
  /// 内部去重标记：最近一次触发的时段 "yyyy-MM-dd HH:mm"（格式非法时清除）
  var lastFiredKey: String?
}

struct ScheduleUserConfig: Codable, Equatable {
  var activities: ActivityUserConfig?
  var pomodoro: PomodoroUserConfig?
  var reminders: [ReminderItem]?
  /// 系统通知总开关（缺省关闭；仅在设置里显式开启时请求系统授权）
  var systemNotifications: Bool?
}

// MARK: - 默认值与活动目录

enum ScheduleDefaults {
  static let activityEnabled = true
  static let weights: [String: Int] = ["daze": 3, "reading": 3, "tea": 2, "nap": 1]
  static let restAtNight = true
  static let restWhenIdle = true
  static let switchMinSec = 240
  static let switchMaxSec = 480
  static let nightStartHour = 22
  static let nightEndHour = 6
  static let pomodoroFocusMin = 25
  static let pomodoroBreakMin = 5
  static let pomodoroAutoCycle = true
  static let maxReminders = 50
  static let maxReminderText = 120
  static let activityPrefixSec = 240
}

enum ActivityID: String, CaseIterable {
  case idle
  case daze
  case reading
  case tea
  case nap
  case sleep
  case focus
  case restBreak = "break"

  var title: String {
    switch self {
    case .idle: return "待机"
    case .daze: return "发呆"
    case .reading: return "看书"
    case .tea: return "喝茶"
    case .nap: return "打瞌睡"
    case .sleep: return "休息"
    case .focus: return "专注"
    case .restBreak: return "休息"
    }
  }
}

enum ActivityCatalog {
  /// 可配置权重的待机活动（固定顺序，供设置页与加权抽取使用）
  static let weightedIDs: [String] = ["daze", "reading", "tea", "nap"]

  static func title(_ id: String) -> String {
    ActivityID(rawValue: id)?.title ?? "待机"
  }

  /// 进入活动时的一句温和台词（空字符串表示不主动说话）
  static func line(_ id: String) -> String {
    switch id {
    case "daze": return "发会儿呆，放空一下…"
    case "reading": return "看几页书，安静陪你一会儿。"
    case "tea": return "喝口热茶，润润嗓子。"
    case "nap": return "夜深了，我打个盹…你也早点休息。"
    case "sleep": return "你先去忙，我在这儿眯一会儿。"
    case "focus": return "开始专注啦，我陪着你。"
    case "break": return "专注结束，起来活动一下吧。"
    default: return ""
    }
  }
}

// MARK: - 活动引擎（纯逻辑）

struct ActivityEnv: Equatable {
  var enabled: Bool
  var weights: [String: Int]
  var restAtNight: Bool
  var restWhenIdle: Bool
  var switchMinSec: Int
  var switchMaxSec: Int

  static func from(_ cfg: ScheduleUserConfig?) -> ActivityEnv {
    let a = cfg?.activities
    let mergedWeights = ScheduleUserConfig.effectiveActivityWeights(a?.weights)
    let minSec = max(30, min(1800, a?.switchMinSec ?? ScheduleDefaults.switchMinSec))
    var maxSec = max(30, min(3600, a?.switchMaxSec ?? ScheduleDefaults.switchMaxSec))
    if maxSec < minSec { maxSec = minSec }
    return ActivityEnv(
      enabled: a?.enabled ?? ScheduleDefaults.activityEnabled,
      weights: mergedWeights,
      restAtNight: a?.restAtNight ?? ScheduleDefaults.restAtNight,
      restWhenIdle: a?.restWhenIdle ?? ScheduleDefaults.restWhenIdle,
      switchMinSec: minSec,
      switchMaxSec: maxSec
    )
  }
}

enum ActivityEngine {
  static func isNight(hour: Int) -> Bool {
    hour >= ScheduleDefaults.nightStartHour || hour < ScheduleDefaults.nightEndHour
  }

  /// 时段微调权重：上午偏好看书、下午偏好喝茶、傍晚偏好发呆；其余时段按用户权重。
  static func effectiveWeights(_ weights: [String: Int], hour: Int) -> [(id: String, weight: Int)] {
    var w = weights
    // 时段加成只作用于已启用的活动（权重 0 表示用户关掉它，不因时段被重新唤起）。
    if hour >= 6 && hour < 12 && (w["reading"] ?? 0) > 0 {
      w["reading"] = (w["reading"] ?? 0) + 1
    } else if hour >= 12 && hour < 18 && (w["tea"] ?? 0) > 0 {
      w["tea"] = (w["tea"] ?? 0) + 1
    } else if hour >= 18 && hour < 22 && (w["daze"] ?? 0) > 0 {
      w["daze"] = (w["daze"] ?? 0) + 1
    }
    return ActivityCatalog.weightedIDs.map { (id: $0, weight: max(0, min(20, w[$0] ?? 0))) }
  }

  /// 加权随机选择一个待机活动；总权重为 0 时返回 nil（保持当前/idle）。
  static func pickWeighted(weights: [String: Int], hour: Int, rng: () -> Double) -> String? {
    let items = effectiveWeights(weights, hour: hour).filter { $0.weight > 0 }
    let total = items.reduce(0) { $0 + $1.weight }
    guard total > 0 else { return nil }
    let raw = max(0.0, min(0.999999, rng()))
    let target = raw * Double(total)
    var cumulative = 0.0
    for item in items {
      cumulative += Double(item.weight)
      if target < cumulative { return item.id }
    }
    return items.last?.id
  }

  static func nextSwitchDelay(minSec: Int, maxSec: Int, rng: () -> Double) -> Int {
    let lo = max(1, minSec)
    let hi = max(lo, maxSec)
    let raw = max(0.0, min(0.999999, rng()))
    return lo + Int(raw * Double(hi - lo + 1))
  }

  /// 视觉活动的解析优先级：禁用时只有专注/休息；系统空闲 → 休息；番茄钟 → 专注/休息；
  /// 夜间 → 打瞌睡；其余使用当前待机活动。
  static func resolvedId(env: ActivityEnv, hour: Int, idle: Bool, pomodoroPhase: PomodoroPhase, currentAmbient: String) -> String {
    if !env.enabled {
      switch pomodoroPhase {
      case .focus: return ActivityID.focus.rawValue
      case .rest: return ActivityID.restBreak.rawValue
      case .off: return ActivityID.idle.rawValue
      }
    }
    if idle && env.restWhenIdle { return ActivityID.sleep.rawValue }
    switch pomodoroPhase {
    case .focus: return ActivityID.focus.rawValue
    case .rest: return ActivityID.restBreak.rawValue
    case .off: break
    }
    if isNight(hour: hour) && env.restAtNight { return ActivityID.nap.rawValue }
    return ActivityCatalog.weightedIDs.contains(currentAmbient) ? currentAmbient : ActivityID.idle.rawValue
  }
}

// MARK: - 番茄钟引擎（纯逻辑）

enum PomodoroPhase: String, Equatable {
  case off
  case focus
  case rest

  /// 下发给渲染层的字符串：off / focus / break
  var wire: String {
    switch self {
    case .off: return "off"
    case .focus: return "focus"
    case .rest: return "break"
    }
  }
}

struct PomodoroSettings: Equatable {
  var focusSec: Int
  var restSec: Int
  var autoCycle: Bool

  static func from(_ cfg: ScheduleUserConfig?) -> PomodoroSettings {
    let p = cfg?.pomodoro
    let focusMin = max(5, min(120, p?.focusMin ?? ScheduleDefaults.pomodoroFocusMin))
    let breakMin = max(1, min(60, p?.breakMin ?? ScheduleDefaults.pomodoroBreakMin))
    return PomodoroSettings(
      focusSec: focusMin * 60,
      restSec: breakMin * 60,
      autoCycle: p?.autoCycle ?? ScheduleDefaults.pomodoroAutoCycle
    )
  }
}

struct PomodoroState: Equatable {
  var phase: PomodoroPhase = .off
  var remainingSec: Int = 0
  var totalSec: Int = 0
  var round: Int = 0
  var seq: Int = 0
}

enum PomodoroEvent: Equatable {
  case focusFinished(nextRestSec: Int)
  case breakFinished(nextFocusSec: Int, round: Int)
  case cycleCompleted(rounds: Int)
  case stopped
}

enum PomodoroEngine {
  static func start(settings: PomodoroSettings, previousSeq: Int = 0) -> PomodoroState {
    PomodoroState(phase: .focus, remainingSec: settings.focusSec, totalSec: settings.focusSec, round: 1, seq: previousSeq + 1)
  }

  static func stop(_ state: PomodoroState) -> (state: PomodoroState, event: PomodoroEvent?) {
    guard state.phase != .off else { return (state, nil) }
    var s = state
    s.phase = .off
    s.remainingSec = 0
    s.totalSec = 0
    s.round = 0
    s.seq += 1
    return (s, .stopped)
  }

  /// 推进 seconds 秒；跨阶段时产生事件并继续消耗剩余秒数（例如长时间休眠后仍对齐真实时间）。
  static func advance(_ state: PomodoroState, settings: PomodoroSettings, seconds: Int) -> (PomodoroState, [PomodoroEvent]) {
    guard state.phase != .off, seconds > 0 else { return (state, []) }
    var s = state
    var remaining = seconds
    var events: [PomodoroEvent] = []
    var guardCount = 0
    while remaining > 0 && s.phase != .off && guardCount < 32 {
      guardCount += 1
      let phaseRemaining = max(0, s.remainingSec)
      if remaining < phaseRemaining {
        s.remainingSec = phaseRemaining - remaining
        remaining = 0
        break
      }
      remaining -= phaseRemaining
      if s.phase == .focus {
        s.phase = .rest
        s.remainingSec = settings.restSec
        s.totalSec = settings.restSec
        s.seq += 1
        events.append(.focusFinished(nextRestSec: settings.restSec))
      } else {
        if settings.autoCycle {
          s.round += 1
          s.phase = .focus
          s.remainingSec = settings.focusSec
          s.totalSec = settings.focusSec
          s.seq += 1
          events.append(.breakFinished(nextFocusSec: settings.focusSec, round: s.round))
        } else {
          let rounds = max(1, s.round)
          s.phase = .off
          s.remainingSec = 0
          s.totalSec = 0
          s.round = 0
          s.seq += 1
          events.append(.cycleCompleted(rounds: rounds))
        }
      }
    }
    return (s, events)
  }

  /// 跳过当前阶段：专注 → 休息；休息 → 下一轮专注（不自动循环则结束）。
  static func skip(_ state: PomodoroState, settings: PomodoroSettings) -> (PomodoroState, [PomodoroEvent]) {
    guard state.phase != .off else { return (state, []) }
    var s = state
    if s.phase == .focus {
      s.phase = .rest
      s.remainingSec = settings.restSec
      s.totalSec = settings.restSec
      s.seq += 1
      return (s, [.focusFinished(nextRestSec: settings.restSec)])
    }
    if settings.autoCycle {
      s.round += 1
      s.phase = .focus
      s.remainingSec = settings.focusSec
      s.totalSec = settings.focusSec
      s.seq += 1
      return (s, [.breakFinished(nextFocusSec: settings.focusSec, round: s.round)])
    }
    let rounds = max(1, s.round)
    s.phase = .off
    s.remainingSec = 0
    s.totalSec = 0
    s.round = 0
    s.seq += 1
    return (s, [.cycleCompleted(rounds: rounds)])
  }
}

// MARK: - 定时提醒引擎（纯逻辑）

enum ReminderRepeat: String {
  case daily
  case once
}

enum ReminderEngine {
  static func parseTime(_ raw: String) -> (hour: Int, minute: Int)? {
    let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let parts = t.split(separator: ":", omittingEmptySubsequences: false)
    guard parts.count == 2, parts[0].count >= 1, parts[0].count <= 2, parts[1].count == 2 else { return nil }
    guard let h = Int(parts[0]), let m = Int(parts[1]), h >= 0, h <= 23, m >= 0, m <= 59 else { return nil }
    return (h, m)
  }

  static func formatTime(hour: Int, minute: Int) -> String {
    String(format: "%02d:%02d", hour, minute)
  }

  static func normalizeTime(_ raw: String) -> String? {
    guard let t = parseTime(raw) else { return nil }
    return formatTime(hour: t.hour, minute: t.minute)
  }

  static func parseDateParts(_ raw: String) -> (year: Int, month: Int, day: Int)? {
    let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let parts = t.split(separator: "-", omittingEmptySubsequences: false)
    guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2 else { return nil }
    guard let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else { return nil }
    guard y >= 2000, y <= 2100, m >= 1, m <= 12, d >= 1, d <= 31 else { return nil }
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
    var comps = DateComponents()
    comps.year = y
    comps.month = m
    comps.day = d
    comps.hour = 12
    guard let date = cal.date(from: comps) else { return nil }
    let back = cal.dateComponents([.year, .month, .day], from: date)
    guard back.year == y, back.month == m, back.day == d else { return nil }
    return (y, m, d)
  }

  static func normalizeDate(_ raw: String) -> String? {
    guard let p = parseDateParts(raw) else { return nil }
    return String(format: "%04d-%02d-%02d", p.year, p.month, p.day)
  }

  static func isValidDate(_ raw: String) -> Bool {
    normalizeDate(raw) != nil
  }

  static func repeatRule(of item: ReminderItem) -> ReminderRepeat {
    (item.repeatRule ?? "").lowercased() == "once" ? .once : .daily
  }

  static func isEnabled(_ item: ReminderItem) -> Bool {
    item.enabled ?? true
  }

  private static func dayComponents(for date: Date, calendar: Calendar) -> DateComponents {
    calendar.dateComponents([.year, .month, .day], from: date)
  }

  private static func combine(year: Int, month: Int, day: Int, hour: Int, minute: Int, calendar: Calendar) -> Date? {
    var comps = DateComponents()
    comps.year = year
    comps.month = month
    comps.day = day
    comps.hour = hour
    comps.minute = minute
    comps.second = 0
    return calendar.date(from: comps)
  }

  /// 某天（默认今天）的触发时间点；once 使用 item.date。
  static func scheduledDate(for item: ReminderItem, on day: Date, calendar: Calendar) -> Date? {
    guard let t = parseTime(item.time) else { return nil }
    if repeatRule(of: item) == .once {
      guard let rawDate = item.date, let p = parseDateParts(rawDate) else { return nil }
      return combine(year: p.year, month: p.month, day: p.day, hour: t.hour, minute: t.minute, calendar: calendar)
    }
    let c = dayComponents(for: day, calendar: calendar)
    guard let y = c.year, let m = c.month, let d = c.day else { return nil }
    return combine(year: y, month: m, day: d, hour: t.hour, minute: t.minute, calendar: calendar)
  }

  static func fireKey(for date: Date, calendar: Calendar) -> String {
    let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
    return String(format: "%04d-%02d-%02d %02d:%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0)
  }

  /// 到点判定：仅在一分钟窗口 [触发时刻, 触发时刻+60s) 内触发，且同一时段只触发一次。
  static func isDue(_ item: ReminderItem, now: Date, calendar: Calendar) -> Bool {
    guard isEnabled(item) else { return false }
    guard let fireDate = scheduledDate(for: item, on: now, calendar: calendar) else { return false }
    let key = fireKey(for: fireDate, calendar: calendar)
    if item.lastFiredKey == key { return false }
    let delta = now.timeIntervalSince(fireDate)
    return delta >= 0 && delta < 60
  }

  static func dueReminders(_ items: [ReminderItem], now: Date, calendar: Calendar) -> [ReminderItem] {
    items.filter { isDue($0, now: now, calendar: calendar) }
  }

  /// 下一次触发时间：已过期/已触发的一次性提醒返回 nil；每日提醒已过今天则返回明天。
  static func nextFireDate(for item: ReminderItem, now: Date, calendar: Calendar) -> Date? {
    guard isEnabled(item) else { return nil }
    guard parseTime(item.time) != nil else { return nil }
    if repeatRule(of: item) == .once {
      guard let fire = scheduledDate(for: item, on: now, calendar: calendar) else { return nil }
      let key = fireKey(for: fire, calendar: calendar)
      if item.lastFiredKey == key { return nil }
      return now < fire.addingTimeInterval(60) ? fire : nil
    }
    guard let today = scheduledDate(for: item, on: now, calendar: calendar) else { return nil }
    let todayKey = fireKey(for: today, calendar: calendar)
    if now < today.addingTimeInterval(60) && item.lastFiredKey != todayKey {
      return today
    }
    guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) else { return nil }
    return scheduledDate(for: item, on: tomorrow, calendar: calendar)
  }

  /// 设置页列表里的下一次触发说明：今天 HH:mm / 明天 HH:mm / MM-dd HH:mm / 已结束 / 已关闭。
  static func nextFireDescription(for item: ReminderItem, now: Date, calendar: Calendar) -> String {
    guard isEnabled(item) else { return "已关闭" }
    guard let next = nextFireDate(for: item, now: now, calendar: calendar) else {
      return repeatRule(of: item) == .once ? "已结束" : "—"
    }
    let t = parseTime(item.time).map { formatTime(hour: $0.hour, minute: $0.minute) } ?? item.time
    let d = calendar.dateComponents([.year, .month, .day], from: next)
    let n = calendar.dateComponents([.year, .month, .day], from: now)
    if d.year == n.year && d.month == n.month && d.day == n.day { return "今天 \(t)" }
    guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) else { return t }
    let tm = calendar.dateComponents([.year, .month, .day], from: tomorrow)
    if d.year == tm.year && d.month == tm.month && d.day == tm.day { return "明天 \(t)" }
    return String(format: "%02d-%02d ", d.month ?? 0, d.day ?? 0) + t
  }
}

// MARK: - 配置归一化与读取辅助

extension ScheduleUserConfig {
  /// 合并默认权重与用户覆盖（仅保留白名单键，0 表示不参与抽取）。
  static func effectiveActivityWeights(_ custom: [String: Int]?) -> [String: Int] {
    var w = ScheduleDefaults.weights
    if let c = custom {
      for (k, v) in c where ScheduleDefaults.weights[k] != nil {
        w[k] = max(0, min(10, v))
      }
    }
    return w
  }

  var activityEnabled: Bool { activities?.enabled ?? ScheduleDefaults.activityEnabled }
  var effectiveWeights: [String: Int] { ScheduleUserConfig.effectiveActivityWeights(activities?.weights) }
  var pomodoroEnabled: Bool { pomodoro?.enabled ?? false }
  var pomodoroSettings: PomodoroSettings { PomodoroSettings.from(self) }
  var reminderList: [ReminderItem] { reminders ?? [] }
  var notificationsEnabled: Bool { systemNotifications ?? false }
}

enum ScheduleConfigNormalizer {
  static let allowedWeightKeys: Set<String> = Set(ActivityCatalog.weightedIDs)

  private static func isValidId(_ raw: String) -> Bool {
    guard !raw.isEmpty, raw.count <= 48 else { return false }
    let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
    return raw.unicodeScalars.allSatisfy { allowed.contains($0) }
  }

  private static func isValidFireKey(_ raw: String) -> Bool {
    // yyyy-MM-dd HH:mm（16 字符）
    guard raw.count == 16 else { return false }
    let chars = Array(raw)
    let digits = Set("0123456789")
    for (i, ch) in chars.enumerated() {
      switch i {
      case 4, 7: if ch != "-" { return false }
      case 10: if ch != " " { return false }
      case 13: if ch != ":" { return false }
      default: if !digits.contains(ch) { return false }
      }
    }
    return true
  }

  static func normalizeReminder(_ raw: ReminderItem, fallbackIndex: Int) -> ReminderItem? {
    // 文案：压缩换行/空白，去首尾，1...120 字符
    let cleanedText = raw.text
      .replacingOccurrences(of: "\r", with: " ")
      .replacingOccurrences(of: "\n", with: " ")
      .replacingOccurrences(of: "\t", with: " ")
      .split(separator: " ", omittingEmptySubsequences: true)
      .joined(separator: " ")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard !cleanedText.isEmpty, cleanedText.count <= ScheduleDefaults.maxReminderText else { return nil }
    guard let time = ReminderEngine.normalizeTime(raw.time) else { return nil }
    let rule = (raw.repeatRule ?? "daily").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let repeatRule = rule == "once" ? "once" : "daily"
    var date: String? = nil
    if repeatRule == "once" {
      guard let rawDate = raw.date, let d = ReminderEngine.normalizeDate(rawDate) else { return nil }
      date = d
    }
    var id = raw.id.trimmingCharacters(in: .whitespacesAndNewlines)
    if !isValidId(id) { id = "r-auto-\(fallbackIndex)" }
    var lastKey: String? = nil
    if let k = raw.lastFiredKey, isValidFireKey(k) { lastKey = k }
    return ReminderItem(
      id: id,
      text: cleanedText,
      time: time,
      repeatRule: repeatRule,
      date: date,
      enabled: raw.enabled,
      notify: raw.notify,
      lastFiredKey: lastKey
    )
  }

  static func normalize(_ input: ScheduleUserConfig?) -> ScheduleUserConfig? {
    guard let input = input else { return nil }
    var out = ScheduleUserConfig()

    if let a = input.activities {
      var n = ActivityUserConfig()
      n.enabled = a.enabled
      if let w = a.weights {
        var cleaned: [String: Int] = [:]
        for (k, v) in w where allowedWeightKeys.contains(k) {
          cleaned[k] = max(0, min(10, v))
        }
        n.weights = cleaned.isEmpty ? nil : cleaned
      }
      n.restAtNight = a.restAtNight
      n.restWhenIdle = a.restWhenIdle
      if let v = a.switchMinSec { n.switchMinSec = max(30, min(1800, v)) }
      if let v = a.switchMaxSec { n.switchMaxSec = max(30, min(3600, v)) }
      if let mn = n.switchMinSec, let mx = n.switchMaxSec, mx < mn { n.switchMaxSec = mn }
      let empty = n.enabled == nil && n.weights == nil && n.restAtNight == nil && n.restWhenIdle == nil && n.switchMinSec == nil && n.switchMaxSec == nil
      out.activities = empty ? nil : n
    }

    if let p = input.pomodoro {
      var n = PomodoroUserConfig()
      n.enabled = p.enabled
      if let v = p.focusMin { n.focusMin = max(5, min(120, v)) }
      if let v = p.breakMin { n.breakMin = max(1, min(60, v)) }
      n.autoCycle = p.autoCycle
      let empty = n.enabled == nil && n.focusMin == nil && n.breakMin == nil && n.autoCycle == nil
      out.pomodoro = empty ? nil : n
    }

    if let list = input.reminders {
      var items: [ReminderItem] = []
      var used = Set<String>()
      for (idx, raw) in list.prefix(ScheduleDefaults.maxReminders).enumerated() {
        guard var item = normalizeReminder(raw, fallbackIndex: idx) else { continue }
        if used.contains(item.id) {
          var suffix = 1
          var candidate = "\(item.id)-\(suffix)"
          while used.contains(candidate) || candidate.count > 48 {
            suffix += 1
            candidate = "r-auto-\(idx)-\(suffix)"
          }
          item.id = candidate
        }
        used.insert(item.id)
        items.append(item)
      }
      out.reminders = items
    }

    out.systemNotifications = input.systemNotifications
    let empty = out.activities == nil && out.pomodoro == nil && out.reminders == nil && out.systemNotifications == nil
    return empty ? nil : out
  }
}

// MARK: - 展示辅助（菜单栏/日志，不涉及用户文案内容）

enum SchedulePresentation {
  static func remainingText(_ seconds: Int) -> String {
    let s = max(0, seconds)
    let m = s / 60
    let sec = s % 60
    return String(format: "%02d:%02d", m, sec)
  }

  static func phaseTitle(_ phase: PomodoroPhase) -> String {
    switch phase {
    case .off: return "未开启"
    case .focus: return "专注中"
    case .rest: return "休息中"
    }
  }
}
