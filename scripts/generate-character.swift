// AI 酱壁纸引擎 · 原创占位角色分层素材生成器（项目原创，CC0-1.0 随项目代码）
// 用法：swift scripts/generate-character.swift resources/characters/aijiang-original-default/layers
// 仅使用系统 CoreGraphics / ImageIO，不引入第三方素材。
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let W = 600, H = 760
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "layers"
try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
  CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
          blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

func canvas(_ draw: (CGContext) -> Void) -> CGImage {
  let cs = CGColorSpace(name: CGColorSpace.sRGB)!
  let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                      space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  // 以左上角为原点、y 向下，方便按设计稿坐标绘制
  ctx.translateBy(x: 0, y: CGFloat(H))
  ctx.scaleBy(x: 1, y: -1)
  ctx.setAllowsAntialiasing(true)
  ctx.setShouldAntialias(true)
  draw(ctx)
  return ctx.makeImage()!
}

func save(_ image: CGImage, _ name: String) {
  let url = URL(fileURLWithPath: outDir).appendingPathComponent(name) as CFURL
  let dest = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil)!
  CGImageDestinationAddImage(dest, image, nil)
  CGImageDestinationFinalize(dest)
}

func ellipse(_ c: CGContext, _ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ fill: CGColor, rot: CGFloat = 0, stroke: CGColor? = nil, lineWidth: CGFloat = 0) {
  c.saveGState()
  c.translateBy(x: x, y: y)
  if rot != 0 { c.rotate(by: rot) }
  c.addEllipse(in: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2))
  c.setFillColor(fill)
  c.fillPath()
  if let s = stroke, lineWidth > 0 {
    c.addEllipse(in: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2))
    c.setStrokeColor(s); c.setLineWidth(lineWidth); c.strokePath()
  }
  c.restoreGState()
}

func roundedRect(_ c: CGContext, _ r: CGRect, _ radius: CGFloat, _ fill: CGColor) {
  let p = CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
  c.addPath(p); c.setFillColor(fill); c.fillPath()
}

func strokePath(_ c: CGContext, _ pts: [(CGFloat, CGFloat)], _ col: CGColor, _ lw: CGFloat, cap: CGLineCap = .round) {
  guard let first = pts.first else { return }
  c.beginPath(); c.move(to: CGPoint(x: first.0, y: first.1))
  for p in pts.dropFirst() { c.addLine(to: CGPoint(x: p.0, y: p.1)) }
  c.setStrokeColor(col); c.setLineWidth(lw); c.setLineCap(cap); c.setLineJoin(.round); c.strokePath()
}

// 00 地面阴影
save(canvas { c in
  ellipse(c, 300, 708, 126, 20, color(0x11153a, 0.20))
}, "00-shadow.png")

// 10 后发（深靛紫）
save(canvas { c in
  // 背后大轮廓
  ellipse(c, 300, 300, 152, 172, color(0x343a8f))
  // 两侧长发
  roundedRect(c, CGRect(x: 148, y: 300, width: 92, height: 290), 46, color(0x343a8f))
  roundedRect(c, CGRect(x: 360, y: 300, width: 92, height: 290), 46, color(0x343a8f))
  // 发尾内收
  ellipse(c, 194, 588, 46, 34, color(0x2d3280))
  ellipse(c, 406, 588, 46, 34, color(0x2d3280))
  // 高光
  ellipse(c, 232, 250, 46, 96, color(0x565dc4, 0.55), rot: 0.16)
  ellipse(c, 380, 268, 32, 74, color(0x565dc4, 0.35), rot: -0.14)
}, "10-back-hair.png")

// 20 身体（薄荷青连衣裙 + 手臂 + 腿）
save(canvas { c in
  // 腿
  roundedRect(c, CGRect(x: 244, y: 620, width: 42, height: 76), 20, color(0xffe2cf))
  roundedRect(c, CGRect(x: 314, y: 620, width: 42, height: 76), 20, color(0xffe2cf))
  // 鞋
  ellipse(c, 264, 700, 34, 19, color(0x28306e))
  ellipse(c, 336, 700, 34, 19, color(0x28306e))
  ellipse(c, 258, 696, 10, 6, color(0xffffff, 0.35))
  ellipse(c, 330, 696, 10, 6, color(0xffffff, 0.35))
  // 手臂（短袖 + 手）
  roundedRect(c, CGRect(x: 172, y: 420, width: 48, height: 120), 24, color(0x2c9a91))
  roundedRect(c, CGRect(x: 380, y: 420, width: 48, height: 120), 24, color(0x2c9a91))
  ellipse(c, 190, 548, 25, 25, color(0xffe2cf))
  ellipse(c, 410, 548, 25, 25, color(0xffe2cf))
  // 连衣裙
  let dress = CGMutablePath()
  dress.move(to: CGPoint(x: 262, y: 386))
  dress.addQuadCurve(to: CGPoint(x: 190, y: 640), control: CGPoint(x: 200, y: 500))
  dress.addQuadCurve(to: CGPoint(x: 410, y: 640), control: CGPoint(x: 300, y: 678))
  dress.addQuadCurve(to: CGPoint(x: 338, y: 386), control: CGPoint(x: 400, y: 500))
  dress.closeSubpath()
  c.addPath(dress); c.setFillColor(color(0x2c9a91)); c.fillPath()
  // 裙摆亮边
  let hem = CGMutablePath()
  hem.move(to: CGPoint(x: 198, y: 628))
  hem.addQuadCurve(to: CGPoint(x: 402, y: 628), control: CGPoint(x: 300, y: 660))
  c.addPath(hem); c.setStrokeColor(color(0x7be0d2)); c.setLineWidth(10); c.setLineCap(.round); c.strokePath()
  // 白色领口
  let collar = CGMutablePath()
  collar.move(to: CGPoint(x: 254, y: 388)); collar.addLine(to: CGPoint(x: 300, y: 444)); collar.addLine(to: CGPoint(x: 346, y: 388)); collar.closeSubpath()
  c.addPath(collar); c.setFillColor(color(0xfdfdff)); c.fillPath()
  // 琥珀色领结
  roundedRect(c, CGRect(x: 286, y: 424, width: 28, height: 18), 7, color(0xffc857))
  ellipse(c, 300, 434, 24, 10, color(0xffc857), rot: 0)
  ellipse(c, 300, 434, 8, 8, color(0xfff1be))
  // 腰带
  roundedRect(c, CGRect(x: 236, y: 500, width: 128, height: 18), 9, color(0x1f7772))
}, "20-body.png")

// 30 头（脸 + 耳朵）
save(canvas { c in
  ellipse(c, 190, 300, 24, 32, color(0xffdcc6))
  ellipse(c, 410, 300, 24, 32, color(0xffdcc6))
  // 脸
  ellipse(c, 300, 298, 112, 104, color(0xffe6d4))
  // 颈部
  roundedRect(c, CGRect(x: 278, y: 384, width: 44, height: 42), 16, color(0xffdcc6))
}, "30-head.png")

// 35 面部细节（腮红、鼻子、笑嘴）
save(canvas { c in
  ellipse(c, 224, 330, 26, 14, color(0xff9fb0, 0.42))
  ellipse(c, 376, 330, 26, 14, color(0xff9fb0, 0.42))
  ellipse(c, 300, 322, 4, 3, color(0xe2a68d, 0.9))
  // 微笑
  c.beginPath()
  c.move(to: CGPoint(x: 278, y: 352))
  c.addQuadCurve(to: CGPoint(x: 322, y: 352), control: CGPoint(x: 300, y: 372))
  c.setStrokeColor(color(0xb24c63)); c.setLineWidth(6); c.setLineCap(.round); c.strokePath()
}, "35-face-details.png")

// 40 眼睛（睁 / 闭）
save(canvas { c in
  for cx in [246.0, 354.0] {
    // 眼白
    ellipse(c, cx, 296, 34, 42, color(0xfdfdff))
    // 虹膜
    ellipse(c, cx, 300, 25, 33, color(0x2f3b91))
    // 瞳孔渐变感
    ellipse(c, cx, 304, 15, 20, color(0x1c225e))
    // 高光
    ellipse(c, cx - 9, 286, 9, 11, color(0xffffff, 0.95))
    ellipse(c, cx + 9, 311, 5, 6, color(0x9fe8ff, 0.95))
    // 上眼线
    c.beginPath()
    c.move(to: CGPoint(x: cx - 34, y: 278))
    c.addQuadCurve(to: CGPoint(x: cx + 34, y: 278), control: CGPoint(x: cx, y: 244))
    c.setStrokeColor(color(0x23275f)); c.setLineWidth(8); c.setLineCap(.round); c.strokePath()
  }
  // 眉毛
  strokePath(c, [(216, 238), (266, 230)], color(0x3d3f8f), 7)
  strokePath(c, [(334, 230), (384, 238)], color(0x3d3f8f), 7)
}, "40-eyes-open.png")

save(canvas { c in
  // 闭眼：弯弧 + 睫毛
  for cx in [246.0, 354.0] {
    c.beginPath()
    c.move(to: CGPoint(x: cx - 30, y: 298))
    c.addQuadCurve(to: CGPoint(x: cx + 30, y: 298), control: CGPoint(x: cx, y: 326))
    c.setStrokeColor(color(0x23275f)); c.setLineWidth(8); c.setLineCap(.round); c.strokePath()
    strokePath(c, [(cx + 26, 302), (cx + 38, 296)], color(0x23275f), 5)
  }
  strokePath(c, [(216, 238), (266, 230)], color(0x3d3f8f), 7)
  strokePath(c, [(334, 230), (384, 238)], color(0x3d3f8f), 7)
}, "40-eyes-closed.png")

// 50 前发（刘海 + 发饰）
save(canvas { c in
  // 头顶发帽
  c.beginPath()
  c.addArc(center: CGPoint(x: 300, y: 266), radius: 122, startAngle: CGFloat.pi * 1.02, endAngle: CGFloat.pi * 1.98, clockwise: false)
  c.addQuadCurve(to: CGPoint(x: 300, y: 240), control: CGPoint(x: 300, y: 190))
  c.addQuadCurve(to: CGPoint(x: 178, y: 266), control: CGPoint(x: 230, y: 240))
  c.closePath()
  c.setFillColor(color(0x4a51ba)); c.fillPath()
  // 三缕刘海
  func bang(_ pts: [(CGFloat, CGFloat)]) {
    let p = CGMutablePath(); p.move(to: CGPoint(x: pts[0].0, y: pts[0].1))
    p.addQuadCurve(to: CGPoint(x: pts[1].0, y: pts[1].1), control: CGPoint(x: pts[2].0, y: pts[2].1))
    p.addQuadCurve(to: CGPoint(x: pts[3].0, y: pts[3].1), control: CGPoint(x: pts[4].0, y: pts[4].1))
    p.closeSubpath(); c.addPath(p); c.setFillColor(color(0x4a51ba)); c.fillPath()
  }
  bang([(196, 232), (258, 246), (218, 214), (270, 206), (232, 190)])
  bang([(268, 206), (338, 210), (300, 230), (352, 250), (348, 196)])
  bang([(344, 210), (406, 232), (392, 262), (428, 270), (420, 214)])
  // 侧发缕
  c.beginPath()
  c.move(to: CGPoint(x: 180, y: 240)); c.addQuadCurve(to: CGPoint(x: 172, y: 420), control: CGPoint(x: 150, y: 330))
  c.addQuadCurve(to: CGPoint(x: 212, y: 410), control: CGPoint(x: 198, y: 330)); c.closePath()
  c.setFillColor(color(0x4a51ba)); c.fillPath()
  c.beginPath()
  c.move(to: CGPoint(x: 420, y: 240)); c.addQuadCurve(to: CGPoint(x: 428, y: 420), control: CGPoint(x: 450, y: 330))
  c.addQuadCurve(to: CGPoint(x: 388, y: 410), control: CGPoint(x: 402, y: 330)); c.closePath()
  c.setFillColor(color(0x4a51ba)); c.fillPath()
  // 头发高光弧
  c.beginPath()
  c.addArc(center: CGPoint(x: 300, y: 266), radius: 96, startAngle: CGFloat.pi * 1.12, endAngle: CGFloat.pi * 1.45, clockwise: false)
  c.setStrokeColor(color(0x8b92f2, 0.75)); c.setLineWidth(12); c.setLineCap(.round); c.strokePath()
  // 琥珀星形发夹
  func star(cx: CGFloat, cy: CGFloat, r1: CGFloat, r2: CGFloat, col: CGColor) {
    let p = CGMutablePath()
    for i in 0..<10 {
      let r = i % 2 == 0 ? r1 : r2
      let a = -CGFloat.pi / 2 + CGFloat(i) * CGFloat.pi / 5
      let pt = CGPoint(x: cx + cos(a) * r, y: cy + sin(a) * r)
      if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
    }
    p.closeSubpath(); c.addPath(p); c.setFillColor(col); c.fillPath()
  }
  star(cx: 410, cy: 218, r1: 32, r2: 14, col: color(0xffc857))
  star(cx: 410, cy: 218, r1: 16, r2: 7, col: color(0xfff3c6))
}, "50-front-hair.png")

// 60 头顶光环 / 天线（原创 AI 娘符号）
save(canvas { c in
  // 细天线
  strokePath(c, [(300, 96), (300, 148)], color(0x4a51ba), 8)
  // 光环椭圆
  c.saveGState()
  c.translateBy(x: 300, y: 78)
  c.rotate(by: -0.08)
  c.addEllipse(in: CGRect(x: -88, y: -22, width: 176, height: 44))
  c.setStrokeColor(color(0x6fdccb)); c.setLineWidth(15); c.strokePath()
  c.addEllipse(in: CGRect(x: -88, y: -22, width: 176, height: 44))
  c.setStrokeColor(color(0xd6fff7, 0.85)); c.setLineWidth(5); c.strokePath()
  c.restoreGState()
  // 两侧小光点
  ellipse(c, 206, 78, 10, 10, color(0xffc857))
  ellipse(c, 394, 78, 10, 10, color(0xffc857))
}, "60-halo.png")

// 合成预览（验证用，不写入 layers）
let layers = ["00-shadow.png", "10-back-hair.png", "20-body.png", "30-head.png", "35-face-details.png", "40-eyes-open.png", "50-front-hair.png", "60-halo.png"]
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.setFillColor(color(0xeef1f8)); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
for name in layers {
  let url = URL(fileURLWithPath: outDir).appendingPathComponent(name)
  guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { continue }
  ctx.draw(img, in: CGRect(x: 0, y: 0, width: W, height: H))
}
let previewURL = URL(fileURLWithPath: "/tmp/aijiang-character-preview.png")
let dest = CGImageDestinationCreateWithURL(previewURL as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
CGImageDestinationFinalize(dest)
print("generated layers in", outDir, "preview /tmp/aijiang-character-preview.png")
