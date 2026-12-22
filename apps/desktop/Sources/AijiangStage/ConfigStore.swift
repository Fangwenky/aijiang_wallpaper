import Foundation

struct BubbleUserConfig: Codable {
  var enabled: Bool?
  var minIntervalSec: Int?
  var maxIntervalSec: Int?
  var cooldownSec: Int?
  var durationMs: Int?
  var clickCooldownSec: Double?
}

struct UserConfig: Codable {
  var characterPack: String?
  var renderer: String?
  var fps: Int?
  var idleSec: Int?
  /// 气泡频率/冷却配置（可配置；CLI 测试/临时选项可覆盖）
  var bubble: BubbleUserConfig?
}

/// 用户配置：~/Library/Application Support/Aijiang/config.json（无密钥、无遥测字段）。
final class ConfigStore {
  let dir: URL
  let fileURL: URL

  init() {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
    dir = base.appendingPathComponent("Aijiang", isDirectory: true)
    fileURL = dir.appendingPathComponent("config.json")
  }

  func load() -> UserConfig {
    guard let data = try? Data(contentsOf: fileURL), let cfg = try? JSONDecoder().decode(UserConfig.self, from: data) else {
      return UserConfig()
    }
    return cfg
  }

  /// 独立台词包覆盖文件：~/Library/Application Support/Aijiang/dialogue.json（可选）
  var dialogueOverrideURL: URL {
    dir.appendingPathComponent("dialogue.json")
  }

  var affectionDBURL: URL {
    dir.appendingPathComponent("affection.sqlite")
  }

  /// 确保应用数据目录权限收紧为 0700（即使目录已存在）。
  func ensureDirPermissions() {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
  }

  func save(_ cfg: UserConfig) {
    do {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      let enc = JSONEncoder()
      enc.outputFormatting = [.prettyPrinted, .sortedKeys]
      let data = try enc.encode(cfg)
      try data.write(to: fileURL, options: .atomic)
      try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    } catch {
      FileHandle.standardError.write("config save failed: \(error)\n".data(using: .utf8)!)
    }
  }
}
