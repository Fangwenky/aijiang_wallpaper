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
  let motion: SIMD4<Float>   // period, phase, swayAmpPx@1000H, mode (0 none, 1 bottom sway, 3 top sway)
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

  private static func gradient(_ ctx: CGContext, _ r: CGRect, _ colors: [CGColor], _ locs: [CGFloat],
                               _ start: CGPoint, _ end: CGPoint) {
    guard let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: locs) else { return }
    ctx.saveGState()
    ctx.clip(to: r)
    ctx.drawLinearGradient(grad, start: start, end: end, options: [])
    ctx.restoreGState()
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

    // 1) 窗框（玻璃区域透明，透出场景天空）
    add("window-frame", rect: SIMD4<Float>(0.05, 0.07, 0.54, 0.55), designW: 864, designH: 550, depth: 0.10) { ctx in
      let wood = c(StudyPalette.woodFrame)
      let woodLight = c(StudyPalette.woodLight)
      let woodDark = c(StudyPalette.woodDark)
      let cream = c(StudyPalette.creamTop)
      // outer cream casing
      rr(ctx, CGRect(x: 0, y: 0, width: 864, height: 550), 12, cream.withAlphaComponent(0.96))
      // soft shadow line inside casing
      rr(ctx, CGRect(x: 6, y: 6, width: 852, height: 538), 9, c(StudyPalette.woodLight, 0.55))
      // wooden frame
      rr(ctx, CGRect(x: 12, y: 11, width: 840, height: 528), 7, wood)
      // glass hole
      ctx.clear(CGRect(x: 32, y: 20, width: 800, height: 495))
      // frame edge highlights
      path(ctx, [CGPoint(x: 14, y: 526), CGPoint(x: 14, y: 14), CGPoint(x: 848, y: 14)], woodLight.withAlphaComponent(0.6), 3)
      path(ctx, [CGPoint(x: 20, y: 515), CGPoint(x: 20, y: 20), CGPoint(x: 832, y: 20)], woodDark.withAlphaComponent(0.45), 2)
      // muntins: 2 vertical + 1 horizontal
      for mx in [CGFloat(32 + 800.0 / 3.0), CGFloat(32 + 1600.0 / 3.0)] {
        fill(ctx, CGRect(x: mx - 5, y: 20, width: 10, height: 495), wood)
        fill(ctx, CGRect(x: mx - 5, y: 20, width: 2.5, height: 495), woodLight.withAlphaComponent(0.65))
        fill(ctx, CGRect(x: mx + 2.5, y: 20, width: 2, height: 495), woodDark.withAlphaComponent(0.4))
      }
      let hy = CGFloat(20 + 495 * 0.47)
      fill(ctx, CGRect(x: 32, y: hy - 5, width: 800, height: 10), wood)
      fill(ctx, CGRect(x: 32, y: hy - 5, width: 800, height: 2.5), woodLight.withAlphaComponent(0.65))
      fill(ctx, CGRect(x: 32, y: hy + 2.5, width: 800, height: 2), woodDark.withAlphaComponent(0.4))
      // latch
      rr(ctx, CGRect(x: 418, y: hy - 12, width: 28, height: 24), 5, c(StudyPalette.creamTop, 0.95))
      rr(ctx, CGRect(x: 421, y: hy - 9, width: 22, height: 18), 4, woodLight)
      // sill
      rr(ctx, CGRect(x: 0, y: 515, width: 864, height: 34), 6, c(StudyPalette.woodLight))
      gradient(ctx, CGRect(x: 0, y: 515, width: 864, height: 34), [c(StudyPalette.creamTop, 0.85), c(StudyPalette.woodLight, 0.0)], [0, 1], CGPoint(x: 0, y: 515), CGPoint(x: 0, y: 549))
      path(ctx, [CGPoint(x: 2, y: 548), CGPoint(x: 862, y: 548)], woodDark.withAlphaComponent(0.45), 3)
    }

    // 2) 飘窗坐垫 + 抱枕 + 睡猫
    add("window-seat-cat", rect: SIMD4<Float>(0.04, 0.575, 0.60, 0.185), designW: 960, designH: 185, depth: 0.35) { ctx in
      let wood = c(StudyPalette.woodFrame)
      let woodLight = c(StudyPalette.woodLight)
      let woodDark = c(StudyPalette.woodDark)
      // cabinet front
      fill(ctx, CGRect(x: 20, y: 118, width: 920, height: 67), wood)
      gradient(ctx, CGRect(x: 20, y: 118, width: 920, height: 67), [woodDark.withAlphaComponent(0.35), wood.withAlphaComponent(0.0)], [0, 1], CGPoint(x: 0, y: 185), CGPoint(x: 0, y: 118))
      for i in 0..<2 {
        let x: CGFloat = 70 + CGFloat(i) * 430
        rr(ctx, CGRect(x: x, y: 130, width: 390, height: 46), 7, c(StudyPalette.woodLight, 0.25))
        strokeRR(ctx, CGRect(x: x, y: 130, width: 390, height: 46), 7, woodDark.withAlphaComponent(0.35), 2)
        ellipse(ctx, CGRect(x: x + 183, y: 147, width: 24, height: 16), c(StudyPalette.creamTop, 0.95))
      }
      // left/right side trims
      fill(ctx, CGRect(x: 0, y: 116, width: 24, height: 69), c(StudyPalette.woodDark))
      fill(ctx, CGRect(x: 936, y: 116, width: 24, height: 69), c(StudyPalette.woodDark))
      // seat cushion
      rr(ctx, CGRect(x: 8, y: 44, width: 944, height: 80), 24, c(StudyPalette.rugCream))
      gradient(ctx, CGRect(x: 8, y: 44, width: 944, height: 80),
               [c(0xFFFBF3), c(StudyPalette.rugCream), c(StudyPalette.curtainShade, 0.85)], [0, 0.55, 1],
               CGPoint(x: 0, y: 44), CGPoint(x: 0, y: 124))
      strokeRR(ctx, CGRect(x: 12, y: 48, width: 936, height: 72), 22, c(StudyPalette.rugPeach, 0.35), 2.5)
      // cushion tufting dots
      for i in 0..<7 {
        ellipse(ctx, CGRect(x: 70 + CGFloat(i) * 130, y: 82, width: 7, height: 7), c(StudyPalette.curtainShade, 0.6))
      }
      // top back trim
      rr(ctx, CGRect(x: 16, y: 20, width: 928, height: 26), 9, c(StudyPalette.creamTop, 0.92))
      // left peach cushion
      ellipse(ctx, CGRect(x: 58, y: 18, width: 150, height: 112), c(StudyPalette.rugPeach))
      ellipse(ctx, CGRect(x: 74, y: 30, width: 118, height: 84), c(0xFFD3C6, 0.8))
      for i in 0..<5 {
        let a = CGFloat(i) * .pi * 2 / 5
        ellipse(ctx, CGRect(x: 133 + cos(a) * 32 - 5, y: 72 + sin(a) * 22 - 5, width: 10, height: 10), c(StudyPalette.rugCream, 0.9))
      }
      ellipse(ctx, CGRect(x: 129, y: 68, width: 10, height: 10), c(StudyPalette.rugCream))
      // right lavender cushion with cream dots
      rr(ctx, CGRect(x: 790, y: 26, width: 138, height: 104), 34, c(StudyPalette.rugLavender))
      rr(ctx, CGRect(x: 800, y: 34, width: 118, height: 86), 28, c(0xE8DCFA, 0.55))
      for i in 0..<3 {
        for j in 0..<2 {
          ellipse(ctx, CGRect(x: 820 + CGFloat(i) * 34, y: 52 + CGFloat(j) * 34, width: 9, height: 9), c(StudyPalette.rugCream, 0.85))
        }
      }
      // sleeping cat body
      let orange = c(StudyPalette.catOrange)
      let catCream = c(StudyPalette.catCream)
      let catStripe = c(StudyPalette.catStripe)
      let earPink = c(StudyPalette.catPink)
      let line = c(0x6B3E2A)
      // tail base stub shadow
      ellipse(ctx, CGRect(x: 606, y: 84, width: 32, height: 22), c(0xD98547, 0.55))
      // body (curled loaf)
      ellipse(ctx, CGRect(x: 478, y: 46, width: 176, height: 76), orange)
      ellipse(ctx, CGRect(x: 492, y: 50, width: 146, height: 54), c(0xF7B877, 0.75))
      // body stripes
      for i in 0..<3 {
        bezier(ctx, CGPoint(x: 566 + CGFloat(i) * 24, y: 56), CGPoint(x: 574 + CGFloat(i) * 24, y: 68),
               CGPoint(x: 572 + CGFloat(i) * 24, y: 80), CGPoint(x: 566 + CGFloat(i) * 24, y: 92), catStripe.withAlphaComponent(0.8), 5)
      }
      // head
      ellipse(ctx, CGRect(x: 468, y: 32, width: 82, height: 74), orange)
      // ears
      func ear(_ x: CGFloat) {
        ctx.beginPath()
        ctx.move(to: CGPoint(x: x, y: 40))
        ctx.addLine(to: CGPoint(x: x + 16, y: 10))
        ctx.addLine(to: CGPoint(x: x + 32, y: 38))
        ctx.closePath()
        ctx.setFillColor(orange)
        ctx.fillPath()
        ctx.beginPath()
        ctx.move(to: CGPoint(x: x + 8, y: 36))
        ctx.addLine(to: CGPoint(x: x + 17, y: 18))
        ctx.addLine(to: CGPoint(x: x + 25, y: 35))
        ctx.closePath()
        ctx.setFillColor(earPink)
        ctx.fillPath()
      }
      ear(476)
      ear(516)
      // muzzle + cheeks
      ellipse(ctx, CGRect(x: 488, y: 60, width: 50, height: 36), catCream)
      ellipse(ctx, CGRect(x: 474, y: 68, width: 20, height: 12), c(StudyPalette.catPink, 0.45))
      ellipse(ctx, CGRect(x: 534, y: 68, width: 20, height: 12), c(StudyPalette.catPink, 0.45))
      // closed eyes (two happy arcs)
      bezier(ctx, CGPoint(x: 492, y: 58), CGPoint(x: 499, y: 63), CGPoint(x: 507, y: 63), CGPoint(x: 514, y: 58), line, 2.6)
      bezier(ctx, CGPoint(x: 526, y: 58), CGPoint(x: 533, y: 63), CGPoint(x: 541, y: 63), CGPoint(x: 548, y: 58), line, 2.6)
      // nose + mouth
      ctx.beginPath()
      ctx.move(to: CGPoint(x: 509, y: 66))
      ctx.addLine(to: CGPoint(x: 517, y: 66))
      ctx.addLine(to: CGPoint(x: 513, y: 71))
      ctx.closePath()
      ctx.setFillColor(earPink)
      ctx.fillPath()
      bezier(ctx, CGPoint(x: 508, y: 72), CGPoint(x: 510, y: 76), CGPoint(x: 512, y: 76), CGPoint(x: 513, y: 72), line.withAlphaComponent(0.7), 1.6)
      bezier(ctx, CGPoint(x: 513, y: 72), CGPoint(x: 514, y: 76), CGPoint(x: 516, y: 76), CGPoint(x: 518, y: 72), line.withAlphaComponent(0.7), 1.6)
      // whiskers
      for dy in [-2.0, 2.0] {
        path(ctx, [CGPoint(x: 486, y: 72 + CGFloat(dy)), CGPoint(x: 464, y: 70 + CGFloat(dy) * 2)], c(0xFFFFFF, 0.75), 1.4)
        path(ctx, [CGPoint(x: 540, y: 72 + CGFloat(dy)), CGPoint(x: 562, y: 70 + CGFloat(dy) * 2)], c(0xFFFFFF, 0.75), 1.4)
      }
      // front paws
      ellipse(ctx, CGRect(x: 486, y: 96, width: 38, height: 22), catCream)
      ellipse(ctx, CGRect(x: 526, y: 100, width: 38, height: 20), catCream)
      path(ctx, [CGPoint(x: 500, y: 108), CGPoint(x: 500, y: 116)], line.withAlphaComponent(0.5), 1.6)
      path(ctx, [CGPoint(x: 510, y: 108), CGPoint(x: 510, y: 116)], line.withAlphaComponent(0.5), 1.6)
      path(ctx, [CGPoint(x: 540, y: 110), CGPoint(x: 540, y: 118)], line.withAlphaComponent(0.5), 1.6)
      // tiny "z z" sleep marks
      path(ctx, [CGPoint(x: 556, y: 24), CGPoint(x: 570, y: 24), CGPoint(x: 556, y: 38), CGPoint(x: 570, y: 38)], c(0xFFFFFF, 0.75), 2.2)
      path(ctx, [CGPoint(x: 574, y: 8), CGPoint(x: 592, y: 8), CGPoint(x: 574, y: 24), CGPoint(x: 592, y: 24)], c(0xFFFFFF, 0.55), 2.0)
    }

    // 3) 猫尾巴（独立贴图，摆动）
    add("cat-tail", rect: SIMD4<Float>(0.432, 0.612, 0.058, 0.14), designW: 93, designH: 140, depth: 0.36,
        motion: SIMD4<Float>(4.6, 0.2, 8, 1)) { ctx in
      let orange = c(StudyPalette.catOrange)
      let stripe = c(StudyPalette.catStripe)
      bezier(ctx, CGPoint(x: 8, y: 10), CGPoint(x: 52, y: 34), CGPoint(x: 76, y: 78), CGPoint(x: 52, y: 126), orange, 17)
      bezier(ctx, CGPoint(x: 12, y: 12), CGPoint(x: 52, y: 36), CGPoint(x: 70, y: 76), CGPoint(x: 52, y: 116), c(0xF7B877, 0.55), 7)
      // stripes
      for t in [0.35, 0.58, 0.8] {
        let x = 8 + (52 - 8) * CGFloat(t) + 26 * sin(CGFloat(t) * .pi)
        let y = 10 + 116 * CGFloat(t)
        path(ctx, [CGPoint(x: x - 10, y: y - 2), CGPoint(x: x + 8, y: y + 4)], stripe.withAlphaComponent(0.75), 4)
      }
      // cream tip
      ellipse(ctx, CGRect(x: 40, y: 112, width: 26, height: 22), c(StudyPalette.catCream))
    }

    // 4) 左侧纱帘
    add("curtain-left", rect: SIMD4<Float>(0.045, 0.030, 0.105, 0.755), designW: 168, designH: 755, depth: 0.20,
        motion: SIMD4<Float>(7.3, 0.4, 7, 1)) { ctx in
      drawCurtain(ctx, w: 168, h: 755, tieY: 400, mirror: false)
    }
    // 5) 右侧纱帘
    add("curtain-right", rect: SIMD4<Float>(0.500, 0.030, 0.105, 0.735), designW: 168, designH: 735, depth: 0.20,
        motion: SIMD4<Float>(9.1, 1.8, 8, 1)) { ctx in
      drawCurtain(ctx, w: 168, h: 735, tieY: 392, mirror: true)
    }

    // 6) 墙面搁板（书 + 多肉 + 小相框 + 垂藤）
    add("wall-shelf", rect: SIMD4<Float>(0.615, 0.095, 0.27, 0.18), designW: 432, designH: 180, depth: 0.30) { ctx in
      let wood = c(StudyPalette.woodFrame)
      let woodLight = c(StudyPalette.woodLight)
      let woodDark = c(StudyPalette.woodDark)
      let cream = c(StudyPalette.creamTop)
      // shelf plank
      rr(ctx, CGRect(x: 18, y: 116, width: 396, height: 16), 4, wood)
      fill(ctx, CGRect(x: 22, y: 116, width: 388, height: 4), woodLight.withAlphaComponent(0.85))
      fill(ctx, CGRect(x: 20, y: 128, width: 392, height: 5), woodDark.withAlphaComponent(0.6))
      // brackets
      for bx in [CGFloat(64), CGFloat(352)] {
        ctx.beginPath()
        ctx.move(to: CGPoint(x: bx, y: 132))
        ctx.addLine(to: CGPoint(x: bx + 14, y: 132))
        ctx.addLine(to: CGPoint(x: bx, y: 152))
        ctx.closePath()
        ctx.setFillColor(woodDark.withAlphaComponent(0.85))
        ctx.fillPath()
      }
      // books
      let bookColors: [UInt32] = [0xFFE7C8, 0xFFB7A8, 0xD9C8F2, 0xA9E1D5, 0xFFE08A, 0xBFD8F2]
      let heights: [CGFloat] = [62, 74, 54, 68, 80, 58, 66]
      var x: CGFloat = 44
      var rng = RNG(0xC0FFEE)
      for i in 0..<7 {
        let w: CGFloat = (i == 6) ? 22 : CGFloat(18 + i % 3 * 5)
        let h = heights[i]
        let col = c(bookColors[i % bookColors.count])
        if i == 5 {
          // leaning book
          ctx.saveGState()
          ctx.translateBy(x: x + w / 2, y: 116)
          ctx.rotate(by: -0.22)
          rr(ctx, CGRect(x: -w / 2, y: -h, width: w, height: h), 3, col)
          fill(ctx, CGRect(x: -w / 2 + 3, y: -h + 12, width: w - 6, height: 5), cream.withAlphaComponent(0.7))
          ctx.restoreGState()
        } else {
          rr(ctx, CGRect(x: x, y: 116 - h, width: w, height: h), 3, col)
          fill(ctx, CGRect(x: x + 3, y: 116 - h + 10, width: w - 6, height: 5), cream.withAlphaComponent(0.75))
          fill(ctx, CGRect(x: x + 3, y: 116 - h * 0.42, width: w - 6, height: 3), c(0xFFFFFF, 0.35))
        }
        x += w + 3
      }
      // small succulent pot on shelf right
      let potX: CGFloat = 300
      ctx.beginPath()
      ctx.move(to: CGPoint(x: potX, y: 82))
      ctx.addLine(to: CGPoint(x: potX + 44, y: 82))
      ctx.addLine(to: CGPoint(x: potX + 37, y: 116))
      ctx.addLine(to: CGPoint(x: potX + 7, y: 116))
      ctx.closePath()
      ctx.setFillColor(cream)
      ctx.fillPath()
      rr(ctx, CGRect(x: potX + 4, y: 92, width: 36, height: 7), 3, c(StudyPalette.rugPeach, 0.85))
      for i in 0..<5 {
        let a = CGFloat(i) * .pi * 2 / 5 - .pi / 2
        leaf(ctx, cx: potX + 22 + cos(a) * 12, cy: 76 + sin(a) * 9, w: 18, h: 26, angle: a + .pi / 2,
             color: c(i % 2 == 0 ? StudyPalette.leafMid : StudyPalette.leafLight))
      }
      // tiny photo frame
      rr(ctx, CGRect(x: 360, y: 58, width: 40, height: 52), 5, wood)
      rr(ctx, CGRect(x: 364, y: 62, width: 32, height: 44), 3, c(0xFFF7EA))
      // heart in frame
      ellipse(ctx, CGRect(x: 372, y: 78, width: 12, height: 12), c(StudyPalette.catPink))
      ellipse(ctx, CGRect(x: 380, y: 78, width: 12, height: 12), c(StudyPalette.catPink))
      ctx.beginPath()
      ctx.move(to: CGPoint(x: 372, y: 84))
      ctx.addLine(to: CGPoint(x: 388, y: 84))
      ctx.addLine(to: CGPoint(x: 380, y: 98))
      ctx.closePath()
      ctx.setFillColor(c(StudyPalette.catPink))
      ctx.fillPath()
      // trailing vine from shelf left
      bezier(ctx, CGPoint(x: 30, y: 130), CGPoint(x: 18, y: 146), CGPoint(x: 40, y: 158), CGPoint(x: 28, y: 176), c(StudyPalette.leafMid), 3)
      leaf(ctx, cx: 25, cy: 142, w: 16, h: 20, angle: 0.7, color: c(StudyPalette.leafMid))
      leaf(ctx, cx: 24, cy: 160, w: 14, h: 18, angle: -0.5, color: c(StudyPalette.leafLight))
      leaf(ctx, cx: 30, cy: 174, w: 12, h: 16, angle: 0.4, color: c(StudyPalette.leafDark, 0.9))
    }

    // 7) 风铃（玻璃珠 + 纸签 + 星星坠）
    add("wind-chime", rect: SIMD4<Float>(0.582, 0.070, 0.062, 0.250), designW: 99, designH: 250, depth: 0.28,
        motion: SIMD4<Float>(5.7, 0.9, 9, 3)) { ctx in
      let wood = c(StudyPalette.woodFrame)
      let woodLight = c(StudyPalette.woodLight)
      let cream = c(StudyPalette.rugCream)
      // hanging string
      path(ctx, [CGPoint(x: 50, y: 2), CGPoint(x: 50, y: 36)], c(StudyPalette.woodDark, 0.8), 2.5)
      // wooden ring
      strokeEllipse(ctx, CGRect(x: 26, y: 34, width: 48, height: 16), woodLight, 5)
      strokeEllipse(ctx, CGRect(x: 26, y: 34, width: 48, height: 16), wood.withAlphaComponent(0.5), 1.5)
      // beads + ribbons
      let beads: [(CGFloat, CGFloat, CGFloat, UInt32)] = [(24, 118, 14, StudyPalette.rugMint), (50, 150, 16, StudyPalette.catPink), (74, 110, 13, StudyPalette.rugLavender)]
      for (bx, by, r, col) in beads {
        path(ctx, [CGPoint(x: bx, y: 46), CGPoint(x: bx, y: by - r)], c(StudyPalette.woodDark, 0.65), 2)
        ellipse(ctx, CGRect(x: bx - r, y: by - r, width: r * 2, height: r * 2), c(col, 0.88))
        ellipse(ctx, CGRect(x: bx - r * 0.45, y: by - r * 0.55, width: r * 0.5, height: r * 0.5), c(0xFFFFFF, 0.8))
        // paper strip below
        let sw: CGFloat = 14
        let sh: CGFloat = 42
        let sy = by + r + 4
        ctx.beginPath()
        ctx.move(to: CGPoint(x: bx - sw / 2, y: sy))
        ctx.addLine(to: CGPoint(x: bx + sw / 2, y: sy))
        ctx.addLine(to: CGPoint(x: bx + sw / 2 - 2, y: sy + sh))
        ctx.addLine(to: CGPoint(x: bx - sw / 2 + 2, y: sy + sh))
        ctx.closePath()
        ctx.setFillColor(cream.withAlphaComponent(0.92))
        ctx.fillPath()
        fill(ctx, CGRect(x: bx - 2, y: sy + 8, width: 4, height: 4), c(StudyPalette.rugPeach, 0.9))
        fill(ctx, CGRect(x: bx - 2, y: sy + 20, width: 4, height: 4), c(StudyPalette.rugLavender, 0.9))
      }
      // little star charm at bottom
      let sx: CGFloat = 50, sy: CGFloat = 228
      ctx.beginPath()
      for i in 0..<10 {
        let a = CGFloat(i) * .pi / 5 - .pi / 2
        let rr2: CGFloat = i % 2 == 0 ? 10 : 4.5
        let p = CGPoint(x: sx + cos(a) * rr2, y: sy + sin(a) * rr2)
        if i == 0 { ctx.move(to: p) } else { ctx.addLine(to: p) }
      }
      ctx.closePath()
      ctx.setFillColor(c(StudyPalette.lampShade))
      ctx.fillPath()
      path(ctx, [CGPoint(x: 50, y: 186), CGPoint(x: 50, y: 218)], c(StudyPalette.woodDark, 0.6), 2)
    }

    // 8) 落地灯
    add("lamp", rect: SIMD4<Float>(0.895, 0.18, 0.105, 0.58), designW: 168, designH: 580, depth: 0.40) { ctx in
      let wood = c(StudyPalette.woodFrame)
      let woodDark = c(StudyPalette.woodDark)
      let woodLight = c(StudyPalette.woodLight)
      // base
      ellipse(ctx, CGRect(x: 40, y: 500, width: 88, height: 28), woodDark)
      ellipse(ctx, CGRect(x: 48, y: 502, width: 72, height: 16), wood)
      // pole
      fill(ctx, CGRect(x: 78, y: 166, width: 12, height: 342), wood)
      fill(ctx, CGRect(x: 80, y: 166, width: 3, height: 342), woodLight.withAlphaComponent(0.65))
      // shade (pleated warm)
      ctx.beginPath()
      ctx.move(to: CGPoint(x: 40, y: 24))
      ctx.addLine(to: CGPoint(x: 128, y: 24))
      ctx.addLine(to: CGPoint(x: 156, y: 170))
      ctx.addLine(to: CGPoint(x: 12, y: 170))
      ctx.closePath()
      ctx.setFillColor(c(StudyPalette.lampShade))
      ctx.fillPath()
      ctx.saveGState()
      ctx.clip()
      gradient(ctx, CGRect(x: 10, y: 24, width: 150, height: 146),
               [c(0xFFF3D0, 0.96), c(0xFFD58E, 0.96), c(0xF5A65C, 0.94)], [0, 0.6, 1],
               CGPoint(x: 0, y: 24), CGPoint(x: 0, y: 170))
      for i in 1..<9 {
        let px = CGFloat(12) + CGFloat(i) * (144.0 / 9.0)
        path(ctx, [CGPoint(x: 40 + (px - 40) * 0.35, y: 24), CGPoint(x: px, y: 170)], c(StudyPalette.lampWarm, 0.30), 2)
      }
      ctx.restoreGState()
      // shade trims
      rr(ctx, CGRect(x: 36, y: 20, width: 96, height: 12), 6, c(StudyPalette.lampWarm, 0.85))
      rr(ctx, CGRect(x: 8, y: 164, width: 152, height: 12), 6, c(StudyPalette.lampWarm, 0.9))
      ellipse(ctx, CGRect(x: 34, y: 168, width: 100, height: 16), c(StudyPalette.lampWarm, 0.35))
      // pull cord + bead
      path(ctx, [CGPoint(x: 132, y: 150), CGPoint(x: 138, y: 210)], c(StudyPalette.woodDark, 0.7), 2)
      ellipse(ctx, CGRect(x: 133, y: 208, width: 12, height: 12), c(StudyPalette.rugPeach))
    }

    // 9) 木地板（透视拼条 + 踢脚线）
    add("wood-floor", rect: SIMD4<Float>(0.0, 0.72, 1.0, 0.28), designW: 1600, designH: 280, depth: 0.95) { ctx in
      let base = c(StudyPalette.floorMid)
      fill(ctx, CGRect(x: 0, y: 0, width: 1600, height: 280), base)
      // baseboard
      fill(ctx, CGRect(x: 0, y: 0, width: 1600, height: 22), c(0xFFF3E2, 0.95))
      fill(ctx, CGRect(x: 0, y: 18, width: 1600, height: 4), c(StudyPalette.curtainShade, 0.9))
      fill(ctx, CGRect(x: 0, y: 22, width: 1600, height: 10), c(StudyPalette.woodDeep, 0.16))
      let seamYs: [CGFloat] = [64, 110, 164, 220, 280]
      let tones: [UInt32] = [0xE6B88C, 0xDFAD7E, 0xD8A474, 0xE2B284, 0xDBA878]
      var rng = RNG(0xF100A5)
      var y0: CGFloat = 22
      for (row, y1) in seamYs.enumerated() {
        let rowH = y1 - y0
        var x: CGFloat = -rng.range(0, 220)
        var seg = 0
        while x < 1600 {
          let w = rng.range(270, 460)
          let tone = c(tones[(row * 3 + seg) % tones.count])
          fill(ctx, CGRect(x: x, y: y0, width: w, height: rowH), tone)
          // grain lines
          for _ in 0..<3 {
            let gy = y0 + rng.range(4, rowH - 4)
            let gx = x + rng.range(8, max(10, w * 0.4))
            path(ctx, [CGPoint(x: gx, y: gy), CGPoint(x: gx + rng.range(30, 90), y: gy + rng.range(-1.5, 1.5))],
                 c(StudyPalette.woodDark, 0.06), 1.4)
          }
          // vertical seam
          if x > 0 { fill(ctx, CGRect(x: x - 1.25, y: y0, width: 2.5, height: rowH), c(StudyPalette.woodDeep, 0.20)) }
          x += w
          seg += 1
        }
        // horizontal seam + highlight
        fill(ctx, CGRect(x: 0, y: y0 - 1, width: 1600, height: 2.5), c(StudyPalette.woodDeep, 0.22))
        fill(ctx, CGRect(x: 0, y: y0 + 1.5, width: 1600, height: 2), c(StudyPalette.woodLight, 0.22))
        y0 = y1
      }
      // soft sunlight wash from the window side + gentle depth toward the right
      gradient(ctx, CGRect(x: 0, y: 22, width: 1600, height: 258),
               [c(0xFFF2D6, 0.20), c(0xFFF2D6, 0.0), c(StudyPalette.woodDeep, 0.08)], [0, 0.45, 1],
               CGPoint(x: 0, y: 0), CGPoint(x: 1600, y: 0))
    }

    // 10) 矮桌 + 茶杯 + 饼干 + 书堆
    let tableRect = SIMD4<Float>(0.08, 0.74, 0.26, 0.23)
    add("low-table-tea", rect: tableRect, designW: 416, designH: 230, depth: 0.80) { ctx in
      let wood = c(StudyPalette.woodFrame)
      let woodLight = c(StudyPalette.woodLight)
      let woodDark = c(StudyPalette.woodDark)
      let cream = c(StudyPalette.creamTop)
      // floor shadow under table
      ellipse(ctx, CGRect(x: 74, y: 196, width: 250, height: 28), c(StudyPalette.stageShadow, 0.18))
      // legs
      for (lx, tilt) in [(CGFloat(112), CGFloat(-8)), (CGFloat(292), CGFloat(8))] {
        ctx.saveGState()
        ctx.translateBy(x: lx, y: 118)
        ctx.rotate(by: tilt * .pi / 180)
        fill(ctx, CGRect(x: -8, y: 0, width: 16, height: 96), wood)
        fill(ctx, CGRect(x: -8, y: 0, width: 4, height: 96), woodLight.withAlphaComponent(0.6))
        ctx.restoreGState()
      }
      // tabletop side
      ellipse(ctx, CGRect(x: 62, y: 92, width: 268, height: 44), woodDark)
      ellipse(ctx, CGRect(x: 68, y: 86, width: 256, height: 40), woodLight)
      ellipse(ctx, CGRect(x: 82, y: 90, width: 228, height: 26), c(0xE4B888, 0.85))
      // saucer + cup (steam origin at uv 0.199, 0.781 → local design y = 41)
      ellipse(ctx, CGRect(x: 136, y: 46, width: 92, height: 24), c(0xFFF6EA, 0.95))
      strokeEllipse(ctx, CGRect(x: 136, y: 46, width: 92, height: 24), c(StudyPalette.rugPeach, 0.7), 2.5)
      // cup body
      ctx.beginPath()
      ctx.move(to: CGPoint(x: 158, y: 26))
      ctx.addLine(to: CGPoint(x: 208, y: 26))
      ctx.addLine(to: CGPoint(x: 200, y: 62))
      ctx.addCurve(to: CGPoint(x: 166, y: 62), control1: CGPoint(x: 194, y: 68), control2: CGPoint(x: 172, y: 68))
      ctx.closePath()
      ctx.setFillColor(cream)
      ctx.fillPath()
      strokeEllipse(ctx, CGRect(x: 200, y: 32, width: 22, height: 22), cream, 5)
      ellipse(ctx, CGRect(x: 158, y: 22, width: 50, height: 12), c(StudyPalette.woodDeep, 0.75))
      ellipse(ctx, CGRect(x: 162, y: 24, width: 42, height: 7), c(0xB5784F, 0.85))
      // heart on cup
      ellipse(ctx, CGRect(x: 174, y: 40, width: 9, height: 9), c(StudyPalette.rugPeach))
      ellipse(ctx, CGRect(x: 181, y: 40, width: 9, height: 9), c(StudyPalette.rugPeach))
      ctx.beginPath()
      ctx.move(to: CGPoint(x: 174, y: 44))
      ctx.addLine(to: CGPoint(x: 190, y: 44))
      ctx.addLine(to: CGPoint(x: 182, y: 54))
      ctx.closePath()
      ctx.setFillColor(c(StudyPalette.rugPeach))
      ctx.fillPath()
      // plate with cookies
      ellipse(ctx, CGRect(x: 244, y: 58, width: 78, height: 20), c(0xFFF6EA, 0.95))
      ellipse(ctx, CGRect(x: 258, y: 48, width: 26, height: 18), c(StudyPalette.floorLight))
      ellipse(ctx, CGRect(x: 282, y: 50, width: 24, height: 16), c(0xD9A66E))
      ellipse(ctx, CGRect(x: 266, y: 53, width: 4, height: 4), c(StudyPalette.woodDark, 0.8))
      ellipse(ctx, CGRect(x: 290, y: 55, width: 4, height: 4), c(StudyPalette.woodDark, 0.8))
      // little vase with flowers (right of table)
      ctx.beginPath()
      ctx.move(to: CGPoint(x: 336, y: 34))
      ctx.addLine(to: CGPoint(x: 360, y: 34))
      ctx.addLine(to: CGPoint(x: 366, y: 74))
      ctx.addLine(to: CGPoint(x: 330, y: 74))
      ctx.closePath()
      ctx.setFillColor(c(StudyPalette.rugMint))
      ctx.fillPath()
      path(ctx, [CGPoint(x: 344, y: 34), CGPoint(x: 334, y: 8)], c(StudyPalette.leafDark), 2.5)
      path(ctx, [CGPoint(x: 350, y: 34), CGPoint(x: 362, y: 6)], c(StudyPalette.leafDark), 2.5)
      ellipse(ctx, CGRect(x: 324, y: 0, width: 18, height: 16), c(StudyPalette.catPink))
      ellipse(ctx, CGRect(x: 354, y: 0, width: 18, height: 16), c(StudyPalette.rugLavender))
      ellipse(ctx, CGRect(x: 330, y: 5, width: 6, height: 6), c(StudyPalette.lampShade))
      ellipse(ctx, CGRect(x: 360, y: 5, width: 6, height: 6), c(StudyPalette.lampShade))
      // stacked books on floor right
      rr(ctx, CGRect(x: 316, y: 180, width: 88, height: 16), 4, c(StudyPalette.rugLavender))
      rr(ctx, CGRect(x: 326, y: 166, width: 76, height: 15), 4, c(StudyPalette.rugPeach))
      fill(ctx, CGRect(x: 322, y: 185, width: 76, height: 4), c(0xFFFFFF, 0.55))
      fill(ctx, CGRect(x: 332, y: 171, width: 64, height: 4), c(0xFFFFFF, 0.55))
    }

    // 11) 落地绿植（顶部摆动）
    add("potted-plant", rect: SIMD4<Float>(0.352, 0.655, 0.14, 0.31), designW: 224, designH: 310, depth: 0.85,
        motion: SIMD4<Float>(6.3, 0.7, 6, 3)) { ctx in
      // pot
      ctx.beginPath()
      ctx.move(to: CGPoint(x: 66, y: 226))
      ctx.addLine(to: CGPoint(x: 158, y: 226))
      ctx.addLine(to: CGPoint(x: 148, y: 292))
      ctx.addLine(to: CGPoint(x: 76, y: 292))
      ctx.closePath()
      ctx.setFillColor(c(StudyPalette.rugCream))
      ctx.fillPath()
      rr(ctx, CGRect(x: 62, y: 218, width: 100, height: 16), 7, c(0xFFFBF4))
      fill(ctx, CGRect(x: 74, y: 256, width: 76, height: 8), c(StudyPalette.rugPeach, 0.7))
      ellipse(ctx, CGRect(x: 54, y: 292, width: 116, height: 16), c(StudyPalette.stageShadow, 0.20))
      // stems
      let leafDark = c(StudyPalette.leafDark)
      bezier(ctx, CGPoint(x: 112, y: 222), CGPoint(x: 100, y: 160), CGPoint(x: 94, y: 100), CGPoint(x: 78, y: 54), leafDark, 4)
      bezier(ctx, CGPoint(x: 116, y: 222), CGPoint(x: 128, y: 160), CGPoint(x: 138, y: 96), CGPoint(x: 160, y: 44), leafDark, 4)
      bezier(ctx, CGPoint(x: 112, y: 222), CGPoint(x: 108, y: 170), CGPoint(x: 118, y: 120), CGPoint(x: 120, y: 78), leafDark, 3.5)
      let leaves: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, UInt32)] = [
        (74, 74, 62, 86, -0.55, StudyPalette.leafMid), (150, 62, 66, 92, 0.55, StudyPalette.leafLight),
        (108, 54, 54, 74, -0.1, StudyPalette.leafMid), (60, 128, 58, 80, -0.95, StudyPalette.leafDark),
        (164, 120, 60, 82, 0.95, StudyPalette.leafMid), (116, 110, 52, 74, 0.25, StudyPalette.leafLight),
        (52, 180, 50, 70, -1.15, StudyPalette.leafMid), (170, 176, 52, 70, 1.15, StudyPalette.leafLight),
      ]
      for (lx, ly, w, h, ang, col) in leaves {
        leaf(ctx, cx: lx, cy: ly, w: w, h: h, angle: ang, color: c(col), vein: c(0xFFFFFF, 0.22))
      }
      // tiny blossoms
      ellipse(ctx, CGRect(x: 96, y: 84, width: 14, height: 14), c(StudyPalette.catPink))
      ellipse(ctx, CGRect(x: 101, y: 89, width: 5, height: 5), c(StudyPalette.lampShade))
      ellipse(ctx, CGRect(x: 144, y: 104, width: 12, height: 12), c(StudyPalette.rugLavender))
      ellipse(ctx, CGRect(x: 148, y: 108, width: 4, height: 4), c(StudyPalette.lampShade))
    }

    // 12) 前景垂藤（顶部摆动）
    add("foreground-vine", rect: SIMD4<Float>(0.0, 0.115, 0.21, 0.20), designW: 336, designH: 200, depth: 1.35,
        motion: SIMD4<Float>(8.3, 0.3, 8, 3)) { ctx in
      // stems trailing from the top edge
      bezier(ctx, CGPoint(x: 46, y: 0), CGPoint(x: 34, y: 60), CGPoint(x: 78, y: 118), CGPoint(x: 58, y: 184), c(StudyPalette.leafDark, 0.95), 4)
      bezier(ctx, CGPoint(x: 118, y: 0), CGPoint(x: 140, y: 48), CGPoint(x: 100, y: 100), CGPoint(x: 126, y: 152), c(StudyPalette.leafDark, 0.95), 3.5)
      bezier(ctx, CGPoint(x: 186, y: 0), CGPoint(x: 172, y: 44), CGPoint(x: 204, y: 86), CGPoint(x: 190, y: 128), c(StudyPalette.leafMid, 0.95), 3)
      let leaves: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, UInt32)] = [
        (52, 34, 34, 44, 0.9, StudyPalette.leafMid), (78, 70, 32, 42, -0.7, StudyPalette.leafLight),
        (48, 104, 30, 40, 0.8, StudyPalette.leafDark), (80, 140, 28, 38, -0.6, StudyPalette.leafMid),
        (58, 172, 24, 32, 0.5, StudyPalette.leafDark),
        (128, 30, 34, 42, -0.8, StudyPalette.leafLight), (112, 72, 30, 38, 0.7, StudyPalette.leafMid),
        (136, 108, 26, 34, -0.6, StudyPalette.leafDark), (122, 138, 22, 30, 0.5, StudyPalette.leafMid),
        (186, 24, 28, 36, 0.8, StudyPalette.leafMid), (196, 64, 24, 32, -0.6, StudyPalette.leafLight),
        (186, 100, 22, 28, 0.5, StudyPalette.leafDark),
      ]
      for (lx, ly, w, h, ang, col) in leaves {
        leaf(ctx, cx: lx, cy: ly, w: w, h: h, angle: ang, color: c(col, 0.96), vein: c(0xFFFFFF, 0.20))
      }
      // tiny blossoms
      ellipse(ctx, CGRect(x: 86, y: 92, width: 12, height: 12), c(StudyPalette.rugCream, 0.95))
      ellipse(ctx, CGRect(x: 90, y: 96, width: 4, height: 4), c(StudyPalette.lampShade))
      ellipse(ctx, CGRect(x: 144, y: 52, width: 11, height: 11), c(StudyPalette.catPink, 0.95))
      ellipse(ctx, CGRect(x: 148, y: 56, width: 4, height: 4), c(StudyPalette.rugCream))
    }

    // 13) 前景左下大叶（顶部摆动，形成框景纵深）
    add("foreground-leaf", rect: SIMD4<Float>(0.0, 0.845, 0.26, 0.155), designW: 416, designH: 155, depth: 1.40,
        brightness: 0.95, motion: SIMD4<Float>(9.6, 0.7, 5, 3)) { ctx in
      leaf(ctx, cx: 64, cy: 128, w: 150, h: 200, angle: 0.62, color: c(StudyPalette.leafDark, 0.94), vein: c(0xFFFFFF, 0.14))
      leaf(ctx, cx: 168, cy: 152, w: 118, h: 170, angle: 0.18, color: c(0x3E7459, 0.92), vein: c(0xFFFFFF, 0.12))
      leaf(ctx, cx: 282, cy: 168, w: 86, h: 130, angle: -0.32, color: c(StudyPalette.leafDark, 0.85), vein: c(0xFFFFFF, 0.10))
      // soft light rim
      bezier(ctx, CGPoint(x: 10, y: 76), CGPoint(x: 70, y: 40), CGPoint(x: 120, y: 60), CGPoint(x: 150, y: 104), c(StudyPalette.leafLight, 0.25), 3)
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
    // wavy hem
    let hemY = ys[3] - 14
    ctx.addQuadCurve(to: CGPoint(x: w * 0.72, y: hemY + 8), control: CGPoint(x: w * 0.88, y: hemY + 16))
    ctx.addQuadCurve(to: CGPoint(x: w * 0.5, y: hemY - 4), control: CGPoint(x: w * 0.62, y: hemY - 12))
    ctx.addQuadCurve(to: CGPoint(x: w * 0.28, y: hemY + 8), control: CGPoint(x: w * 0.4, y: hemY + 16))
    ctx.addQuadCurve(to: CGPoint(x: leftXs[3], y: ys[3]), control: CGPoint(x: w * 0.12, y: hemY + 12))
    ctx.addQuadCurve(to: CGPoint(x: leftXs[2], y: ys[2]), control: CGPoint(x: leftXs[3] - 8, y: (ys[2] + ys[3]) * 0.5))
    ctx.addQuadCurve(to: CGPoint(x: leftXs[1], y: ys[1]), control: CGPoint(x: leftXs[2], y: ys[1] + 18))
    ctx.addQuadCurve(to: CGPoint(x: leftXs[0], y: ys[0]), control: CGPoint(x: leftXs[0], y: (ys[0] + ys[1]) * 0.5))
    ctx.closePath()
    ctx.setFillColor(cream.withAlphaComponent(0.72))
    ctx.fillPath()
    ctx.saveGState()
    ctx.clip()
    // fold shading
    for i in 0..<5 {
      let fx = w * (0.10 + CGFloat(i) * 0.20)
      let gradColors = [shade.withAlphaComponent(0.0), shade.withAlphaComponent(0.55), cream.withAlphaComponent(0.0)]
      gradient(ctx, CGRect(x: fx - 14, y: 0, width: 28, height: h), gradColors, [0, 0.5, 1],
               CGPoint(x: fx - 14, y: 0), CGPoint(x: fx + 14, y: 0))
    }
    // warm sunlight edge
    let edgeX: CGFloat = mirror ? 10 : w - 18
    gradient(ctx, CGRect(x: edgeX, y: 0, width: 18, height: h),
             [c(StudyPalette.sunGlow, 0.0), c(StudyPalette.sunGlow, 0.35)], [0, 1],
             CGPoint(x: edgeX, y: 0), CGPoint(x: edgeX + 18, y: 0))
    ctx.restoreGState()
    // tie ribbon
    rr(ctx, CGRect(x: w * 0.16, y: tieY - 8, width: w * 0.68, height: 16), 8, c(StudyPalette.rugPeach, 0.88))
    ellipse(ctx, CGRect(x: w * 0.46, y: tieY - 12, width: 18, height: 24), c(StudyPalette.catPink, 0.95))
  }
}
