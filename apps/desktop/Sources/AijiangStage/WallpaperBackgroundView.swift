import Cocoa
import QuartzCore
import Metal

/// 自绘壁纸背景视图（门面）：
/// - 默认主题「暖阳书房 sunlit-study」：原生 Metal 单 pass 场景（SceneRenderer：全屏场景 + 烘焙贴图平面 +
///   舞台贴花 + GPU 实例粒子 + 轻量 post/upscale），无 blur、无多 pass bloom、无 MSAA/深度；
///   位于 WKWebView 之下、同一不透明壁纸窗口内。
/// - 「樱色晨曦 sakura-dawn」或 --scene-engine ca：回退旧 Core Animation 图层实现（CoreAnimationWallpaperBackground）。
/// 状态联动：standby 正常运行；battery 冻结为静态帧；idle/locked/occluded/paused 冻结；
/// reduce motion 静帧；Agent / 番茄钟 / 傍晚变体由 SceneState 推给渲染器平滑过渡。
final class WallpaperBackgroundView: NSView {
  let theme: WallpaperTheme
  let isPreview: Bool
  private(set) var playbackSpeed: Double = 1.0
  private(set) var engineKind: String = "none"
  private(set) var engineError: String?
  var onEngineLog: ((String, [String: Any]) -> Void)?
  var onTierChanged: ((SceneQualityTier) -> Void)?

  private let useMetalBacking: Bool
  private let fixedTime: Double?
  private let forcedTier: SceneQualityTier?
  private let reduceMotionInitial: Bool
  private let sceneAnchor: SIMD2<Float>
  private var renderer: SceneRenderer?
  private var legacy: CoreAnimationWallpaperBackground?
  private var attached = false
  private var lastPixelSize = CGSize.zero
  private var lastState = SceneState()
  private var lastMetrics = SceneMetrics()

  init(frame: NSRect, theme: WallpaperTheme, engine: String? = nil, preview: Bool = false,
       forcedTier: SceneQualityTier? = nil, fixedTime: Double? = nil,
       reduceMotionOverride: Bool? = nil, anchor: SIMD2<Float>? = nil) {
    self.theme = theme
    self.isPreview = preview
    self.fixedTime = fixedTime
    self.forcedTier = forcedTier
    let anchorValue = anchor ?? SIMD2<Float>(0.78, 0.925)
    self.sceneAnchor = anchorValue
    let rm = reduceMotionOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    self.reduceMotionInitial = rm
    let engineLower = engine?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let wantsMetal = preview || theme.id == sceneStudyID
    let useMetal = wantsMetal && engineLower != "ca"
    self.useMetalBacking = useMetal
    var created: SceneRenderer?
    var err: String?
    var kind = "core-animation"
    if useMetal {
      do {
        created = try SceneRenderer(preview: preview, forcedTier: forcedTier, fixedTime: fixedTime, reduceMotion: rm)
        kind = "metal"
      } catch {
        err = String(describing: error)
        kind = "ca-fallback"
      }
    }
    self.renderer = created
    self.engineError = err
    self.engineKind = kind
    super.init(frame: frame)
    if let r = renderer {
      r.setStageAnchor(x: anchorValue.x, y: anchorValue.y)
      r.onTierChanged = { [weak self] t in self?.onTierChanged?(t) }
      r.log = { [weak self] ev, fields in self?.onEngineLog?(ev, fields) }
      wantsLayer = true
      layerContentsRedrawPolicy = .never
      layer?.backgroundColor = theme.baseCGColor
      layer?.masksToBounds = true
      rebuildIfNeeded()
    } else {
      let l = CoreAnimationWallpaperBackground(frame: bounds, theme: theme)
      l.autoresizingMask = [.width, .height]
      addSubview(l)
      legacy = l
    }
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) not implemented") }

  override var isOpaque: Bool { true }

  override func makeBackingLayer() -> CALayer {
    if useMetalBacking {
      let l = CAMetalLayer()
      l.isOpaque = true
      return l
    }
    return CALayer()
  }

  override func layout() {
    super.layout()
    rebuildIfNeeded()
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    lastPixelSize = .zero
    rebuildIfNeeded()
  }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    lastPixelSize = .zero
    rebuildIfNeeded()
  }

  private func rebuildIfNeeded() {
    guard let r = renderer else { return }
    guard bounds.width > 1, bounds.height > 1 else { return }
    if !attached, let ml = layer as? CAMetalLayer {
      r.attach(layer: ml)
      attached = true
    }
    guard attached else { return }
    let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    let px = CGSize(width: max(2, (bounds.width * scale).rounded()), height: max(2, (bounds.height * scale).rounded()))
    if px != lastPixelSize {
      lastPixelSize = px
      r.setDrawableSize(px)
    }
  }

  var isBuilt: Bool {
    if renderer != nil { return attached }
    return legacy?.isBuilt ?? false
  }

  var animatedLayerCount: Int {
    if renderer != nil { return sceneStudyLayerCount }
    return legacy?.animatedLayerCount ?? 0
  }

  var sceneID: String { renderer != nil ? sceneStudyID : "" }

  /// 切换背景播放速度：1 = 正常流动，0 = 冻结在当前帧（保留静态画面），0.5 = 半速。
  func setPlaybackSpeed(_ speed: Double) {
    let s = max(0.0, min(2.0, speed))
    if s == playbackSpeed { return }
    playbackSpeed = s
    if let r = renderer {
      r.setPlaybackSpeed(s)
    } else {
      legacy?.setPlaybackSpeed(s)
    }
  }

  /// 推送场景状态（宿主按状态变化调用，不逐帧）：Agent / 番茄钟 / 本地小时 / 电源 / reduce motion。
  func applySceneState(_ state: SceneState) {
    lastState = state
    renderer?.applyState(state)
  }

  /// 触发一次性脉冲：Agent 完成 / 错误 / 升级。
  func triggerScenePulse(_ kind: ScenePulseKind) {
    renderer?.triggerPulse(kind)
  }

  /// 切换品质档位（nil = 恢复自动/默认 S0）。
  func setQualityTier(_ tier: SceneQualityTier?) {
    renderer?.setForcedTier(tier)
  }

  func setSceneAnchor(x: Float, y: Float) {
    renderer?.setStageAnchor(x: x, y: y)
  }

  /// 离屏渲染静帧（1600×1000 逻辑基准，与 live 同一着色器与后期；确定性种子）。
  func snapshot(time: Double? = nil, state: SceneState? = nil, width: Int = 1600, height: Int = 1000) -> SceneSnapshot? {
    guard let r = renderer else { return nil }
    return r.snapshot(time: time ?? fixedTime ?? sceneStudyGoldenTime,
                      state: state ?? lastState, width: width, height: height)
  }

  var sceneMetrics: SceneMetrics {
    if let r = renderer { return r.metrics }
    var m = lastMetrics
    m.sceneID = theme.id
    m.engine = engineKind
    return m
  }

  func destroy() {
    if let r = renderer {
      lastMetrics = r.metrics
      r.stop()
    }
    renderer = nil
    legacy?.destroy()
    legacy = nil
    removeFromSuperview()
    attached = false
    playbackSpeed = 0
  }
}
