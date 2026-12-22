// 测试辅助：在指定显示器（或主屏）创建一个不透明全屏覆盖窗口，用于验证舞台被遮挡时自动暂停。
// 用法：cover <displayID|main> <seconds> [r g b]
import Cocoa

let args = CommandLine.arguments
let target = args.count > 1 ? args[1] : "main"
let seconds = args.count > 2 ? (Double(args[2]) ?? 10) : 10
let r = args.count > 4 ? (Double(args[3]) ?? 0.12) : 0.12
let g = args.count > 4 ? (Double(args[4]) ?? 0.2) : 0.2
let b = args.count > 4 ? (Double(args[5]) ?? 0.35) : 0.35

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
var screen: NSScreen?
if target == "main" {
  screen = NSScreen.main
} else if let id = UInt32(target) {
  screen = NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id }
}
guard let s = screen ?? NSScreen.main else { exit(2) }
let w = NSWindow(contentRect: s.frame, styleMask: [.borderless], backing: .buffered, defer: false)
w.isOpaque = true
w.backgroundColor = NSColor(calibratedRed: r, green: g, blue: b, alpha: 1)
w.hasShadow = false
w.ignoresMouseEvents = true
w.level = NSWindow.Level(rawValue: 0)
w.collectionBehavior = [.canJoinAllSpaces, .stationary]
w.orderFrontRegardless()
w.setFrame(s.frame, display: true)
print("cover display=\(s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] ?? "?") frame=\(NSStringFromRect(s.frame)) seconds=\(seconds)")
fflush(stdout)
DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
  w.orderOut(nil)
  w.close()
  NSApp.terminate(nil)
}
app.run()
