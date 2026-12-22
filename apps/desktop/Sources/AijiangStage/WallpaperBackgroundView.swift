import Cocoa
import QuartzCore

/// 自绘壁纸背景视图：整屏动画背景（每个主题由若干 Core Animation 图层组成，运行在渲染服务端，
/// 应用进程只负责一次性提交动画，不参与逐帧绘制）。位于 WKWebView 之下、同一不透明壁纸窗口内。
/// 状态联动：standby 正常运行；battery 冻结为静态帧（只保留角色 15fps 局部活动）；
/// idle/locked/occluded/paused 冻结为静态首帧（配合渲染层 0fps）。
final class WallpaperBackgroundView: NSView {
  let theme: WallpaperTheme
  private let root = CALayer()
  private var builtSize = CGSize.zero
  private(set) var playbackSpeed: Double = 1.0
  private(set) var animatedLayerCount = 0
  private(set) var isBuilt = false

  struct SeededRandom {
    var state: UInt64
    init(_ seed: UInt64) { state = seed &* 6364136223846793005 &+ 1442695040888963407 }
    mutating func next() -> Double {
      state = state &* 6364136223846793005 &+ 1442695040888963407
      return Double((state >> 33) & 0x7fffffff) / Double(0x7fffffff)
    }
    mutating func range(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * CGFloat(next()) }
  }

  init(frame: NSRect, theme: WallpaperTheme) {
    self.theme = theme
    super.init(frame: frame)
    wantsLayer = true
    layer?.backgroundColor = theme.baseCGColor
    root.masksToBounds = true
    layer?.addSublayer(root)
    rebuildIfNeeded()
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) not implemented") }

  override var isOpaque: Bool { true }

  override func layout() {
    super.layout()
    rebuildIfNeeded()
  }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    root.contentsScale = scale
    root.sublayers?.forEach { $0.contentsScale = scale }
  }

  private func rebuildIfNeeded() {
    guard bounds.width > 1, bounds.height > 1 else { return }
    if isBuilt && bounds.size == builtSize { return }
    builtSize = bounds.size
    isBuilt = true
    let current = playbackSpeed
    root.removeAllAnimations()
    root.sublayers?.forEach { $0.removeAllAnimations() }
    root.sublayers?.forEach { $0.removeFromSuperlayer() }
    root.frame = bounds
    root.speed = 1
    root.timeOffset = 0
    playbackSpeed = 1
    animatedLayerCount = 0
    switch theme.id {
    case "sakura-dawn": buildSakuraDawn()
    default: buildAuroraNight()
    }
    if current != 1 { setPlaybackSpeed(current) }
  }

  /// 切换背景播放速度：1 = 正常流动，0 = 冻结在当前帧（保留静态画面），0.5 = 半速。
  func setPlaybackSpeed(_ speed: Double) {
    let s = max(0.0, min(2.0, speed))
    if s == playbackSpeed { return }
    let now = CACurrentMediaTime()
    let localNow = root.convertTime(now, from: nil)
    root.speed = Float(s)
    root.timeOffset = localNow - now * s
    playbackSpeed = s
  }

  func destroy() {
    root.removeAllAnimations()
    root.sublayers?.forEach { $0.removeAllAnimations() }
    root.sublayers?.forEach { $0.removeFromSuperlayer() }
    removeFromSuperview()
    isBuilt = false
    animatedLayerCount = 0
  }

  // MARK: - 图层构造辅助

  private func gradientLayer(frame: CGRect, colors: [CGColor], locations: [NSNumber]? = nil,
                             start: CGPoint = CGPoint(x: 0.5, y: 1), end: CGPoint = CGPoint(x: 0.5, y: 0),
                             type: CAGradientLayerType = .axial) -> CAGradientLayer {
    let g = CAGradientLayer()
    g.frame = frame
    g.colors = colors
    g.locations = locations
    g.startPoint = start
    g.endPoint = end
    g.type = type
    g.contentsScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    return g
  }

  /// 柔和椭圆光斑（radial 渐变，边缘完全透明，无硬边）。
  private func glowLayer(frame: CGRect, colors: [CGColor], locations: [NSNumber]) -> CAGradientLayer {
    gradientLayer(frame: frame, colors: colors, locations: locations,
                  start: CGPoint(x: 0.5, y: 0.5), end: CGPoint(x: 1, y: 1), type: .radial)
  }

  private func animateTransform(_ layer: CALayer, from: CATransform3D, to: CATransform3D,
                                duration: CFTimeInterval, delay: CFTimeInterval = 0, key: String = "drift") {
    let a = CABasicAnimation(keyPath: "transform")
    a.fromValue = NSValue(caTransform3D: from)
    a.toValue = NSValue(caTransform3D: to)
    a.duration = duration
    a.autoreverses = true
    a.repeatCount = .infinity
    a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    a.beginTime = CACurrentMediaTime() + delay
    layer.add(a, forKey: key)
    animatedLayerCount += 1
  }

  private func animatePosition(_ layer: CALayer, from: CGPoint, to: CGPoint,
                               duration: CFTimeInterval, delay: CFTimeInterval = 0) {
    let a = CABasicAnimation(keyPath: "position")
    a.fromValue = NSValue(point: from)
    a.toValue = NSValue(point: to)
    a.duration = duration
    a.autoreverses = true
    a.repeatCount = .infinity
    a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    a.beginTime = CACurrentMediaTime() + delay
    layer.add(a, forKey: "drift")
    animatedLayerCount += 1
  }

  private func animateOpacity(_ layer: CALayer, from: Float, to: Float,
                              duration: CFTimeInterval, delay: CFTimeInterval = 0, key: String = "pulse") {
    let a = CABasicAnimation(keyPath: "opacity")
    a.fromValue = from
    a.toValue = to
    a.duration = duration
    a.autoreverses = true
    a.repeatCount = .infinity
    a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    a.beginTime = CACurrentMediaTime() + delay
    layer.add(a, forKey: key)
    animatedLayerCount += 1
  }

  private func animateColors(_ layer: CAGradientLayer, from: [CGColor], to: [CGColor],
                             duration: CFTimeInterval, delay: CFTimeInterval = 0) {
    let a = CABasicAnimation(keyPath: "colors")
    a.fromValue = from
    a.toValue = to
    a.duration = duration
    a.autoreverses = true
    a.repeatCount = .infinity
    a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    a.beginTime = CACurrentMediaTime() + delay
    layer.add(a, forKey: "skyShift")
    animatedLayerCount += 1
  }

  private func corner(_ v: CGFloat, limit: CGFloat) -> CGFloat { max(0, min(limit, v)) }

  // MARK: - 主题 1：极光星夜

  private func buildAuroraNight() {
    let w = bounds.width, h = bounds.height
    let unit = max(0.35, min(w, h) / 1000.0)
    let full = CGRect(x: 0, y: 0, width: w, height: h)

    // 1) 夜空渐变 + 极缓慢的明暗/色温漂移
    let skyColorsA = [rgbColor(0x05081a), rgbColor(0x0d1535), rgbColor(0x1a2757), rgbColor(0x2b356b), rgbColor(0x3c4068)]
    let skyColorsB = [rgbColor(0x080c24), rgbColor(0x131e47), rgbColor(0x232f6b), rgbColor(0x343c7c), rgbColor(0x4a4676)]
    let sky = gradientLayer(frame: full, colors: skyColorsA, locations: [0, 0.32, 0.58, 0.82, 1])
    root.addSublayer(sky)
    animateColors(sky, from: skyColorsA, to: skyColorsB, duration: 20)
    // 底色常驻（避免动画插值期间底色透出）
    root.backgroundColor = theme.baseCGColor

    // 2) 极光光带（大椭圆柔光缓慢漂移/呼吸）
    let auroraSpecs: [(CGRect, [CGColor], [NSNumber], CGFloat, CATransform3D, CATransform3D, CFTimeInterval, CFTimeInterval)] = [
      (CGRect(x: -w * 0.15, y: h * 0.36, width: w * 0.95, height: h * 0.62),
       [rgbColor(0x52e6c6, 0.55), rgbColor(0x2fb9b0, 0.30), rgbColor(0x52e6c6, 0)],
       [0, 0.48, 0.86], 0, rotTrans(-0.30, -w * 0.05, -h * 0.02), rotTrans(-0.16, w * 0.07, h * 0.03), 24, 0),
      (CGRect(x: w * 0.20, y: h * 0.42, width: w * 0.82, height: h * 0.55),
       [rgbColor(0x8a78ff, 0.46), rgbColor(0x6a5de0, 0.24), rgbColor(0x8a78ff, 0)],
       [0, 0.48, 0.86], 0, rotTrans(0.18, w * 0.03, h * 0.05), rotTrans(0.34, -w * 0.06, -h * 0.04), 30, 1.5),
      (CGRect(x: w * 0.48, y: h * 0.30, width: w * 0.66, height: h * 0.48),
       [rgbColor(0xff7ab8, 0.32), rgbColor(0xd95ca0, 0.16), rgbColor(0xff7ab8, 0)],
       [0, 0.48, 0.86], 0, rotTrans(-0.12, -w * 0.04, h * 0.03), rotTrans(0.06, w * 0.05, -h * 0.03), 27, 3.0),
      (CGRect(x: -w * 0.05, y: h * 0.10, width: w * 1.1, height: h * 0.40),
       [rgbColor(0x3f6dff, 0.26), rgbColor(0x2a4ed0, 0.12), rgbColor(0x3f6dff, 0)],
       [0, 0.5, 0.86], 0, rotTrans(0.02, w * 0.02, 0), rotTrans(-0.03, -w * 0.03, h * 0.02), 38, 0.8),
    ]
    for (frame, colors, locs, _, from, to, dur, delay) in auroraSpecs {
      let blob = glowLayer(frame: frame, colors: colors, locations: locs)
      blob.position = CGPoint(x: frame.midX, y: frame.midY)
      blob.bounds = CGRect(origin: .zero, size: frame.size)
      blob.anchorPoint = CGPoint(x: 0.5, y: 0.5)
      root.addSublayer(blob)
      animateTransform(blob, from: from, to: to, duration: dur, delay: delay, key: "drift")
      animateOpacity(blob, from: 0.55, to: 1.0, duration: dur * 0.45, delay: delay)
    }

    // 3) 星空：远星（多、小）+ 近星（少、亮、闪烁）
    var rng = SeededRandom(0xA11A61)
    let farField = CALayer()
    farField.frame = full
    farField.anchorPoint = CGPoint(x: 0.5, y: 0.5)
    farField.position = CGPoint(x: w / 2, y: h / 2)
    farField.bounds = full
    root.addSublayer(farField)
    let farCount = max(18, Int(min(64, w * h / 100000)))
    for i in 0..<farCount {
      let size = max(1.2, rng.range(0.9, 1.9) * unit)
      let x = rng.range(0.01, 0.99) * w
      let y = rng.range(0.16, 0.97) * h
      let alpha = max(0.28, rng.range(0.30, 0.78))
      let star = CALayer()
      star.frame = CGRect(x: x - size / 2, y: y - size / 2, width: size, height: size)
      star.cornerRadius = size / 2
      star.backgroundColor = rgbColor(0xdde8ff, alpha)
      farField.addSublayer(star)
      if i % 3 == 0 {
        animateOpacity(star, from: Float(alpha * 0.22), to: Float(alpha), duration: rng.range(1.6, 4.2), delay: rng.range(0, 2.5), key: "twinkle")
      }
    }
    let nearField = CALayer()
    nearField.frame = full
    nearField.anchorPoint = CGPoint(x: 0.5, y: 0.5)
    nearField.position = CGPoint(x: w / 2, y: h / 2)
    nearField.bounds = full
    root.addSublayer(nearField)
    let nearCount = max(8, Int(min(26, w * h / 250000)))
    for _ in 0..<nearCount {
      let size = max(1.6, rng.range(2.0, 3.6) * unit)
      let x = rng.range(0.02, 0.98) * w
      let y = rng.range(0.22, 0.96) * h
      let alpha = max(0.55, rng.range(0.65, 1.0))
      let star = CALayer()
      star.frame = CGRect(x: x - size / 2, y: y - size / 2, width: size, height: size)
      star.cornerRadius = size / 2
      star.backgroundColor = rgbColor(0xf2f6ff, alpha)
      nearField.addSublayer(star)
      animateOpacity(star, from: Float(alpha * 0.30), to: Float(alpha), duration: rng.range(2.2, 5.4), delay: rng.range(0, 3), key: "twinkle")
    }
    animatePosition(farField, from: CGPoint(x: w / 2 - 7 * unit, y: h / 2 - 4 * unit),
                    to: CGPoint(x: w / 2 + 7 * unit, y: h / 2 + 4 * unit), duration: 42)
    animatePosition(nearField, from: CGPoint(x: w / 2 + 12 * unit, y: h / 2 - 6 * unit),
                    to: CGPoint(x: w / 2 - 12 * unit, y: h / 2 + 6 * unit), duration: 30, delay: 1.0)

    // 4) 月亮与光晕
    let moonCx = w * 0.775, moonY = h * 0.80
    let moonGlow = glowLayer(frame: CGRect(x: moonCx - 130 * unit, y: moonY - 130 * unit, width: 260 * unit, height: 260 * unit),
                             colors: [rgbColor(0xcfe0ff, 0.42), rgbColor(0x9fb8ff, 0.16), rgbColor(0xcfe0ff, 0)],
                             locations: [0, 0.45, 0.84])
    root.addSublayer(moonGlow)
    animateOpacity(moonGlow, from: 0.65, to: 1.0, duration: 6.5)
    let moonR = 26 * unit
    let moon = CALayer()
    moon.frame = CGRect(x: moonCx - moonR, y: moonY - moonR, width: moonR * 2, height: moonR * 2)
    moon.cornerRadius = moonR
    moon.backgroundColor = rgbColor(0xf4f1ff, 0.92)
    root.addSublayer(moon)
    animateOpacity(moon, from: 0.82, to: 1.0, duration: 5.2)

    // 5) 流星（两条，长周期偶发）
    addShootingStar(start: CGPoint(x: w * 0.78, y: h * 0.92), end: CGPoint(x: w * 0.56, y: h * 0.70),
                    unit: unit, period: 11, delay: 1.2, rotation: -0.62)
    addShootingStar(start: CGPoint(x: w * 0.34, y: h * 0.86), end: CGPoint(x: w * 0.16, y: h * 0.68),
                    unit: unit, period: 16, delay: 5.4, rotation: -0.58)

    // 6) 远山剪影与近景地面（静态，角色站在前景地面上）
    let hillBack = CAShapeLayer()
    hillBack.frame = full
    hillBack.path = hillPath(size: CGSize(width: w, height: h), base: 0.17, peaks: [
      (0.0, 0.20), (0.18, 0.29), (0.36, 0.22), (0.55, 0.30), (0.74, 0.21), (0.90, 0.26), (1.0, 0.19),
    ])
    hillBack.fillColor = rgbColor(0x121a3e, 0.92)
    root.addSublayer(hillBack)
    let hillFront = CAShapeLayer()
    hillFront.frame = full
    hillFront.path = hillPath(size: CGSize(width: w, height: h), base: 0.10, peaks: [
      (0.0, 0.13), (0.22, 0.18), (0.44, 0.12), (0.64, 0.19), (0.82, 0.14), (1.0, 0.16),
    ])
    hillFront.fillColor = rgbColor(0x090e24, 0.98)
    root.addSublayer(hillFront)
    let ground = gradientLayer(frame: CGRect(x: 0, y: 0, width: w, height: h * 0.09),
                               colors: [rgbColor(0x050816, 0.0), rgbColor(0x050816, 0.85), rgbColor(0x040713, 1)],
                               locations: [0, 0.45, 1])
    root.addSublayer(ground)
    // 远山灯火（静态微光）
    for i in 0..<14 {
      let lx = w * (0.06 + Double(i) * 0.065) + rng.range(-8, 8) * unit
      let ly = h * (0.115 + rng.range(0, 0.06))
      let ls = max(1.5, rng.range(2.0, 3.4) * unit)
      let dot = CALayer()
      dot.frame = CGRect(x: lx, y: ly, width: ls, height: ls)
      dot.cornerRadius = ls / 2
      dot.backgroundColor = rgbColor(0xffd9a0, 0.55)
      root.addSublayer(dot)
      if i % 4 == 0 {
        animateOpacity(dot, from: 0.25, to: 0.75, duration: rng.range(3.0, 6.0), delay: rng.range(0, 2), key: "twinkle")
      }
    }
  }

  private func addShootingStar(start: CGPoint, end: CGPoint, unit: CGFloat, period: CFTimeInterval, delay: CFTimeInterval, rotation: CGFloat) {
    let length = 150 * unit, thickness = max(1.4, 2.4 * unit)
    let streak = CAGradientLayer()
    streak.frame = CGRect(x: 0, y: 0, width: length, height: thickness)
    streak.colors = [rgbColor(0xffffff, 0), rgbColor(0xdbe8ff, 0.85), rgbColor(0xffffff, 0.95)]
    streak.locations = [0, 0.65, 1]
    streak.startPoint = CGPoint(x: 0, y: 0.5)
    streak.endPoint = CGPoint(x: 1, y: 0.5)
    streak.anchorPoint = CGPoint(x: 0.5, y: 0.5)
    streak.position = start
    streak.bounds = CGRect(x: 0, y: 0, width: length, height: thickness)
    streak.transform = CATransform3DMakeRotation(rotation, 0, 0, 1)
    streak.opacity = 0
    root.addSublayer(streak)
    let move = CAKeyframeAnimation(keyPath: "position")
    move.values = [NSValue(point: start), NSValue(point: start), NSValue(point: end), NSValue(point: end)]
    move.keyTimes = [0, 0.02, 0.10, 1]
    move.timingFunction = CAMediaTimingFunction(name: .linear)
    let fade = CAKeyframeAnimation(keyPath: "opacity")
    fade.values = [0, 0, 1, 0.9, 0, 0]
    fade.keyTimes = [0, 0.02, 0.06, 0.09, 0.105, 1]
    let group = CAAnimationGroup()
    group.animations = [move, fade]
    group.duration = period
    group.repeatCount = .infinity
    group.beginTime = CACurrentMediaTime() + delay
    streak.add(group, forKey: "shoot")
    animatedLayerCount += 1
  }

  private func hillPath(size: CGSize, base: CGFloat, peaks: [(CGFloat, CGFloat)]) -> CGPath {
    let w = size.width, h = size.height
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 0, y: 0))
    path.addLine(to: CGPoint(x: 0, y: h * peaks.first!.1))
    for i in 1..<peaks.count {
      let prev = peaks[i - 1], cur = peaks[i]
      let midX = w * (prev.0 + cur.0) / 2
      let ctrlY = h * max(prev.1, cur.1) * 1.06
      path.addQuadCurve(to: CGPoint(x: w * cur.0, y: h * cur.1), control: CGPoint(x: midX, y: ctrlY))
    }
    path.addLine(to: CGPoint(x: w, y: 0))
    path.closeSubpath()
    return path
  }

  private func rotTrans(_ angle: CGFloat, _ tx: CGFloat, _ ty: CGFloat) -> CATransform3D {
    CATransform3DConcat(CATransform3DMakeRotation(angle, 0, 0, 1), CATransform3DMakeTranslation(tx, ty, 0))
  }

  // MARK: - 主题 2：樱色晨曦

  private func buildSakuraDawn() {
    let w = bounds.width, h = bounds.height
    let unit = max(0.35, min(w, h) / 1000.0)
    let full = CGRect(x: 0, y: 0, width: w, height: h)

    // 1) 晨曦天空渐变
    let skyA = [rgbColor(0x5576c0), rgbColor(0x8ea8e2), rgbColor(0xf5b8c9), rgbColor(0xffd9ba), rgbColor(0xfff0db)]
    let skyB = [rgbColor(0x6a86ce), rgbColor(0xa9b6e6), rgbColor(0xffc4d0), rgbColor(0xffcf9f), rgbColor(0xffe9cf)]
    let sky = gradientLayer(frame: full, colors: skyA, locations: [0, 0.28, 0.54, 0.78, 1])
    root.addSublayer(sky)
    animateColors(sky, from: skyA, to: skyB, duration: 22)
    root.backgroundColor = theme.baseCGColor

    // 2) 朝阳与光晕
    let sunCx = w * 0.72, sunY = h * 0.66
    let sunGlow = glowLayer(frame: CGRect(x: sunCx - 260 * unit, y: sunY - 200 * unit, width: 520 * unit, height: 400 * unit),
                            colors: [rgbColor(0xfff7d6, 0.85), rgbColor(0xffd9a0, 0.40), rgbColor(0xffd0a0, 0)],
                            locations: [0, 0.45, 0.86])
    root.addSublayer(sunGlow)
    animateTransform(sunGlow, from: CATransform3DMakeScale(0.94, 0.94, 1), to: CATransform3DMakeScale(1.06, 1.06, 1), duration: 7.5)
    animateOpacity(sunGlow, from: 0.72, to: 1.0, duration: 5.5)
    let sunR = 44 * unit
    let sun = CALayer()
    sun.frame = CGRect(x: sunCx - sunR, y: sunY - sunR, width: sunR * 2, height: sunR * 2)
    sun.cornerRadius = sunR
    sun.backgroundColor = rgbColor(0xfffbe6, 0.95)
    root.addSublayer(sun)
    animateOpacity(sun, from: 0.84, to: 1.0, duration: 6.0)

    // 3) 晨光光束（两条柔光）
    let beam1 = glowLayer(frame: CGRect(x: sunCx - 230 * unit, y: -h * 0.1, width: 460 * unit, height: h * 0.95),
                          colors: [rgbColor(0xfff1c8, 0.20), rgbColor(0xffe2b0, 0.08), rgbColor(0xfff1c8, 0)],
                          locations: [0, 0.5, 0.88])
    root.addSublayer(beam1)
    animateTransform(beam1, from: rotTrans(0.32, -w * 0.03, 0), to: rotTrans(0.20, w * 0.03, 0), duration: 20)
    let beam2 = glowLayer(frame: CGRect(x: sunCx - 170 * unit, y: -h * 0.05, width: 340 * unit, height: h * 0.85),
                          colors: [rgbColor(0xffe6bd, 0.16), rgbColor(0xffd9a6, 0.06), rgbColor(0xffe6bd, 0)],
                          locations: [0, 0.5, 0.88])
    root.addSublayer(beam2)
    animateTransform(beam2, from: rotTrans(0.48, w * 0.02, 0), to: rotTrans(0.34, -w * 0.02, 0), duration: 24, delay: 1.2)

    // 4) 云海（缓慢流动的柔光云团）
    var rng = SeededRandom(0x5A4B0E)
    let cloudSpecs: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, [CGColor], CFTimeInterval, CGFloat, CFTimeInterval)] = [
      (0.18, 0.76, 0.60, 0.20, 0.0, [rgbColor(0xffffff, 0.62), rgbColor(0xffe9ee, 0.32), rgbColor(0xffffff, 0)], 30, 0.075, 0),
      (0.62, 0.80, 0.55, 0.18, 0.0, [rgbColor(0xfff3f0, 0.58), rgbColor(0xffdbe6, 0.28), rgbColor(0xfff3f0, 0)], 38, 0.06, 2.0),
      (0.36, 0.62, 0.72, 0.22, 0.0, [rgbColor(0xffffff, 0.42), rgbColor(0xffe4ec, 0.20), rgbColor(0xffffff, 0)], 46, 0.05, 1.0),
      (0.84, 0.66, 0.42, 0.15, 0.0, [rgbColor(0xfff8ee, 0.52), rgbColor(0xffe4d2, 0.24), rgbColor(0xfff8ee, 0)], 34, 0.07, 3.2),
      (0.06, 0.58, 0.46, 0.15, 0.0, [rgbColor(0xffffff, 0.38), rgbColor(0xffeef2, 0.18), rgbColor(0xffffff, 0)], 42, 0.055, 4.4),
      (0.50, 0.88, 0.80, 0.20, 0.0, [rgbColor(0xfff6e6, 0.50), rgbColor(0xffdfc9, 0.22), rgbColor(0xfff6e6, 0)], 36, 0.065, 5.0),
    ]
    for (cx, cy, cw, ch, _, colors, dur, amp, delay) in cloudSpecs {
      let frame = CGRect(x: w * cx - w * cw / 2, y: h * cy - h * ch / 2, width: w * cw, height: h * ch)
      let cloud = glowLayer(frame: frame, colors: colors, locations: [0, 0.48, 0.86])
      root.addSublayer(cloud)
      animatePosition(cloud, from: CGPoint(x: cloud.position.x - w * amp, y: cloud.position.y),
                      to: CGPoint(x: cloud.position.x + w * amp, y: cloud.position.y + h * 0.008),
                      duration: dur, delay: delay)
    }

    // 5) 远山与湖面
    let mountains = CAShapeLayer()
    mountains.frame = full
    mountains.path = hillPath(size: CGSize(width: w, height: h), base: 0.16, peaks: [
      (0.0, 0.20), (0.16, 0.27), (0.32, 0.21), (0.48, 0.30), (0.66, 0.22), (0.82, 0.28), (1.0, 0.20),
    ])
    mountains.fillColor = rgbColor(0x8c7eb8, 0.55)
    root.addSublayer(mountains)
    let hills = CAShapeLayer()
    hills.frame = full
    hills.path = hillPath(size: CGSize(width: w, height: h), base: 0.105, peaks: [
      (0.0, 0.135), (0.20, 0.18), (0.42, 0.125), (0.62, 0.185), (0.82, 0.14), (1.0, 0.16),
    ])
    hills.fillColor = rgbColor(0x6c619a, 0.78)
    root.addSublayer(hills)
    let water = gradientLayer(frame: CGRect(x: 0, y: 0, width: w, height: h * 0.11),
                              colors: [rgbColor(0xf7cfd0, 0.70), rgbColor(0xe3a9bd, 0.85), rgbColor(0xa87fa4, 0.92)],
                              locations: [0, 0.55, 1])
    root.addSublayer(water)
    for i in 0..<3 {
      let shimmer = gradientLayer(frame: CGRect(x: w * (0.18 + 0.22 * CGFloat(i)), y: h * (0.045 + 0.012 * CGFloat(i)),
                                                width: w * 0.24, height: max(2, 4 * unit)),
                                  colors: [rgbColor(0xffffff, 0), rgbColor(0xfff4ee, 0.55), rgbColor(0xffffff, 0)],
                                  locations: [0, 0.5, 1], start: CGPoint(x: 0, y: 0.5), end: CGPoint(x: 1, y: 0.5))
      root.addSublayer(shimmer)
      animateOpacity(shimmer, from: 0.15, to: 0.85, duration: 4.2 + Double(i) * 0.9, delay: Double(i) * 1.1)
      animatePosition(shimmer, from: CGPoint(x: shimmer.position.x - w * 0.03, y: shimmer.position.y),
                      to: CGPoint(x: shimmer.position.x + w * 0.03, y: shimmer.position.y), duration: 9 + Double(i) * 2, delay: Double(i) * 0.7)
    }

    // 6) 飘落花瓣（摇曳下落 + 自转）
    let petalCount = max(10, min(18, Int(w / 180)))
    let pinks: [CGColor] = [rgbColor(0xff9fb8, 0.90), rgbColor(0xffc0d1, 0.88), rgbColor(0xffd5e0, 0.86), rgbColor(0xff8fae, 0.88)]
    for i in 0..<petalCount {
      let pw = rng.range(14, 22) * max(0.6, unit)
      let ph = pw * 0.62
      let petal = CAShapeLayer()
      petal.bounds = CGRect(x: 0, y: 0, width: pw, height: ph)
      petal.path = petalPath(w: pw, h: ph)
      petal.fillColor = pinks[i % pinks.count]
      petal.anchorPoint = CGPoint(x: 0.5, y: 0.5)
      let startX = rng.range(0.02, 0.98) * w
      let startY = h + ph
      petal.position = CGPoint(x: startX, y: startY)
      root.addSublayer(petal)
      let duration = rng.range(10, 18)
      let delay = rng.range(0, 7.5)
      let sway = rng.range(22, 58) * max(0.5, unit)
      let drift = rng.range(-0.10, 0.10) * w
      let steps = 8
      var pts: [CGPoint] = []
      for s in 0...steps {
        let t = CGFloat(s) / CGFloat(steps)
        let y = startY + (-h * 1.08 - ph) * t
        let x = startX + drift * t + sin(t * .pi * 3.0) * sway
        pts.append(CGPoint(x: x, y: y))
      }
      let move = CAKeyframeAnimation(keyPath: "position")
      move.values = pts.map { NSValue(point: $0) }
      move.keyTimes = (0...steps).map { NSNumber(value: Double($0) / Double(steps)) }
      move.timingFunction = CAMediaTimingFunction(name: .linear)
      move.duration = duration
      move.repeatCount = .infinity
      move.beginTime = CACurrentMediaTime() + delay
      petal.add(move, forKey: "fall")
      let spin = CABasicAnimation(keyPath: "transform.rotation.z")
      spin.fromValue = rng.range(-0.4, 0.4)
      spin.toValue = rng.range(-0.4, 0.4) + (i % 2 == 0 ? 2 * .pi : -2 * .pi)
      spin.duration = rng.range(4.5, 8.5)
      spin.repeatCount = .infinity
      spin.beginTime = CACurrentMediaTime() + delay
      petal.add(spin, forKey: "spin")
      animatedLayerCount += 2
    }
  }

  private func petalPath(w: CGFloat, h: CGFloat) -> CGPath {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: 0, y: h * 0.5))
    p.addCurve(to: CGPoint(x: w, y: h * 0.5),
               control1: CGPoint(x: w * 0.22, y: h * 1.02), control2: CGPoint(x: w * 0.78, y: h * 0.98))
    p.addCurve(to: CGPoint(x: 0, y: h * 0.5),
               control1: CGPoint(x: w * 0.80, y: h * 0.10), control2: CGPoint(x: w * 0.20, y: h * 0.06))
    p.closeSubpath()
    return p
  }
}
