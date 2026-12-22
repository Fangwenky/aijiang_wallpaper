// 测试辅助：临时隐藏/恢复用户的常规应用（仅 M0 截图与层级验证使用；不修改任何应用数据）
// apps list | apps hide | apps restore
import AppKit
import Foundation

let stateFile = "/tmp/m0-hidden-apps.json"
let a = CommandLine.arguments
let cmd = a.count > 1 ? a[1] : "list"
let excluded = Set(["Finder", "访达", "Dock", "Window Server", "loginwindow", "SystemUIServer", "Control Center", "Spotlight", "Notification Center", "TextInputMenuAgent", "WallpaperAgent", "Electron", "AijiangM0"])

func regularApps() -> [NSRunningApplication] {
  return NSWorkspace.shared.runningApplications.filter { app in
    guard app.activationPolicy != .prohibited, !app.isTerminated, let name = app.localizedName else { return false }
    if excluded.contains(name) { return false }
    if let bid = app.bundleIdentifier, bid.hasPrefix("com.apple.") { return false }
    return true
  }
}

if cmd == "list" {
  for app in regularApps() {
    print(app.processIdentifier, app.localizedName ?? "?", app.bundleIdentifier ?? "?", app.isHidden)
  }
} else if cmd == "hide" {
  var saved: [[String: Any]] = []
  if let old = try? Data(contentsOf: URL(fileURLWithPath: stateFile)),
     let arr = try? JSONSerialization.jsonObject(with: old) as? [[String: Any]] {
    saved = arr
  }
  let known = Set(saved.compactMap { $0["pid"] as? Int32 })
  var n = 0
  for app in regularApps() {
    if !known.contains(app.processIdentifier) && !app.isHidden {
      saved.append(["pid": app.processIdentifier, "name": app.localizedName ?? "?", "bundle": app.bundleIdentifier ?? "?"])
    }
    if !app.isHidden {
      app.hide()
      n += 1
    }
  }
  let data = try! JSONSerialization.data(withJSONObject: saved)
  try! data.write(to: URL(fileURLWithPath: stateFile))
  print("hide-called", n, "tracked", saved.count)
} else if cmd == "restore" {
  guard let data = try? Data(contentsOf: URL(fileURLWithPath: stateFile)),
        let saved = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
    print("no state file")
    exit(0)
  }
  var n = 0
  for item in saved {
    if let pid = item["pid"] as? Int32 {
      if let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated {
        app.unhide()
        n += 1
      }
    }
  }
  try? FileManager.default.removeItem(atPath: stateFile)
  print("restored", n)
} else {
  print("usage: apps list|hide|restore")
}
