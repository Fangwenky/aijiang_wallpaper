import Cocoa

/// 自绘壁纸主题（原创、程序绘制）：主题元信息 + 预览/窗口底色 + 设置界面强调色。
/// v0.3 迭代 2：默认主题为温馨生活场景「暖阳书房 sunlit-study」（Metal 单 pass 场景）；
/// 旧主题 aurora-night 退役并通过 legacyAliases 自动迁移到 sunlit-study，旧配置不报错。
struct WallpaperTheme {
  let id: String
  let name: String
  let summary: String
  let skyTop: CGColor
  let skyMid: CGColor
  let skyBottom: CGColor
  let accent: CGColor
  let uiAccentHex: UInt32
  let uiAccentAltHex: UInt32
  let isLight: Bool

  var baseCGColor: CGColor { skyBottom }
  var baseNSColor: NSColor { NSColor(cgColor: skyBottom) ?? .black }

  static let all: [WallpaperTheme] = [
    WallpaperTheme(
      id: "sunlit-study",
      name: "暖阳书房",
      summary: "午后阳光洒满飘窗，猫咪打盹、窗帘轻摆的暖色书房",
      skyTop: rgbColor(0xFFF7EA),
      skyMid: rgbColor(0xF8E6CF),
      skyBottom: rgbColor(0xF3DCC2),
      accent: rgbColor(0xFFC27A),
      uiAccentHex: 0xFFC27A,
      uiAccentAltHex: 0xFF9FB8,
      isLight: true
    ),
    WallpaperTheme(
      id: "sakura-dawn",
      name: "樱色晨曦",
      summary: "暖色晨霞、缓缓流动的云海、飘落的花瓣与晨光",
      skyTop: rgbColor(0x5f7fc4),
      skyMid: rgbColor(0xf4b8c8),
      skyBottom: rgbColor(0xfff0da),
      accent: rgbColor(0xff9fb8),
      uiAccentHex: 0xFF9FB8,
      uiAccentAltHex: 0xFFD6A5,
      isLight: false
    ),
  ]

  static let defaultID = "sunlit-study"
  /// 旧主题 id 迁移表（v0.3 迭代 2：极光星夜退役，自动映射到暖阳书房）。
  static let legacyAliases: [String: String] = ["aurora-night": "sunlit-study"]
  static var ids: Set<String> { Set(all.map { $0.id }) }

  /// 规范化主题 id：去空白小写、解析旧别名；未知值返回 nil。
  static func canonicalID(_ id: String?) -> String? {
    guard let raw = id?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !raw.isEmpty else { return nil }
    if let alias = legacyAliases[raw] { return alias }
    return ids.contains(raw) ? raw : nil
  }

  static func isValid(_ id: String) -> Bool { canonicalID(id) != nil }

  static func find(_ id: String?) -> WallpaperTheme {
    if let cid = canonicalID(id), let hit = all.first(where: { $0.id == cid }) { return hit }
    return all.first(where: { $0.id == defaultID }) ?? all[0]
  }
}

/// 主题绘制色：sRGB RGBA（0..1 分量），供 Core Animation 图层与底色直接使用。
func rgbColor(_ hex: UInt32, _ alpha: CGFloat = 1.0) -> CGColor {
  let r = CGFloat((hex >> 16) & 0xff) / 255.0
  let g = CGFloat((hex >> 8) & 0xff) / 255.0
  let b = CGFloat(hex & 0xff) / 255.0
  return CGColor(srgbRed: r, green: g, blue: b, alpha: alpha)
}
