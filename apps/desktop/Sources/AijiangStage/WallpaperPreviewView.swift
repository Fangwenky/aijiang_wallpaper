import Cocoa
import ImageIO
import QuartzCore

/// 设置窗口内的壁纸预览：实时动画主题背景 + 当前角色包分层 PNG 缩略合成。
/// 大图走缩略解码（≤512px）避免把 4096 级原图整张解码进内存；本地角色包优先使用预缩放缓存。
final class WallpaperPreviewView: NSView {
  private var background: WallpaperBackgroundView?
  private var characterImages: [NSImage] = []
  private var canvasAspect: CGFloat = 600.0 / 760.0
  private(set) var themeID = ""
  private(set) var characterPackID = ""
  private(set) var characterLayerCount = 0

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    layer?.cornerRadius = 20
    layer?.masksToBounds = true
    layer?.borderWidth = 1
    layer?.borderColor = NSColor(calibratedWhite: 1, alpha: 0.08).cgColor
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) not implemented") }

  override var isFlipped: Bool { false }

  var isAnimating: Bool { (background?.playbackSpeed ?? 0) > 0 }
  var themeName: String { background?.theme.name ?? "" }

  func configure(theme: WallpaperTheme, pack: CharacterPackInfo?, packDir: URL?, cacheDir: URL? = nil) {
    let themeChanged = theme.id != themeID || background == nil
    let packChanged = (pack?.id ?? "") != characterPackID || themeChanged
    themeID = theme.id
    if themeChanged {
      let old = background
      let bg = WallpaperBackgroundView(frame: bounds, theme: theme, engine: "metal", preview: true)
      bg.autoresizingMask = [.width, .height]
      addSubview(bg)
      background = bg
      if let old = old, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        bg.alphaValue = 0
        NSAnimationContext.runAnimationGroup({ ctx in
          ctx.duration = 0.3
          ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
          bg.animator().alphaValue = 1
        }, completionHandler: {
          old.destroy()
        })
      } else {
        old?.destroy()
        bg.alphaValue = 1
      }
    }
    if packChanged {
      characterPackID = pack?.id ?? ""
      if let canvas = pack?.manifest["canvas"] as? [String: Any],
         let w = (canvas["width"] as? NSNumber)?.doubleValue,
         let h = (canvas["height"] as? NSNumber)?.doubleValue, w > 0, h > 0 {
        canvasAspect = CGFloat(w / h)
      } else {
        canvasAspect = 600.0 / 760.0
      }
      characterImages = WallpaperPreviewView.loadLayerImages(pack: pack, packDir: packDir, cacheDir: cacheDir)
      characterLayerCount = characterImages.count
    }
    needsDisplay = true
  }

  func stop() {
    background?.destroy()
    background = nil
    themeID = ""
    needsDisplay = true
  }

  static func loadLayerImages(pack: CharacterPackInfo?, packDir: URL?, cacheDir: URL? = nil) -> [NSImage] {
    guard let pack = pack, let packDir = packDir else { return [] }
    // 动态角色使用 dynamic.thumb 作为静态预览（避免把默认隐藏的闭眼/张嘴层叠上去）
    if let dyn = pack.manifest["dynamic"] as? [String: Any],
       let thumbRel = dyn["thumb"] as? String,
       !thumbRel.contains(".."), !thumbRel.hasPrefix("/"),
       let url = PackResources.resolve(rel: thumbRel, packDir: packDir, cacheDir: cacheDir),
       let img = loadThumbnail(url, maxEdge: 512) {
      return [img]
    }
    guard let layers = pack.manifest["layers"] as? [[String: Any]] else { return [] }
    let sorted = layers.sorted { (($0["z"] as? NSNumber)?.doubleValue ?? 0) < (($1["z"] as? NSNumber)?.doubleValue ?? 0) }
    var images: [NSImage] = []
    for layer in sorted {
      if let op = layer["opacity"] as? NSNumber, op.doubleValue <= 0.01 { continue }
      let rel: String?
      if let variants = layer["variants"] as? [String: Any] {
        let dv = (layer["defaultVariant"] as? String) ?? variants.keys.sorted().first ?? "open"
        rel = variants[dv] as? String
      } else {
        rel = layer["src"] as? String
      }
      guard let rel = rel, !rel.contains(".."), !rel.hasPrefix("/") else { continue }
      guard let url = PackResources.resolve(rel: rel, packDir: packDir, cacheDir: cacheDir) else { continue }
      if let img = loadThumbnail(url, maxEdge: 512) { images.append(img) }
    }
    return images
  }

  private static func loadThumbnail(_ url: URL, maxEdge: Int) -> NSImage? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    let opts: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: maxEdge,
      kCGImageSourceShouldCacheImmediately: true,
    ]
    if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) {
      return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
    return NSImage(contentsOf: url)
  }

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    guard !characterImages.isEmpty else { return }
    var targetH = bounds.height * 0.82
    var targetW = targetH * canvasAspect
    let maxW = bounds.width * 0.80
    if targetW > maxW {
      targetW = maxW
      targetH = targetW / canvasAspect
    }
    let maxX = max(8, bounds.width - targetW - 8)
    let x = min(maxX, max(8, bounds.width * 0.78 - targetW / 2))
    let rect = NSRect(x: x, y: bounds.height * 0.06, width: targetW, height: targetH)
    for img in characterImages {
      img.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: false, hints: [.interpolation: NSImageInterpolation.high.rawValue])
    }
  }
}
