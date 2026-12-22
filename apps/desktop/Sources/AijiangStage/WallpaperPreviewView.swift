import Cocoa

/// 设置窗口内的壁纸预览：实时动画主题背景 + 当前角色包分层 PNG 缩略合成。
final class WallpaperPreviewView: NSView {
  private var background: WallpaperBackgroundView?
  private var characterImages: [NSImage] = []
  private(set) var themeID = ""
  private(set) var characterPackID = ""
  private(set) var characterLayerCount = 0

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    layer?.cornerRadius = 10
    layer?.masksToBounds = true
    layer?.borderWidth = 1
    layer?.borderColor = NSColor(calibratedWhite: 0, alpha: 0.14).cgColor
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) not implemented") }

  override var isFlipped: Bool { false }

  var isAnimating: Bool { (background?.playbackSpeed ?? 0) > 0 }
  var themeName: String { background?.theme.name ?? "" }

  func configure(theme: WallpaperTheme, pack: CharacterPackInfo?, packDir: URL?) {
    let themeChanged = theme.id != themeID || background == nil
    let packChanged = (pack?.id ?? "") != characterPackID || themeChanged
    themeID = theme.id
    if themeChanged {
      background?.destroy()
      let bg = WallpaperBackgroundView(frame: bounds, theme: theme)
      bg.autoresizingMask = [.width, .height]
      addSubview(bg)
      background = bg
    }
    if packChanged {
      characterPackID = pack?.id ?? ""
      characterImages = WallpaperPreviewView.loadLayerImages(pack: pack, packDir: packDir)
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

  static func loadLayerImages(pack: CharacterPackInfo?, packDir: URL?) -> [NSImage] {
    guard let pack = pack, let packDir = packDir,
          let layers = pack.manifest["layers"] as? [[String: Any]] else { return [] }
    let sorted = layers.sorted { (($0["z"] as? NSNumber)?.doubleValue ?? 0) < (($1["z"] as? NSNumber)?.doubleValue ?? 0) }
    var images: [NSImage] = []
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
      if let img = NSImage(contentsOf: url) { images.append(img) }
    }
    return images
  }

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    guard !characterImages.isEmpty else { return }
    let canvasW = 600.0, canvasH = 760.0
    let targetH = bounds.height * 0.82
    let targetW = targetH * canvasW / canvasH
    let rect = NSRect(x: bounds.width * 0.76 - targetW / 2, y: bounds.height * 0.06, width: targetW, height: targetH)
    for img in characterImages {
      img.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: false, hints: [.interpolation: NSImageInterpolation.high.rawValue])
    }
  }
}
