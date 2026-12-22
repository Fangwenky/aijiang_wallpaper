import Cocoa
import CoreGraphics
import ImageIO

/// 由宿主直接从角色包分层 PNG 合成低分辨率 alpha 命中掩码：
/// 不依赖 WebView 读取像素（file:// 下 canvas getImageData 会被安全策略拦截），
/// 光标轮询时只在宿主内存里做位图查表，不唤醒 WebContent。
enum HitMaskBuilder {
  static let maskWidth = 150
  static let alphaThreshold: UInt8 = 24

  static func build(pack: CharacterPackInfo, packDir: URL, rectX: Double, rectY: Double, rectW: Double, rectH: Double) -> HitMask? {
    guard rectW > 0, rectH > 0,
          let canvas = pack.manifest["canvas"] as? [String: Any],
          let cw = (canvas["width"] as? NSNumber)?.doubleValue,
          let ch = (canvas["height"] as? NSNumber)?.doubleValue,
          cw > 0, ch > 0,
          let layers = pack.manifest["layers"] as? [[String: Any]] else { return nil }
    let maskW = maskWidth
    let maskH = Int((Double(maskW) * ch / cw).rounded())
    guard maskH > 0, maskH <= 1024 else { return nil }
    let cs = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(data: nil, width: maskW, height: maskH, bitsPerComponent: 8, bytesPerRow: maskW * 4,
                              space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.clear(CGRect(x: 0, y: 0, width: maskW, height: maskH))
    // 原点翻到左上，与 CSS 坐标系一致
    ctx.translateBy(x: 0, y: CGFloat(maskH))
    ctx.scaleBy(x: 1, y: -1)
    let scale = Double(maskW) / cw
    let sorted = layers.sorted { (($0["z"] as? NSNumber)?.doubleValue ?? 0) < (($1["z"] as? NSNumber)?.doubleValue ?? 0) }
    for layer in sorted {
      let rel: String?
      if let variants = layer["variants"] as? [String: Any] {
        let dv = (layer["defaultVariant"] as? String) ?? variants.keys.sorted().first ?? "open"
        rel = variants[dv] as? String
      } else {
        rel = layer["src"] as? String
      }
      guard let rel = rel, !rel.contains(".."), !rel.hasPrefix("/") else { continue }
      let url = packDir.appendingPathComponent(rel)
      guard let img = loadImage(url) else { continue }
      let off = layer["offset"] as? [String: Any]
      let ox = ((off?["x"] as? NSNumber)?.doubleValue ?? 0) * scale
      let oy = ((off?["y"] as? NSNumber)?.doubleValue ?? 0) * scale
      ctx.draw(img, in: CGRect(x: ox, y: oy, width: cw * scale, height: ch * scale))
    }
    guard let data = ctx.data else { return nil }
    let ptr = data.bindMemory(to: UInt8.self, capacity: maskW * maskH * 4)
    var bits = Data(count: (maskW * maskH + 7) / 8)
    bits.withUnsafeMutableBytes { raw in
      guard let bytes = raw.bindMemory(to: UInt8.self).baseAddress else { return }
      for i in 0..<(maskW * maskH) {
        if ptr[i * 4 + 3] > alphaThreshold {
          bytes[i >> 3] |= (1 << (i & 7))
        }
      }
    }
    return HitMask(x: rectX, y: rectY, w: rectW, h: rectH, maskW: maskW, maskH: maskH, bits: bits)
  }

  private static func loadImage(_ url: URL) -> CGImage? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(src, 0, nil)
  }
}
