// 列出窗口层级（CoreGraphics）：用于核对舞台窗口是否在桌面层、图标层之下，以及全屏/浮窗遮挡关系。
import CoreGraphics
import Foundation

let args = CommandLine.arguments
let all = args.contains("--all")
let opts: CGWindowListOption = all ? [.optionAll] : [.optionOnScreenOnly]
guard let list = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]] else {
  FileHandle.standardError.write("winlist: failed\n".data(using: .utf8)!)
  exit(1)
}
var rows: [[String: Any]] = []
for w in list {
  let b = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
  rows.append([
    "onscreen": w[kCGWindowIsOnscreen as String] as? Bool ?? false,
    "owner": w[kCGWindowOwnerName as String] as? String ?? "?",
    "pid": w[kCGWindowOwnerPID as String] as? Int ?? 0,
    "number": w[kCGWindowNumber as String] as? Int ?? 0,
    "layer": w[kCGWindowLayer as String] as? Int ?? 0,
    "alpha": w[kCGWindowAlpha as String] as? Double ?? 0,
    "x": b["X"] as? Double ?? 0,
    "y": b["Y"] as? Double ?? 0,
    "w": b["Width"] as? Double ?? 0,
    "h": b["Height"] as? Double ?? 0,
    "name": w[kCGWindowName as String] as? String ?? ""
  ])
}
let data = try! JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys])
FileHandle.standardOutput.write(data)
