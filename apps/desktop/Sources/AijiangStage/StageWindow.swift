import Cocoa

/// 桌面层透明舞台窗口：位于系统壁纸之上、Finder 桌面图标之下，不抢焦点、不接受键盘输入。
final class StageWindow: NSWindow {
  init(frame: NSRect, floating: Bool = false) {
    super.init(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
    isOpaque = false
    backgroundColor = .clear
    hasShadow = false
    ignoresMouseEvents = true
    isMovable = false
    isMovableByWindowBackground = false
    acceptsMouseMovedEvents = false
    animationBehavior = .none
    isReleasedWhenClosed = false
    title = StageInfo.stageName
    // ADR-0001：默认 kCGDesktopWindowLevel 之上、Finder 桌面图标层之下；
    // --level floating 仅作测量/截图对照（层级 3，与 M0 浮窗原型一致）。
    if floating {
      level = NSWindow.Level(rawValue: 3)
    } else {
      level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
    }
    collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
  }

  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}
