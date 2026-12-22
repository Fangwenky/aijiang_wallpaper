import Foundation
import Testing
@testable import AijiangStage

private func makeCalendar() -> Calendar {
  var c = Calendar(identifier: .gregorian)
  c.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
  return c
}

private func makeDate(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int, _ s: Int = 0, cal: Calendar) -> Date {
  var c = DateComponents()
  c.year = y; c.month = mo; c.day = d; c.hour = h; c.minute = mi; c.second = s
  return cal.date(from: c)!
}

private func tempDir(_ name: String) -> URL {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent("aijiang-schedule-tests-\(name)-\(UUID().uuidString)", isDirectory: true)
  try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  return url
}

private func reminder(_ time: String, rule: String = "daily", date: String? = nil, enabled: Bool? = true, key: String? = nil, id: String = "r1", text: String = "喝水") -> ReminderItem {
  ReminderItem(id: id, text: text, time: time, repeatRule: rule, date: date, enabled: enabled, notify: nil, lastFiredKey: key)
}

@Suite struct ActivityEngineTests {
  @Test func nightWindowBoundaries() {
    #expect(ActivityEngine.isNight(hour: 22))
    #expect(ActivityEngine.isNight(hour: 23))
    #expect(ActivityEngine.isNight(hour: 0))
    #expect(ActivityEngine.isNight(hour: 5))
    #expect(!ActivityEngine.isNight(hour: 6))
    #expect(!ActivityEngine.isNight(hour: 12))
    #expect(!ActivityEngine.isNight(hour: 21))
  }

  @Test func timeOfDayModifiersShiftWeights() {
    let base: [String: Int] = ["daze": 3, "reading": 3, "tea": 2, "nap": 1]
    func weight(_ hour: Int, _ id: String) -> Int {
      ActivityEngine.effectiveWeights(base, hour: hour).first(where: { $0.id == id })?.weight ?? -1
    }
    #expect(weight(9, "reading") == 4)
    #expect(weight(9, "tea") == 2)
    #expect(weight(14, "tea") == 3)
    #expect(weight(19, "daze") == 4)
    #expect(weight(23, "daze") == 3)
  }

  @Test func weightedPickIsDeterministicAndRespectsZeroWeights() {
    let w: [String: Int] = ["daze": 0, "reading": 5, "tea": 0, "nap": 0]
    #expect(ActivityEngine.pickWeighted(weights: w, hour: 9, rng: { 0.0 }) == "reading")
    #expect(ActivityEngine.pickWeighted(weights: w, hour: 9, rng: { 0.99 }) == "reading")
    let zero: [String: Int] = ["daze": 0, "reading": 0, "tea": 0, "nap": 0]
    #expect(ActivityEngine.pickWeighted(weights: zero, hour: 9, rng: { 0.5 }) == nil)
    let equal: [String: Int] = ["daze": 1, "reading": 1, "tea": 1, "nap": 1]
    #expect(ActivityEngine.pickWeighted(weights: equal, hour: 23, rng: { 0.0 }) == "daze")
    #expect(ActivityEngine.pickWeighted(weights: equal, hour: 23, rng: { 0.99 }) == "nap")
  }

  @Test func switchDelayStaysInBounds() {
    #expect(ActivityEngine.nextSwitchDelay(minSec: 240, maxSec: 480, rng: { 0.0 }) == 240)
    #expect(ActivityEngine.nextSwitchDelay(minSec: 240, maxSec: 480, rng: { 0.999999 }) == 480)
    let mid = ActivityEngine.nextSwitchDelay(minSec: 240, maxSec: 480, rng: { 0.5 })
    #expect(mid >= 240 && mid <= 480)
    #expect(ActivityEngine.nextSwitchDelay(minSec: 500, maxSec: 100, rng: { 0.0 }) == 500)
  }

  @Test func resolvedActivityFollowsPriorityRules() {
    let env = ActivityEnv.from(nil)
    #expect(env.enabled && env.restAtNight && env.restWhenIdle)
    #expect(ActivityEngine.resolvedId(env: env, hour: 10, idle: true, pomodoroPhase: .off, currentAmbient: "reading") == "sleep")
    #expect(ActivityEngine.resolvedId(env: env, hour: 10, idle: true, pomodoroPhase: .focus, currentAmbient: "reading") == "sleep")
    #expect(ActivityEngine.resolvedId(env: env, hour: 23, idle: false, pomodoroPhase: .off, currentAmbient: "tea") == "nap")
    #expect(ActivityEngine.resolvedId(env: env, hour: 23, idle: false, pomodoroPhase: .focus, currentAmbient: "tea") == "focus")
    #expect(ActivityEngine.resolvedId(env: env, hour: 10, idle: false, pomodoroPhase: .focus, currentAmbient: "tea") == "focus")
    #expect(ActivityEngine.resolvedId(env: env, hour: 10, idle: false, pomodoroPhase: .rest, currentAmbient: "tea") == "break")
    #expect(ActivityEngine.resolvedId(env: env, hour: 10, idle: false, pomodoroPhase: .off, currentAmbient: "tea") == "tea")
    #expect(ActivityEngine.resolvedId(env: env, hour: 10, idle: false, pomodoroPhase: .off, currentAmbient: "bogus") == "idle")
    var noRest = env
    noRest.restAtNight = false
    #expect(ActivityEngine.resolvedId(env: noRest, hour: 23, idle: false, pomodoroPhase: .off, currentAmbient: "reading") == "reading")
    var disabled = env
    disabled.enabled = false
    #expect(ActivityEngine.resolvedId(env: disabled, hour: 10, idle: false, pomodoroPhase: .off, currentAmbient: "reading") == "idle")
    #expect(ActivityEngine.resolvedId(env: disabled, hour: 10, idle: false, pomodoroPhase: .focus, currentAmbient: "reading") == "focus")
  }
}

@Suite struct PomodoroEngineTests {
  let settings25 = PomodoroSettings(focusSec: 1500, restSec: 300, autoCycle: true)

  @Test func startAndTickCountdown() {
    let s0 = PomodoroEngine.start(settings: settings25)
    #expect(s0.phase == .focus && s0.remainingSec == 1500 && s0.totalSec == 1500 && s0.round == 1)
    let (s1, ev1) = PomodoroEngine.advance(s0, settings: settings25, seconds: 1)
    #expect(s1.remainingSec == 1499 && ev1.isEmpty)
    let (s2, ev2) = PomodoroEngine.advance(s1, settings: settings25, seconds: 1499)
    #expect(s2.phase == .rest && s2.remainingSec == 300 && s2.totalSec == 300)
    #expect(ev2 == [.focusFinished(nextRestSec: 300)])
    #expect(s2.seq == s1.seq + 1)
  }

  @Test func breakEndsIntoNextRoundOrStops() {
    let rest = PomodoroState(phase: .rest, remainingSec: 10, totalSec: 300, round: 1, seq: 3)
    let (next, ev) = PomodoroEngine.advance(rest, settings: settings25, seconds: 10)
    #expect(next.phase == .focus && next.remainingSec == 1500 && next.round == 2)
    #expect(ev == [.breakFinished(nextFocusSec: 1500, round: 2)])
    let noCycle = PomodoroSettings(focusSec: 1500, restSec: 300, autoCycle: false)
    let (done, evDone) = PomodoroEngine.advance(rest, settings: noCycle, seconds: 10)
    #expect(done.phase == .off && done.remainingSec == 0 && done.round == 0)
    #expect(evDone == [.cycleCompleted(rounds: 1)])
  }

  @Test func longAdvanceCrossesMultiplePhases() {
    let s0 = PomodoroEngine.start(settings: settings25)
    let (s1, events) = PomodoroEngine.advance(s0, settings: settings25, seconds: 1500 + 300 + 5)
    #expect(events.count == 2)
    #expect(s1.phase == .focus && s1.round == 2 && s1.remainingSec == 1495)
  }

  @Test func stopAndSkip() {
    let s0 = PomodoroEngine.start(settings: settings25)
    let (stopped, stopEv) = PomodoroEngine.stop(s0)
    #expect(stopped.phase == .off && stopped.remainingSec == 0 && stopEv == .stopped)
    let (offAgain, noneEv) = PomodoroEngine.stop(stopped)
    #expect(offAgain == stopped && noneEv == nil)
    let (rest, skipEv) = PomodoroEngine.skip(s0, settings: settings25)
    #expect(rest.phase == .rest && skipEv == [.focusFinished(nextRestSec: 300)])
    let (focus2, skipEv2) = PomodoroEngine.skip(rest, settings: settings25)
    #expect(focus2.phase == .focus && focus2.round == 2 && skipEv2 == [.breakFinished(nextFocusSec: 1500, round: 2)])
    let (unchanged, noEv) = PomodoroEngine.advance(settings0(), settings: settings25, seconds: 5)
    #expect(unchanged.phase == .off && noEv.isEmpty)
  }

  private func settings0() -> PomodoroState { PomodoroState() }

  @Test func settingsClampAndDefaults() {
    let def = PomodoroSettings.from(nil)
    #expect(def.focusSec == 1500 && def.restSec == 300 && def.autoCycle)
    var cfg = ScheduleUserConfig()
    cfg.pomodoro = PomodoroUserConfig(enabled: true, focusMin: 500, breakMin: 0, autoCycle: false)
    let clamped = PomodoroSettings.from(cfg)
    #expect(clamped.focusSec == 120 * 60)
    #expect(clamped.restSec == 1 * 60)
    #expect(!clamped.autoCycle)
  }
}

@Suite struct ReminderEngineTests {
  let cal = makeCalendar()

  @Test func parseAndNormalizeTime() {
    #expect(ReminderEngine.normalizeTime("9:05") == "09:05")
    #expect(ReminderEngine.normalizeTime("09:30") == "09:30")
    #expect(ReminderEngine.normalizeTime("23:59") == "23:59")
    #expect(ReminderEngine.parseTime("24:00") == nil)
    #expect(ReminderEngine.parseTime("12:60") == nil)
    #expect(ReminderEngine.parseTime("12:5") == nil)
    #expect(ReminderEngine.parseTime("ab:cd") == nil)
    #expect(ReminderEngine.normalizeTime(" 07:00 ") == "07:00")
  }

  @Test func normalizeDateRejectsImpossibleDates() {
    #expect(ReminderEngine.normalizeDate("2026-12-25") == "2026-12-25")
    #expect(ReminderEngine.normalizeDate("2026-02-29") == nil)
    #expect(ReminderEngine.normalizeDate("2024-02-29") == "2024-02-29")
    #expect(ReminderEngine.normalizeDate("2026-13-01") == nil)
    #expect(ReminderEngine.normalizeDate("26-12-25") == nil)
  }

  @Test func dailyDueOnlyInsideOneMinuteWindowAndOncePerSlot() {
    let item = reminder("09:30")
    let before = makeDate(2026, 12, 23, 9, 29, 59, cal: cal)
    let inside = makeDate(2026, 12, 23, 9, 30, 30, cal: cal)
    let after = makeDate(2026, 12, 23, 9, 31, 0, cal: cal)
    #expect(!ReminderEngine.isDue(item, now: before, calendar: cal))
    #expect(ReminderEngine.isDue(item, now: inside, calendar: cal))
    #expect(!ReminderEngine.isDue(item, now: after, calendar: cal))
    var fired = item
    fired.lastFiredKey = "2026-12-23 09:30"
    #expect(!ReminderEngine.isDue(fired, now: inside, calendar: cal))
    var disabled = item
    disabled.enabled = false
    #expect(!ReminderEngine.isDue(disabled, now: inside, calendar: cal))
    #expect(ReminderEngine.dueReminders([item, fired], now: inside, calendar: cal).count == 1)
  }

  @Test func onceReminderDueOnDateOnly() {
    let item = reminder("10:00", rule: "once", date: "2026-12-25")
    #expect(ReminderEngine.isDue(item, now: makeDate(2026, 12, 24, 10, 0, 10, cal: cal), calendar: cal) == false)
    #expect(ReminderEngine.isDue(item, now: makeDate(2026, 12, 25, 10, 0, 10, cal: cal), calendar: cal))
    #expect(ReminderEngine.isDue(item, now: makeDate(2026, 12, 26, 10, 0, 10, cal: cal), calendar: cal) == false)
  }

  @Test func nextFireDateAndDescriptions() {
    let item = reminder("09:30")
    let early = makeDate(2026, 12, 23, 8, 0, cal: cal)
    let late = makeDate(2026, 12, 23, 12, 0, cal: cal)
    #expect(ReminderEngine.nextFireDate(for: item, now: early, calendar: cal) == makeDate(2026, 12, 23, 9, 30, cal: cal))
    #expect(ReminderEngine.nextFireDate(for: item, now: late, calendar: cal) == makeDate(2026, 12, 24, 9, 30, cal: cal))
    #expect(ReminderEngine.nextFireDescription(for: item, now: makeDate(2026, 12, 23, 8, 0, cal: cal), calendar: cal) == "今天 09:30")
    #expect(ReminderEngine.nextFireDescription(for: item, now: late, calendar: cal) == "明天 09:30")
    var fired = item
    fired.lastFiredKey = "2026-12-23 09:30"
    #expect(ReminderEngine.nextFireDate(for: fired, now: makeDate(2026, 12, 23, 9, 30, 20, cal: cal), calendar: cal) == makeDate(2026, 12, 24, 9, 30, cal: cal))
    var off = item
    off.enabled = false
    #expect(ReminderEngine.nextFireDate(for: off, now: early, calendar: cal) == nil)
    #expect(ReminderEngine.nextFireDescription(for: off, now: early, calendar: cal) == "已关闭")
    let once = reminder("10:00", rule: "once", date: "2026-12-25")
    #expect(ReminderEngine.nextFireDate(for: once, now: makeDate(2026, 12, 24, 10, 0, cal: cal), calendar: cal) == makeDate(2026, 12, 25, 10, 0, cal: cal))
    #expect(ReminderEngine.nextFireDate(for: once, now: makeDate(2026, 12, 26, 10, 0, cal: cal), calendar: cal) == nil)
    #expect(ReminderEngine.nextFireDescription(for: once, now: makeDate(2026, 12, 26, 10, 0, cal: cal), calendar: cal) == "已结束")
  }

  @Test func fireKeyFormat() {
    let d = makeDate(2026, 12, 23, 9, 30, cal: cal)
    #expect(ReminderEngine.fireKey(for: d, calendar: cal) == "2026-12-23 09:30")
  }
}

@Suite struct ScheduleConfigTests {
  @Test func v3ConfigMigratesToV4KeepingOldFields() {
    let dir = tempDir("migrate")
    let store = ConfigStore(dir: dir)
    let v3 = """
    {
      "configVersion" : 3,
      "wallpaperTheme" : "sakura-dawn",
      "fps" : 30,
      "bubble" : { "enabled" : true, "minIntervalSec" : 20, "maxIntervalSec" : 60 },
      "agentConnector" : { "captureSummary" : true },
      "idleSec" : 90
    }
    """
    try! v3.write(to: store.fileURL, atomically: true, encoding: .utf8)
    let loaded = store.load()
    #expect(store.migratedOnLoad)
    #expect(loaded.configVersion == 5)
    #expect(loaded.wallpaperTheme == "sakura-dawn")
    #expect(loaded.fps == 30)
    #expect(loaded.bubble?.minIntervalSec == 20)
    #expect(loaded.agentConnector?.captureSummary == true)
    #expect(loaded.idleSec == 90)
    #expect(loaded.schedule == nil)
    let raw = (try? String(contentsOf: store.fileURL, encoding: .utf8)) ?? ""
    #expect(raw.contains("\"configVersion\" : 5") || raw.contains("\"configVersion\":5"))
  }

  @Test func scheduleNormalizationClampsAndDropsInvalidValues() {
    var cfg = ScheduleUserConfig()
    cfg.activities = ActivityUserConfig(
      enabled: true,
      weights: ["daze": 99, "reading": -3, "tea": 4, "nap": 2, "unknown": 5, "sleep": 9],
      restAtNight: false,
      restWhenIdle: true,
      switchMinSec: 5,
      switchMaxSec: 20
    )
    cfg.pomodoro = PomodoroUserConfig(enabled: true, focusMin: 999, breakMin: 0, autoCycle: false)
    cfg.reminders = [
      ReminderItem(id: "r-ok", text: "  喝水\n时间  ", time: "9:05", repeatRule: "daily", date: nil, enabled: true, notify: true, lastFiredKey: nil),
      ReminderItem(id: "r-once", text: "开会", time: "14:00", repeatRule: "once", date: "2026-12-25", enabled: nil, notify: nil, lastFiredKey: nil),
      ReminderItem(id: "r-bad-date", text: "缺日期", time: "14:00", repeatRule: "once", date: nil, enabled: true, notify: true, lastFiredKey: nil),
      ReminderItem(id: "r-bad-time", text: "坏时间", time: "25:00", repeatRule: "daily", date: nil, enabled: true, notify: true, lastFiredKey: nil),
      ReminderItem(id: "r-empty", text: "   ", time: "08:00", repeatRule: "daily", date: nil, enabled: true, notify: true, lastFiredKey: nil),
      ReminderItem(id: "r-key", text: "带记录", time: "08:00", repeatRule: "daily", date: nil, enabled: true, notify: true, lastFiredKey: "not-a-key"),
      ReminderItem(id: "bad id!", text: "重复 id 1", time: "07:00", repeatRule: "daily", date: nil, enabled: true, notify: true, lastFiredKey: nil),
      ReminderItem(id: "bad id!", text: "重复 id 2", time: "07:30", repeatRule: "daily", date: nil, enabled: true, notify: true, lastFiredKey: nil)
    ]
    cfg.systemNotifications = true
    let out = ScheduleConfigNormalizer.normalize(cfg)!
    #expect(out.activities?.weights == ["daze": 10, "reading": 0, "tea": 4, "nap": 2])
    #expect(out.activities?.switchMinSec == 30)
    #expect(out.activities?.switchMaxSec == 30)
    #expect(out.activities?.restAtNight == false)
    #expect(out.pomodoro?.focusMin == 120)
    #expect(out.pomodoro?.breakMin == 1)
    #expect(out.pomodoro?.autoCycle == false)
    let list = out.reminders ?? []
    #expect(list.count == 5)
    #expect(list[0].text == "喝水 时间")
    #expect(list[0].time == "09:05")
    #expect(list[1].repeatRule == "once" && list[1].date == "2026-12-25")
    #expect(list[2].lastFiredKey == nil)
    #expect(list[3].id.hasPrefix("r-auto-") && list[4].id.hasPrefix("r-auto-"))
    #expect(list[3].id != list[4].id)
    #expect(list.allSatisfy { $0.id.count <= 48 })
    #expect(out.systemNotifications == true)
  }

  @Test func reminderLimitAndEnabledDefaults() {
    var cfg = ScheduleUserConfig()
    cfg.reminders = (0..<80).map { ReminderItem(id: "r-\($0)", text: "提醒 \($0)", time: "08:00", repeatRule: "daily", date: nil, enabled: nil, notify: nil, lastFiredKey: nil) }
    let out = ScheduleConfigNormalizer.normalize(cfg)!
    #expect(out.reminders?.count == ScheduleDefaults.maxReminders)
    #expect(ReminderEngine.isEnabled(out.reminders![0]))
    #expect(ScheduleConfigNormalizer.normalize(ScheduleUserConfig()) == nil)
  }

  @Test func scheduleRoundTripPersists() {
    let dir = tempDir("roundtrip")
    let store = ConfigStore(dir: dir)
    var cfg = store.load()
    cfg.schedule = ScheduleUserConfig(
      activities: ActivityUserConfig(enabled: true, weights: ["reading": 2], restAtNight: true, restWhenIdle: false, switchMinSec: 60, switchMaxSec: 120),
      pomodoro: PomodoroUserConfig(enabled: false, focusMin: 30, breakMin: 10, autoCycle: true),
      reminders: [ReminderItem(id: "r-1", text: "站起来活动一下", time: "15:00", repeatRule: "daily", date: nil, enabled: true, notify: true, lastFiredKey: nil)],
      systemNotifications: false
    )
    _ = store.save(cfg)
    let loaded = store.load()
    #expect(loaded.configVersion == 5)
    #expect(loaded.schedule?.activities?.weights?["reading"] == 2)
    #expect(loaded.schedule?.pomodoro?.focusMin == 30)
    #expect(loaded.schedule?.reminders?.first?.text == "站起来活动一下")
    #expect(loaded.schedule?.reminders?.first?.lastFiredKey == nil)
    #expect(loaded.schedule?.effectiveWeights["reading"] == 2)
    #expect(loaded.schedule?.effectiveWeights["daze"] == ScheduleDefaults.weights["daze"])
    #expect(loaded.schedule?.pomodoroSettings.focusSec == 1800)
  }

  @Test func presentationFormatsRemainingTime() {
    #expect(SchedulePresentation.remainingText(1500) == "25:00")
    #expect(SchedulePresentation.remainingText(59) == "00:59")
    #expect(SchedulePresentation.remainingText(0) == "00:00")
    #expect(SchedulePresentation.remainingText(-5) == "00:00")
    #expect(SchedulePresentation.phaseTitle(.focus) == "专注中")
    #expect(SchedulePresentation.phaseTitle(.rest) == "休息中")
    #expect(SchedulePresentation.phaseTitle(.off) == "未开启")
  }
}
