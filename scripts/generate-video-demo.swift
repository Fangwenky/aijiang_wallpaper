// AI 酱壁纸引擎 · 透明视频演示素材生成器（项目原创，CC0-1.0 随项目代码）
// 用法：swift scripts/generate-video-demo.swift <frames-dir>
// 输出 24 帧 160x200 透明 PNG 序列（8fps、3s 循环），再由 generate-video-demo.sh 编码为 HEVC with alpha (hvc1)。
// 低分辨率/低帧率用于在保持透明视频能力的前提下压低待机解码开销。
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let W = 160, H = 200, frames = 24
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp/aijiang-video-frames"
try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
  CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
          blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

func save(_ image: CGImage, _ name: String) {
  let url = URL(fileURLWithPath: outDir).appendingPathComponent(name) as CFURL
  let dest = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil)!
  CGImageDestinationAddImage(dest, image, nil)
  CGImageDestinationFinalize(dest)
}

func drawFrame(_ i: Int) -> CGImage {
  let t = Double(i) / Double(frames)
  let ang = t * 2 * Double.pi
  let cs = CGColorSpace(name: CGColorSpace.sRGB)!
  let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                      space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  ctx.translateBy(x: 0, y: CGFloat(H))
  ctx.scaleBy(x: 1, y: -1)
  ctx.scaleBy(x: 0.5, y: 0.5)
  ctx.setAllowsAntialiasing(true)
  ctx.setShouldAntialias(true)
  let cx = 160.0, cy = 196.0 + 10.0 * sin(ang)
  // 柔和外环（旋转的透明光环）
  for k in 0..<3 {
    let r = 104.0 + Double(k) * 16.0 + 4.0 * sin(ang + Double(k))
    ctx.setStrokeColor(color(0x6fd8ff, 0.30 - Double(k) * 0.06))
    ctx.setLineWidth(5.0 - Double(k) * 0.8)
    ctx.addEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
    ctx.strokePath()
  }
  // 两个沿轨道运动的星点
  for k in 0..<2 {
    let a = ang + Double(k) * Double.pi
    let ox = cx + 100.0 * cos(a)
    let oy = cy + 100.0 * sin(a)
    ctx.setFillColor(color(k == 0 ? 0xff8fc8 : 0x8c9bff, 0.95))
    ctx.addEllipse(in: CGRect(x: ox - 7, y: oy - 7, width: 14, height: 14))
    ctx.fillPath()
  }
  // 主角：全息猫耳 AI 娘轮廓（几何原创）
  let bob = 6.0 * sin(ang)
  let headR = 62.0 + 3.0 * sin(2 * ang)
  let hx = cx, hy = cy + bob
  // 头发/后脑圆形
  ctx.setFillColor(color(0x5f6bd8, 0.95))
  ctx.addEllipse(in: CGRect(x: hx - headR - 8, y: hy - headR - 12, width: (headR + 8) * 2, height: (headR + 12) * 2))
  ctx.fillPath()
  // 猫耳
  func ear(_ px: Double, _ flip: Double) {
    ctx.beginPath()
    ctx.move(to: CGPoint(x: hx + px, y: hy - headR + 6))
    ctx.addLine(to: CGPoint(x: hx + px + flip * 26, y: hy - headR - 42))
    ctx.addLine(to: CGPoint(x: hx + px + flip * 48, y: hy - headR - 2))
    ctx.closePath()
    ctx.setFillColor(color(0x7a86ff, 0.96))
    ctx.fillPath()
  }
  ear(-46, -1)
  ear(46, 1)
  // 脸
  ctx.setFillColor(color(0xffe7dd, 1.0))
  ctx.addEllipse(in: CGRect(x: hx - headR + 8, y: hy - headR + 20, width: (headR - 8) * 2, height: (headR - 6) * 2))
  ctx.fillPath()
  // 刘海
  ctx.setFillColor(color(0x3f49a8, 0.98))
  ctx.beginPath()
  ctx.move(to: CGPoint(x: hx - headR + 10, y: hy - 10))
  ctx.addQuadCurve(to: CGPoint(x: hx + headR - 10, y: hy - 10), control: CGPoint(x: hx, y: hy - headR - 26))
  ctx.closePath()
  ctx.fillPath()
  // 眼睛（偶尔眨眼）
  let blink = i % 24 >= 17 && i % 24 <= 19
  ctx.setFillColor(color(0x27306e, 1.0))
  if blink {
    ctx.setLineWidth(4)
    ctx.setStrokeColor(color(0x27306e, 1.0))
    ctx.move(to: CGPoint(x: hx - 30, y: hy + 12)); ctx.addLine(to: CGPoint(x: hx - 12, y: hy + 12)); ctx.strokePath()
    ctx.move(to: CGPoint(x: hx + 12, y: hy + 12)); ctx.addLine(to: CGPoint(x: hx + 30, y: hy + 12)); ctx.strokePath()
  } else {
    ctx.addEllipse(in: CGRect(x: hx - 30, y: hy + 4, width: 16, height: 22)); ctx.fillPath()
    ctx.addEllipse(in: CGRect(x: hx + 14, y: hy + 4, width: 16, height: 22)); ctx.fillPath()
    ctx.setFillColor(color(0xffffff, 0.95))
    ctx.addEllipse(in: CGRect(x: hx - 26, y: hy + 8, width: 6, height: 7)); ctx.fillPath()
    ctx.addEllipse(in: CGRect(x: hx + 18, y: hy + 8, width: 6, height: 7)); ctx.fillPath()
  }
  // 腮红与微笑
  ctx.setFillColor(color(0xff9db8, 0.65))
  ctx.addEllipse(in: CGRect(x: hx - 46, y: hy + 28, width: 20, height: 10)); ctx.fillPath()
  ctx.addEllipse(in: CGRect(x: hx + 26, y: hy + 28, width: 20, height: 10)); ctx.fillPath()
  ctx.setStrokeColor(color(0x9a4d61, 0.9)); ctx.setLineWidth(3)
  ctx.addArc(center: CGPoint(x: hx, y: hy + 38), radius: 12, startAngle: 0.15 * Double.pi, endAngle: 0.85 * Double.pi, clockwise: false)
  ctx.strokePath()
  // 胸口小光环 / 身体简笔
  ctx.setFillColor(color(0x5f6bd8, 0.92))
  ctx.addEllipse(in: CGRect(x: hx - 34, y: hy + headR + 6, width: 68, height: 46)); ctx.fillPath()
  // 漂浮小星星（透明度闪烁）
  let tw = 0.55 + 0.45 * sin(2 * ang)
  ctx.setFillColor(color(0xffffff, tw))
  func star(_ x: Double, _ y: Double, _ s: Double) {
    ctx.beginPath()
    for p in 0..<8 {
      let r = p % 2 == 0 ? s : s * 0.38
      let a = Double(p) * Double.pi / 4 + ang * 0.5
      let px = x + r * cos(a), py = y + r * sin(a)
      if p == 0 { ctx.move(to: CGPoint(x: px, y: py)) } else { ctx.addLine(to: CGPoint(x: px, y: py)) }
    }
    ctx.closePath(); ctx.fillPath()
  }
  star(cx - 118, cy - 68, 10)
  star(cx + 122, cy + 56, 8)
  return ctx.makeImage()!
}

for i in 0..<frames {
  save(drawFrame(i), String(format: "frame_%03d.png", i))
}
print("generated \(frames) frames at \(outDir)")
