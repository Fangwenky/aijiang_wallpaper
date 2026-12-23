import Cocoa
import ImageIO

/// 角色缩略图加载：优先读预缩放缓存目录，按 z 轴合成各静态图层，走 ImageIO 192px 缩略解码，内存 NSCache。
/// 禁止把 4096 级原图整张解码进内存。
final class CharacterThumbnailLoader {
  static let shared = CharacterThumbnailLoader()
  private let cache = NSCache<NSString, NSImage>()
  private let queue = DispatchQueue(label: "dev.aijiang.thumbnail-loader", qos: .userInitiated)

  init() {
    cache.countLimit = 96
  }

  func cached(packID: String) -> NSImage? {
    cache.object(forKey: packID as NSString)
  }

  func load(pack: CharacterPackInfo, packDir: URL, cacheDir: URL?, completion: @escaping (NSImage?) -> Void) {
    if let hit = cached(packID: pack.id) {
      completion(hit)
      return
    }
    let id = pack.id
    queue.async { [weak self] in
      let img = Self.makeThumbnail(pack: pack, packDir: packDir, cacheDir: cacheDir)
      if let img = img { self?.cache.setObject(img, forKey: id as NSString) }
      DispatchQueue.main.async { completion(img) }
    }
  }

  /// 把角色包里的静态图层按 z 从底到顶合成为一张 ≤ maxEdge 的缩略图（跳过视频图层）。
  /// 内置占位角色由 8 张整画布分层 PNG 组成，只取单层会得到光环保留环，因此必须合成。
  static func makeThumbnail(pack: CharacterPackInfo, packDir: URL, cacheDir: URL?, maxEdge: Int = 192) -> NSImage? {
    // 动态角色优先使用清单声明的 dynamic.thumb（静态合成会把默认隐藏的闭眼/张嘴等部件误叠上去）
    if let dyn = pack.manifest["dynamic"] as? [String: Any],
       let thumbRel = dyn["thumb"] as? String,
       let url = PackResources.resolve(rel: thumbRel, packDir: packDir, cacheDir: cacheDir),
       let cg = loadDownsampled(url, maxEdge: maxEdge) {
      return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
    guard let layers = pack.manifest["layers"] as? [[String: Any]], !layers.isEmpty else { return nil }
    let sorted = layers.sorted { (($0["z"] as? NSNumber)?.doubleValue ?? 0) < (($1["z"] as? NSNumber)?.doubleValue ?? 0) }

    var canvasW: CGFloat = 0
    var canvasH: CGFloat = 0
    if let canvas = pack.manifest["canvas"] as? [String: Any] {
      canvasW = CGFloat((canvas["width"] as? NSNumber)?.doubleValue ?? 0)
      canvasH = CGFloat((canvas["height"] as? NSNumber)?.doubleValue ?? 0)
    }
    var images: [CGImage] = []
    for layer in sorted {
      if layer["video"] != nil || layer["videoSrc"] != nil { continue }
      if let op = layer["opacity"] as? NSNumber, op.doubleValue <= 0.01 { continue }
      var rel: String?
      if let variants = layer["variants"] as? [String: Any] {
        let dv = (layer["defaultVariant"] as? String) ?? variants.keys.sorted().first ?? "open"
        rel = variants[dv] as? String ?? variants.values.compactMap { $0 as? String }.sorted().first
      } else {
        rel = layer["src"] as? String
      }
      guard let r = rel, let url = PackResources.resolve(rel: r, packDir: packDir, cacheDir: cacheDir) else { continue }
      if let cg = loadDownsampled(url, maxEdge: maxEdge) { images.append(cg) }
    }
    guard let first = images.first else { return nil }
    if canvasW <= 0 || canvasH <= 0 {
      canvasW = CGFloat(first.width)
      canvasH = CGFloat(first.height)
    }
    let scale = CGFloat(maxEdge) / max(canvasW, canvasH)
    let pixelW = max(1, Int(round(canvasW * scale)))
    let pixelH = max(1, Int(round(canvasH * scale)))
    guard let ctx = CGContext(
      data: nil,
      width: pixelW,
      height: pixelH,
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }
    ctx.interpolationQuality = .high
    let rect = CGRect(x: 0, y: 0, width: pixelW, height: pixelH)
    for cg in images {
      ctx.draw(cg, in: rect)
    }
    guard let out = ctx.makeImage() else { return nil }
    return NSImage(cgImage: out, size: NSSize(width: pixelW, height: pixelH))
  }

  static func loadDownsampled(_ url: URL, maxEdge: Int) -> CGImage? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    let opts: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: maxEdge,
      kCGImageSourceShouldCacheImmediately: true,
    ]
    return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
  }
}
