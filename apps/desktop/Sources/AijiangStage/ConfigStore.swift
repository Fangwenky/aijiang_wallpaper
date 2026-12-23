import Foundation

struct BubbleUserConfig: Codable, Equatable {
  var enabled: Bool?
  var minIntervalSec: Int?
  var maxIntervalSec: Int?
  var cooldownSec: Int?
  var durationMs: Int?
  var clickCooldownSec: Double?
}

struct AgentConnectorUserConfig: Codable, Equatable {
  /// 是否允许采集可选 summary（默认关闭；PLAN 7.4 隐私默认）。
  var captureSummary: Bool?
  /// Agent 任务完成时的好感度经验（默认 10）。
  var doneXp: Int?
}

struct UserConfig: Codable, Equatable {
  static let currentVersion = 5

  var configVersion: Int?
  var characterPack: String?
  /// 用户是否在界面/菜单中显式选择过角色（true 时即使选回内置占位角色也尊重选择；缺省为自动选择）
  var characterPackExplicit: Bool?
  /// 自绘壁纸主题 id（schema v3；缺省使用默认主题 sunlit-study；旧值 aurora-night 自动迁移）
  var wallpaperTheme: String?
  var renderer: String?
  var fps: Int?
  var idleSec: Int?
  /// 气泡频率/冷却配置（可配置；CLI 测试/临时选项可覆盖）
  var bubble: BubbleUserConfig?
  /// 台词包覆盖文件（绝对路径，JSON）；未设置时回退旧版 App Support/dialogue.json
  var dialoguePath: String?
  /// Agent 连接器隐私/经验配置
  var agentConnector: AgentConnectorUserConfig?
  /// 迭代 8：日程（活动/番茄钟/定时提醒；schema v4）
  var schedule: ScheduleUserConfig?
  /// 迭代 10：LLM 对话增强（schema v5；只存非敏感配置，API Key 只进 Keychain，绝不写入本文件）
  var llm: LLMUserConfig?
}

/// 用户配置：~/Library/Application Support/Aijiang/config.json（无密钥、无遥测字段）。
/// 所有读写都经过 ConfigStore 校验/迁移（schemaVersion 5），目录 0700、文件 0600、原子写。
/// schema v5：新增 llm（Base URL/模型/开关/频率/人设/温度）；API Key 只存 macOS Keychain，永不进入 config.json。
final class ConfigStore {
  static let currentVersion = UserConfig.currentVersion
  let dir: URL
  let fileURL: URL
  private(set) var lastLoadError: String?
  private(set) var migratedOnLoad = false

  init(dir: URL? = nil) {
    if let dir = dir {
      self.dir = dir.standardizedFileURL
    } else {
      let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
      self.dir = base.appendingPathComponent("Aijiang", isDirectory: true)
    }
    self.fileURL = self.dir.appendingPathComponent("config.json")
  }

  /// 独立台词包覆盖文件（旧版兼容）：~/Library/Application Support/Aijiang/dialogue.json（可选）
  var dialogueOverrideURL: URL {
    dir.appendingPathComponent("dialogue.json")
  }

  var affectionDBURL: URL {
    dir.appendingPathComponent("affection.sqlite")
  }

  /// 用户本地角色包根目录（~/Library/Application Support/Aijiang/characters/，0700）。
  var charactersDirURL: URL {
    dir.appendingPathComponent("characters", isDirectory: true)
  }

  /// 本地角色包大图预缩放缓存根目录（~/Library/Application Support/Aijiang/cache/characters/，0700）。
  var charactersCacheDirURL: URL {
    dir.appendingPathComponent("cache", isDirectory: true).appendingPathComponent("characters", isDirectory: true)
  }

  /// 确保应用数据目录权限收紧为 0700（即使目录已存在）。
  func ensureDirPermissions() {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
  }

  static func normalize(_ input: UserConfig) -> UserConfig {
    var c = input
    c.configVersion = currentVersion
    if let pack = c.characterPack {
      let t = pack.trimmingCharacters(in: .whitespacesAndNewlines)
      c.characterPack = (!t.isEmpty && t.count <= 128) ? t : nil
    }
    if c.characterPack == nil { c.characterPackExplicit = nil }
    if let theme = c.wallpaperTheme {
      let t = theme.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      // 旧主题 id（如 aurora-night）自动迁移到当前默认主题；未知值回退默认（nil）
      c.wallpaperTheme = WallpaperTheme.canonicalID(t)
    }
    if let r = c.renderer {
      let allowed: Set<String> = ["auto", "css", "pixi", "canvas"]
      let t = r.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      c.renderer = allowed.contains(t) ? t : nil
    }
    if let fps = c.fps { c.fps = max(1, min(60, fps)) }
    if let idle = c.idleSec { c.idleSec = max(1, min(86400, idle)) }
    if var b = c.bubble {
      if let v = b.minIntervalSec { b.minIntervalSec = max(1, min(3600, v)) }
      if let v = b.maxIntervalSec { b.maxIntervalSec = max(1, min(7200, v)) }
      if let minV = b.minIntervalSec, let maxV = b.maxIntervalSec, maxV < minV {
        b.maxIntervalSec = minV
      }
      if let v = b.cooldownSec { b.cooldownSec = max(0, min(3600, v)) }
      if let v = b.durationMs { b.durationMs = max(800, min(20000, v)) }
      if let v = b.clickCooldownSec { b.clickCooldownSec = max(0.0, min(60.0, v)) }
      c.bubble = b
    }
    if let raw = c.dialoguePath {
      let expanded = (raw as NSString).expandingTildeInPath.trimmingCharacters(in: .whitespacesAndNewlines)
      let invalid = expanded.isEmpty || expanded.count > 1024 || !expanded.hasPrefix("/") || expanded.contains("\0") || expanded.contains("\n") || (expanded as NSString).pathExtension.lowercased() != "json"
      c.dialoguePath = invalid ? nil : (expanded as NSString).standardizingPath
    }
    if var a = c.agentConnector {
      if let v = a.doneXp { a.doneXp = max(0, min(100, v)) }
      c.agentConnector = a
    }
    c.schedule = ScheduleConfigNormalizer.normalize(c.schedule)
    c.llm = LLMConfigNormalizer.normalize(c.llm)
    return c
  }

  func load() -> UserConfig {
    lastLoadError = nil
    migratedOnLoad = false
    guard FileManager.default.fileExists(atPath: fileURL.path) else {
      return Self.normalize(UserConfig())
    }
    guard let data = try? Data(contentsOf: fileURL) else {
      lastLoadError = "unreadable"
      return Self.normalize(UserConfig())
    }
    guard let decoded = try? JSONDecoder().decode(UserConfig.self, from: data) else {
      // 不覆盖损坏/不可解析的用户文件，避免丢失现场；本次使用默认配置运行
      lastLoadError = "invalid-json"
      return Self.normalize(UserConfig())
    }
    let normalized = Self.normalize(decoded)
    if normalized != decoded {
      migratedOnLoad = true
      _ = save(normalized)
    }
    return normalized
  }

  @discardableResult
  func save(_ cfg: UserConfig) -> UserConfig {
    let normalized = Self.normalize(cfg)
    ensureDirPermissions()
    do {
      let enc = JSONEncoder()
      enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
      let data = try enc.encode(normalized)
      try data.write(to: fileURL, options: .atomic)
      try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    } catch {
      FileHandle.standardError.write("config save failed: \(error)\n".data(using: .utf8)!)
    }
    return normalized
  }
}
