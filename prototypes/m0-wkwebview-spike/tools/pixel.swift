// 在截图中按「屏幕逻辑点坐标」采样像素颜色（用于验证透明合成与视频 alpha）。
// 用法：pixel <png> <x> <y> <screenW> <screenH>
import AppKit
let a = CommandLine.arguments
guard a.count >= 6, let img = NSImage(contentsOfFile: a[1]),
      let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else {
  fputs("usage: pixel <png> <x> <y> <screenW> <screenH>\n", stderr); exit(2)
}
let x = Double(a[2])!, y = Double(a[3])!, sw = Double(a[4])!, sh = Double(a[5])!
let scale = Double(rep.pixelsWide) / sw
let px = Int(x * scale), py = Int(y * (Double(rep.pixelsHigh) / sh))
if px < 0 || py < 0 || px >= rep.pixelsWide || py >= rep.pixelsHigh { print("OUT_OF_BOUNDS"); exit(1) }
if let c = rep.colorAt(x: px, y: py) {
  let r = Int(round(c.redComponent * 255)), g = Int(round(c.greenComponent * 255)), b = Int(round(c.blueComponent * 255)), al = Int(round(c.alphaComponent * 255))
  print("\(r) \(g) \(b) \(al) (px=\(px),\(py) scale=\(scale))")
}
