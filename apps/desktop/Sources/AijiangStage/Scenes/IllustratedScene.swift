import Foundation
import CoreGraphics
import ImageIO
import Metal

/// 时段权重（午后 / 傍晚 / 夜晚），按本地小时平滑映射；纯函数便于单测与预览。
struct SceneTimeOfDay: Equatable {
  var afternoon: Float
  var dusk: Float
  var night: Float

  /// 分段平滑（smoothstep）权重：
  /// - 05:00–07:00 夜晚→午后（清晨过渡）
  /// - 07:00–16:00 午后
  /// - 16:00–18:00 午后→傍晚
  /// - 18:00–19:30 傍晚
  /// - 19:30–21:00 傍晚→夜晚
  /// - 21:00–05:00 夜晚
  static func weights(hour raw: Double) -> SceneTimeOfDay {
    let h = ((raw.truncatingRemainder(dividingBy: 24)) + 24).truncatingRemainder(dividingBy: 24)
    func ease(_ t: Double) -> Float {
      let x = max(0.0, min(1.0, t))
      return Float(x * x * (3.0 - 2.0 * x))
    }
    if h < 5.0 { return SceneTimeOfDay(afternoon: 0, dusk: 0, night: 1) }
    if h < 7.0 {
      let k = ease((h - 5.0) / 2.0)
      return SceneTimeOfDay(afternoon: k, dusk: 0, night: 1 - k)
    }
    if h < 16.0 { return SceneTimeOfDay(afternoon: 1, dusk: 0, night: 0) }
    if h < 18.0 {
      let k = ease((h - 16.0) / 2.0)
      return SceneTimeOfDay(afternoon: 1 - k, dusk: k, night: 0)
    }
    if h < 19.5 { return SceneTimeOfDay(afternoon: 0, dusk: 1, night: 0) }
    if h < 21.0 {
      let k = ease((h - 19.5) / 1.5)
      return SceneTimeOfDay(afternoon: 0, dusk: 1 - k, night: k)
    }
    return SceneTimeOfDay(afternoon: 0, dusk: 0, night: 1)
  }
}

/// 插画版场景版式（uv 坐标，原点左上）：AI 生成猫贴图在窗台圆软垫上的位置。
/// 与 resources/scenes/sunlit-study 的午后/傍晚/夜晚三张同构图底图对齐。
enum IllustratedSceneLayout {
  /// 猫贴图（720×523，宽高比 1.3767）落在窗台粉色圆软垫上（底部居中贴合软垫）。
  static let catRect = SIMD4<Float>(0.3215, 0.630, 0.150, 0.1743)
  /// 猫呼吸 + 尾巴微摆（period s, phase, swayAmpPx@1000H, mode 6 = breathe）
  static let catMotion = SIMD4<Float>(4.8, 0.6, 3.0, 6)
}

/// 插画主背景资源（AI 精绘插画 + 猫贴图）定位与 Metal 纹理加载。
/// 资源随 app 打包在 Contents/Resources/Scenes/sunlit-study；单测/开发环境回退到仓库 resources/。
enum IllustratedSceneAssets {
  static let sceneFolder = "sunlit-study"
  static let afternoonFile = "afternoon.jpg"
  static let duskFile = "dusk.jpg"
  static let nightFile = "night.jpg"
  static let catFile = "cat.png"

  struct Textures {
    let afternoon: MTLTexture
    let dusk: MTLTexture
    let night: MTLTexture
    let cat: MTLTexture
  }

  /// 依次查找：环境变量 AIJIANG_SCENE_DIR、App bundle Resources/Scenes、可执行文件上溯的仓库 resources/、
  /// 源码相对路径（swift test 默认环境）。
  static func locateDirectory() -> URL? {
    let fm = FileManager.default
    func valid(_ dir: URL?) -> URL? {
      guard let dir = dir else { return nil }
      let path = dir.appendingPathComponent(afternoonFile).path
      return fm.fileExists(atPath: path) ? dir : nil
    }
    if let env = ProcessInfo.processInfo.environment["AIJIANG_SCENE_DIR"], !env.isEmpty {
      if let hit = valid(URL(fileURLWithPath: env).appendingPathComponent(sceneFolder)) { return hit }
    }
    if let res = Bundle.main.resourceURL {
      for sub in ["Scenes", "scenes", "Resources/Scenes"] {
        if let hit = valid(res.appendingPathComponent(sub).appendingPathComponent(sceneFolder)) { return hit }
      }
    }
    // 开发/单测（不在 .app 包内）时从可执行文件上溯找仓库 resources/；打包后的 app 只认 bundle 资源，
    // 避免安装位置邻近源码目录时误用未打包资源（也便于性能对照无资源时的程序化回退）。
    let exePath = Bundle.main.executableURL?.path ?? ""
    if !exePath.contains(".app/Contents/MacOS/") {
      var probe = Bundle.main.executableURL?.deletingLastPathComponent()
      for _ in 0..<9 {
        guard let dir = probe else { break }
        if let hit = valid(dir.appendingPathComponent("resources/scenes").appendingPathComponent(sceneFolder)) { return hit }
        probe = dir.deletingLastPathComponent()
      }
    }
    guard !exePath.contains(".app/Contents/MacOS/") else { return nil }
    // #filePath: <repo>/apps/desktop/Sources/AijiangStage/Scenes/IllustratedScene.swift
    let srcURL = URL(fileURLWithPath: #filePath)
    let repo = srcURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return valid(repo.appendingPathComponent("resources/scenes").appendingPathComponent(sceneFolder))
  }

  /// 读取图片为 RGBA8 纹理：JPEG 无 alpha；PNG（猫贴图）解码为预乘 alpha 以匹配精灵混合。
  static func loadTexture(device: MTLDevice, url: URL) -> MTLTexture? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
    let w = img.width, h = img.height
    guard w > 0, h > 0 else { return nil }
    var bytes = [UInt8](repeating: 0, count: w * h * 4)
    guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                              space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.interpolationQuality = .high
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
    desc.usage = [.shaderRead]
    desc.storageMode = device.hasUnifiedMemory ? .shared : .managed
    guard let tex = device.makeTexture(descriptor: desc) else { return nil }
    bytes.withUnsafeBytes { raw in
      if let base = raw.baseAddress {
        tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: base, bytesPerRow: w * 4)
      }
    }
    tex.label = url.lastPathComponent
    return tex
  }

  static func load(device: MTLDevice) -> Textures? {
    guard let dir = locateDirectory() else { return nil }
    guard let a = loadTexture(device: device, url: dir.appendingPathComponent(afternoonFile)),
          let d = loadTexture(device: device, url: dir.appendingPathComponent(duskFile)),
          let n = loadTexture(device: device, url: dir.appendingPathComponent(nightFile)),
          let cat = loadTexture(device: device, url: dir.appendingPathComponent(catFile)) else { return nil }
    return Textures(afternoon: a, dusk: d, night: n, cat: cat)
  }
}
