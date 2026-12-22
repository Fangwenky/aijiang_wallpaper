// AI 酱壁纸引擎 · WKWebView 渲染兼容性 spike（ADR-0002 确认切换原生外壳后的第一步）
// 目的：验证 WKWebView 能否跑通 v0.1 规划所需渲染能力：PixiJS(WebGL) + 透明视频（VP9 alpha / HEVC alpha），
//       并测量同条件 30fps 下的 CPU / 内存。仅用于 spike，不是产品实现。
import Cocoa
import WebKit
import AVFoundation

let args = CommandLine.arguments
func arg(_ name: String, _ def: String) -> String {
  for (i, a) in args.enumerated() {
    if a == "--" + name, i + 1 < args.count { return args[i + 1] }
    if a.hasPrefix("--" + name + "=") { return String(a.dropFirst(name.count + 3)) }
  }
  return def
}
let statsPath = arg("stats", "")
let label = arg("label", "spike")
let scene = arg("scene", "both")
let videoKind = arg("video", "webm")
let tmax = arg("tmax", "0")
let levelArg = arg("level", "floating")
let xArg = Double(arg("x", "40")) ?? 40
let yArg = Double(arg("y", "40")) ?? 40
let wArg = Double(arg("w", "860")) ?? 860
let hArg = Double(arg("h", "700")) ?? 700
let duration = Double(arg("duration", "0")) ?? 0
let backdrop = args.contains("--backdrop")
let webDir = URL(fileURLWithPath: arg("web", FileManager.default.currentDirectoryPath + "/web"), isDirectory: true)
let spikeHtml = webDir.appendingPathComponent("spike.html")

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

final class AppDelegate: NSObject, NSApplicationDelegate, WKScriptMessageHandler, WKNavigationDelegate {
  var window: NSWindow!
  var backdropWindow: NSWindow?
  var avWindow: NSWindow?
  var avPlayer: AVQueuePlayer?
  var avLooper: AVPlayerLooper?
  var webView: WKWebView!

  func applicationDidFinishLaunching(_ notification: Notification) {
    let activeMode = args.contains("--active")
    NSApp.setActivationPolicy(activeMode ? .regular : .accessory)
    let screen = NSScreen.main!
    let sf = screen.frame
    // 参数使用「左上角原点」的屏幕点坐标，方便截图采样
    let frame = NSRect(x: sf.minX + xArg, y: sf.maxY - yArg - hArg, width: wArg, height: hArg)
    let level = levelArg == "desktop" ? NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1) : NSWindow.Level(rawValue: 3)

    if backdrop {
      let bw = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
      bw.isOpaque = true
      bw.backgroundColor = NSColor(calibratedRed: 0.12, green: 0.72, blue: 0.2, alpha: 1) // 纯绿，用作透明区域采样底
      bw.hasShadow = false
      bw.ignoresMouseEvents = true
      bw.isMovable = false
      bw.level = NSWindow.Level(rawValue: level.rawValue - 1)
      bw.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
      bw.title = "AI 酱 spike backdrop"
      bw.orderFrontRegardless()
      backdropWindow = bw
    }

    writeLine(["kind": "meta", "label": label, "shell": "native-wkwebview-spike", "scene": scene, "videoKind": videoKind,
               "tmax": tmax, "windowLevel": Int(level.rawValue), "screen": NSStringFromRect(sf),
               "backingScale": screen.backingScaleFactor, "os": ProcessInfo.processInfo.operatingSystemVersionString,
               "frameTopLeft": [xArg, yArg, wArg, hArg]])

    window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isOpaque = false
    window.backgroundColor = .clear
    window.hasShadow = false
    window.ignoresMouseEvents = !activeMode
    window.isMovable = activeMode
    window.level = level
    window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
    window.title = "AI 酱 WKWebView spike"
    window.acceptsMouseMovedEvents = false

    let config = WKWebViewConfiguration()
    let ucc = config.userContentController
    // 允许 <video autoplay> 无需用户手势
    config.mediaTypesRequiringUserActionForPlayback = []
    let shim = """
    window.m0 = {
      post: function(o){ try { window.webkit.messageHandlers.m0.postMessage(o); } catch(e){} },
      targetFps: \(Int(arg("fps", "30")) ?? 30),
      scene: '\(scene)',
      videoKind: '\(videoKind)',
      tmax: '\(tmax)'
    };
    """
    ucc.addUserScript(WKUserScript(source: shim, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    ucc.add(self, name: "m0")
    let prefs = WKWebpagePreferences()
    prefs.allowsContentJavaScript = true
    config.defaultWebpagePreferences = prefs

    webView = WKWebView(frame: window.contentView!.bounds, configuration: config)
    writeLine(["kind": "event", "event": "media-config", "configuredPolicy": Int(config.mediaTypesRequiringUserActionForPlayback.rawValue), "webViewPolicy": Int(webView.configuration.mediaTypesRequiringUserActionForPlayback.rawValue)])
    webView.autoresizingMask = [.width, .height]
    webView.navigationDelegate = self
    webView.setValue(false, forKey: "drawsBackground")
    webView.underPageBackgroundColor = .clear
    window.contentView?.addSubview(webView)
    window.makeKeyAndOrderFront(nil)
    window.orderFrontRegardless()
    NSApp.activate(ignoringOtherApps: true)

    let baseURLStr = arg("url", "")
    if !baseURLStr.isEmpty {
      var uc = URLComponents(string: baseURLStr)!
      uc.queryItems = [
        URLQueryItem(name: "scene", value: scene),
        URLQueryItem(name: "video", value: videoKind),
        URLQueryItem(name: "fps", value: arg("fps", "30")),
        URLQueryItem(name: "tmax", value: tmax),
        URLQueryItem(name: "canvas", value: arg("canvas", "")),
        URLQueryItem(name: "count", value: arg("count", "")),
      ]
      webView.load(URLRequest(url: uc.url!))
    } else {
      let webPageURL = webDir.appendingPathComponent(arg("page", "spike.html"))
    var comps = URLComponents(url: webPageURL, resolvingAgainstBaseURL: false)!
      comps.queryItems = [
        URLQueryItem(name: "scene", value: scene),
        URLQueryItem(name: "video", value: videoKind),
        URLQueryItem(name: "fps", value: arg("fps", "30")),
        URLQueryItem(name: "tmax", value: tmax),
        URLQueryItem(name: "canvas", value: arg("canvas", "")),
        URLQueryItem(name: "count", value: arg("count", "")),
      ]
      webView.loadFileURL(comps.url!, allowingReadAccessTo: webDir)
    }

    writeLine(["kind": "event", "event": "window-shown", "level": Int(level.rawValue)])

    if args.contains("--simclick") {
      DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
        let p = NSPoint(x: wArg / 2, y: hArg / 2)
        if let down = NSEvent.mouseEvent(with: .leftMouseDown, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: self.window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1),
           let up = NSEvent.mouseEvent(with: .leftMouseUp, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime + 0.05,
                                       windowNumber: self.window.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 0) {
          self.window.sendEvent(down)
          self.window.sendEvent(up)
          writeLine(["kind": "event", "event": "simclick-sent"])
        }
      }
    }

    let avRel = arg("avplayer", "")
    if !avRel.isEmpty {
      let avURL = URL(fileURLWithPath: avRel, relativeTo: webDir).standardizedFileURL
      let item = AVPlayerItem(url: avURL)
      let player = AVQueuePlayer(playerItem: item)
      player.isMuted = true
      let looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: avURL))
      avLooper = looper
      let layer = AVPlayerLayer(player: player)
      layer.videoGravity = .resizeAspect
      layer.frame = NSRect(x: 0, y: 0, width: 340, height: 340)
      layer.backgroundColor = NSColor.clear.cgColor
      let host = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 340))
      host.wantsLayer = true
      host.layer?.backgroundColor = NSColor.clear.cgColor
      host.layer?.addSublayer(layer)
      let avw = NSWindow(contentRect: NSRect(x: frame.midX - 170, y: frame.midY - 170, width: 340, height: 340),
                         styleMask: [.borderless], backing: .buffered, defer: false)
      avw.isOpaque = false
      avw.backgroundColor = .clear
      avw.hasShadow = false
      avw.ignoresMouseEvents = true
      avw.isMovable = false
      avw.level = NSWindow.Level(rawValue: level.rawValue + 1)
      avw.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
      avw.contentView = host
      avw.orderFrontRegardless()
      avWindow = avw
      avPlayer = player
      player.play()
      writeLine(["kind": "av", "event": "started", "path": avURL.path])
      Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
        guard let self = self, let p = self.avPlayer, let it = p.items().first else { return }
        writeLine(["kind": "av", "event": "tick", "status": it.status.rawValue, "error": it.error?.localizedDescription ?? "",
                   "time": p.currentTime().seconds.isFinite ? p.currentTime().seconds : -1, "rate": p.rate,
                   "tracks": it.tracks.filter { $0.assetTrack?.mediaType == .video }.count])
      }
    }

    if duration > 0 {
      DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
        writeLine(["kind": "event", "event": "auto-quit"])
        NSApp.terminate(nil)
      }
    }
    signal(SIGTERM, SIG_IGN)
    signal(SIGINT, SIG_IGN)
    let termSrc = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    termSrc.setEventHandler { writeLine(["kind": "event", "event": "sigterm"]); NSApp.terminate(nil) }
    termSrc.resume()
    objc_setAssociatedObject(self, "termSrc", termSrc, .OBJC_ASSOCIATION_RETAIN)
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    writeLine(["kind": "error", "where": "navigation", "message": error.localizedDescription])
  }
  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    writeLine(["kind": "error", "where": "provisional", "message": error.localizedDescription])
  }
  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    writeLine(["kind": "event", "event": "did-finish-load"])
  }

  func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
    guard let body = message.body as? [String: Any], let type = body["type"] as? String else {
      writeLine(["kind": "event", "event": "unparsed-message", "raw": String(describing: message.body)])
      return
    }
    var obj = body
    obj["label"] = label
    obj["t"] = Int(Date().timeIntervalSince1970 * 1000)
    let kind: String
    switch type {
    case "capabilities": kind = "capabilities"
    case "fps": kind = "fps"
    case "error", "console-error": kind = "error"
    case "video-event", "video-alpha-canvas": kind = "video"
    case "renderer", "scene-started", "loaded", "status", "log": kind = "event"
    default: kind = "event"
    }
    obj["kind"] = kind
    writeLine(obj)
  }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
