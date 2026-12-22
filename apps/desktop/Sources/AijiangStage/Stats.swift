import Foundation

/// 轻量 JSONL 统计/事件日志（仅在 --stats 指定时写盘；不采集任何用户内容）。
final class StatsLogger {
  private let path: String?
  private let queue = DispatchQueue(label: "dev.aijiang.stats")

  init(path: String?) {
    self.path = path
    guard let p = path else { return }
    let dir = URL(fileURLWithPath: p).deletingLastPathComponent()
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    if !FileManager.default.fileExists(atPath: p) {
      FileManager.default.createFile(atPath: p, contents: nil)
    }
  }

  func write(_ kind: String, _ fields: [String: Any] = [:]) {
    guard let path = path else { return }
    var obj: [String: Any] = fields
    obj["kind"] = kind
    obj["t"] = Int(Date().timeIntervalSince1970 * 1000)
    guard JSONSerialization.isValidJSONObject(obj), let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) else { return }
    var line = data
    line.append(0x0A)
    queue.sync {
      guard let handle = FileHandle(forWritingAtPath: path) else { return }
      handle.seekToEndOfFile()
      handle.write(line)
      try? handle.close()
    }
  }
}
