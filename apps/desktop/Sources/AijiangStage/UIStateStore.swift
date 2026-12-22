import Foundation

/// UI 偏好（首次引导是否完成等），独立于 config.json（schema v3 保持不变）。
/// 默认位置：~/Library/Application Support/Aijiang/ui-state.json（目录 0700、文件 0600、原子写）。
struct UIState: Codable, Equatable {
  var onboardingVersion: Int?
  var completedAt: String?
  var skipped: Bool?
}

enum UIStateStoreError: Error, CustomStringConvertible {
  case io(String)
  var description: String {
    switch self { case .io(let m): return m }
  }
}

final class UIStateStore {
  static let currentOnboardingVersion = 1
  let dir: URL
  let fileURL: URL

  init(dir: URL) {
    self.dir = dir.standardizedFileURL
    self.fileURL = self.dir.appendingPathComponent("ui-state.json")
  }

  convenience init(configStore: ConfigStore) {
    self.init(dir: configStore.dir)
  }

  func ensureDir() {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
  }

  func load() -> UIState {
    guard let data = try? Data(contentsOf: fileURL) else { return UIState() }
    guard let st = try? JSONDecoder().decode(UIState.self, from: data) else { return UIState() }
    return st
  }

  var needsOnboarding: Bool {
    (load().onboardingVersion ?? 0) < Self.currentOnboardingVersion
  }

  var fileExists: Bool { FileManager.default.fileExists(atPath: fileURL.path) }

  @discardableResult
  func markOnboardingCompleted(skipped: Bool, date: Date = Date()) -> Bool {
    ensureDir()
    let fmt = ISO8601DateFormatter()
    fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    var st = load()
    st.onboardingVersion = Self.currentOnboardingVersion
    st.completedAt = fmt.string(from: date)
    st.skipped = skipped
    do {
      let enc = JSONEncoder()
      enc.outputFormatting = [.prettyPrinted, .sortedKeys]
      let data = try enc.encode(st)
      try data.write(to: fileURL, options: .atomic)
      try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
      return true
    } catch {
      return false
    }
  }

  func resetOnboarding() {
    try? FileManager.default.removeItem(at: fileURL)
  }
}
