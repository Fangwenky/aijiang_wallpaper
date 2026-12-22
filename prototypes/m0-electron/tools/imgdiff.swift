// 比较两张截图在指定区域的像素差异：imgdiff a.png b.png x y w h（像素坐标，top-left 原点）
import CoreGraphics
import Foundation
import ImageIO

func load(_ path: String) -> CGImage? {
  let url = URL(fileURLWithPath: path)
  guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
  return CGImageSourceCreateImageAtIndex(src, 0, nil)
}

let a = CommandLine.arguments
if a.count < 7 {
  print("usage: imgdiff a.png b.png x y w h")
  exit(2)
}
guard let ia = load(a[1]), let ib = load(a[2]) else {
  print("load failed")
  exit(1)
}
let x = Int(a[3])!, y = Int(a[4])!, w = Int(a[5])!, h = Int(a[6])!
let W = w, H = h
let cs = CGColorSpaceCreateDeviceRGB()
let info = CGImageAlphaInfo.premultipliedLast.rawValue
var ba = [UInt8](repeating: 0, count: W * H * 4)
var bb = [UInt8](repeating: 0, count: W * H * 4)
let ca = CGContext(data: &ba, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: cs, bitmapInfo: info)!
let cb = CGContext(data: &bb, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: cs, bitmapInfo: info)!
func draw(_ ctx: CGContext, _ img: CGImage) {
  let imgH = img.height
  ctx.draw(img, in: CGRect(x: -x, y: -(imgH - (y + h)), width: img.width, height: img.height))
}
draw(ca, ia)
draw(cb, ib)
var sum: Double = 0
var maxd = 0
var changed = 0
var sumLuma: Double = 0
for i in stride(from: 0, to: W * H * 4, by: 4) {
  let dr = abs(Int(ba[i]) - Int(bb[i]))
  let dg = abs(Int(ba[i + 1]) - Int(bb[i + 1]))
  let db = abs(Int(ba[i + 2]) - Int(bb[i + 2]))
  let d = max(dr, max(dg, db))
  sum += Double(dr + dg + db) / 3.0
  sumLuma += Double(Int(ba[i]) + Int(ba[i + 1]) + Int(ba[i + 2])) / 3.0
  if d > maxd { maxd = d }
  if d > 8 { changed += 1 }
}
let n = Double(W * H)
print("{\"w\":\(W),\"h\":\(H),\"meanAbsDiff\":\(String(format: "%.3f", sum / n)),\"meanLumaA\":\(String(format: "%.1f", sumLuma / n)),\"maxDiff\":\(maxd),\"changedFrac\":\(String(format: "%.4f", Double(changed) / n))}")
