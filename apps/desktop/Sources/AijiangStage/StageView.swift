import Cocoa
import WebKit

struct HitMask {
  let x: Double
  let y: Double
  let w: Double
  let h: Double
  let maskW: Int
  let maskH: Int
  let bits: Data

  func hit(cssX: Double, cssY: Double) -> Bool {
    guard w > 0, h > 0, maskW > 0, maskH > 0 else { return false }
    let lx = (cssX - x) / w
    let ly = (cssY - y) / h
    guard lx >= 0, lx < 1, ly >= 0, ly < 1 else { return false }
    let mx = min(maskW - 1, max(0, Int(lx * Double(maskW))))
    let my = min(maskH - 1, max(0, Int(ly * Double(maskH))))
    let idx = my * maskW + mx
    let byte = idx >> 3
    guard byte < bits.count else { return false }
    return (bits[byte] & (1 << (idx & 7))) != 0
  }
}

final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
  weak var target: WKScriptMessageHandler?
  init(_ target: WKScriptMessageHandler) {
    self.target = target
  }
  func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
    target?.userContentController(userContentController, didReceive: message)
  }
}

func jsStringLiteral(_ s: String) -> String {
  let data = try? JSONSerialization.data(withJSONObject: [s], options: [])
  let arr = data.flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
  return String(arr.dropFirst().dropLast())
}

/// 单个显示器对应的舞台：窗口 + WKWebView + 桥接 + 命中掩码。
final class StageView: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
  let id = UUID()
  let screen: NSScreen
  let displayID: CGDirectDisplayID
  let window: StageWindow
  let webView: WKWebView
  let stageDir: URL
  let indexURL: URL
  let pageURL: URL
  private let schemeHandler: StageSchemeHandler
  weak var controller: StageController?

  var hitMask: HitMask?
  var cursorInside = false
  var occlusionVisible = true
  private(set) var rendererKind = "unknown"
  private(set) var ready = false
  private(set) var packID: String
  private let verbose: Bool
  private var videoLayer: StageVideoLayer?
  private var videoLastActive: Bool?
  private var videoStatusReported = false
  let wallpaperMode: String
  private(set) var theme: WallpaperTheme
  private var backgroundView: WallpaperBackgroundView?
  private var backgroundReason = "standby"
  private var backgroundFps = 30
  private let options: LaunchOptions
  private var sceneState = SceneState()
  private var sceneAnchor = SIMD2<Float>(0.78, 0.925)

  init(controller: StageController, screen: NSScreen, stageDir: URL, pack: CharacterPackInfo, packBase: String, localCharactersDir: URL?, localCacheRoot: URL?, rendererSetting: String, fps: Int, idleSec: Int, layout: String, level: String, options: LaunchOptions, bubbleConfig: [String: Any], dialogueOverride: Any?, packDialogue: Any?, theme: WallpaperTheme, wallpaperMode: String) {
    self.controller = controller
    self.screen = screen
    self.displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    self.stageDir = stageDir
    self.indexURL = stageDir.appendingPathComponent("renderer", isDirectory: true).appendingPathComponent("index.html")
    self.pageURL = URL(string: "\(StageSchemeHandler.scheme)://\(StageSchemeHandler.host)/renderer/index.html")!
    self.schemeHandler = StageSchemeHandler(stageDir: stageDir, localCharactersRoot: localCharactersDir, localCacheRoot: localCacheRoot)
    self.wallpaperMode = wallpaperMode
    self.theme = theme
    self.window = StageWindow(frame: screen.frame, floating: level == "floating",
                              opaque: wallpaperMode != "overlay",
                              opaqueBackground: theme.baseNSColor)
    self.packID = pack.id
    self.verbose = options.verbose
    self.options = options
    switch layout.lowercased() {
    case "left": self.sceneAnchor = SIMD2<Float>(0.22, 0.925)
    case "center": self.sceneAnchor = SIMD2<Float>(0.50, 0.925)
    case "right": self.sceneAnchor = SIMD2<Float>(0.78, 0.925)
    default: self.sceneAnchor = SIMD2<Float>(0.78, 0.925)
    }

    var boot: [String: Any] = [
      "version": StageInfo.version,
      "renderer": rendererSetting,
      "fps": max(1, min(60, fps)),
      "idleSec": max(1, idleSec),
      "layout": layout,
      "packId": pack.id,
      "packSource": pack.source,
      "packBase": packBase,
      "packManifest": pack.manifest,
      "themeAccent": String(format: "#%06X", theme.uiAccentHex),
    ]
    if let pr = options.pixiResolution { boot["pixiResolution"] = pr }
    if let cr = options.canvasResolution { boot["canvasResolution"] = cr }
    boot["bubble"] = bubbleConfig
    if let d = dialogueOverride { boot["dialogueOverride"] = d }
    if let d = packDialogue { boot["dialoguePack"] = d }
    let bootData = (try? JSONSerialization.data(withJSONObject: boot, options: [.sortedKeys])) ?? Data("{}".utf8)
    let bootString = String(data: bootData, encoding: .utf8) ?? "{}"
    let bootLiteral = jsStringLiteral(bootString)

    let shim = """
    (function () {
      var listeners = [];
      var boot = JSON.parse(\(bootLiteral));
      window.__AIJIANG_BOOTSTRAP__ = boot;
      window.m0 = {
        post: function (body) {
          try { window.webkit.messageHandlers.m0.postMessage(body); } catch (e) {}
        },
        getConfig: function () { return Promise.resolve(boot); },
        onState: function (cb) { listeners.push(cb); }
      };
      window.m0Host = {
        setState: function (json) {
          try {
            var s = JSON.parse(json);
            for (var i = 0; i < listeners.length; i++) listeners[i](s);
          } catch (e) {}
        },
        event: function (json) {
          try {
            window.dispatchEvent(new CustomEvent('aijiang-host-event', { detail: json }));
          } catch (e) {}
        }
      };
    })();
    """

    let cfg = WKWebViewConfiguration()
    cfg.websiteDataStore = .nonPersistent()
    cfg.setURLSchemeHandler(schemeHandler, forURLScheme: StageSchemeHandler.scheme)
    cfg.defaultWebpagePreferences.allowsContentJavaScript = true
    cfg.preferences.javaScriptCanOpenWindowsAutomatically = false
    // 页内媒体默认保持最严格（需要用户手势）；透明视频按 ADR-0002 由宿主 AVPlayerLayer 承载。
    cfg.mediaTypesRequiringUserActionForPlayback = .all
    let ucc = cfg.userContentController
    ucc.addUserScript(WKUserScript(source: shim, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    self.webView = WKWebView(frame: window.contentView?.bounds ?? screen.frame, configuration: cfg)

    super.init()

    ucc.add(WeakScriptHandler(self), name: "m0")

    webView.autoresizingMask = [.width, .height]
    webView.navigationDelegate = self
    webView.uiDelegate = self
    webView.allowsBackForwardNavigationGestures = false
    webView.allowsLinkPreview = false
    // WKWebView 保持透明（角色/气泡/点击爱心透明合成）：
    // 自绘壁纸模式下它叠在原生动态背景之上，整窗不透明；对照 overlay 模式下整窗透明。
    webView.setValue(false, forKey: "drawsBackground")
    webView.underPageBackgroundColor = .clear
    sceneState.reduceMotion = options.simulateReduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    if let h = options.simulateHour { sceneState.localHour = h }
    if wallpaperMode != "overlay" {
      let bg = makeBackgroundView(theme: theme)
      window.contentView?.addSubview(bg, positioned: .below, relativeTo: nil)
      backgroundView = bg
      bg.applySceneState(sceneState)
      controller.logEvent("scene-background", [
        "engine": bg.engineKind,
        "themeId": theme.id,
        "sceneId": bg.sceneID,
        "tier": bg.sceneMetrics.tier,
        "display": displayID,
        "preview": false,
        "fixedTime": options.sceneTime ?? -1,
      ])
    }
    window.contentView?.addSubview(webView)
    setupVideoLayer(pack: pack, options: options)

    // 显示后显式按屏幕 frame 校正 bounds（M0 坑：桌面层窗口首次显示偶发内缩）
    window.orderFrontRegardless()
    window.setFrame(screen.frame, display: true)
    window.ignoresMouseEvents = true
    window.acceptsMouseMovedEvents = false

    if FileManager.default.fileExists(atPath: indexURL.path) {
      webView.load(URLRequest(url: pageURL))
    } else {
      controller.logEvent("error", ["message": "renderer index.html missing", "path": indexURL.path])
    }
  }

  // MARK: - 自绘壁纸背景（原生 Core Animation 主题层）

  /// 构造背景视图（默认金属场景引擎；sakura-dawn / --scene-engine ca 回退旧 Core Animation 实现）。
  private func makeBackgroundView(theme: WallpaperTheme) -> WallpaperBackgroundView {
    let tier = SceneQualityTier.parse(options.sceneQuality)
    let reduceOverride: Bool? = options.simulateReduceMotion ? true : nil
    let bg = WallpaperBackgroundView(frame: window.contentView?.bounds ?? screen.frame, theme: theme,
                                     engine: options.sceneEngine, preview: false, forcedTier: tier,
                                     fixedTime: options.sceneTime, reduceMotionOverride: reduceOverride,
                                     anchor: sceneAnchor)
    bg.autoresizingMask = [.width, .height]
    bg.onEngineLog = { [weak self] ev, fields in self?.controller?.logEvent(ev, fields) }
    bg.onTierChanged = { [weak self] t in
      self?.controller?.logEvent("scene-tier-changed", ["tier": t.rawValue, "display": self?.displayID ?? 0])
    }
    if let e = bg.engineError {
      controller?.logEvent("scene-engine-fallback", ["error": e, "display": displayID])
    }
    return bg
  }

  /// 主题切换：原地替换背景层（不重建 WebView/窗口，角色状态与连接器状态不中断）。
  func applyTheme(_ newTheme: WallpaperTheme) {
    theme = newTheme
    guard wallpaperMode != "overlay" else { return }
    window.isOpaque = true
    window.backgroundColor = newTheme.baseNSColor
    let old = backgroundView
    let bg = makeBackgroundView(theme: newTheme)
    bg.alphaValue = 0
    if let content = window.contentView {
      content.addSubview(bg, positioned: .below, relativeTo: webView)
    }
    backgroundView = bg
    bg.applySceneState(sceneState)
    applyWallpaperPlayback(reason: backgroundReason, targetFps: backgroundFps)
    let frozen = backgroundReason != "standby" || backgroundFps <= 0
    if old == nil || frozen || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      old?.destroy()
      bg.alphaValue = 1
    } else {
      NSAnimationContext.runAnimationGroup({ ctx in
        ctx.duration = 0.3
        ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        bg.animator().alphaValue = 1
      }, completionHandler: {
        old?.destroy()
      })
    }
  }

  /// 按可见性/功耗状态驱动背景动画：standby（>0fps）正常流动；battery 冻结为静态帧（只保留角色 15fps 局部活动）；
  /// idle/locked/occluded/paused 冻结为静态首帧，与渲染层 0fps 一致。
  func applyWallpaperPlayback(reason: String, targetFps: Int) {
    backgroundReason = reason
    backgroundFps = targetFps
    let speed: Double
    if reason == "standby" && targetFps > 0 {
      speed = 1.0
    } else {
      speed = 0.0
    }
    backgroundView?.setPlaybackSpeed(speed)
  }

  var backgroundThemeID: String? { backgroundView?.theme.id }
  var backgroundSpeed: Double { backgroundView?.playbackSpeed ?? 0 }
  var hasBackground: Bool { backgroundView != nil }
  var backgroundAnimatedLayerCount: Int { backgroundView?.animatedLayerCount ?? 0 }
  var backgroundEngine: String { backgroundView?.engineKind ?? "none" }
  var backgroundSceneID: String { backgroundView?.sceneID ?? "" }
  var backgroundSceneMetrics: SceneMetrics {
    backgroundView?.sceneMetrics ?? SceneMetrics(sceneID: "", engine: "none", tier: "-", fps: 0)
  }

  func triggerScenePulse(_ kind: ScenePulseKind) {
    backgroundView?.triggerScenePulse(kind)
  }

  func applySceneHour(_ hour: Double) {
    if sceneState.localHour != hour {
      sceneState.localHour = hour
      backgroundView?.applySceneState(sceneState)
    }
  }

  @discardableResult
  func sceneSnapshot(time: Double) -> SceneSnapshot? {
    backgroundView?.snapshot(time: time, state: sceneState, width: 1600, height: 1000)
  }

  @discardableResult
  func writeWallpaperSnapshot(time: Double, to url: URL) -> SceneSnapshot? {
    guard let snap = sceneSnapshot(time: time) else { return nil }
    return SceneRenderer.writePNG(snap.image, to: url) ? snap : nil
  }

  private func updateSceneState(from state: [String: Any]) {
    var st = sceneState
    if let raw = state["agentState"] as? String, let phase = SceneAgentPhase(rawValue: raw) { st.agentPhase = phase }
    if let raw = state["pomodoroPhase"] as? String {
      switch raw {
      case "focus": st.pomodoroPhase = .focus
      case "break": st.pomodoroPhase = .rest
      default: st.pomodoroPhase = .off
      }
    }
    if let h = (state["localHour"] as? NSNumber)?.doubleValue { st.localHour = h }
    if let act = state["activityId"] as? String { st.activityId = act }
    if let b = state["battery"] as? Bool { st.powerMode = b ? .battery : .normal }
    st.reduceMotion = options.simulateReduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    if st != sceneState {
      sceneState = st
      backgroundView?.applySceneState(st)
    }
  }

  /// 应用内命中查询（不做任何 OS 输入注入）：按宿主 alpha 掩码判断给定 CSS 点是否命中角色。
  func hitAt(cssX: Double, cssY: Double) -> Bool {
    hitMask?.hit(cssX: cssX, cssY: cssY) ?? false
  }

  // MARK: - 原生透明视频层（AVPlayerLayer + HEVC with alpha）

  private func setupVideoLayer(pack: CharacterPackInfo, options: LaunchOptions) {
    let packDir = controller?.originalPackDir(for: pack) ?? stageDir.appendingPathComponent("characters", isDirectory: true).appendingPathComponent(pack.dirName, isDirectory: true)
    let parsed = VideoLayerSpecParser.parse(manifest: pack.manifest, packDir: packDir)
    if let spec = parsed.spec, let url = parsed.url {
      if options.noVideo {
        controller?.logEvent("video-fallback", ["reason": "disabled-by-option", "src": spec.src, "display": displayID])
        return
      }
      let v = StageVideoLayer(spec: spec, fileURL: url)
      v.onItemReady = { [weak self] duration, tracks in
        guard let self = self else { return }
        self.controller?.logEvent("video-ready", [
          "src": spec.src, "mode": spec.mode, "fps": spec.fps, "duration": duration, "videoTracks": tracks, "display": self.displayID,
        ])
      }
      v.onItemFailed = { [weak self] message in
        self?.handleVideoFailure(reason: message)
      }
      if let content = window.contentView {
        v.attach(to: content)
        videoLayer = v
        controller?.logEvent("video-layer-created", ["src": spec.src, "mode": spec.mode, "fps": spec.fps, "display": displayID])
      }
    } else if let err = parsed.error, err != "none" {
      controller?.logEvent("video-fallback", ["reason": err, "display": displayID])
    }
  }

  private func handleVideoFailure(reason: String) {
    let mode = videoLayer?.spec.mode ?? "unknown"
    controller?.logEvent("video-fallback", ["reason": reason, "mode": mode, "display": displayID])
    videoLayer?.destroy()
    videoLayer = nil
    videoLastActive = false
    videoStatusReported = false
    sendHostEvent(["type": "video-status", "active": false, "mode": mode])
  }

  func videoLayoutDidChange(rect: [String: Any]) {
    guard let v = videoLayer,
          let x = (rect["left"] as? NSNumber)?.doubleValue,
          let y = (rect["top"] as? NSNumber)?.doubleValue,
          let w = (rect["width"] as? NSNumber)?.doubleValue,
          let h = (rect["height"] as? NSNumber)?.doubleValue else { return }
    v.updateLayout(left: x, top: y, width: w, height: h, viewHeight: Double(window.frame.height))
  }

  private func updateVideoPlayback(from state: [String: Any]) {
    guard let v = videoLayer else { return }
    let reason = (state["reason"] as? String) ?? "unknown"
    let fps = (state["targetFps"] as? NSNumber)?.intValue ?? 0
    let shouldPlay = reason == "standby" && fps > 0
    let wasActive = videoLastActive
    if wasActive == shouldPlay { return }
    let hadStarted = v.started
    v.setActive(shouldPlay, reason: reason)
    if shouldPlay {
      if !hadStarted {
        controller?.logEvent("video-started", ["mode": v.spec.mode, "fps": v.spec.fps, "src": v.spec.src, "display": displayID])
      } else {
        controller?.logEvent("video-resumed", ["mode": v.spec.mode, "display": displayID])
      }
      if !videoStatusReported {
        videoStatusReported = true
        sendHostEvent(["type": "video-status", "active": true, "mode": v.spec.mode])
      }
    } else if wasActive == true {
      controller?.logEvent("video-paused", ["mode": v.spec.mode, "reason": reason, "display": displayID])
    }
    videoLastActive = shouldPlay
  }

  var hasVideoLayer: Bool { videoLayer != nil }

  func videoProgress() -> [String: Any]? {
    guard let v = videoLayer else { return nil }
    var info = v.progressInfo()
    info["mode"] = v.spec.mode
    return info.isEmpty ? nil : info
  }

  func pushState(_ state: [String: Any]) {
    let r = (state["reason"] as? String) ?? "unknown"
    let f = (state["targetFps"] as? NSNumber)?.intValue ?? 0
    applyWallpaperPlayback(reason: r, targetFps: f)
    updateSceneState(from: state)
    guard ready else { return }
    updateVideoPlayback(from: state)
    guard let data = try? JSONSerialization.data(withJSONObject: state, options: [.sortedKeys]),
          let json = String(data: data, encoding: .utf8) else { return }
    let js = "window.m0Host && window.m0Host.setState(\(jsStringLiteral(json)));"
    webView.evaluateJavaScript(js, completionHandler: nil)
  }

  func sendHostEvent(_ event: [String: Any]) {
    guard ready else { return }
    guard let data = try? JSONSerialization.data(withJSONObject: event, options: [.sortedKeys]),
          let json = String(data: data, encoding: .utf8) else { return }
    let js = "window.m0Host && window.m0Host.event(\(jsStringLiteral(json)));"
    webView.evaluateJavaScript(js, completionHandler: nil)
  }

  /// 测试钩子：向 WebView 发送合成鼠标点击（与 M0 spike 相同方式；不绕过系统事件权限限制）。
  func sendSyntheticClick(cssX: Double, cssY: Double) {
    window.ignoresMouseEvents = false
    let p = NSPoint(x: cssX, y: Double(window.frame.height) - cssY)
    let t = ProcessInfo.processInfo.systemUptime
    if let down = NSEvent.mouseEvent(with: .leftMouseDown, location: p, modifierFlags: [], timestamp: t,
                                     windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1),
       let up = NSEvent.mouseEvent(with: .leftMouseUp, location: p, modifierFlags: [], timestamp: t + 0.05,
                                   windowNumber: window.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 0) {
      window.sendEvent(down)
      window.sendEvent(up)
      controller?.logEvent("simclick-sent", ["x": cssX, "y": cssY, "display": displayID])
    }
  }

  func attemptRemoteNavigationForTest() {
    guard let url = URL(string: "https://example.com/ai-jiang-remote-nav-test") else { return }
    controller?.logEvent("remote-nav-test-start", ["url": url.absoluteString])
    webView.load(URLRequest(url: url))
  }

  @discardableResult
  func setIgnoresMouse(_ ignore: Bool) -> Bool {
    if window.ignoresMouseEvents != ignore {
      window.ignoresMouseEvents = ignore
      return true
    }
    return false
  }

  func refreshOcclusion() -> Bool {
    let visible = window.occlusionState.contains(.visible)
    let changed = visible != occlusionVisible
    occlusionVisible = visible
    return changed
  }

  func destroy() {
    backgroundView?.destroy()
    backgroundView = nil
    videoLayer?.destroy()
    videoLayer = nil
    videoLastActive = false
    webView.stopLoading()
    webView.navigationDelegate = nil
    webView.uiDelegate = nil
    let ucc = webView.configuration.userContentController
    ucc.removeAllUserScripts()
    ucc.removeScriptMessageHandler(forName: "m0")
    webView.removeFromSuperview()
    window.orderOut(nil)
    window.close()
    hitMask = nil
    ready = false
    cursorInside = false
  }

  // MARK: - WKScriptMessageHandler（白名单桥接，S2）

  /// llm-request 的 requestId 只允许短的安全字符（防止把任意内容当请求键回显/注入）。
  static func isValidLLMRequestId(_ raw: String) -> Bool {
    guard !raw.isEmpty, raw.count <= 40 else { return false }
    return raw.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
  }

  func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
    guard message.name == "m0" else { return }
    guard let body = message.body as? [String: Any], let type = body["type"] as? String else {
      controller?.logEvent("message-blocked", ["reason": "malformed"])
      return
    }
    guard let raw = try? JSONSerialization.data(withJSONObject: body), raw.count <= 64 * 1024 else {
      controller?.logEvent("message-blocked", ["reason": "too-large"])
      return
    }
    guard StageInfo.allowedMessageTypes.contains(type) else {
      controller?.logEvent("message-blocked", ["reason": "type", "messageType": type])
      return
    }
    switch type {
    case "ready":
      ready = true
      if let r = body["renderer"] as? String { rendererKind = r }
      if let p = body["packId"] as? String { packID = p }
      controller?.stageDidBecomeReady(self, body: body)
    case "fps":
      let fps = (body["fps"] as? NSNumber)?.intValue ?? 0
      let frames = (body["frames"] as? NSNumber)?.intValue ?? 0
      let target = (body["targetFps"] as? NSNumber)?.intValue ?? 0
      let reason = (body["reason"] as? String) ?? ""
      let hidden = (body["hidden"] as? Bool) ?? false
      let effectiveFps = (body["effectiveFps"] as? NSNumber)?.intValue ?? target
      let level = (body["level"] as? NSNumber)?.intValue ?? 0
      let workMs = (body["workMs"] as? NSNumber)?.doubleValue ?? 0
      let clipDecode = (body["clipDecode"] as? Bool) ?? true
      let driver = (body["driver"] as? String) ?? "raf"
      controller?.stageDidReportFps(self, fps: fps, frames: frames, rendererTarget: target, rendererReason: reason, hidden: hidden,
                                   rendererEffectiveFps: effectiveFps, rendererLevel: level, rendererWorkMs: workMs, rendererClipDecode: clipDecode,
                                   rendererDriver: driver)
    case "click":
      let x = (body["x"] as? NSNumber)?.doubleValue ?? 0
      let y = (body["y"] as? NSNumber)?.doubleValue ?? 0
      controller?.stageDidClick(self, x: x, y: y)
    case "bubble":
      let category = String((body["category"] as? String ?? "unknown").prefix(24))
      let trigger = String((body["trigger"] as? String ?? "unknown").prefix(24))
      let lineIndex = (body["lineIndex"] as? NSNumber)?.intValue ?? -1
      controller?.stageDidReportBubble(category: category, trigger: trigger)
      controller?.logEvent("bubble-shown", ["category": category, "trigger": trigger, "lineIndex": lineIndex, "display": displayID])
    case "llm-request":
      // 渲染层只上报触发类型与分类（不含台词/上下文）；上下文由宿主本地整理，降低桥接面滥用风险
      guard let rawId = body["requestId"] as? String,
            let rawTrigger = body["trigger"] as? String,
            let rawCategory = body["category"] as? String,
            Self.isValidLLMRequestId(rawId) else {
        controller?.logEvent("message-blocked", ["reason": "llm-request-fields", "display": displayID])
        return
      }
      controller?.stageDidReceiveLLMRequest(self, requestId: rawId, trigger: String(rawTrigger.prefix(24)), category: String(rawCategory.prefix(24)))
    case "log":
      if let msg = body["message"] as? String {
        controller?.logEvent("renderer-log", ["message": String(msg.prefix(500)), "display": displayID])
        if verbose { print("[renderer] \(msg)") }
      }
    case "error":
      if let msg = body["message"] as? String {
        controller?.logEvent("renderer-error", ["message": String(msg.prefix(500)), "display": displayID])
      }
    default:
      break
    }
  }

  // MARK: - 导航策略：仅允许本地舞台 index.html（S1）

  func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    guard let url = navigationAction.request.url else {
      decisionHandler(.cancel)
      return
    }
    let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? false
    let isLocalStage = url.scheme == StageSchemeHandler.scheme && url.host == StageSchemeHandler.host && url.path == "/renderer/index.html" && url.query == nil
    if isMainFrame && isLocalStage {
      decisionHandler(.allow)
    } else {
      controller?.logEvent("navigation-blocked", ["url": String(url.absoluteString.prefix(300)), "mainFrame": isMainFrame, "display": displayID])
      decisionHandler(.cancel)
    }
  }

  func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
    if navigationResponse.isForMainFrame, let url = navigationResponse.response.url, url.scheme != StageSchemeHandler.scheme {
      decisionHandler(.cancel)
      return
    }
    decisionHandler(.allow)
  }

  func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
    controller?.logEvent("popup-blocked", ["display": displayID])
    return nil
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    controller?.logEvent("webcontent-terminated", ["display": displayID])
    ready = false
    hitMask = nil
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
      guard let self = self else { return }
      self.webView.load(URLRequest(url: self.pageURL))
    }
  }

  func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
    controller?.logEvent("dialog-blocked", ["kind": "alert", "display": displayID])
    completionHandler()
  }

  func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
    controller?.logEvent("dialog-blocked", ["kind": "confirm", "display": displayID])
    completionHandler(false)
  }

  func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
    controller?.logEvent("dialog-blocked", ["kind": "prompt", "display": displayID])
    completionHandler(nil)
  }
}
