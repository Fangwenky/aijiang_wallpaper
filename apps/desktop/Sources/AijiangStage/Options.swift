import Foundation

struct LaunchOptions {
  var stageDir: String?
  var character: String?
  var renderer: String?
  var fps: Int = 30
  var idleSec: Int = 60
  var statsPath: String?
  var label: String = "stage"
  var duration: Double?
  var startDisabled = false
  var simulateBattery = false
  var simulateLock = false
  var simulateIdle = false
  var noHotkeys = false
  var noTray = false
  var simClickDelay: Double?
  var remoteNavTestDelay: Double?
  var layout: String = "default"
  var pixiResolution: Double?
  var canvasResolution: Double?
  var ignoreBattery = false
  var ignoreOcclusion = false
  var level = "desktop"
  var displayFilter: String?
  var verbose = false
  // 迭代 2：气泡配置（CLI 覆盖 config.json / 台词包）
  var bubbleMinSec: Int?
  var bubbleMaxSec: Int?
  var bubbleCooldownSec: Int?
  var bubbleDurationMs: Int?
  var bubbleClickCooldownSec: Double?
  var noBubble = false
  var dialoguePath: String?
  // 迭代 2：好感度与测试钩子
  var affectionDb: String?
  var resetAffection = false
  var clickXP: Int?
  var companionIntervalSec: Int?
  var companionXP: Int?
  var simClickCount = 1
  var simClickInterval: Double = 0.25
  var noVideo = false
  // 迭代 3：配置优先级（显式 CLI 覆盖 config.json）、连接器路径与设置窗口测试入口
  var fpsExplicit = false
  var idleSecExplicit = false
  var rendererExplicit = false
  var agentHome: String?
  var openSettings = false
  var settingsSelfTest = false
  // 迭代 4：自绘壁纸层形态与主题（wallpaper-mode overlay 仅内部对照；默认 self-drawn）
  var wallpaperMode = "self-drawn"
  var wallpaperTheme: String?
  var wallpaperSelfTest = false
  // 迭代 5：本地角色包目录（默认 ~/Library/Application Support/Aijiang/characters/）与大图预缩放缓存
  var charactersDir: String?
  var charactersCacheDir: String?
  var packCacheEdge: Int = 1600
  // 迭代 6：UI 改版（首次引导/设置页/菜单）测试钩子与独立配置目录
  var configDir: String?
  var noOnboarding = false
  var showOnboarding = false
  var onboardingSelfTest = false
  var onboardingStep: Int = 0
  var settingsPage: String?
  /// 截图/目检辅助：仅显式传参时临时加高设置窗口（默认仍为 920×620，最小 820×560）
  var settingsWindowHeight: Double?
  /// 截图/目检辅助：展开「隐私与数据」页的完整说明折叠（默认仍为折叠态）
  var settingsExpandPrivacy = false
  var menuSelfTest = false
  var showMenu = false
  // 迭代 7：壁纸视觉层（HUD / 气泡 / 升级卡）应用内测试钩子（不注入 OS 输入、不新建窗口）
  var simulateAgentState: String?
  var simulateAgentDelay: Double = 2.0
  var simulateAgentLabel: String = ""
  var simulateAgentSource: String = "claude-code"
  var simulateAgentCount: Int = 1
  var simulateAgentSessions: Int?
  var simulateBubbleCategory: String?
  var simulateBubbleDelay: Double = 2.5
  // 迭代 8：日程（活动/番茄钟/提醒）应用内测试钩子与自检
  var simulateActivity: String?
  var simulateActivityDelay: Double = 2.5
  var simulatePomodoro: String?
  var simulatePomodoroDelay: Double = 2.5
  var simulateReminderText: String?
  var simulateReminderDelay: Double = 2.5
  var scheduleSelfTest = false
  // 迭代 10：LLM 对话增强（应用内自检可用隔离的 Keychain Service，避免碰用户真实 Key）
  var llmKeychainService: String?
  // v0.3 迭代 2：Metal 场景壁纸（引擎对照/品质档位/静帧时间/小时与 reduce-motion 模拟/截图与指标）
  var sceneEngine: String?
  var sceneQuality: String?
  var sceneTime: Double?
  var simulateHour: Double?
  var simulateReduceMotion = false
  var wallpaperSnapshot: String?
  var sceneMetrics: String?

  static func parse(_ argv: [String]) -> LaunchOptions {
    var o = LaunchOptions()
    var i = 1
    func takeValue(_ inline: String?) -> String? {
      if let inline = inline { return inline }
      if i + 1 < argv.count {
        i += 1
        return argv[i]
      }
      return nil
    }
    while i < argv.count {
      let arg = argv[i]
      guard arg.hasPrefix("--") else {
        i += 1
        continue
      }
      let body = String(arg.dropFirst(2))
      let parts = body.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
      let key = String(parts[0])
      let inline: String? = parts.count > 1 ? String(parts[1]) : nil
      switch key {
      case "stage-dir": o.stageDir = takeValue(inline)
      case "character": o.character = takeValue(inline)
      case "renderer":
        o.renderer = takeValue(inline)
        o.rendererExplicit = true
      case "fps":
        if let v = takeValue(inline).flatMap(Int.init) { o.fps = v; o.fpsExplicit = true }
      case "idle-sec":
        if let v = takeValue(inline).flatMap(Int.init) { o.idleSec = v; o.idleSecExplicit = true }
      case "stats": o.statsPath = takeValue(inline)
      case "label": o.label = takeValue(inline) ?? "stage"
      case "duration":
        if let v = takeValue(inline).flatMap(Double.init) { o.duration = v }
      case "simclick":
        if let v = takeValue(inline).flatMap(Double.init) { o.simClickDelay = v }
      case "test-remote-nav":
        if let v = takeValue(inline).flatMap(Double.init) { o.remoteNavTestDelay = v }
      case "layout": o.layout = takeValue(inline) ?? "default"
      case "level": o.level = takeValue(inline) ?? "desktop"
      case "display": o.displayFilter = takeValue(inline)
      case "pixi-res":
        if let v = takeValue(inline).flatMap(Double.init) { o.pixiResolution = v }
      case "canvas-res":
        if let v = takeValue(inline).flatMap(Double.init) { o.canvasResolution = v }
      case "bubble-min":
        if let v = takeValue(inline).flatMap(Int.init) { o.bubbleMinSec = v }
      case "bubble-max":
        if let v = takeValue(inline).flatMap(Int.init) { o.bubbleMaxSec = v }
      case "bubble-cooldown":
        if let v = takeValue(inline).flatMap(Int.init) { o.bubbleCooldownSec = v }
      case "bubble-duration":
        if let v = takeValue(inline).flatMap(Int.init) { o.bubbleDurationMs = v }
      case "bubble-click-cooldown":
        if let v = takeValue(inline).flatMap(Double.init) { o.bubbleClickCooldownSec = v }
      case "no-bubble": o.noBubble = true
      case "dialogue": o.dialoguePath = takeValue(inline)
      case "affection-db": o.affectionDb = takeValue(inline)
      case "reset-affection": o.resetAffection = true
      case "click-xp":
        if let v = takeValue(inline).flatMap(Int.init) { o.clickXP = v }
      case "companion-interval":
        if let v = takeValue(inline).flatMap(Int.init) { o.companionIntervalSec = v }
      case "companion-xp":
        if let v = takeValue(inline).flatMap(Int.init) { o.companionXP = v }
      case "simclick-count":
        if let v = takeValue(inline).flatMap(Int.init) { o.simClickCount = max(1, min(200, v)) }
      case "simclick-interval":
        if let v = takeValue(inline).flatMap(Double.init) { o.simClickInterval = max(0.05, v) }
      case "no-video": o.noVideo = true
      case "agent-home": o.agentHome = takeValue(inline)
      case "open-settings": o.openSettings = true
      case "settings-selftest": o.settingsSelfTest = true
      case "settings-selftest-redesign": o.settingsSelfTest = true
      case "settings-page": o.settingsPage = takeValue(inline)
      case "settings-window-height":
        if let v = takeValue(inline).flatMap(Double.init) { o.settingsWindowHeight = max(560, min(1600, v)) }
      case "settings-expand-privacy": o.settingsExpandPrivacy = true
      case "config-dir": o.configDir = takeValue(inline)
      case "no-onboarding": o.noOnboarding = true
      case "show-onboarding": o.showOnboarding = true
      case "onboarding-selftest": o.onboardingSelfTest = true
      case "onboarding-step":
        if let v = takeValue(inline).flatMap(Int.init) { o.onboardingStep = max(0, min(4, v)) }
      case "menu-selftest": o.menuSelfTest = true
      case "show-menu": o.showMenu = true
      case "simulate-agent": o.simulateAgentState = takeValue(inline)
      case "simulate-agent-delay":
        if let v = takeValue(inline).flatMap(Double.init) { o.simulateAgentDelay = max(0.2, min(60, v)) }
      case "simulate-agent-label": o.simulateAgentLabel = takeValue(inline) ?? ""
      case "simulate-agent-source": o.simulateAgentSource = takeValue(inline) ?? "claude-code"
      case "simulate-agent-count":
        if let v = takeValue(inline).flatMap(Int.init) { o.simulateAgentCount = max(1, min(99, v)) }
      case "simulate-agent-sessions":
        if let v = takeValue(inline).flatMap(Int.init) { o.simulateAgentSessions = max(1, min(99, v)) }
      case "simulate-bubble": o.simulateBubbleCategory = takeValue(inline)
      case "simulate-bubble-delay":
        if let v = takeValue(inline).flatMap(Double.init) { o.simulateBubbleDelay = max(0.2, min(60, v)) }
      case "simulate-activity": o.simulateActivity = takeValue(inline)
      case "simulate-activity-delay":
        if let v = takeValue(inline).flatMap(Double.init) { o.simulateActivityDelay = max(0.2, min(60, v)) }
      case "simulate-pomodoro": o.simulatePomodoro = takeValue(inline)
      case "simulate-pomodoro-delay":
        if let v = takeValue(inline).flatMap(Double.init) { o.simulatePomodoroDelay = max(0.2, min(60, v)) }
      case "simulate-reminder": o.simulateReminderText = takeValue(inline)
      case "simulate-reminder-delay":
        if let v = takeValue(inline).flatMap(Double.init) { o.simulateReminderDelay = max(0.2, min(60, v)) }
      case "schedule-selftest": o.scheduleSelfTest = true
      case "llm-keychain-service": o.llmKeychainService = takeValue(inline)
      case "wallpaper-mode": o.wallpaperMode = (takeValue(inline) ?? "self-drawn").lowercased()
      case "wallpaper-theme": o.wallpaperTheme = takeValue(inline)
      case "wallpaper-selftest": o.wallpaperSelfTest = true
      case "wallpaper-snapshot": o.wallpaperSnapshot = takeValue(inline)
      case "scene-metrics": o.sceneMetrics = takeValue(inline)
      case "scene-engine": o.sceneEngine = takeValue(inline)?.lowercased()
      case "scene-quality": o.sceneQuality = takeValue(inline)?.uppercased()
      case "scene-time":
        if let v = takeValue(inline).flatMap(Double.init) { o.sceneTime = v }
      case "simulate-hour":
        if let v = takeValue(inline).flatMap(Double.init) {
          o.simulateHour = ((v.truncatingRemainder(dividingBy: 24)) + 24).truncatingRemainder(dividingBy: 24)
        }
      case "simulate-reduce-motion": o.simulateReduceMotion = true
      case "characters-dir": o.charactersDir = takeValue(inline)
      case "characters-cache-dir": o.charactersCacheDir = takeValue(inline)
      case "pack-cache-edge":
        if let v = takeValue(inline).flatMap(Int.init) { o.packCacheEdge = max(256, min(4096, v)) }
      case "start-disabled": o.startDisabled = true
      case "simulate-battery": o.simulateBattery = true
      case "simulate-lock": o.simulateLock = true
      case "simulate-idle": o.simulateIdle = true
      case "ignore-battery": o.ignoreBattery = true
      case "ignore-occlusion": o.ignoreOcclusion = true
      case "no-hotkeys": o.noHotkeys = true
      case "no-tray": o.noTray = true
      case "verbose": o.verbose = true
      default: break
      }
      i += 1
    }
    return o
  }

  var rendererRequested: String { renderer ?? "auto" }
}
