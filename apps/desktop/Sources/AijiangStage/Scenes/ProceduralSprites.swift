import CoreGraphics
import Metal

private extension CGColor {
  func withAlphaComponent(_ a: CGFloat) -> CGColor {
    copy(alpha: a) ?? self
  }
}

/// 烘焙贴图平面（运行时 Core Graphics 程序化绘制 → MTLTexture，确定性种子，无外部图片）。
struct BakedSprite {
  let id: String
  let texture: MTLTexture
  let rect: SIMD4<Float>     // uv x, y, w, h
  let depth: Float
  let brightness: Float
  let motion: SIMD4<Float>   // period, phase, swayAmpPx@1000H, mode (0 none, 1 bottom sway, 3 top sway, 5 blink)
  let rows: Int
}

enum ProceduralSprites {
  private struct RNG {
    var state: UInt64
    init(_ seed: UInt64) { state = seed &* 6364136223846793005 &+ 1442695040888963407 }
    mutating func next() -> Double {
      state = state &* 6364136223846793005 &+ 1442695040888963407
      return Double((state >> 33) & 0x7fffffff) / Double(0x7fffffff)
    }
    mutating func range(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * CGFloat(next()) }
  }

  static func c(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255.0,
            green: CGFloat((hex >> 8) & 0xff) / 255.0,
            blue: CGFloat(hex & 0xff) / 255.0, alpha: a)
  }

  private static func fill(_ ctx: CGContext, _ r: CGRect, _ color: CGColor) {
    ctx.setFillColor(color)
    ctx.fill(r)
  }

  private static func rr(_ ctx: CGContext, _ r: CGRect, _ radius: CGFloat, _ color: CGColor) {
    ctx.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil))
    ctx.setFillColor(color)
    ctx.fillPath()
  }

  private static func strokeRR(_ ctx: CGContext, _ r: CGRect, _ radius: CGFloat, _ color: CGColor, _ width: CGFloat) {
    ctx.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil))
    ctx.setStrokeColor(color)
    ctx.setLineWidth(width)
    ctx.strokePath()
  }

  private static func ellipse(_ ctx: CGContext, _ r: CGRect, _ color: CGColor) {
    ctx.setFillColor(color)
    ctx.fillEllipse(in: r)
  }

  private static func strokeEllipse(_ ctx: CGContext, _ r: CGRect, _ color: CGColor, _ width: CGFloat) {
    ctx.setStrokeColor(color)
    ctx.setLineWidth(width)
    ctx.strokeEllipse(in: r)
  }

  private static func path(_ ctx: CGContext, _ pts: [CGPoint], _ color: CGColor, _ width: CGFloat, cap: CGLineCap = .round) {
    guard let first = pts.first else { return }
    ctx.beginPath()
    ctx.move(to: first)
    for p in pts.dropFirst() { ctx.addLine(to: p) }
    ctx.setStrokeColor(color)
    ctx.setLineWidth(width)
    ctx.setLineCap(cap)
    ctx.setLineJoin(.round)
    ctx.strokePath()
  }

  private static func bezier(_ ctx: CGContext, _ p0: CGPoint, _ c1: CGPoint, _ c2: CGPoint, _ p1: CGPoint,
                             _ color: CGColor, _ width: CGFloat) {
    ctx.beginPath()
    ctx.move(to: p0)
    ctx.addCurve(to: p1, control1: c1, control2: c2)
    ctx.setStrokeColor(color)
    ctx.setLineWidth(width)
    ctx.setLineCap(.round)
    ctx.strokePath()
  }

  private static func quad(_ ctx: CGContext, _ p0: CGPoint, _ ctrl: CGPoint, _ p1: CGPoint, _ color: CGColor, _ width: CGFloat) {
    ctx.beginPath()
    ctx.move(to: p0)
    ctx.addQuadCurve(to: p1, control: ctrl)
    ctx.setStrokeColor(color)
    ctx.setLineWidth(width)
    ctx.setLineCap(.round)
    ctx.strokePath()
  }

  private static func gradient(_ ctx: CGContext, _ r: CGRect, _ colors: [CGColor], _ locs: [CGFloat],
                               _ start: CGPoint, _ end: CGPoint) {
    guard let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: locs) else { return }
    ctx.saveGState()
    ctx.clip(to: r)
    ctx.drawLinearGradient(grad, start: start, end: end, options: [])
    ctx.restoreGState()
  }

  private static func rrGradient(_ ctx: CGContext, _ r: CGRect, _ radius: CGFloat, _ colors: [CGColor], _ locs: [CGFloat],
                                 _ start: CGPoint, _ end: CGPoint) {
    guard let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: locs) else { return }
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil))
    ctx.clip()
    ctx.drawLinearGradient(grad, start: start, end: end, options: [])
    ctx.restoreGState()
  }

  /// 在椭圆内绘制径向渐变（用于柔和阴影 / 高光 / 球体体积感）。
  private static func radialInEllipse(_ ctx: CGContext, _ r: CGRect, center: CGPoint, radius: CGFloat,
                                      _ colors: [CGColor], _ locs: [CGFloat]) {
    guard let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: locs) else { return }
    ctx.saveGState()
    ctx.addEllipse(in: r)
    ctx.clip()
    ctx.drawRadialGradient(grad, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
    ctx.restoreGState()
  }

  /// 柔和投影（无模糊滤镜：多层透明椭圆，保持烘焙确定性）。
  private static func softShadow(_ ctx: CGContext, _ r: CGRect, _ hex: UInt32, _ alpha: CGFloat) {
    for i in stride(from: 3, through: 1, by: -1) {
      let k = CGFloat(i) / 3.0
      let e = CGRect(x: r.midX - r.width * (0.5 + 0.14 * k), y: r.midY - r.height * (0.5 + 0.18 * k),
                     width: r.width * (1.0 + 0.28 * k), height: r.height * (1.0 + 0.36 * k))
      ellipse(ctx, e, c(hex, alpha * (0.45 - 0.12 * k)))
    }
  }

  private static func sphere(_ ctx: CGContext, _ r: CGRect, _ hex: UInt32, hi: CGFloat = 0.55) {
    ellipse(ctx, r, c(hex))
    let ctr = CGPoint(x: r.minX + r.width * 0.36, y: r.minY + r.height * 0.32)
    radialInEllipse(ctx, r, center: ctr, radius: max(r.width, r.height) * 0.7,
                    [c(0xFFFFFF, hi), c(0xFFFFFF, 0.0)], [0, 1])
  }

  private static func woodGrain(_ ctx: CGContext, _ r: CGRect, color: CGColor, count: Int, seed: UInt64, amp: CGFloat = 1.4) {
    var rng = RNG(seed)
    for _ in 0..<count {
      let y = r.minY + rng.range(3, max(4, r.height - 3))
      let x0 = r.minX + rng.range(0, max(1, r.width * 0.25))
      let len = rng.range(r.width * 0.22, r.width * 0.72)
      let x1 = min(r.maxX, x0 + len)
      let a = rng.range(-amp, amp)
      bezier(ctx, CGPoint(x: x0, y: y), CGPoint(x: x0 + len * 0.33, y: y + a),
             CGPoint(x: x0 + len * 0.66, y: y - a), CGPoint(x: x1, y: y + a * 0.35), color, 1.3)
    }
  }

  private static func leaf(_ ctx: CGContext, cx: CGFloat, cy: CGFloat, w: CGFloat, h: CGFloat, angle: CGFloat, color: CGColor, vein: CGColor? = nil) {
    ctx.saveGState()
    ctx.translateBy(x: cx, y: cy)
    ctx.rotate(by: angle)
    ctx.setFillColor(color)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: 0, y: -h / 2))
    ctx.addCurve(to: CGPoint(x: w / 2, y: 0), control1: CGPoint(x: w * 0.42, y: -h * 0.36), control2: CGPoint(x: w / 2, y: -h * 0.12))
    ctx.addCurve(to: CGPoint(x: 0, y: h / 2), control1: CGPoint(x: w / 2, y: h * 0.12), control2: CGPoint(x: w * 0.42, y: h * 0.36))
    ctx.addCurve(to: CGPoint(x: -w / 2, y: 0), control1: CGPoint(x: -w * 0.42, y: h * 0.36), control2: CGPoint(x: -w / 2, y: h * 0.12))
    ctx.addCurve(to: CGPoint(x: 0, y: -h / 2), control1: CGPoint(x: -w / 2, y: -h * 0.12), control2: CGPoint(x: -w * 0.42, y: -h * 0.36))
    ctx.fillPath()
    if let vein = vein {
      ctx.beginPath()
      ctx.move(to: CGPoint(x: 0, y: -h * 0.42))
      ctx.addLine(to: CGPoint(x: 0, y: h * 0.42))
      ctx.setStrokeColor(vein)
      ctx.setLineWidth(max(1, w * 0.04))
      ctx.strokePath()
    }
    ctx.restoreGState()
  }

  /// 带体积感的叶片：底色 → 偏上受光叠层 → 叶脉 → 边缘暖光。
  private static func shadedLeaf(_ ctx: CGContext, cx: CGFloat, cy: CGFloat, w: CGFloat, h: CGFloat, angle: CGFloat,
                                 base: UInt32, lit: UInt32 = 0xFFFFFF, vein: CGFloat = 0.20) {
    leaf(ctx, cx: cx, cy: cy, w: w, h: h, angle: angle, color: c(base), vein: c(0xFFFFFF, vein * 0.9))
    leaf(ctx, cx: cx - w * 0.07, cy: cy - h * 0.08, w: w * 0.68, h: h * 0.72, angle: angle - 0.06, color: c(lit, 0.20))
    leaf(ctx, cx: cx - w * 0.12, cy: cy - h * 0.14, w: w * 0.34, h: h * 0.40, angle: angle - 0.10, color: c(lit, 0.22))
    ctx.saveGState()
    ctx.translateBy(x: cx, y: cy)
    ctx.rotate(by: angle)
    quad(ctx, CGPoint(x: -w * 0.26, y: -h * 0.24), CGPoint(x: 0, y: -h * 0.48), CGPoint(x: w * 0.26, y: -h * 0.24), c(lit, 0.30), max(1.2, w * 0.05))
    ctx.restoreGState()
  }

  private static func heart(_ ctx: CGContext, cx: CGFloat, cy: CGFloat, size: CGFloat, _ color: CGColor) {
    let s = size
    ellipse(ctx, CGRect(x: cx - s * 0.5, y: cy - s * 0.36, width: s * 0.56, height: s * 0.56), color)
    ellipse(ctx, CGRect(x: cx - s * 0.06, y: cy - s * 0.36, width: s * 0.56, height: s * 0.56), color)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: cx - s * 0.48, y: cy + s * 0.02))
    ctx.addLine(to: CGPoint(x: cx + s * 0.48, y: cy + s * 0.02))
    ctx.addLine(to: CGPoint(x: cx, y: cy + s * 0.58))
    ctx.closePath()
    ctx.setFillColor(color)
    ctx.fillPath()
  }

  private static func star(_ ctx: CGContext, cx: CGFloat, cy: CGFloat, r: CGFloat, _ color: CGColor, points: Int = 5) {
    ctx.beginPath()
    for i in 0..<(points * 2) {
      let a = CGFloat(i) * .pi / CGFloat(points) - .pi / 2
      let rr = i % 2 == 0 ? r : r * 0.45
      let p = CGPoint(x: cx + cos(a) * rr, y: cy + sin(a) * rr)
      if i == 0 { ctx.move(to: p) } else { ctx.addLine(to: p) }
    }
    ctx.closePath()
    ctx.setFillColor(color)
    ctx.fillPath()
  }

  private static func makeTexture(device: MTLDevice, designW: CGFloat, designH: CGFloat, maxWidth: Int, draw: (CGContext) -> Void) -> MTLTexture? {
    let pixelW = max(32, min(maxWidth, Int(designW.rounded())))
    let pixelH = max(16, Int((CGFloat(pixelW) * designH / designW).rounded()))
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let ctx = CGContext(data: nil, width: pixelW, height: pixelH, bitsPerComponent: 8,
                              bytesPerRow: pixelW * 4, space: cs,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high
    ctx.clear(CGRect(x: 0, y: 0, width: pixelW, height: pixelH))
    // 翻转到 y 向下的设计坐标（局部设计像素，与 1600×1000 基准一致）
    ctx.translateBy(x: 0, y: CGFloat(pixelH))
    ctx.scaleBy(x: CGFloat(pixelW) / designW, y: -CGFloat(pixelH) / designH)
    draw(ctx)
    guard let data = ctx.data else { return nil }
    let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: pixelW, height: pixelH, mipmapped: false)
    desc.usage = [.shaderRead]
    desc.storageMode = .shared
    guard let tex = device.makeTexture(descriptor: desc) else { return nil }
    tex.replace(region: MTLRegionMake2D(0, 0, pixelW, pixelH), mipmapLevel: 0, withBytes: data, bytesPerRow: pixelW * 4)
    return tex
  }

  // MARK: - 全部烘焙贴图

  static func bakeAll(device: MTLDevice) -> [BakedSprite] {
    var out: [BakedSprite] = []
    func add(_ id: String, rect: SIMD4<Float>, designW: CGFloat, designH: CGFloat, depth: Float,
             brightness: Float = 1.0, motion: SIMD4<Float> = SIMD4<Float>(1, 0, 0, 0),
             draw: (CGContext) -> Void) {
      let maxW = 1600
      guard let tex = makeTexture(device: device, designW: designW, designH: designH, maxWidth: maxW, draw: draw) else { return }
      out.append(BakedSprite(id: id, texture: tex, rect: rect, depth: depth, brightness: brightness, motion: motion, rows: 8))
    }

    let wood = c(StudyPalette.woodFrame)
    let woodLight = c(StudyPalette.woodLight)
    let woodDark = c(StudyPalette.woodDark)
    let woodDeep = c(StudyPalette.woodDeep)
    let cream = c(StudyPalette.creamTop)
    let line = c(0x5A3324)

    // 1) 窗框（玻璃区域透明，透出场景天空）
    add("window-frame", rect: SIMD4<Float>(0.05, 0.07, 0.54, 0.55), designW: 864, designH: 550, depth: 0.10) { ctx in
      // 外框奶油色窗套 + 柔和落影
      rr(ctx, CGRect(x: 0, y: 0, width: 864, height: 550), 13, c(StudyPalette.creamTop))
      rrGradient(ctx, CGRect(x: 0, y: 0, width: 864, height: 550), 13,
                 [c(StudyPalette.creamTop), c(StudyPalette.creamMid), c(StudyPalette.wallWarm, 0.92)], [0, 0.55, 1],
                 CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 550))
      // outer casing bevel
      rr(ctx, CGRect(x: 2, y: 2, width: 860, height: 546), 12, c(0xFFFFFF, 0.30))
      rr(ctx, CGRect(x: 6, y: 6, width: 852, height: 538), 10, c(StudyPalette.woodLight, 0.55))
      // wooden frame gradient + grain
      gradient(ctx, CGRect(x: 12, y: 11, width: 840, height: 528),
               [c(0xD3A074), c(StudyPalette.woodFrame), c(0xA5764F)], [0, 0.5, 1],
               CGPoint(x: 0, y: 11), CGPoint(x: 0, y: 539))
      woodGrain(ctx, CGRect(x: 12, y: 11, width: 840, height: 528), color: woodDark.withAlphaComponent(0.18), count: 16, seed: 0x1111, amp: 1.8)
      // glass hole
      ctx.clear(CGRect(x: 32, y: 20, width: 800, height: 495))
      // inner bevel: bright top-left, shadow bottom-right of wooden frame
      path(ctx, [CGPoint(x: 15, y: 526), CGPoint(x: 15, y: 15), CGPoint(x: 848, y: 15)], c(0xFFF2DE, 0.72), 3.2)
      path(ctx, [CGPoint(x: 21, y: 515), CGPoint(x: 21, y: 21), CGPoint(x: 832, y: 21)], woodDark.withAlphaComponent(0.42), 2.2)
      path(ctx, [CGPoint(x: 34, y: 513), CGPoint(x: 34, y: 22), CGPoint(x: 830, y: 22)], c(0xFFFFFF, 0.26), 2)
      // muntins: 2 vertical + 1 horizontal with bevels + grain
      for mx in [CGFloat(32 + 800.0 / 3.0), CGFloat(32 + 1600.0 / 3.0)] {
        gradient(ctx, CGRect(x: mx - 5.5, y: 20, width: 11, height: 495),
                 [c(0xD0A075), wood, c(0xA97951)], [0, 0.5, 1], CGPoint(x: mx - 5.5, y: 0), CGPoint(x: mx + 5.5, y: 0))
        fill(ctx, CGRect(x: mx - 5.5, y: 20, width: 2.6, height: 495), c(0xFFF0D8, 0.65))
        fill(ctx, CGRect(x: mx + 2.8, y: 20, width: 2.2, height: 495), woodDark.withAlphaComponent(0.42))
        fill(ctx, CGRect(x: mx - 5.5, y: 20, width: 11, height: 2.4), c(0xFFF0D8, 0.4))
      }
      let hy = CGFloat(20 + 495 * 0.47)
      gradient(ctx, CGRect(x: 32, y: hy - 5.5, width: 800, height: 11),
               [c(0xD0A075), wood, c(0xA97951)], [0, 0.5, 1], CGPoint(x: 0, y: hy - 5.5), CGPoint(x: 0, y: hy + 5.5))
      fill(ctx, CGRect(x: 32, y: hy - 5.5, width: 800, height: 2.6), c(0xFFF0D8, 0.65))
      fill(ctx, CGRect(x: 32, y: hy + 2.8, width: 800, height: 2.2), woodDark.withAlphaComponent(0.42))
      // latch
      rr(ctx, CGRect(x: 416, y: hy - 13, width: 32, height: 26), 6, c(StudyPalette.creamTop, 0.96))
      gradient(ctx, CGRect(x: 420, y: hy - 9, width: 24, height: 18),
               [c(0xFFF6E6), c(StudyPalette.woodLight), c(StudyPalette.woodFrame)], [0, 0.55, 1],
               CGPoint(x: 420, y: hy - 9), CGPoint(x: 444, y: hy + 9))
      ellipse(ctx, CGRect(x: 426, y: hy - 3, width: 4, height: 4), woodDark.withAlphaComponent(0.55))
      ellipse(ctx, CGRect(x: 434, y: hy - 3, width: 4, height: 4), woodDark.withAlphaComponent(0.55))
      // sill: top face + front face + shadow
      gradient(ctx, CGRect(x: 0, y: 515, width: 864, height: 14),
               [c(0xFFF8EC), c(StudyPalette.woodLight)], [0, 1], CGPoint(x: 0, y: 515), CGPoint(x: 0, y: 529))
      gradient(ctx, CGRect(x: 0, y: 527, width: 864, height: 23),
               [c(StudyPalette.woodLight), c(StudyPalette.woodFrame, 0.95)], [0, 1], CGPoint(x: 0, y: 527), CGPoint(x: 0, y: 550))
      woodGrain(ctx, CGRect(x: 0, y: 530, width: 864, height: 20), color: woodDark.withAlphaComponent(0.16), count: 7, seed: 0x2A2A, amp: 0.8)
      path(ctx, [CGPoint(x: 2, y: 528), CGPoint(x: 862, y: 528)], c(0xFFF6E6, 0.72), 1.8)
      path(ctx, [CGPoint(x: 2, y: 548), CGPoint(x: 862, y: 548)], woodDark.withAlphaComponent(0.50), 3)
      // soft warm bounce on the upper-left casing
      gradient(ctx, CGRect(x: 0, y: 0, width: 864, height: 80),
               [c(StudyPalette.sunGlow, 0.22), c(StudyPalette.sunGlow, 0.0)], [0, 1], CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 80))
    }

    // 2) 飘窗坐垫 + 抱枕 + 圆润大眼猫
    add("window-seat-cat", rect: SIMD4<Float>(0.04, 0.575, 0.60, 0.185), designW: 960, designH: 185, depth: 0.35) { ctx in
      // cabinet front with wood grain + panel shading
      gradient(ctx, CGRect(x: 20, y: 118, width: 920, height: 67),
               [c(StudyPalette.woodFrame), c(0xAE7B54), c(StudyPalette.woodDark, 0.96)], [0, 0.55, 1],
               CGPoint(x: 0, y: 118), CGPoint(x: 0, y: 185))
      woodGrain(ctx, CGRect(x: 20, y: 118, width: 920, height: 67), color: woodDeep.withAlphaComponent(0.16), count: 12, seed: 0xCAB1, amp: 1.4)
      for i in 0..<2 {
        let x: CGFloat = 70 + CGFloat(i) * 430
        rr(ctx, CGRect(x: x, y: 130, width: 390, height: 46), 8, c(StudyPalette.woodLight, 0.22))
        gradient(ctx, CGRect(x: x, y: 130, width: 390, height: 46),
                 [c(0xFFFFFF, 0.22), c(0xFFFFFF, 0.0), c(StudyPalette.woodDark, 0.22)], [0, 0.4, 1],
                 CGPoint(x: x, y: 130), CGPoint(x: x, y: 176))
        strokeRR(ctx, CGRect(x: x, y: 130, width: 390, height: 46), 8, woodDark.withAlphaComponent(0.38), 2)
        sphere(ctx, CGRect(x: x + 181, y: 146, width: 28, height: 18), StudyPalette.creamTop, hi: 0.7)
        ellipse(ctx, CGRect(x: x + 191, y: 153, width: 8, height: 4), woodDark.withAlphaComponent(0.25))
      }
      fill(ctx, CGRect(x: 0, y: 116, width: 24, height: 69), c(StudyPalette.woodDark))
      fill(ctx, CGRect(x: 936, y: 116, width: 24, height: 69), c(StudyPalette.woodDark))
      fill(ctx, CGRect(x: 22, y: 116, width: 3, height: 69), c(0xFFFFFF, 0.20))
      // seat cushion with soft top light + woven texture
      rr(ctx, CGRect(x: 8, y: 44, width: 944, height: 80), 24, c(StudyPalette.rugCream))
      gradient(ctx, CGRect(x: 8, y: 44, width: 944, height: 80),
               [c(0xFFFCF5), c(StudyPalette.rugCream), c(StudyPalette.curtainShade, 0.92)], [0, 0.50, 1],
               CGPoint(x: 0, y: 44), CGPoint(x: 0, y: 124))
      gradient(ctx, CGRect(x: 8, y: 44, width: 944, height: 30),
               [c(0xFFFFFF, 0.55), c(0xFFFFFF, 0.0)], [0, 1], CGPoint(x: 0, y: 44), CGPoint(x: 0, y: 74))
      for i in 0..<15 {
        let x = 20 + CGFloat(i) * 64
        fill(ctx, CGRect(x: x, y: 48, width: 1.4, height: 70), c(StudyPalette.curtainShade, 0.14))
      }
      strokeRR(ctx, CGRect(x: 12, y: 48, width: 936, height: 72), 22, c(StudyPalette.rugPeach, 0.38), 2.5)
      strokeRR(ctx, CGRect(x: 16, y: 52, width: 928, height: 64), 20, c(0xFFFFFF, 0.35), 1.6)
      for i in 0..<7 {
        sphere(ctx, CGRect(x: 68 + CGFloat(i) * 130, y: 80, width: 9, height: 9), StudyPalette.curtainShade, hi: 0.6)
      }
      // back trim
      gradient(ctx, CGRect(x: 16, y: 20, width: 928, height: 26),
               [c(0xFFFBF3), c(StudyPalette.creamTop, 0.94)], [0, 1], CGPoint(x: 0, y: 20), CGPoint(x: 0, y: 46))
      rr(ctx, CGRect(x: 16, y: 20, width: 928, height: 26), 9, c(0x000000, 0.0))
      // left peach cushion with flower appliqué
      softShadow(ctx, CGRect(x: 58, y: 24, width: 150, height: 108), 0xD98C7C, 0.32)
      ellipse(ctx, CGRect(x: 58, y: 18, width: 150, height: 112), c(StudyPalette.rugPeach))
      radialInEllipse(ctx, CGRect(x: 58, y: 18, width: 150, height: 112),
                      center: CGPoint(x: 104, y: 46), radius: 96,
                      [c(0xFFE2D7, 0.70), c(0xFFE2D7, 0.0)], [0, 1])
      ellipse(ctx, CGRect(x: 76, y: 32, width: 114, height: 82), c(0xFFD3C6, 0.75))
      for i in 0..<5 {
        let a = CGFloat(i) * .pi * 2 / 5 - .pi / 2
        ellipse(ctx, CGRect(x: 133 + cos(a) * 30 - 6, y: 74 + sin(a) * 21 - 6, width: 12, height: 12), c(StudyPalette.rugCream, 0.95))
      }
      sphere(ctx, CGRect(x: 126, y: 67, width: 14, height: 14), StudyPalette.lampShade, hi: 0.7)
      // right lavender cushion with dots
      softShadow(ctx, CGRect(x: 790, y: 30, width: 138, height: 104), 0x9A86C0, 0.30)
      rr(ctx, CGRect(x: 790, y: 26, width: 138, height: 104), 34, c(StudyPalette.rugLavender))
      gradient(ctx, CGRect(x: 790, y: 26, width: 138, height: 104),
               [c(0xFFFFFF, 0.35), c(0xFFFFFF, 0.0), c(0xA996D6, 0.35)], [0, 0.45, 1],
               CGPoint(x: 0, y: 26), CGPoint(x: 0, y: 130))
      rr(ctx, CGRect(x: 800, y: 34, width: 118, height: 86), 28, c(0xEFE5FC, 0.55))
      for i in 0..<3 {
        for j in 0..<2 {
          sphere(ctx, CGRect(x: 818 + CGFloat(i) * 34, y: 50 + CGFloat(j) * 34, width: 10, height: 10), StudyPalette.rugCream, hi: 0.65)
        }
      }

      // ---- cat (round head, big open eyes, fluffy chest, toe beans) ----
      let orange = c(StudyPalette.catOrange)
      let catCream = c(StudyPalette.catCream)
      let catStripe = c(StudyPalette.catStripe)
      let earPink = c(StudyPalette.catPink)
      // soft shadow on cushion
      softShadow(ctx, CGRect(x: 470, y: 106, width: 200, height: 24), StudyPalette.stageShadow, 0.40)
      // body (fluffy loaf)
      ellipse(ctx, CGRect(x: 480, y: 50, width: 182, height: 78), orange)
      radialInEllipse(ctx, CGRect(x: 480, y: 50, width: 182, height: 78),
                      center: CGPoint(x: 548, y: 60), radius: 110,
                      [c(0xFFD3A6, 0.62), c(0xFFD3A6, 0.0)], [0, 1])
      ellipse(ctx, CGRect(x: 512, y: 82, width: 120, height: 42), c(StudyPalette.catCream, 0.95))
      // back stripes
      for i in 0..<4 {
        let bx = 590 + CGFloat(i) * 20
        bezier(ctx, CGPoint(x: bx, y: 54), CGPoint(x: bx + 9, y: 68), CGPoint(x: bx + 8, y: 82), CGPoint(x: bx, y: 94),
               catStripe.withAlphaComponent(0.72), 5)
      }
      // tail base (tail is separate sprite at right)
      ellipse(ctx, CGRect(x: 640, y: 84, width: 26, height: 22), orange)
      // chest fluff scallops
      ellipse(ctx, CGRect(x: 478, y: 88, width: 86, height: 34), catCream)
      for i in 0..<3 {
        ellipse(ctx, CGRect(x: 482 + CGFloat(i) * 26, y: 108, width: 24, height: 18), catCream)
      }
      // ears (rounded triangles) with inner pink
      func ear(_ pts: [CGPoint], _ inner: [CGPoint]) {
        ctx.beginPath()
        ctx.move(to: pts[0])
        ctx.addQuadCurve(to: pts[1], control: pts[2])
        ctx.addQuadCurve(to: pts[3], control: pts[4])
        ctx.closePath()
        ctx.setFillColor(orange)
        ctx.fillPath()
        ctx.beginPath()
        ctx.move(to: inner[0])
        ctx.addQuadCurve(to: inner[1], control: inner[2])
        ctx.addQuadCurve(to: inner[3], control: inner[4])
        ctx.closePath()
        ctx.setFillColor(earPink)
        ctx.fillPath()
      }
      ear([CGPoint(x: 466, y: 44), CGPoint(x: 472, y: 10), CGPoint(x: 466, y: 22), CGPoint(x: 504, y: 32), CGPoint(x: 490, y: 16)],
          [CGPoint(x: 476, y: 38), CGPoint(x: 480, y: 20), CGPoint(x: 477, y: 27), CGPoint(x: 496, y: 33), CGPoint(x: 489, y: 24)])
      ear([CGPoint(x: 526, y: 32), CGPoint(x: 558, y: 10), CGPoint(x: 540, y: 16), CGPoint(x: 564, y: 44), CGPoint(x: 562, y: 22)],
          [CGPoint(x: 534, y: 33), CGPoint(x: 550, y: 20), CGPoint(x: 543, y: 24), CGPoint(x: 554, y: 38), CGPoint(x: 553, y: 27)])
      // head
      ellipse(ctx, CGRect(x: 462, y: 22, width: 104, height: 92), orange)
      radialInEllipse(ctx, CGRect(x: 462, y: 22, width: 104, height: 92),
                      center: CGPoint(x: 492, y: 34), radius: 78,
                      [c(0xFFD8AC, 0.55), c(0xFFD8AC, 0.0)], [0, 1])
      // forehead stripes
      for dx in [-12.0, 0.0, 12.0] {
        rr(ctx, CGRect(x: 514 + CGFloat(dx) - 2.5, y: 26, width: 5, height: 14), 2.5, catStripe.withAlphaComponent(0.75))
      }
      // muzzle + cheeks
      ellipse(ctx, CGRect(x: 490, y: 64, width: 48, height: 38), catCream)
      gradient(ctx, CGRect(x: 490, y: 64, width: 48, height: 38),
               [c(0xFFFFFF, 0.55), c(0xFFFFFF, 0.0)], [0, 1], CGPoint(x: 0, y: 64), CGPoint(x: 0, y: 102))
      ellipse(ctx, CGRect(x: 470, y: 78, width: 24, height: 14), c(StudyPalette.catPink, 0.55))
      ellipse(ctx, CGRect(x: 534, y: 78, width: 24, height: 14), c(StudyPalette.catPink, 0.55))
      // big open eyes with highlights
      func eye(_ cx: CGFloat, _ cy: CGFloat) {
        ellipse(ctx, CGRect(x: cx - 11, y: cy - 13, width: 22, height: 26), c(0x4A2C2A))
        ellipse(ctx, CGRect(x: cx - 8, y: cy - 4, width: 16, height: 16), c(0x9A6640, 0.55))
        ellipse(ctx, CGRect(x: cx - 5, y: cy - 10, width: 10, height: 16), c(0x2B1919))
        ellipse(ctx, CGRect(x: cx - 7, y: cy - 10, width: 7, height: 7), c(0xFFFFFF, 0.95))
        ellipse(ctx, CGRect(x: cx + 3, y: cy + 3, width: 4, height: 4), c(0xFFFFFF, 0.85))
        quad(ctx, CGPoint(x: cx - 12, y: cy - 12), CGPoint(x: cx, y: cy - 19), CGPoint(x: cx + 12, y: cy - 12), line.withAlphaComponent(0.55), 2.0)
      }
      eye(494, 62)
      eye(534, 62)
      // nose + mouth
      ctx.beginPath()
      ctx.move(to: CGPoint(x: 508, y: 78))
      ctx.addLine(to: CGPoint(x: 522, y: 78))
      ctx.addLine(to: CGPoint(x: 515, y: 85))
      ctx.closePath()
      ctx.setFillColor(c(0xE98F9E))
      ctx.fillPath()
      quad(ctx, CGPoint(x: 515, y: 85), CGPoint(x: 510, y: 92), CGPoint(x: 504, y: 88), line.withAlphaComponent(0.75), 2.0)
      quad(ctx, CGPoint(x: 515, y: 85), CGPoint(x: 520, y: 92), CGPoint(x: 526, y: 88), line.withAlphaComponent(0.75), 2.0)
      // whiskers
      for dy in [CGFloat(-3.0), CGFloat(3.0)] {
        path(ctx, [CGPoint(x: 488, y: 84 + dy), CGPoint(x: 458, y: 80 + dy * 2.2)], c(0xFFFFFF, 0.82), 1.6)
        path(ctx, [CGPoint(x: 540, y: 84 + dy), CGPoint(x: 570, y: 80 + dy * 2.2)], c(0xFFFFFF, 0.82), 1.6)
      }
      // front paws with toe beans
      ellipse(ctx, CGRect(x: 484, y: 104, width: 48, height: 28), catCream)
      ellipse(ctx, CGRect(x: 534, y: 108, width: 46, height: 26), catCream)
      for px in [CGFloat(498), CGFloat(508), CGFloat(518)] {
        path(ctx, [CGPoint(x: px, y: 118), CGPoint(x: px, y: 130)], line.withAlphaComponent(0.42), 1.8)
      }
      for px in [CGFloat(546), CGFloat(556), CGFloat(566)] {
        path(ctx, [CGPoint(x: px, y: 120), CGPoint(x: px, y: 132)], line.withAlphaComponent(0.42), 1.8)
      }
      ellipse(ctx, CGRect(x: 501, y: 112, width: 10, height: 8), c(StudyPalette.catPink, 0.75))
      ellipse(ctx, CGRect(x: 547, y: 114, width: 10, height: 8), c(StudyPalette.catPink, 0.75))
      // tiny floating heart + sparkle (awake & happy)
      heart(ctx, cx: 598, cy: 22, size: 14, c(StudyPalette.catPink, 0.92))
      star(ctx, cx: 618, cy: 42, r: 5, c(StudyPalette.lampShade, 0.95))
      star(ctx, cx: 584, cy: 40, r: 3.5, c(0xFFFFFF, 0.85))
    }

    // 3) 猫尾巴（独立贴图，圆润摆动，奶油尾尖）
    add("cat-tail", rect: SIMD4<Float>(0.432, 0.612, 0.058, 0.14), designW: 93, designH: 140, depth: 0.36,
        motion: SIMD4<Float>(4.6, 0.2, 8, 1)) { ctx in
      let orange = c(StudyPalette.catOrange)
      bezier(ctx, CGPoint(x: 10, y: 12), CGPoint(x: 58, y: 26), CGPoint(x: 84, y: 74), CGPoint(x: 50, y: 118), orange, 20)
      bezier(ctx, CGPoint(x: 12, y: 14), CGPoint(x: 56, y: 28), CGPoint(x: 78, y: 74), CGPoint(x: 52, y: 108), c(0xFFD3A6, 0.50), 8)
      for t in [0.36, 0.60, 0.82] {
        let x = 10 + (52 - 10) * CGFloat(t) + 26 * sin(CGFloat(t) * .pi)
        let y = 12 + 106 * CGFloat(t)
        path(ctx, [CGPoint(x: x - 11, y: y - 3), CGPoint(x: x + 9, y: y + 4)], c(StudyPalette.catStripe, 0.72), 4.2)
      }
      ellipse(ctx, CGRect(x: 36, y: 106, width: 30, height: 26), c(StudyPalette.catCream))
      ellipse(ctx, CGRect(x: 42, y: 110, width: 10, height: 8), c(0xFFFFFF, 0.6))
    }

    // 4) 猫咪眨眼眼皮（周期短暂显示，盖住睁眼）
    add("cat-blink", rect: SIMD4<Float>(0.3381, 0.6190, 0.0488, 0.0390), designW: 78, designH: 39, depth: 0.355,
        motion: SIMD4<Float>(4.6, 0.35, 0, 5)) { ctx in
      // 设计原点 = sprite 内 (477, 44)；眼睛中心局部 (17, 18) 与 (57, 18)
      // 眼皮肤色与头部高光叠层后的颜色一致（左眼受光更强，右眼稍深）
      let lids: [(CGFloat, UInt32)] = [(17, 0xF6B679), (57, 0xF4AD6B)]
      for (lx, fur) in lids {
        ellipse(ctx, CGRect(x: lx - 15, y: 1, width: 30, height: 34), c(fur))
        quad(ctx, CGPoint(x: lx - 10, y: 17), CGPoint(x: lx, y: 26), CGPoint(x: lx + 10, y: 17), line, 2.8)
        path(ctx, [CGPoint(x: lx - 11, y: 17), CGPoint(x: lx - 14, y: 14)], line, 1.8)
        path(ctx, [CGPoint(x: lx + 11, y: 17), CGPoint(x: lx + 14, y: 14)], line, 1.8)
      }
    }

    // 5) 窗台小摆件：兔子玩偶 + 小盆栽 + 迷你书堆
    add("sill-ornaments", rect: SIMD4<Float>(0.205, 0.545, 0.135, 0.078), designW: 216, designH: 78, depth: 0.37) { ctx in
      softShadow(ctx, CGRect(x: 12, y: 64, width: 190, height: 13), StudyPalette.stageShadow, 0.55)
      // bunny
      ellipse(ctx, CGRect(x: 24, y: 50, width: 14, height: 14), c(0xFFF6EC))      // tail
      ellipse(ctx, CGRect(x: 28, y: 32, width: 46, height: 42), c(0xFFF8F0))      // body
      radialInEllipse(ctx, CGRect(x: 28, y: 32, width: 46, height: 42), center: CGPoint(x: 42, y: 40), radius: 40,
                      [c(0xFFFFFF, 0.7), c(0xFFFFFF, 0.0)], [0, 1])
      ellipse(ctx, CGRect(x: 38, y: 44, width: 28, height: 26), c(0xFFFFFF, 0.55))
      for (ex, ang) in [(CGFloat(39), CGFloat(-0.14)), (CGFloat(53), CGFloat(0.14))] {
        ctx.saveGState()
        ctx.translateBy(x: ex + 5, y: 15)
        ctx.rotate(by: ang)
        ellipse(ctx, CGRect(x: -6, y: -14, width: 12, height: 28), c(0xFFF8F0))
        ellipse(ctx, CGRect(x: -3, y: -10, width: 6, height: 20), c(StudyPalette.catPink, 0.85))
        ctx.restoreGState()
      }
      ellipse(ctx, CGRect(x: 34, y: 14, width: 34, height: 32), c(0xFFFBF5))      // head
      ellipse(ctx, CGRect(x: 42, y: 26, width: 5, height: 6), c(0x4A2C2A))        // eyes
      ellipse(ctx, CGRect(x: 55, y: 26, width: 5, height: 6), c(0x4A2C2A))
      ellipse(ctx, CGRect(x: 43, y: 27, width: 2, height: 2), c(0xFFFFFF, 0.95))
      ellipse(ctx, CGRect(x: 56, y: 27, width: 2, height: 2), c(0xFFFFFF, 0.95))
      ellipse(ctx, CGRect(x: 38, y: 31, width: 8, height: 5), c(StudyPalette.catPink, 0.55))
      ellipse(ctx, CGRect(x: 56, y: 31, width: 8, height: 5), c(StudyPalette.catPink, 0.55))
      ellipse(ctx, CGRect(x: 48, y: 32, width: 5, height: 4), c(0xE98F9E))
      quad(ctx, CGPoint(x: 50, y: 36), CGPoint(x: 47, y: 39), CGPoint(x: 45, y: 37), line.withAlphaComponent(0.7), 1.4)
      quad(ctx, CGPoint(x: 50, y: 36), CGPoint(x: 53, y: 39), CGPoint(x: 55, y: 37), line.withAlphaComponent(0.7), 1.4)
      ellipse(ctx, CGRect(x: 36, y: 58, width: 18, height: 11), c(0xFFF8F0))      // paws
      ellipse(ctx, CGRect(x: 52, y: 58, width: 18, height: 11), c(0xFFF8F0))
      // small cactus pot
      gradient(ctx, CGRect(x: 96, y: 48, width: 38, height: 22),
               [c(0xFFFDF8), c(StudyPalette.rugCream), c(StudyPalette.curtainShade, 0.9)], [0, 0.55, 1],
               CGPoint(x: 0, y: 48), CGPoint(x: 0, y: 70))
      ctx.beginPath()
      ctx.move(to: CGPoint(x: 95, y: 48))
      ctx.addLine(to: CGPoint(x: 135, y: 48))
      ctx.addLine(to: CGPoint(x: 130, y: 70))
      ctx.addLine(to: CGPoint(x: 100, y: 70))
      ctx.closePath()
      ctx.setFillColor(c(StudyPalette.rugCream))
      ctx.fillPath()
      rr(ctx, CGRect(x: 94, y: 46, width: 42, height: 7), 3.5, c(0xFFFBF4))
      fill(ctx, CGRect(x: 102, y: 56, width: 26, height: 4), c(StudyPalette.rugPeach, 0.85))
      // cactus body + arm
      rr(ctx, CGRect(x: 105, y: 20, width: 20, height: 30), 10, c(StudyPalette.leafMid))
      gradient(ctx, CGRect(x: 105, y: 20, width: 20, height: 30),
               [c(StudyPalette.leafLight, 0.75), c(StudyPalette.leafLight, 0.0), c(StudyPalette.leafDark, 0.35)], [0, 0.45, 1],
               CGPoint(x: 105, y: 20), CGPoint(x: 125, y: 50))
      rr(ctx, CGRect(x: 96, y: 30, width: 12, height: 14), 6, c(StudyPalette.leafMid))
      for (sx, sy) in [(CGFloat(112), CGFloat(26)), (CGFloat(118), CGFloat(34)), (CGFloat(110), CGFloat(40))] {
        ellipse(ctx, CGRect(x: sx, y: sy, width: 2.5, height: 2.5), c(0xFFFFFF, 0.55))
      }
      heart(ctx, cx: 115, cy: 17, size: 9, c(StudyPalette.catPink))
      // mini stacked books
      gradient(ctx, CGRect(x: 148, y: 60, width: 56, height: 10),
               [c(StudyPalette.rugLavender), c(0xB9A6E2)], [0, 1], CGPoint(x: 0, y: 60), CGPoint(x: 0, y: 70))
      rr(ctx, CGRect(x: 148, y: 60, width: 56, height: 10), 3, c(StudyPalette.rugLavender))
      fill(ctx, CGRect(x: 152, y: 63, width: 48, height: 2), c(0xFFFFFF, 0.65))
      rr(ctx, CGRect(x: 153, y: 51, width: 46, height: 10), 3, c(StudyPalette.rugPeach))
      fill(ctx, CGRect(x: 157, y: 54, width: 38, height: 2), c(0xFFFFFF, 0.65))
      rr(ctx, CGRect(x: 157, y: 43, width: 38, height: 9), 3, c(StudyPalette.rugMint))
      fill(ctx, CGRect(x: 161, y: 46, width: 30, height: 2), c(0xFFFFFF, 0.65))
      star(ctx, cx: 176, cy: 38, r: 4.5, c(StudyPalette.lampShade, 0.95))
    }

    // 6) 左侧纱帘
    add("curtain-left", rect: SIMD4<Float>(0.045, 0.030, 0.105, 0.755), designW: 168, designH: 755, depth: 0.20,
        motion: SIMD4<Float>(7.3, 0.4, 7, 1)) { ctx in
      drawCurtain(ctx, w: 168, h: 755, tieY: 400, mirror: false)
    }
    // 7) 右侧纱帘
    add("curtain-right", rect: SIMD4<Float>(0.500, 0.030, 0.105, 0.735), designW: 168, designH: 735, depth: 0.20,
        motion: SIMD4<Float>(9.1, 1.8, 8, 1)) { ctx in
      drawCurtain(ctx, w: 168, h: 735, tieY: 392, mirror: true)
    }

    // 8) 墙面搁板（书 + 多肉 + 小相框 + 垂藤）
    add("wall-shelf", rect: SIMD4<Float>(0.615, 0.095, 0.27, 0.18), designW: 432, designH: 180, depth: 0.30) { ctx in
      // soft shadow under the plank
      gradient(ctx, CGRect(x: 30, y: 130, width: 372, height: 28),
               [c(StudyPalette.stageShadow, 0.15), c(StudyPalette.stageShadow, 0.0)], [0, 1],
               CGPoint(x: 0, y: 130), CGPoint(x: 0, y: 158))
      // shelf plank with grain + bevel
      rr(ctx, CGRect(x: 18, y: 116, width: 396, height: 17), 5, c(StudyPalette.woodFrame))
      rrGradient(ctx, CGRect(x: 18, y: 116, width: 396, height: 17), 5,
                 [c(0xE9BD93), c(StudyPalette.woodFrame), c(StudyPalette.woodDark, 0.95)], [0, 0.5, 1],
                 CGPoint(x: 0, y: 116), CGPoint(x: 0, y: 133))
      woodGrain(ctx, CGRect(x: 20, y: 118, width: 392, height: 12), color: woodDeep.withAlphaComponent(0.20), count: 5, seed: 0x5E1F, amp: 0.8)
      fill(ctx, CGRect(x: 22, y: 116, width: 388, height: 3.5), c(0xFFF3E0, 0.85))
      fill(ctx, CGRect(x: 20, y: 128, width: 392, height: 5), c(StudyPalette.woodDark, 0.62))
      // brackets
      for bx in [CGFloat(64), CGFloat(352)] {
        ctx.beginPath()
        ctx.move(to: CGPoint(x: bx, y: 132))
        ctx.addLine(to: CGPoint(x: bx + 15, y: 132))
        ctx.addLine(to: CGPoint(x: bx, y: 153))
        ctx.closePath()
        ctx.setFillColor(c(StudyPalette.woodDark, 0.88))
        ctx.fillPath()
      }
      // books with gradients, bands & shadows
      let bookColors: [(UInt32, UInt32)] = [(0xFFE7C8, 0xF7C795), (0xFFB7A8, 0xF28E80), (0xD9C8F2, 0xBFA9E6),
                                            (0xA9E1D5, 0x86CCBE), (0xFFE08A, 0xF2C25A), (0xBFD8F2, 0x9DC2E8)]
      let heights: [CGFloat] = [64, 76, 56, 70, 82, 60, 68]
      var x: CGFloat = 44
      for i in 0..<7 {
        let w: CGFloat = (i == 6) ? 23 : CGFloat(19 + i % 3 * 5)
        let h = heights[i]
        let (colHex, colDeep) = bookColors[i % bookColors.count]
        let shadowR = CGRect(x: x - 3, y: 118 - h, width: w + 2, height: h)
        ellipse(ctx, shadowR, c(StudyPalette.stageShadow, 0.10))
        if i == 5 {
          ctx.saveGState()
          ctx.translateBy(x: x + w / 2, y: 116)
          ctx.rotate(by: -0.22)
          gradient(ctx, CGRect(x: -w / 2, y: -h, width: w, height: h),
                   [c(colHex), c(colDeep)], [0, 1], CGPoint(x: -w / 2, y: 0), CGPoint(x: w / 2, y: 0))
          rr(ctx, CGRect(x: -w / 2, y: -h, width: w, height: h), 3, c(0x000000, 0.0))
          fill(ctx, CGRect(x: -w / 2 + 3, y: -h + 12, width: w - 6, height: 5), cream.withAlphaComponent(0.8))
          fill(ctx, CGRect(x: -w / 2 + 3, y: -h + 26, width: w - 6, height: 3), c(0xFFFFFF, 0.40))
          ctx.restoreGState()
        } else {
          gradient(ctx, CGRect(x: x, y: 116 - h, width: w, height: h),
                   [c(colHex), c(colDeep)], [0, 1], CGPoint(x: x, y: 0), CGPoint(x: x + w, y: 0))
          rr(ctx, CGRect(x: x, y: 116 - h, width: w, height: h), 3.5, c(0x000000, 0.0))
          fill(ctx, CGRect(x: x + 3, y: 116 - h + 10, width: w - 6, height: 5), cream.withAlphaComponent(0.85))
          fill(ctx, CGRect(x: x + 3, y: 116 - h * 0.42, width: w - 6, height: 3), c(0xFFFFFF, 0.42))
          fill(ctx, CGRect(x: x + 1.5, y: 116 - h + 4, width: 2, height: h - 8), c(0xFFFFFF, 0.30))
        }
        x += w + 3
      }
      // small succulent pot on shelf right
      let potX: CGFloat = 300
      softShadow(ctx, CGRect(x: potX - 2, y: 112, width: 50, height: 10), StudyPalette.stageShadow, 0.5)
      ctx.beginPath()
      ctx.move(to: CGPoint(x: potX, y: 82))
      ctx.addLine(to: CGPoint(x: potX + 44, y: 82))
      ctx.addLine(to: CGPoint(x: potX + 37, y: 116))
      ctx.addLine(to: CGPoint(x: potX + 7, y: 116))
      ctx.closePath()
      ctx.setFillColor(c(StudyPalette.rugCream))
      ctx.fillPath()
      ctx.saveGState()
      ctx.clip()
      gradient(ctx, CGRect(x: potX, y: 82, width: 44, height: 34),
               [c(0xFFFDF8), c(StudyPalette.rugCream), c(StudyPalette.curtainShade, 0.92)], [0, 0.55, 1],
               CGPoint(x: 0, y: 82), CGPoint(x: 0, y: 116))
      ctx.restoreGState()
      rr(ctx, CGRect(x: potX - 2, y: 80, width: 48, height: 8), 4, c(0xFFFBF4))
      fill(ctx, CGRect(x: potX + 4, y: 92, width: 36, height: 7), c(StudyPalette.rugPeach, 0.85))
      for i in 0..<5 {
        let a = CGFloat(i) * .pi * 2 / 5 - .pi / 2
        shadedLeaf(ctx, cx: potX + 22 + cos(a) * 13, cy: 76 + sin(a) * 9, w: 20, h: 28, angle: a + .pi / 2,
                   base: i % 2 == 0 ? StudyPalette.leafMid : StudyPalette.leafLight, lit: 0xFFFFFF, vein: 0.15)
      }
      // tiny photo frame with heart
      rr(ctx, CGRect(x: 358, y: 56, width: 44, height: 56), 5, c(StudyPalette.woodDark, 0.35))
      rrGradient(ctx, CGRect(x: 360, y: 58, width: 40, height: 52), 5,
                 [c(StudyPalette.woodLight), c(StudyPalette.woodFrame)], [0, 1], CGPoint(x: 360, y: 58), CGPoint(x: 380, y: 110))
      gradient(ctx, CGRect(x: 364, y: 62, width: 32, height: 44),
               [c(0xFFF9EF), c(0xFFEAD8)], [0, 1], CGPoint(x: 0, y: 62), CGPoint(x: 0, y: 106))
      heart(ctx, cx: 380, cy: 80, size: 17, c(StudyPalette.catPink, 0.95))
      fill(ctx, CGRect(x: 370, y: 96, width: 20, height: 3), c(StudyPalette.curtainShade, 0.8))
      // trailing vine from shelf left
      bezier(ctx, CGPoint(x: 30, y: 130), CGPoint(x: 18, y: 146), CGPoint(x: 40, y: 158), CGPoint(x: 28, y: 176), c(StudyPalette.leafMid), 3.2)
      shadedLeaf(ctx, cx: 25, cy: 142, w: 18, h: 22, angle: 0.7, base: StudyPalette.leafMid)
      shadedLeaf(ctx, cx: 24, cy: 160, w: 16, h: 20, angle: -0.5, base: StudyPalette.leafLight)
      shadedLeaf(ctx, cx: 30, cy: 174, w: 14, h: 18, angle: 0.4, base: StudyPalette.leafDark)
    }

    // 9) 墙面拍立得小照片（左侧与主角错开，柔和落影 + 和纸胶带）
    add("wall-postcards", rect: SIMD4<Float>(0.625, 0.285, 0.105, 0.085), designW: 168, designH: 85, depth: 0.29) { ctx in
      // hanging string
      bezier(ctx, CGPoint(x: 4, y: 10), CGPoint(x: 52, y: 16), CGPoint(x: 116, y: 14), CGPoint(x: 164, y: 12), c(StudyPalette.curtainShade, 0.9), 2)
      func polaroid(cx: CGFloat, cy: CGFloat, rot: CGFloat, top: UInt32, bottom: UInt32, tape: UInt32, drawPhoto: (CGContext) -> Void) {
        ctx.saveGState()
        ctx.translateBy(x: cx, y: cy)
        ctx.rotate(by: rot)
        let card = CGRect(x: -24, y: -29, width: 48, height: 58)
        // shadow
        ctx.saveGState()
        ctx.translateBy(x: 2, y: 3)
        rr(ctx, card, 4, c(StudyPalette.stageShadow, 0.18))
        ctx.restoreGState()
        rrGradient(ctx, card, 4, [c(0xFFFEFA), c(0xFFF1E2)], [0, 1], CGPoint(x: 0, y: -29), CGPoint(x: 0, y: 29))
        let inner = CGRect(x: -19, y: -24, width: 38, height: 42)
        gradient(ctx, inner, [c(top), c(bottom)], [0, 1], CGPoint(x: 0, y: -24), CGPoint(x: 0, y: 18))
        ctx.saveGState()
        ctx.clip(to: inner)
        drawPhoto(ctx)
        ctx.restoreGState()
        strokeRR(ctx, inner, 2, c(0xFFFFFF, 0.55), 1.2)
        // washi tape
        ctx.saveGState()
        ctx.translateBy(x: 0, y: -29)
        ctx.rotate(by: 0.12)
        rr(ctx, CGRect(x: -11, y: -5, width: 22, height: 10), 1.5, c(tape, 0.82))
        ctx.restoreGState()
        fill(ctx, CGRect(x: -14, y: 22, width: 28, height: 2.4), c(StudyPalette.curtainShade, 0.85))
        ctx.restoreGState()
      }
      polaroid(cx: 48, cy: 44, rot: -0.09, top: 0x9FD8F5, bottom: 0xFFE7D0, tape: StudyPalette.rugMint) { c2 in
        ellipse(c2, CGRect(x: -14, y: -20, width: 12, height: 12), c(0xFFF6D8, 0.95))
        ellipse(c2, CGRect(x: 4, y: -14, width: 18, height: 9), c(0xFFFFFF, 0.85))
        ellipse(c2, CGRect(x: 10, y: -16, width: 12, height: 8), c(0xFFFFFF, 0.85))
        ellipse(c2, CGRect(x: -20, y: 4, width: 34, height: 22), c(StudyPalette.leafMid, 0.85))
        ellipse(c2, CGRect(x: -2, y: 8, width: 26, height: 18), c(StudyPalette.leafLight, 0.85))
      }
      polaroid(cx: 114, cy: 42, rot: 0.08, top: 0xFFD3DD, bottom: 0xFFF3E2, tape: StudyPalette.rugPeach) { c2 in
        heart(c2, cx: 0, cy: 0, size: 20, c(0xFFF8F0, 0.95))
        star(c2, cx: -12, cy: -14, r: 4, c(0xFFF6D8, 0.95))
        star(c2, cx: 13, cy: -8, r: 3, c(0xFFF6D8, 0.9))
      }
      // tiny stickers + peg dots
      heart(ctx, cx: 84, cy: 70, size: 9, c(StudyPalette.catPink, 0.85))
      star(ctx, cx: 148, cy: 66, r: 5, c(StudyPalette.lampShade, 0.9))
      sphere(ctx, CGRect(x: 42, y: 5, width: 7, height: 7), StudyPalette.woodLight, hi: 0.7)
      sphere(ctx, CGRect(x: 108, y: 5, width: 7, height: 7), StudyPalette.woodLight, hi: 0.7)
    }

    // 10) 风铃（玻璃珠 + 纸签 + 星星坠）
    add("wind-chime", rect: SIMD4<Float>(0.582, 0.070, 0.062, 0.250), designW: 99, designH: 250, depth: 0.28,
        motion: SIMD4<Float>(5.7, 0.9, 9, 3)) { ctx in
      // hanging string + wooden ring with grain
      path(ctx, [CGPoint(x: 50, y: 2), CGPoint(x: 50, y: 36)], c(StudyPalette.woodDark, 0.82), 2.5)
      strokeEllipse(ctx, CGRect(x: 26, y: 34, width: 48, height: 16), woodLight, 5.5)
      strokeEllipse(ctx, CGRect(x: 26, y: 34, width: 48, height: 16), wood.withAlphaComponent(0.55), 1.8)
      path(ctx, [CGPoint(x: 32, y: 36), CGPoint(x: 44, y: 33), CGPoint(x: 56, y: 35)], c(0xFFFFFF, 0.65), 1.6)
      // beads + paper strips
      let beads: [(CGFloat, CGFloat, CGFloat, UInt32)] = [(24, 118, 14, StudyPalette.rugMint), (50, 150, 16, StudyPalette.catPink), (74, 110, 13, StudyPalette.rugLavender)]
      for (bx, by, r, col) in beads {
        path(ctx, [CGPoint(x: bx, y: 46), CGPoint(x: bx, y: by - r)], c(StudyPalette.woodDark, 0.68), 2)
        sphere(ctx, CGRect(x: bx - r, y: by - r, width: r * 2, height: r * 2), col, hi: 0.75)
        strokeEllipse(ctx, CGRect(x: bx - r, y: by - r, width: r * 2, height: r * 2), c(0xFFFFFF, 0.35), 1.2)
        let sw: CGFloat = 15
        let sh: CGFloat = 44
        let sy = by + r + 4
        gradient(ctx, CGRect(x: bx - sw / 2, y: sy, width: sw, height: sh),
                 [c(0xFFFBF3, 0.95), c(StudyPalette.rugCream, 0.92)], [0, 1], CGPoint(x: 0, y: sy), CGPoint(x: 0, y: sy + sh))
        ctx.beginPath()
        ctx.move(to: CGPoint(x: bx - sw / 2, y: sy))
        ctx.addLine(to: CGPoint(x: bx + sw / 2, y: sy))
        ctx.addLine(to: CGPoint(x: bx + sw / 2 - 2, y: sy + sh))
        ctx.addLine(to: CGPoint(x: bx - sw / 2 + 2, y: sy + sh))
        ctx.closePath()
        ctx.setFillColor(c(StudyPalette.rugCream, 0.92))
        ctx.fillPath()
        fill(ctx, CGRect(x: bx - 2.5, y: sy + 8, width: 5, height: 5), c(StudyPalette.rugPeach, 0.92))
        fill(ctx, CGRect(x: bx - 2.5, y: sy + 20, width: 5, height: 5), c(StudyPalette.rugLavender, 0.92))
        fill(ctx, CGRect(x: bx - 2.5, y: sy + 32, width: 5, height: 5), c(StudyPalette.rugMint, 0.92))
      }
      // star charm with warm gradient
      let sx: CGFloat = 50, sy: CGFloat = 228
      star(ctx, cx: sx, cy: sy, r: 11, c(StudyPalette.lampWarm, 0.95))
      star(ctx, cx: sx - 0.8, cy: sy - 0.8, r: 8.5, c(StudyPalette.lampShade, 0.95))
      ellipse(ctx, CGRect(x: sx - 4, y: sy - 6, width: 4, height: 4), c(0xFFFFFF, 0.8))
      path(ctx, [CGPoint(x: 50, y: 186), CGPoint(x: 50, y: 216)], c(StudyPalette.woodDark, 0.62), 2)
    }

    // 11) 落地灯
    add("lamp", rect: SIMD4<Float>(0.895, 0.18, 0.105, 0.58), designW: 168, designH: 580, depth: 0.40) { ctx in
      // base with wood grain
      softShadow(ctx, CGRect(x: 36, y: 510, width: 96, height: 22), StudyPalette.stageShadow, 0.45)
      ellipse(ctx, CGRect(x: 38, y: 498, width: 92, height: 30), c(StudyPalette.woodDark))
      gradient(ctx, CGRect(x: 38, y: 498, width: 92, height: 30),
               [c(0xB07E58), c(StudyPalette.woodFrame), c(StudyPalette.woodDark)], [0, 0.5, 1],
               CGPoint(x: 0, y: 498), CGPoint(x: 0, y: 528))
      ellipse(ctx, CGRect(x: 50, y: 500, width: 68, height: 16), c(StudyPalette.woodLight, 0.5))
      // pole with highlight
      gradient(ctx, CGRect(x: 77, y: 166, width: 14, height: 342),
               [c(0xA97951), c(0xD9AF86), c(StudyPalette.woodFrame), c(StudyPalette.woodDark)], [0, 0.28, 0.62, 1],
               CGPoint(x: 77, y: 0), CGPoint(x: 91, y: 0))
      gradient(ctx, CGRect(x: 79, y: 166, width: 3.2, height: 342),
               [c(0xFFF6E6, 0.85), c(0xFFF6E6, 0.0)], [0, 1], CGPoint(x: 0, y: 166), CGPoint(x: 0, y: 508))
      // warm halo behind the shade
      radialInEllipse(ctx, CGRect(x: -6, y: 0, width: 180, height: 200), center: CGPoint(x: 84, y: 96), radius: 96,
                      [c(StudyPalette.lampGlow, 0.32), c(StudyPalette.lampGlow, 0.0)], [0, 1])
      // pleated shade
      ctx.beginPath()
      ctx.move(to: CGPoint(x: 42, y: 22))
      ctx.addQuadCurve(to: CGPoint(x: 126, y: 22), control: CGPoint(x: 84, y: 14))
      ctx.addQuadCurve(to: CGPoint(x: 156, y: 170), control: CGPoint(x: 140, y: 96))
      ctx.addQuadCurve(to: CGPoint(x: 12, y: 170), control: CGPoint(x: 84, y: 182))
      ctx.addQuadCurve(to: CGPoint(x: 42, y: 22), control: CGPoint(x: 28, y: 96))
      ctx.closePath()
      ctx.setFillColor(c(StudyPalette.lampShade))
      ctx.fillPath()
      ctx.saveGState()
      ctx.clip()
      gradient(ctx, CGRect(x: 10, y: 20, width: 150, height: 152),
               [c(0xFFF7DC, 0.98), c(0xFFE2A8, 0.97), c(0xF9B26C, 0.95), c(0xEE9B52, 0.94)], [0, 0.35, 0.72, 1],
               CGPoint(x: 0, y: 20), CGPoint(x: 0, y: 172))
      radialInEllipse(ctx, CGRect(x: 30, y: 60, width: 110, height: 110), center: CGPoint(x: 84, y: 112), radius: 62,
                      [c(0xFFFBE8, 0.55), c(0xFFFBE8, 0.0)], [0, 1])
      for i in 1..<10 {
        let px = CGFloat(12) + CGFloat(i) * (144.0 / 10.0)
        path(ctx, [CGPoint(x: 42 + (px - 42) * 0.36, y: 22), CGPoint(x: px, y: 170)], c(StudyPalette.lampWarm, 0.30), 2)
        path(ctx, [CGPoint(x: 42 + (px - 42) * 0.36 + 2, y: 22), CGPoint(x: px + 2, y: 170)], c(0xFFF6D6, 0.20), 1.2)
      }
      ctx.restoreGState()
      // trims
      gradient(ctx, CGRect(x: 36, y: 18, width: 96, height: 13),
               [c(0xFFF0C8), c(StudyPalette.lampWarm)], [0, 1], CGPoint(x: 0, y: 18), CGPoint(x: 0, y: 31))
      rr(ctx, CGRect(x: 36, y: 18, width: 96, height: 13), 6.5, c(0x000000, 0.0))
      gradient(ctx, CGRect(x: 8, y: 164, width: 152, height: 13),
               [c(StudyPalette.lampWarm), c(0xE0944C)], [0, 1], CGPoint(x: 0, y: 164), CGPoint(x: 0, y: 177))
      rr(ctx, CGRect(x: 8, y: 164, width: 152, height: 13), 6.5, c(0x000000, 0.0))
      ellipse(ctx, CGRect(x: 34, y: 169, width: 100, height: 16), c(StudyPalette.lampWarm, 0.35))
      // pull cord + bead
      path(ctx, [CGPoint(x: 132, y: 150), CGPoint(x: 138, y: 210)], c(StudyPalette.woodDark, 0.72), 2)
      sphere(ctx, CGRect(x: 132, y: 208, width: 13, height: 13), StudyPalette.rugPeach, hi: 0.7)
    }

    // 12) 木地板（透视拼条 + 踢脚线 + 高光与倒影渐变）
    add("wood-floor", rect: SIMD4<Float>(0.0, 0.72, 1.0, 0.28), designW: 1600, designH: 280, depth: 0.95) { ctx in
      gradient(ctx, CGRect(x: 0, y: 0, width: 1600, height: 280),
               [c(StudyPalette.floorLight), c(StudyPalette.floorMid), c(StudyPalette.floorDark)], [0, 0.5, 1],
               CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 280))
      // baseboard with bevel
      gradient(ctx, CGRect(x: 0, y: 0, width: 1600, height: 24),
               [c(0xFFFBF2), c(0xFFF0E0)], [0, 1], CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 24))
      fill(ctx, CGRect(x: 0, y: 20, width: 1600, height: 4), c(StudyPalette.curtainShade, 0.95))
      fill(ctx, CGRect(x: 0, y: 24, width: 1600, height: 10), c(StudyPalette.woodDeep, 0.18))
      let seamYs: [CGFloat] = [64, 110, 164, 220, 280]
      let tones: [UInt32] = [0xEAC094, 0xE3B589, 0xDDAE80, 0xE7B98C, 0xDFB084, 0xE5B689]
      var rng = RNG(0xF100A5)
      var y0: CGFloat = 24
      for (row, y1) in seamYs.enumerated() {
        let rowH = y1 - y0
        var x: CGFloat = -rng.range(0, 220)
        var seg = 0
        while x < 1600 {
          let w = rng.range(260, 440)
          let tone = c(tones[(row * 3 + seg) % tones.count])
          fill(ctx, CGRect(x: x, y: y0, width: w, height: rowH), tone)
          // sun-side warmer/lighter planks
          let light = 0.05 * (1.0 - min(1.0, x / 1600 * 1.4))
          fill(ctx, CGRect(x: x, y: y0, width: w, height: rowH), c(0xFFF3DC, light))
          // grain: wavy lines + occasional knot
          for _ in 0..<4 {
            let gy = y0 + rng.range(4, max(5, rowH - 4))
            let gx = x + rng.range(8, max(10, w * 0.35))
            let gl = rng.range(40, 120)
            let ga = rng.range(-1.6, 1.6)
            bezier(ctx, CGPoint(x: gx, y: gy), CGPoint(x: gx + gl * 0.33, y: gy + ga),
                   CGPoint(x: gx + gl * 0.66, y: gy - ga), CGPoint(x: min(x + w - 4, gx + gl), y: gy + ga * 0.4),
                   c(StudyPalette.woodDark, 0.085), 1.3)
          }
          if rng.next() > 0.62 {
            let kx = x + rng.range(w * 0.25, w * 0.75)
            let ky = y0 + rng.range(6, max(7, rowH - 6))
            ellipse(ctx, CGRect(x: kx, y: ky, width: 7, height: 4), c(StudyPalette.woodDark, 0.10))
          }
          // bevel: top highlight + vertical seam shadow
          fill(ctx, CGRect(x: x, y: y0, width: w, height: 1.6), c(0xFFF8EC, 0.32))
          if x > 0 {
            fill(ctx, CGRect(x: x - 1.25, y: y0, width: 2.5, height: rowH), c(StudyPalette.woodDeep, 0.24))
            fill(ctx, CGRect(x: x + 1.25, y: y0, width: 1.4, height: rowH), c(0xFFF8EC, 0.22))
          }
          x += w
          seg += 1
        }
        fill(ctx, CGRect(x: 0, y: y0 - 1.2, width: 1600, height: 2.6), c(StudyPalette.woodDeep, 0.26))
        fill(ctx, CGRect(x: 0, y: y0 + 1.4, width: 1600, height: 2), c(StudyPalette.woodLight, 0.30))
        y0 = y1
      }
      // sunlight wash from window side + gentle depth toward the right + soft sheen
      gradient(ctx, CGRect(x: 0, y: 24, width: 1600, height: 256),
               [c(0xFFF5DD, 0.30), c(0xFFF5DD, 0.06), c(0xFFF5DD, 0.0), c(StudyPalette.woodDeep, 0.12)], [0, 0.32, 0.55, 1],
               CGPoint(x: 0, y: 0), CGPoint(x: 1600, y: 0))
      gradient(ctx, CGRect(x: 180, y: 30, width: 620, height: 250),
               [c(0xFFFFFF, 0.16), c(0xFFFFFF, 0.0)], [0, 1], CGPoint(x: 490, y: 30), CGPoint(x: 490, y: 280))
      fill(ctx, CGRect(x: 0, y: 24, width: 1600, height: 4), c(StudyPalette.woodDeep, 0.14))
    }

    // 13) 矮桌 + 茶杯 + 饼干 + 书堆
    add("low-table-tea", rect: SIMD4<Float>(0.08, 0.74, 0.26, 0.23), designW: 416, designH: 230, depth: 0.80) { ctx in
      // floor shadow under table
      softShadow(ctx, CGRect(x: 86, y: 202, width: 244, height: 22), StudyPalette.stageShadow, 0.55)
      // legs with gradient
      for (lx, tilt) in [(CGFloat(112), CGFloat(-8)), (CGFloat(292), CGFloat(8))] {
        ctx.saveGState()
        ctx.translateBy(x: lx, y: 118)
        ctx.rotate(by: tilt * .pi / 180)
        gradient(ctx, CGRect(x: -8, y: 0, width: 16, height: 98),
                 [c(0xC79770), wood, c(0x8A5C3E)], [0, 0.5, 1], CGPoint(x: -8, y: 0), CGPoint(x: 8, y: 0))
        fill(ctx, CGRect(x: -7, y: 0, width: 3, height: 98), c(0xFFF2DE, 0.55))
        ctx.restoreGState()
      }
      // tabletop: side + top with gradient, rim highlight & grain
      ellipse(ctx, CGRect(x: 60, y: 94, width: 272, height: 46), c(0x9E6E48))
      gradient(ctx, CGRect(x: 60, y: 94, width: 272, height: 46),
               [c(StudyPalette.woodDark), c(0x7C5238)], [0, 1], CGPoint(x: 0, y: 94), CGPoint(x: 0, y: 140))
      ellipse(ctx, CGRect(x: 66, y: 86, width: 260, height: 42), woodLight)
      ellipse(ctx, CGRect(x: 68, y: 86, width: 256, height: 38), c(0xE6BB8D))
      gradient(ctx, CGRect(x: 68, y: 86, width: 256, height: 38),
               [c(0xFFF0D8, 0.55), c(0xFFF0D8, 0.0), c(StudyPalette.woodDark, 0.20)], [0, 0.45, 1],
               CGPoint(x: 68, y: 86), CGPoint(x: 324, y: 124))
      ctx.saveGState()
      ctx.addEllipse(in: CGRect(x: 68, y: 86, width: 256, height: 38))
      ctx.clip()
      woodGrain(ctx, CGRect(x: 68, y: 86, width: 256, height: 38), color: woodDark.withAlphaComponent(0.16), count: 6, seed: 0x7AB1, amp: 1.2)
      ctx.restoreGState()
      ellipse(ctx, CGRect(x: 82, y: 91, width: 228, height: 24), c(0xEAC197, 0.55))
      // saucer + cup (steam origin at uv 0.199, 0.781 → local design y = 41)
      softShadow(ctx, CGRect(x: 132, y: 58, width: 100, height: 16), StudyPalette.stageShadow, 0.5)
      ellipse(ctx, CGRect(x: 134, y: 46, width: 96, height: 25), c(0xFFFBF3))
      strokeEllipse(ctx, CGRect(x: 134, y: 46, width: 96, height: 25), c(StudyPalette.rugPeach, 0.75), 2.5)
      ellipse(ctx, CGRect(x: 146, y: 50, width: 72, height: 15), c(0xFFFFFF, 0.55))
      // handle
      strokeEllipse(ctx, CGRect(x: 200, y: 30, width: 24, height: 24), c(0xFFF4E6), 5.5)
      strokeEllipse(ctx, CGRect(x: 202, y: 32, width: 20, height: 20), c(StudyPalette.rugPeach, 0.45), 1.6)
      // cup body with shading
      ctx.beginPath()
      ctx.move(to: CGPoint(x: 156, y: 24))
      ctx.addLine(to: CGPoint(x: 210, y: 24))
      ctx.addLine(to: CGPoint(x: 201, y: 62))
      ctx.addCurve(to: CGPoint(x: 165, y: 62), control1: CGPoint(x: 195, y: 69), control2: CGPoint(x: 171, y: 69))
      ctx.closePath()
      ctx.setFillColor(c(0xFFFAF2))
      ctx.fillPath()
      ctx.saveGState()
      ctx.clip()
      gradient(ctx, CGRect(x: 156, y: 24, width: 54, height: 46),
               [c(0xFFFFFF, 0.85), c(0xFFFFFF, 0.0), c(StudyPalette.curtainShade, 0.65)], [0, 0.5, 1],
               CGPoint(x: 156, y: 0), CGPoint(x: 210, y: 0))
      ctx.restoreGState()
      ellipse(ctx, CGRect(x: 156, y: 20, width: 54, height: 13), c(StudyPalette.woodDeep, 0.80))
      ellipse(ctx, CGRect(x: 160, y: 22, width: 46, height: 8), c(0xC58A5C, 0.92))
      ellipse(ctx, CGRect(x: 168, y: 24, width: 20, height: 3.5), c(0xFFFFFF, 0.5))
      heart(ctx, cx: 182, cy: 48, size: 13, c(StudyPalette.rugPeach, 0.95))
      // plate with cookies + crumbs
      softShadow(ctx, CGRect(x: 242, y: 62, width: 82, height: 14), StudyPalette.stageShadow, 0.45)
      ellipse(ctx, CGRect(x: 242, y: 58, width: 82, height: 21), c(0xFFFBF3))
      strokeEllipse(ctx, CGRect(x: 242, y: 58, width: 82, height: 21), c(StudyPalette.curtainShade, 0.85), 1.8)
      ellipse(ctx, CGRect(x: 252, y: 61, width: 62, height: 12), c(0xFFFFFF, 0.5))
      sphere(ctx, CGRect(x: 256, y: 48, width: 27, height: 19), StudyPalette.floorLight, hi: 0.5)
      sphere(ctx, CGRect(x: 282, y: 50, width: 25, height: 17), 0xD9A66E, hi: 0.45)
      ellipse(ctx, CGRect(x: 264, y: 53, width: 4.5, height: 4.5), c(StudyPalette.woodDark, 0.85))
      ellipse(ctx, CGRect(x: 272, y: 57, width: 4, height: 4), c(StudyPalette.woodDark, 0.8))
      ellipse(ctx, CGRect(x: 289, y: 54, width: 4, height: 4), c(StudyPalette.woodDark, 0.8))
      ellipse(ctx, CGRect(x: 297, y: 58, width: 3, height: 3), c(StudyPalette.woodDark, 0.7))
      // little vase with flowers
      ctx.beginPath()
      ctx.move(to: CGPoint(x: 336, y: 34))
      ctx.addLine(to: CGPoint(x: 360, y: 34))
      ctx.addLine(to: CGPoint(x: 366, y: 74))
      ctx.addLine(to: CGPoint(x: 330, y: 74))
      ctx.closePath()
      ctx.setFillColor(c(StudyPalette.rugMint))
      ctx.fillPath()
      ctx.saveGState()
      ctx.clip()
      gradient(ctx, CGRect(x: 330, y: 34, width: 36, height: 42),
               [c(0xBFF0E4), c(StudyPalette.rugMint), c(0x7FBFB1)], [0, 0.5, 1],
               CGPoint(x: 330, y: 0), CGPoint(x: 366, y: 0))
      ctx.restoreGState()
      fill(ctx, CGRect(x: 334, y: 60, width: 28, height: 3.5), c(0xFFFFFF, 0.45))
      path(ctx, [CGPoint(x: 344, y: 34), CGPoint(x: 334, y: 8)], c(StudyPalette.leafDark), 2.5)
      path(ctx, [CGPoint(x: 350, y: 34), CGPoint(x: 362, y: 6)], c(StudyPalette.leafDark), 2.5)
      shadedLeaf(ctx, cx: 340, cy: 24, w: 12, h: 18, angle: -0.9, base: StudyPalette.leafMid)
      shadedLeaf(ctx, cx: 356, cy: 22, w: 12, h: 18, angle: 0.9, base: StudyPalette.leafLight)
      sphere(ctx, CGRect(x: 322, y: 0, width: 20, height: 18), StudyPalette.catPink, hi: 0.6)
      sphere(ctx, CGRect(x: 353, y: 0, width: 20, height: 18), StudyPalette.rugLavender, hi: 0.6)
      ellipse(ctx, CGRect(x: 330, y: 6, width: 5, height: 5), c(StudyPalette.lampShade))
      ellipse(ctx, CGRect(x: 361, y: 6, width: 5, height: 5), c(StudyPalette.lampShade))
      // stacked books on floor right
      softShadow(ctx, CGRect(x: 320, y: 194, width: 84, height: 8), StudyPalette.stageShadow, 0.4)
      rr(ctx, CGRect(x: 316, y: 180, width: 88, height: 16), 4, c(StudyPalette.rugLavender))
      gradient(ctx, CGRect(x: 316, y: 180, width: 88, height: 16),
               [c(0xE2D6FA), c(StudyPalette.rugLavender), c(0xB6A2E0)], [0, 0.5, 1],
               CGPoint(x: 0, y: 180), CGPoint(x: 0, y: 196))
      rr(ctx, CGRect(x: 326, y: 166, width: 76, height: 15), 4, c(StudyPalette.rugPeach))
      gradient(ctx, CGRect(x: 326, y: 166, width: 76, height: 15),
               [c(0xFFD0C4), c(StudyPalette.rugPeach), c(0xE39A8B)], [0, 0.5, 1],
               CGPoint(x: 0, y: 166), CGPoint(x: 0, y: 181))
      fill(ctx, CGRect(x: 360, y: 182, width: 4, height: 12), c(0xFFFFFF, 0.65))
      fill(ctx, CGRect(x: 364, y: 168, width: 4, height: 11), c(0xFFFFFF, 0.65))
      fill(ctx, CGRect(x: 322, y: 175, width: 60, height: 2.5), c(0xFFFFFF, 0.5))
      fill(ctx, CGRect(x: 332, y: 183, width: 60, height: 2.5), c(0xFFFFFF, 0.4))
    }

    // 14) 落地绿植（顶部摆动）
    add("potted-plant", rect: SIMD4<Float>(0.352, 0.655, 0.14, 0.31), designW: 224, designH: 310, depth: 0.85,
        motion: SIMD4<Float>(6.3, 0.7, 6, 3)) { ctx in
      // pot with gradient, rim, pattern & shadow
      softShadow(ctx, CGRect(x: 62, y: 296, width: 104, height: 16), StudyPalette.stageShadow, 0.55)
      ctx.beginPath()
      ctx.move(to: CGPoint(x: 66, y: 226))
      ctx.addLine(to: CGPoint(x: 158, y: 226))
      ctx.addLine(to: CGPoint(x: 148, y: 292))
      ctx.addLine(to: CGPoint(x: 76, y: 292))
      ctx.closePath()
      ctx.setFillColor(c(StudyPalette.rugCream))
      ctx.fillPath()
      ctx.saveGState()
      ctx.clip()
      gradient(ctx, CGRect(x: 66, y: 226, width: 92, height: 68),
               [c(0xFFFFFF, 0.70), c(0xFFFFFF, 0.05), c(StudyPalette.curtainShade, 0.80)], [0, 0.42, 1],
               CGPoint(x: 66, y: 0), CGPoint(x: 158, y: 0))
      ctx.restoreGState()
      rrGradient(ctx, CGRect(x: 62, y: 218, width: 100, height: 17), 8,
                 [c(0xFFFFFF), c(0xFFF7EA), c(0xEEDFCE)], [0, 0.55, 1], CGPoint(x: 0, y: 218), CGPoint(x: 0, y: 235))
      fill(ctx, CGRect(x: 74, y: 256, width: 76, height: 9), c(StudyPalette.rugPeach, 0.78))
      for i in 0..<4 {
        ellipse(ctx, CGRect(x: 82 + CGFloat(i) * 18, y: 275, width: 6, height: 6), c(StudyPalette.rugLavender, 0.75))
      }
      // stems
      bezier(ctx, CGPoint(x: 112, y: 222), CGPoint(x: 100, y: 160), CGPoint(x: 94, y: 100), CGPoint(x: 78, y: 54), c(StudyPalette.leafDark), 4.2)
      bezier(ctx, CGPoint(x: 116, y: 222), CGPoint(x: 128, y: 160), CGPoint(x: 138, y: 96), CGPoint(x: 160, y: 44), c(StudyPalette.leafDark), 4.2)
      bezier(ctx, CGPoint(x: 112, y: 222), CGPoint(x: 108, y: 170), CGPoint(x: 118, y: 120), CGPoint(x: 120, y: 78), c(StudyPalette.leafMid), 3.6)
      let leaves: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, UInt32, UInt32)] = [
        (74, 74, 64, 90, -0.55, StudyPalette.leafMid, 0xFFF6D8), (150, 62, 68, 96, 0.55, StudyPalette.leafLight, 0xFFFFFF),
        (108, 54, 56, 78, -0.1, StudyPalette.leafMid, 0xFFFFFF), (60, 128, 60, 84, -0.95, StudyPalette.leafDark, StudyPalette.leafLight),
        (164, 120, 62, 86, 0.95, StudyPalette.leafMid, StudyPalette.leafLight), (116, 110, 54, 78, 0.25, StudyPalette.leafLight, 0xFFFFFF),
        (52, 180, 52, 74, -1.15, StudyPalette.leafMid, 0xFFF6D8), (170, 176, 54, 74, 1.15, StudyPalette.leafLight, 0xFFFFFF),
      ]
      for (lx, ly, w, h, ang, col, lit) in leaves {
        shadedLeaf(ctx, cx: lx, cy: ly, w: w, h: h, angle: ang, base: col, lit: lit, vein: 0.24)
      }
      // tiny blossoms
      for (fx, fy, col) in [(CGFloat(96), CGFloat(84), StudyPalette.catPink), (CGFloat(142), CGFloat(104), StudyPalette.rugLavender), (CGFloat(124), CGFloat(64), 0xFFF6E2)] {
        for i in 0..<5 {
          let a = CGFloat(i) * .pi * 2 / 5
          ellipse(ctx, CGRect(x: fx + cos(a) * 5 - 4, y: fy + sin(a) * 5 - 4, width: 8, height: 8), c(col, 0.95))
        }
        ellipse(ctx, CGRect(x: fx - 3, y: fy - 3, width: 6, height: 6), c(StudyPalette.lampShade))
      }
    }

    // 15) 前景垂藤（顶部摆动）
    add("foreground-vine", rect: SIMD4<Float>(0.0, 0.115, 0.21, 0.20), designW: 336, designH: 200, depth: 1.35,
        motion: SIMD4<Float>(8.3, 0.3, 8, 3)) { ctx in
      // stems trailing from the top edge
      bezier(ctx, CGPoint(x: 46, y: 0), CGPoint(x: 34, y: 60), CGPoint(x: 78, y: 118), CGPoint(x: 58, y: 184), c(StudyPalette.leafDark, 0.95), 4.5)
      bezier(ctx, CGPoint(x: 118, y: 0), CGPoint(x: 140, y: 48), CGPoint(x: 100, y: 100), CGPoint(x: 126, y: 152), c(StudyPalette.leafDark, 0.95), 3.8)
      bezier(ctx, CGPoint(x: 186, y: 0), CGPoint(x: 172, y: 44), CGPoint(x: 204, y: 86), CGPoint(x: 190, y: 128), c(StudyPalette.leafMid, 0.95), 3.2)
      let leaves: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, UInt32, UInt32)] = [
        (52, 34, 36, 48, 0.9, StudyPalette.leafMid, 0xFFF6D8), (78, 70, 34, 46, -0.7, StudyPalette.leafLight, 0xFFFFFF),
        (48, 104, 32, 42, 0.8, StudyPalette.leafDark, StudyPalette.leafLight), (80, 140, 30, 40, -0.6, StudyPalette.leafMid, 0xFFF6D8),
        (58, 172, 26, 34, 0.5, StudyPalette.leafDark, StudyPalette.leafMid),
        (128, 30, 36, 46, -0.8, StudyPalette.leafLight, 0xFFFFFF), (112, 72, 32, 40, 0.7, StudyPalette.leafMid, 0xFFF6D8),
        (136, 108, 28, 36, -0.6, StudyPalette.leafDark, StudyPalette.leafLight), (122, 138, 24, 32, 0.5, StudyPalette.leafMid, 0xFFF6D8),
        (186, 24, 30, 38, 0.8, StudyPalette.leafMid, 0xFFF6D8), (196, 64, 26, 34, -0.6, StudyPalette.leafLight, 0xFFFFFF),
        (186, 100, 24, 30, 0.5, StudyPalette.leafDark, StudyPalette.leafLight),
      ]
      for (lx, ly, w, h, ang, col, lit) in leaves {
        shadedLeaf(ctx, cx: lx, cy: ly, w: w, h: h, angle: ang, base: col, lit: lit, vein: 0.22)
      }
      // blossoms
      for (fx, fy, col) in [(CGFloat(86), CGFloat(92), StudyPalette.rugCream), (CGFloat(144), CGFloat(52), StudyPalette.catPink), (CGFloat(176), CGFloat(156), StudyPalette.rugCream)] {
        for i in 0..<4 {
          let a = CGFloat(i) * .pi / 2 + 0.4
          ellipse(ctx, CGRect(x: fx + cos(a) * 4 - 3.5, y: fy + sin(a) * 4 - 3.5, width: 7, height: 7), c(col, 0.95))
        }
        ellipse(ctx, CGRect(x: fx - 2.5, y: fy - 2.5, width: 5, height: 5), c(StudyPalette.lampShade))
      }
    }

    // 16) 前景左下大叶（顶部摆动，形成框景纵深 + 暖色透光边缘）
    add("foreground-leaf", rect: SIMD4<Float>(0.0, 0.845, 0.26, 0.155), designW: 416, designH: 155, depth: 1.40,
        brightness: 0.97, motion: SIMD4<Float>(9.6, 0.7, 5, 3)) { ctx in
      shadedLeaf(ctx, cx: 64, cy: 128, w: 150, h: 200, angle: 0.62, base: StudyPalette.leafDark, lit: StudyPalette.leafLight, vein: 0.16)
      shadedLeaf(ctx, cx: 168, cy: 152, w: 118, h: 170, angle: 0.18, base: 0x3E7459, lit: StudyPalette.leafMid, vein: 0.14)
      shadedLeaf(ctx, cx: 282, cy: 168, w: 86, h: 130, angle: -0.32, base: 0x35654E, lit: StudyPalette.leafMid, vein: 0.12)
      // soft sunlit rims
      bezier(ctx, CGPoint(x: 10, y: 76), CGPoint(x: 70, y: 40), CGPoint(x: 120, y: 60), CGPoint(x: 150, y: 104), c(StudyPalette.leafLight, 0.34), 3)
      bezier(ctx, CGPoint(x: 118, y: 112), CGPoint(x: 168, y: 82), CGPoint(x: 208, y: 108), CGPoint(x: 232, y: 150), c(StudyPalette.leafLight, 0.26), 2.6)
      ellipse(ctx, CGRect(x: 196, y: 104, width: 10, height: 10), c(StudyPalette.lampShade, 0.55))
    }

    return out
  }

  private static func drawCurtain(_ ctx: CGContext, w: CGFloat, h: CGFloat, tieY: CGFloat, mirror: Bool) {
    let cream = c(StudyPalette.curtain)
    let shade = c(StudyPalette.curtainShade)
    // curtain silhouette: wide at top, tied near tieY, flaring at bottom
    let leftXs: [CGFloat] = [8, 8, w * 0.34, 16]
    let rightXs: [CGFloat] = [w - 8, w - 8, w * 0.66, w - 6]
    let ys: [CGFloat] = [0, tieY - 40, tieY, h]
    ctx.beginPath()
    ctx.move(to: CGPoint(x: leftXs[0], y: ys[0]))
    ctx.addLine(to: CGPoint(x: rightXs[0], y: ys[0]))
    ctx.addQuadCurve(to: CGPoint(x: rightXs[1], y: ys[1]), control: CGPoint(x: rightXs[0], y: (ys[0] + ys[1]) * 0.5))
    ctx.addQuadCurve(to: CGPoint(x: rightXs[2], y: ys[2]), control: CGPoint(x: rightXs[1], y: ys[1] + 18))
    ctx.addQuadCurve(to: CGPoint(x: rightXs[3], y: ys[3]), control: CGPoint(x: rightXs[2] + 10, y: (ys[2] + ys[3]) * 0.5))
    let hemY = ys[3] - 14
    ctx.addQuadCurve(to: CGPoint(x: w * 0.72, y: hemY + 8), control: CGPoint(x: w * 0.88, y: hemY + 16))
    ctx.addQuadCurve(to: CGPoint(x: w * 0.5, y: hemY - 4), control: CGPoint(x: w * 0.62, y: hemY - 12))
    ctx.addQuadCurve(to: CGPoint(x: w * 0.28, y: hemY + 8), control: CGPoint(x: w * 0.4, y: hemY + 16))
    ctx.addQuadCurve(to: CGPoint(x: leftXs[3], y: ys[3]), control: CGPoint(x: w * 0.12, y: hemY + 12))
    ctx.addQuadCurve(to: CGPoint(x: leftXs[2], y: ys[2]), control: CGPoint(x: leftXs[3] - 8, y: (ys[2] + ys[3]) * 0.5))
    ctx.addQuadCurve(to: CGPoint(x: leftXs[1], y: ys[1]), control: CGPoint(x: leftXs[2], y: ys[1] + 18))
    ctx.addQuadCurve(to: CGPoint(x: leftXs[0], y: ys[0]), control: CGPoint(x: leftXs[0], y: (ys[0] + ys[1]) * 0.5))
    ctx.closePath()
    // sheer gradient fill: bright top → soft shade near hem
    gradient(ctx, CGRect(x: 0, y: 0, width: w, height: h),
             [c(0xFFFFFF, 0.86), cream.withAlphaComponent(0.74), cream.withAlphaComponent(0.64)], [0, 0.45, 1],
             CGPoint(x: 0, y: 0), CGPoint(x: 0, y: h))
    ctx.setFillColor(cream.withAlphaComponent(0.68))
    ctx.fillPath()
    ctx.saveGState()
    ctx.clip()
    // fold shading + fold highlights (soft vertical gradients)
    for i in 0..<6 {
      let fx = w * (0.08 + CGFloat(i) * 0.168)
      let gradColors = [shade.withAlphaComponent(0.0), shade.withAlphaComponent(0.48), cream.withAlphaComponent(0.0)]
      gradient(ctx, CGRect(x: fx - 13, y: 0, width: 26, height: h), gradColors, [0, 0.5, 1],
               CGPoint(x: fx - 13, y: 0), CGPoint(x: fx + 13, y: 0))
      let hx = fx + 16
      gradient(ctx, CGRect(x: hx - 7, y: 0, width: 14, height: h),
               [c(0xFFFFFF, 0.0), c(0xFFFFFF, 0.45), c(0xFFFFFF, 0.0)], [0, 0.5, 1],
               CGPoint(x: hx - 7, y: 0), CGPoint(x: hx + 7, y: 0))
    }
    // subtle fabric weave
    for i in 0..<Int(h / 22) {
      let yy = CGFloat(i) * 22
      fill(ctx, CGRect(x: 0, y: yy, width: w, height: 1.2), c(StudyPalette.curtainShade, 0.055))
    }
    // warm sunlight translucency on window-side edge
    let edgeX: CGFloat = mirror ? 6 : w - 26
    gradient(ctx, CGRect(x: edgeX, y: 0, width: 26, height: h),
             [c(StudyPalette.sunGlow, 0.0), c(StudyPalette.sunGlow, 0.46)], [0, 1],
             CGPoint(x: edgeX, y: 0), CGPoint(x: edgeX + 26, y: 0))
    // soft top shadow (valance)
    gradient(ctx, CGRect(x: 0, y: 0, width: w, height: 36),
             [c(StudyPalette.woodDark, 0.16), c(StudyPalette.woodDark, 0.0)], [0, 1], CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 36))
    ctx.restoreGState()
    // tie ribbon with shading + bow
    gradient(ctx, CGRect(x: w * 0.16, y: tieY - 9, width: w * 0.68, height: 18),
             [c(0xFFCEC2), c(StudyPalette.rugPeach), c(0xE99584)], [0, 0.5, 1],
             CGPoint(x: 0, y: tieY - 9), CGPoint(x: 0, y: tieY + 9))
    rr(ctx, CGRect(x: w * 0.16, y: tieY - 8, width: w * 0.68, height: 16), 8, c(0x000000, 0.0))
    strokeRR(ctx, CGRect(x: w * 0.16, y: tieY - 8, width: w * 0.68, height: 16), 8, c(0xFFFFFF, 0.45), 1.5)
    ellipse(ctx, CGRect(x: w * 0.455, y: tieY - 13, width: 20, height: 26), c(StudyPalette.catPink, 0.95))
    ellipse(ctx, CGRect(x: w * 0.475, y: tieY - 7, width: 7, height: 7), c(0xFFFFFF, 0.65))
    // banner tail ends
    path(ctx, [CGPoint(x: w * 0.42, y: tieY + 10), CGPoint(x: w * 0.36, y: tieY + 34)], c(StudyPalette.catPink, 0.85), 5)
    path(ctx, [CGPoint(x: w * 0.58, y: tieY + 10), CGPoint(x: w * 0.64, y: tieY + 34)], c(StudyPalette.catPink, 0.85), 5)
  }
}
