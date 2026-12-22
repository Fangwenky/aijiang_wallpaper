// AI 酱壁纸引擎 · M0 对比原型：原生 Swift 舞台进程 + WKWebView 渲染（桌面层透明窗口）
// 目的：与 Electron 原型在相同渲染页面（src/stage/stage.html）下对比 CPU / 内存 / 窗口层级行为。
// 只用于 M0 对比，不是产品实现。
import Cocoa
import WebKit

let args = CommandLine.arguments
func arg(_ name: String, _ def: String) -> String {
  if let i = args.firstIndex(of: "--" + name), i + 1 < args.count { return args[i + 1] }
  return def
}
let statsPath = arg("stats", "")
let label = arg("label", "native")
let fpsTarget = Int(arg("fps", "30")) ?? 30
let stageDir = URL(fileURLWithPath: arg("stage", FileManager.default.currentDirectoryPath + "/../m0-electron/src/stage"), isDirectory: true)
let levelArg = arg("level", "desktop")
let frameArg = arg("frame", "")
let stageHtml = stageDir.appendingPathComponent("stage.html")

func writeLine(_ obj: [String: Any]) {
  guard !statsPath.isEmpty, let data = try? JSONSerialization.data(withJSONObject: obj),
        let line = String(data: data, encoding: .utf8) else { return }
  let url = URL(fileURLWithPath: statsPath)
  if !FileManager.default.fileExists(atPath: statsPath) { FileManager.default.createFile(atPath: statsPath, contents: nil) }
  if let h = try? FileHandle(forWritingTo: url) {
    h.seekToEndOfFile()
    h.write((line + "\n").data(using: .utf8)!)
    try? h.close()
  }
}

final class AppDelegate: NSObject, NSApplicationDelegate, WKScriptMessageHandler {
  var window: NSWindow!
  var webView: WKWebView!
  var frames = 0
  var lastFrames = 0
  var timer: Timer?
  var fpsTimer: Timer?

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.accessory)
    let screen = NSScreen.main!
    var frame = screen.frame
    if !frameArg.isEmpty {
      let p = frameArg.split(separator: ",").map { Double($0) ?? 0 }
      if p.count == 4 { frame = NSRect(x: p[0], y: p[1], width: p[2], height: p[3]) }
    }
    let levelRaw = Int(CGWindowLevelForKey(.desktopWindow))
    let level = levelArg == "floating" ? NSWindow.Level(rawValue: 3) : NSWindow.Level(rawValue: levelRaw + 1)
    writeLine(["kind": "meta", "label": label, "shell": "native-wkwebview", "windowLevel": Int(level.rawValue), "cgDesktopWindowLevel": levelRaw, "cgDesktopIconLevel": Int(CGWindowLevelForKey(.desktopIconWindow)), "screen": NSStringFromRect(frame), "backingScale": screen.backingScaleFactor, "os": ProcessInfo.processInfo.operatingSystemVersionString])

    window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isOpaque = false
    window.backgroundColor = .clear
    window.hasShadow = false
    window.ignoresMouseEvents = true
    window.isMovable = false
    window.level = level
    window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
    window.title = "AI 酱 M0 原生舞台"
    window.acceptsMouseMovedEvents = false

    let config = WKWebViewConfiguration()
    let ucc = config.userContentController
    let shim = """
    window.m0 = {
      getConfig: function(){ return Promise.resolve({ mode: 'desktop', fps: \(fpsTarget), idleSec: 600, hittest: false }); },
      cursor: function(){ return Promise.resolve({ x: 0, y: 0 }); },
      setHit: function(){},
      reportFps: function(fps, frames, hidden){ window.webkit.messageHandlers.m0.postMessage({ type: 'fps', fps: fps, frames: frames, hidden: hidden }); },
      reportClick: function(){},
      log: function(m){ window.webkit.messageHandlers.m0.postMessage({ type: 'log', message: m }); },
      onState: function(cb){ window.__m0StateCb = cb; }
    };
    """
    ucc.addUserScript(WKUserScript(source: shim, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    ucc.add(self, name: "m0")
    let prefs = WKWebpagePreferences()
    prefs.allowsContentJavaScript = true
    config.defaultWebpagePreferences = prefs

    webView = WKWebView(frame: window.contentView!.bounds, configuration: config)
    webView.autoresizingMask = [.width, .height]
    // 透明背景（WKWebView 在 macOS 上需要关闭 drawsBackground）
    webView.setValue(false, forKey: "drawsBackground")
    webView.underPageBackgroundColor = .clear
    window.contentView?.addSubview(webView)
    window.makeKeyAndOrderFront(nil)
    window.orderFrontRegardless()

    webView.loadFileURL(stageHtml, allowingReadAccessTo: stageDir)

    fpsTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
      guard let self = self else { return }
      let fps = self.frames - self.lastFrames
      self.lastFrames = self.frames
      writeLine(["kind": "fps", "t": Int(Date().timeIntervalSince1970 * 1000), "label": label, "fps": fps, "hidden": self.window.occlusionState.contains(.visible) ? false : true])
    }
    timer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
      guard let self = self else { return }
      let occ = self.window.occlusionState.contains(.visible)
      writeLine(["kind": "occ", "t": Int(Date().timeIntervalSince1970 * 1000), "label": label, "windowVisible": occ, "windowFrame": NSStringFromRect(self.window.frame)])
    }
    writeLine(["kind": "event", "event": "window-shown", "level": Int(level.rawValue)])
  }

  func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
    guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
    if type == "fps" {
      frames += (body["fps"] as? Int) ?? 0
    } else if type == "log" {
      writeLine(["kind": "event", "event": "renderer-log", "message": body["message"] ?? ""])
    }
  }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
