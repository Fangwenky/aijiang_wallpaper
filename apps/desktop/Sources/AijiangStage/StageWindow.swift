import Cocoa

/// 桌面层透明舞台窗口：位于系统壁纸之上、Finder 桌面图标之下，不抢焦点、不接受键盘输入。
final class StageWindow: NSWindow {
  init(frame: NSRect, floating: Bool = false, opaque: Bool = false, opaqueBackground: NSColor = .black) {
    super.init(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
    isOpaque = opaque
    backgroundColor = opaque ? opaqueBackground : .clear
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
    level = StageWindow.level(floating: floating)
    collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
  }

  static func level(floating: Bool) -> NSWindow.Level {
    if floating { return NSWindow.Level(rawValue: 3) }
    return NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
  }

  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}
