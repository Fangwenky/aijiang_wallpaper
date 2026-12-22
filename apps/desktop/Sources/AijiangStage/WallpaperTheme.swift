import Cocoa

/// 自绘壁纸主题（原创、程序绘制）：主题元信息 + 预览/窗口底色。
struct WallpaperTheme {
  let id: String
  let name: String
  let summary: String
  let skyTop: CGColor
  let skyMid: CGColor
  let skyBottom: CGColor
  let accent: CGColor

  var baseCGColor: CGColor { skyBottom }
  var baseNSColor: NSColor { NSColor(cgColor: skyBottom) ?? .black }

  static let all: [WallpaperTheme] = [
    WallpaperTheme(
      id: "aurora-night",
      name: "极光星夜",
      summary: "深蓝夜空、流动极光、闪烁星群与偶尔划过的流星",
      skyTop: rgbColor(0x060a1c),
      skyMid: rgbColor(0x18244f),
      skyBottom: rgbColor(0x2b356b),
      accent: rgbColor(0x58e6c8)
    ),
    WallpaperTheme(
      id: "sakura-dawn",
      name: "樱色晨曦",
      summary: "暖色晨霞、缓缓流动的云海、飘落的花瓣与晨光",
      skyTop: rgbColor(0x5f7fc4),
      skyMid: rgbColor(0xf4b8c8),
      skyBottom: rgbColor(0xfff0da),
      accent: rgbColor(0xff9fb8)
    ),
  ]

  static let defaultID = "aurora-night"
  static var ids: Set<String> { Set(all.map { $0.id }) }

  static func isValid(_ id: String) -> Bool { ids.contains(id) }

  static func find(_ id: String?) -> WallpaperTheme {
    if let id = id, let hit = all.first(where: { $0.id == id }) { return hit }
    return all.first(where: { $0.id == defaultID }) ?? all[0]
  }
}

/// 主题绘制色：sRGB RGBA（0..1 分量），供 Core Animation 图层直接使用。
func rgbColor(_ hex: UInt32, _ alpha: CGFloat = 1.0) -> CGColor {
  let r = CGFloat((hex >> 16) & 0xff) / 255.0
  let g = CGFloat((hex >> 8) & 0xff) / 255.0
  let b = CGFloat(hex & 0xff) / 255.0
  return CGColor(srgbRed: r, green: g, blue: b, alpha: alpha)
}
