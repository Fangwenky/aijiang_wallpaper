import Cocoa
import CoreGraphics
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

struct CharacterPackInfo {
  let id: String
  let name: String
  let dirName: String
  let manifest: [String: Any]
  /// "builtin"（随应用分发的 resources/characters/）或 "local"（用户应用数据目录 characters/）
  let source: String

  var dynamicSpec: [String: Any]? { manifest["dynamic"] as? [String: Any] }
  var isDynamic: Bool { dynamicSpec != nil }
  var dynamicPriority: Int { (dynamicSpec?["priority"] as? NSNumber)?.intValue ?? 50 }
}

struct CharacterPackValidationError: Error, CustomStringConvertible {
  let description: String
  init(_ s: String) { description = s }
}

/// 角色包路径与文件系统安全约束（与 packages/renderer/src/character/pack.ts 保持同一套规则）。
enum PackPaths {
  static let reservedBuiltinIDs: Set<String> = ["aijiang-original-default"]

  static func isValidID(_ s: String) -> Bool {
    let chars = Array(s)
    guard chars.count >= 2, chars.count <= 64 else { return false }
    guard let f = chars.first, (f >= "a" && f <= "z") || (f >= "0" && f <= "9") else { return false }
    for c in chars {
      guard (c >= "a" && c <= "z") || (c >= "0" && c <= "9") || c == "-" else { return false }
    }
    return true
  }

  static func isValidVariantKey(_ s: String) -> Bool {
    let chars = Array(s)
    guard chars.count >= 1, chars.count <= 24 else { return false }
    for c in chars {
      guard (c >= "a" && c <= "z") || (c >= "0" && c <= "9") || c == "_" || c == "-" else { return false }
    }
    return true
  }

  static func lstatMode(_ path: String) -> mode_t? {
    var st = stat()
    if lstat(path, &st) != 0 { return nil }
    return st.st_mode
  }

  static func lstatStat(_ path: String) -> stat? {
    var st = stat()
    if lstat(path, &st) != 0 { return nil }
    return st
  }

  static func isSymlink(_ url: URL) -> Bool {
    guard let m = lstatMode(url.path) else { return false }
    return (m & S_IFMT) == S_IFLNK
  }

  static func isDirectory(_ url: URL) -> Bool {
    guard let m = lstatMode(url.path) else { return false }
    return (m & S_IFMT) == S_IFDIR
  }

  static func isRegular(_ url: URL) -> Bool {
    guard let m = lstatMode(url.path) else { return false }
    return (m & S_IFMT) == S_IFREG
  }

  /// 校验角色包内相对资源路径：拒绝绝对路径、URL scheme、数据 URL、反斜杠、控制字符、空段与 `..`。
  static func safeRelativePath(_ raw: Any?, field: String, exts: Set<String>, maxLen: Int = 160) throws -> String {
    guard let s = raw as? String, !s.isEmpty, s.count <= maxLen else {
      throw CharacterPackValidationError("\(field) 必须是非空字符串（≤\(maxLen)）")
    }
    if s.hasPrefix("/") || s.contains("://") || s.hasPrefix("data:") || s.contains("\\") {
      throw CharacterPackValidationError("\(field) 必须是角色包内的相对路径")
    }
    if s.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }) {
      throw CharacterPackValidationError("\(field) 包含非法控制字符")
    }
    let segs = s.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
    if segs.isEmpty { throw CharacterPackValidationError("\(field) 必须是角色包内的相对路径") }
    for seg in segs {
      if seg.isEmpty || seg == "." || seg == ".." || seg.count > 128 {
        throw CharacterPackValidationError("\(field) 必须是角色包内的相对路径")
      }
    }
    let ext = (s as NSString).pathExtension.lowercased()
    guard exts.contains(ext) else {
      throw CharacterPackValidationError("\(field) 仅支持 \(exts.sorted().joined(separator: "/")) 素材")
    }
    return s
  }

  /// 在 packDir 内解析相对文件：逐段 lstat 拒绝符号链接；要求最终为普通文件；可选扩展名白名单。
  static func resolveRegularFile(packDir: URL, relativePath: String, allowedExts: Set<String>? = nil) -> URL? {
    let root = packDir.standardizedFileURL
    guard isDirectory(root), !isSymlink(root) else { return nil }
    let segs = relativePath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
    guard !segs.isEmpty else { return nil }
    var cur = root
    for (i, seg) in segs.enumerated() {
      guard !seg.isEmpty, seg != ".", seg != "..", !seg.contains("\\"),
            seg.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7f }) else { return nil }
      cur = cur.appendingPathComponent(seg)
      guard let mode = lstatMode(cur.path) else { return nil }
      let kind = mode & S_IFMT
      if kind == S_IFLNK { return nil }
      if i == segs.count - 1 {
        guard kind == S_IFREG else { return nil }
      } else {
        guard kind == S_IFDIR else { return nil }
      }
    }
    let ext = cur.pathExtension.lowercased()
    if let allowed = allowedExts, !allowed.contains(ext) { return nil }
    let resolved = cur.standardizedFileURL
    guard resolved.path.hasPrefix(root.path + "/") else { return nil }
    return resolved
  }
}

/// 宿主侧角色包严格校验器：字段范围与渲染层 validateCharacterPack 一致，
/// 额外校验素材文件（真实普通文件、无符号链接、图片类型/尺寸、与 canvas 宽高比一致）。
enum CharacterPackValidator {
  static let manifestMaxBytes = 64 * 1024
  static let imageMaxBytes: Int64 = 64 * 1024 * 1024
  static let videoMaxBytes: Int64 = 256 * 1024 * 1024
  static let dialogueMaxBytes: Int64 = 256 * 1024
  static let imageMaxEdge: Double = 8192
  static let imageMaxPixels: Double = 64_000_000
  static let aspectTolerance = 0.03

  private static func err(_ s: String) -> CharacterPackValidationError { CharacterPackValidationError(s) }

  private static func isJSONBool(_ v: Any?) -> Bool {
    guard let n = v as? NSNumber else { return false }
    return CFGetTypeID(n) == CFBooleanGetTypeID()
  }

  static func number(_ v: Any?, _ field: String, _ lo: Double, _ hi: Double) throws -> Double {
    guard let n = v as? NSNumber, !isJSONBool(n) else { throw err("\(field) 必须是 \(lo)..\(hi) 的数字") }
    let d = n.doubleValue
    guard d.isFinite, d >= lo, d <= hi else { throw err("\(field) 必须是 \(lo)..\(hi) 的数字") }
    return d
  }

  static func boolValue(_ v: Any?, _ field: String) throws -> Bool {
    guard isJSONBool(v), let n = v as? NSNumber else { throw err("\(field) 必须是布尔值") }
    return n.boolValue
  }

  static func text(_ v: Any?, _ field: String, _ maxLen: Int) throws -> String {
    guard let s = v as? String, !s.isEmpty, s.count <= maxLen else {
      throw err("\(field) 必须是非空字符串（≤\(maxLen)）")
    }
    return s
  }

  static func validate(manifestData: Data, dirName: String, packDir: URL, requireIDMatchesDir: Bool) throws -> [String: Any] {
    guard manifestData.count <= manifestMaxBytes else { throw err("character.json 过大（>\(manifestMaxBytes) 字节）") }
    guard let obj = try? JSONSerialization.jsonObject(with: manifestData) else { throw err("character.json 不是合法 JSON") }
    guard let raw = obj as? [String: Any] else { throw err("character.json 必须是对象") }
    return try validate(manifest: raw, dirName: dirName, packDir: packDir, requireIDMatchesDir: requireIDMatchesDir)
  }

  static func validate(manifest raw: [String: Any], dirName: String, packDir: URL, requireIDMatchesDir: Bool) throws -> [String: Any] {
    guard PackPaths.isDirectory(packDir), !PackPaths.isSymlink(packDir) else {
      throw err("角色包目录必须是普通目录（拒绝符号链接）")
    }
    if raw["format"] as? String != "aijiang-character" { throw err("character.json: format 必须为 aijiang-character") }
    guard let version = raw["formatVersion"] as? NSNumber, !isJSONBool(version),
          version.doubleValue == 1 || version.doubleValue == 2 else {
      throw err("character.json: 仅支持 formatVersion 1 或 2")
    }
    let formatVersion = Int(version.doubleValue)
    if formatVersion == 1 && raw["dynamic"] != nil && !(raw["dynamic"] is NSNull) {
      throw err("character.json: dynamic 需要 formatVersion 2")
    }
    if formatVersion == 2 && (raw["dynamic"] == nil || raw["dynamic"] is NSNull) {
      throw err("character.json: formatVersion 2 必须提供 dynamic")
    }
    let id = try text(raw["id"], "id", 64)
    guard PackPaths.isValidID(id) else { throw err("character.json: id 只能包含小写字母、数字和连字符") }
    if requireIDMatchesDir && id != dirName {
      throw err("character.json: id 必须与目录名一致（\(dirName)）")
    }
    _ = try text(raw["name"], "name", 120)
    _ = try text(raw["version"], "version", 32)
    _ = try text(raw["license"], "license", 120)
    if raw["author"] != nil { _ = try text(raw["author"], "author", 120) }
    if raw["description"] != nil { _ = try text(raw["description"], "description", 400) }

    guard let canvas = raw["canvas"] as? [String: Any] else { throw err("character.json: canvas 必须是对象") }
    let cw = try number(canvas["width"], "canvas.width", 64, 4096)
    let ch = try number(canvas["height"], "canvas.height", 64, 4096)
    guard let anchor = raw["anchor"] as? [String: Any] else { throw err("character.json: anchor 必须是对象") }
    _ = try number(anchor["x"], "anchor.x", 0, 1)
    _ = try number(anchor["y"], "anchor.y", 0, 1)

    guard let layers = raw["layers"] as? [Any], layers.count >= 1, layers.count <= 64 else {
      throw err("character.json: layers 必须是 1..64 个图层的数组")
    }
    var layerIDs = Set<String>()
    var layerInfo: [String: (hasVariants: Bool, variants: Set<String>)] = [:]
    var imagePaths: [String] = []
    for (i, item) in layers.enumerated() {
      let path = "layers[\(i)]"
      guard let l = item as? [String: Any] else { throw err("character.json: \(path) 必须是对象") }
      let lid = try text(l["id"], "\(path).id", 64)
      guard layerIDs.insert(lid).inserted else { throw err("character.json: 图层 id 重复: \(lid)") }
      _ = try number(l["z"], "\(path).z", -1000, 1000)
      let hasSrc = l["src"] != nil
      let hasVariants = l["variants"] != nil
      var variantKeys = Set<String>()
      if hasSrc && hasVariants { throw err("character.json: \(path) 不能同时提供 src 与 variants") }
      if hasSrc {
        let src = try PackPaths.safeRelativePath(l["src"], field: "\(path).src", exts: ["png", "webp"])
        imagePaths.append(src)
      } else if hasVariants {
        guard let variants = l["variants"] as? [String: Any], variants.count >= 1, variants.count <= 8 else {
          throw err("character.json: \(path).variants 必须是非空对象（≤8 个变体）")
        }
        variantKeys = Set(variants.keys)
        for (k, v) in variants {
          guard PackPaths.isValidVariantKey(k) else { throw err("character.json: \(path).variants 的键名不合法") }
          let p = try PackPaths.safeRelativePath(v, field: "\(path).variants.\(k)", exts: ["png", "webp"])
          imagePaths.append(p)
        }
        if let dvRaw = l["defaultVariant"] {
          let dv = try text(dvRaw, "\(path).defaultVariant", 24)
          guard variants[dv] != nil else { throw err("character.json: \(path).defaultVariant 必须存在于 variants") }
        }
      } else {
        throw err("character.json: \(path) 需要 src 或 variants")
      }
      layerInfo[lid] = (hasVariants: hasVariants, variants: variantKeys)
      if let op = l["opacity"], !(op is NSNull) { _ = try number(op, "\(path).opacity", 0, 1) }
      if let pRaw = l["pivot"], !(pRaw is NSNull) {
        guard let p = pRaw as? [String: Any] else { throw err("character.json: \(path).pivot 必须是对象") }
        _ = try number(p["x"], "\(path).pivot.x", 0, 1)
        _ = try number(p["y"], "\(path).pivot.y", 0, 1)
      }
      if let spRaw = l["spring"], !(spRaw is NSNull) {
        guard let sp = spRaw as? [String: Any] else { throw err("character.json: \(path).spring 必须是对象") }
        _ = try number(sp["stiffness"], "\(path).spring.stiffness", 0.1, 80)
        _ = try number(sp["damping"], "\(path).spring.damping", 0, 40)
        _ = try number(sp["gainDeg"], "\(path).spring.gainDeg", 0, 15)
        if let kick = sp["kick"], !(kick is NSNull) { _ = try number(kick, "\(path).spring.kick", 0, 180) }
        if let drive = sp["drive"], !(drive is NSNull) {
          guard let ds = drive as? String, ds == "sway" || ds == "breath" else {
            throw err("character.json: \(path).spring.drive 只能是 sway 或 breath")
          }
        }
      }
      if let motionRaw = l["motion"] {
        guard let m = motionRaw as? [String: Any] else { throw err("character.json: \(path).motion 必须是对象") }
        if m["breathe"] != nil { _ = try number(m["breathe"], "\(path).motion.breathe", 0, 2) }
        if m["sway"] != nil { _ = try number(m["sway"], "\(path).motion.sway", 0, 2) }
        if m["blink"] != nil { _ = try boolValue(m["blink"], "\(path).motion.blink") }
      }
      if let offRaw = l["offset"] {
        guard let o = offRaw as? [String: Any] else { throw err("character.json: \(path).offset 必须是对象") }
        _ = try number(o["x"] ?? 0, "\(path).offset.x", -2000, 2000)
        _ = try number(o["y"] ?? 0, "\(path).offset.y", -2000, 2000)
      }
    }

    guard let motions = raw["motions"] as? [String: Any] else { throw err("character.json: motions 必须是对象") }
    func section(_ key: String) throws -> [String: Any] {
      guard let v = motions[key] else { return [:] }
      guard let d = v as? [String: Any] else { throw err("character.json: motions.\(key) 必须是对象") }
      return d
    }
    let br = try section("breathing")
    _ = try number(br["cycleMs"], "motions.breathing.cycleMs", 400, 20000)
    _ = try number(br["translateYPx"], "motions.breathing.translateYPx", 0, 40)
    _ = try number(br["scaleY"], "motions.breathing.scaleY", 0, 0.1)
    let sw = try section("sway")
    _ = try number(sw["cycleMs"], "motions.sway.cycleMs", 400, 20000)
    _ = try number(sw["translateXPx"], "motions.sway.translateXPx", 0, 40)
    _ = try number(sw["rotateDeg"], "motions.sway.rotateDeg", 0, 6)
    let bl = try section("blink")
    _ = try number(bl["minIntervalMs"], "motions.blink.minIntervalMs", 500, 30000)
    _ = try number(bl["maxIntervalMs"], "motions.blink.maxIntervalMs", 500, 30000)
    _ = try number(bl["durationMs"], "motions.blink.durationMs", 40, 800)
    _ = try number(bl["doubleChance"], "motions.blink.doubleChance", 0, 1)
    let ck = try section("click")
    _ = try number(ck["durationMs"], "motions.click.durationMs", 120, 3000)
    _ = try number(ck["hopPx"], "motions.click.hopPx", 0, 80)
    _ = try number(ck["squash"], "motions.click.squash", 0, 0.3)
    _ = try number(ck["cooldownMs"], "motions.click.cooldownMs", 50, 5000)
    if ck["heartMs"] != nil { _ = try number(ck["heartMs"], "motions.click.heartMs", 200, 3000) }

    var videoPath: String?
    if let vRaw = raw["video"], !(vRaw is NSNull) {
      guard let v = vRaw as? [String: Any] else { throw err("character.json: video 必须是对象") }
      videoPath = try PackPaths.safeRelativePath(v["src"], field: "video.src", exts: ["mp4", "mov"])
      let mode = (v["mode"] as? String) ?? "background"
      guard mode == "background" || mode == "replace" else { throw err("character.json: video.mode 只能是 background 或 replace") }
      if let loop = v["loop"] { _ = try boolValue(loop, "video.loop") }
      if let fps = v["fps"] { _ = try number(fps, "video.fps", 1, 60) }
      if let a = v["anchor"] {
        guard let ad = a as? [String: Any] else { throw err("character.json: video.anchor 必须是对象") }
        _ = try number(ad["x"] ?? 0.5, "video.anchor.x", 0, 1)
        _ = try number(ad["y"] ?? 0.5, "video.anchor.y", 0, 1)
      }
      if let scale = v["scale"] { _ = try number(scale, "video.scale", 0.1, 4) }
      if let opacity = v["opacity"] { _ = try number(opacity, "video.opacity", 0, 1) }
    }
    var dialoguePath: String?
    if let dRaw = raw["dialogue"], !(dRaw is NSNull) {
      dialoguePath = try PackPaths.safeRelativePath(dRaw, field: "dialogue", exts: ["json"])
    }

    // 素材文件：存在、普通文件、无符号链接、类型/尺寸/宽高比正确
    let canvasAspect = cw / ch
    for rel in Set(imagePaths).sorted() {
      let (pw, ph) = try imageDimensions(packDir: packDir, rel: rel)
      let aspect = pw / ph
      guard abs(aspect - canvasAspect) / canvasAspect <= aspectTolerance else {
        throw err("图片宽高比与 canvas 不一致: \(rel) (\(Int(pw))x\(Int(ph)) vs \(Int(cw))x\(Int(ch)))")
      }
    }
    // formatVersion 2 的 dynamic 扩展：表情/片段/状态引用 + 动态素材文件校验
    if let dynRaw = raw["dynamic"], !(dynRaw is NSNull) {
      let refs = try validateDynamic(dynRaw, layerInfo: layerInfo)
      var seen = Set<String>()
      for ref in refs where seen.insert(ref.rel).inserted {
        let (pw, ph) = try imageDimensions(packDir: packDir, rel: ref.rel)
        if let sheet = ref.sheet {
          guard Int(pw) == sheet.frameW * sheet.columns, Int(ph) == sheet.frameH * sheet.rows else {
            throw err("精灵表尺寸与 columns/rows/frameWidth/frameHeight 不一致: \(ref.rel) (\(Int(pw))x\(Int(ph)))")
          }
        }
      }
    }
    if let rel = videoPath {
      guard let url = PackPaths.resolveRegularFile(packDir: packDir, relativePath: rel, allowedExts: ["mp4", "mov"]) else {
        throw err("视频路径非法、缺失或为符号链接: \(rel)")
      }
      guard let st = PackPaths.lstatStat(url.path), st.st_size > 0, Int64(st.st_size) <= videoMaxBytes else {
        throw err("视频大小超限或为空: \(rel)")
      }
    }
    if let rel = dialoguePath {
      guard let url = PackPaths.resolveRegularFile(packDir: packDir, relativePath: rel, allowedExts: ["json"]) else {
        throw err("台词包路径非法、缺失或为符号链接: \(rel)")
      }
      guard let data = try? Data(contentsOf: url), data.count <= Int(dialogueMaxBytes),
            let obj = try? JSONSerialization.jsonObject(with: data), obj is [String: Any] else {
        throw err("台词包不是合法 JSON 对象或过大: \(rel)")
      }
    }
    return raw
  }

  struct DynamicAssetRef {
    let rel: String
    let sheet: (frameW: Int, frameH: Int, columns: Int, rows: Int)?
  }

  static let visualStateNames: Set<String> = [
    "idle", "thinking", "working", "waiting", "done", "error", "click",
    "reading", "tea", "nap", "sleep", "daze", "focus", "break",
  ]

  static func isValidNameKey(_ s: String) -> Bool {
    let chars = Array(s)
    guard chars.count >= 1, chars.count <= 32, let f = chars.first else { return false }
    guard (f >= "a" && f <= "z") || (f >= "0" && f <= "9") else { return false }
    for c in chars {
      guard (c >= "a" && c <= "z") || (c >= "0" && c <= "9") || c == "_" || c == "-" else { return false }
    }
    return true
  }

  private static func checkBox(_ raw: Any?, path: String) throws {
    guard let r = raw else { return }
    guard let b = r as? [String: Any] else { throw err("character.json: \(path) 必须是对象") }
    let x = try number(b["x"] ?? 0, "\(path).x", 0, 1)
    let y = try number(b["y"] ?? 0, "\(path).y", 0, 1)
    let w = try number(b["w"] ?? 1, "\(path).w", 0.01, 1)
    let h = try number(b["h"] ?? 1, "\(path).h", 0.01, 1)
    guard x + w <= 1.001, y + h <= 1.001 else { throw err("character.json: \(path) 超出画布范围") }
  }

  /// 校验 dynamic 扩展结构（与渲染层 checkDynamic 同一套规则），返回引用的动态素材列表。
  static func validateDynamic(
    _ raw: Any,
    layerInfo: [String: (hasVariants: Bool, variants: Set<String>)]
  ) throws -> [DynamicAssetRef] {
    guard let d = raw as? [String: Any] else { throw err("character.json: dynamic 必须是对象") }
    guard let v = d["version"] as? NSNumber, !isJSONBool(v), v.doubleValue == 1 else {
      throw err("character.json: dynamic.version 仅支持 1")
    }
    var refs: [DynamicAssetRef] = []
    if let thumbRaw = d["thumb"], !(thumbRaw is NSNull) {
      let rel = try PackPaths.safeRelativePath(thumbRaw, field: "dynamic.thumb", exts: ["png", "webp"])
      refs.append(DynamicAssetRef(rel: rel, sheet: nil))
    }
    if let pRaw = d["priority"], !(pRaw is NSNull) { _ = try number(pRaw, "dynamic.priority", 0, 1000) }

    var exprNames = Set<String>()
    if let exprRaw = d["expressions"], !(exprRaw is NSNull) {
      guard let exprs = exprRaw as? [String: Any], exprs.count >= 1, exprs.count <= 32 else {
        throw err("character.json: dynamic.expressions 必须是 1..32 个表情的对象")
      }
      for (name, specRaw) in exprs {
        guard isValidNameKey(name) else { throw err("character.json: dynamic.expressions 的键名不合法: \(name)") }
        let path = "dynamic.expressions.\(name)"
        guard let spec = specRaw as? [String: Any] else { throw err("character.json: \(path) 必须是对象") }
        guard let layers = spec["layers"] as? [String: Any] else { throw err("character.json: \(path).layers 必须是对象") }
        for (lid, ovRaw) in layers {
          let op = "\(path).layers.\(lid)"
          guard let info = layerInfo[lid] else { throw err("character.json: \(op) 引用了不存在的图层") }
          guard let ov = ovRaw as? [String: Any] else { throw err("character.json: \(op) 必须是对象") }
          if let x = ov["opacity"], !(x is NSNull) { _ = try number(x, "\(op).opacity", 0, 1) }
          if let x = ov["dx"], !(x is NSNull) { _ = try number(x, "\(op).dx", -400, 400) }
          if let x = ov["dy"], !(x is NSNull) { _ = try number(x, "\(op).dy", -400, 400) }
          if let x = ov["rot"], !(x is NSNull) { _ = try number(x, "\(op).rot", -30, 30) }
          if let x = ov["scaleX"], !(x is NSNull) { _ = try number(x, "\(op).scaleX", 0.2, 3) }
          if let x = ov["scaleY"], !(x is NSNull) { _ = try number(x, "\(op).scaleY", 0.2, 3) }
          if let x = ov["variant"], !(x is NSNull) {
            let vname = try text(x, "\(op).variant", 24)
            guard info.hasVariants else { throw err("character.json: \(op).variant 只能用于提供 variants 的图层") }
            guard info.variants.contains(vname) else { throw err("character.json: \(op).variant 必须是图层已有变体") }
          }
        }
        exprNames.insert(name)
      }
    }

    var clipNames = Set<String>()
    if let clipsRaw = d["clips"], !(clipsRaw is NSNull) {
      guard let clips = clipsRaw as? [String: Any], clips.count >= 1, clips.count <= 24 else {
        throw err("character.json: dynamic.clips 必须是 1..24 个片段的非空对象")
      }
      for (name, specRaw) in clips {
        guard isValidNameKey(name) else { throw err("character.json: dynamic.clips 的键名不合法: \(name)") }
        let path = "dynamic.clips.\(name)"
        guard let clip = specRaw as? [String: Any] else { throw err("character.json: \(path) 必须是对象") }
        guard let type = clip["type"] as? String, type == "image" || type == "sheet" else {
          throw err("character.json: \(path).type 只能是 image 或 sheet")
        }
        try checkBox(clip["box"], path: "\(path).box")
        if let oRaw = clip["opacity"], !(oRaw is NSNull) { _ = try number(oRaw, "\(path).opacity", 0, 1) }
        if type == "image" {
          guard clip["sheet"] == nil else { throw err("character.json: \(path) 为 image 类型时不能提供 sheet") }
          let rel = try PackPaths.safeRelativePath(clip["src"], field: "\(path).src", exts: ["png", "webp"])
          refs.append(DynamicAssetRef(rel: rel, sheet: nil))
        } else {
          guard clip["src"] == nil else { throw err("character.json: \(path) 为 sheet 类型时不能提供 src") }
          let rel = try PackPaths.safeRelativePath(clip["sheet"], field: "\(path).sheet", exts: ["png", "webp"])
          let fw = try number(clip["frameWidth"], "\(path).frameWidth", 8, 2048)
          let fh = try number(clip["frameHeight"], "\(path).frameHeight", 8, 2048)
          let cols = try number(clip["columns"], "\(path).columns", 1, 32)
          let rows = try number(clip["rows"], "\(path).rows", 1, 32)
          if let rowRaw = clip["row"], !(rowRaw is NSNull) { _ = try number(rowRaw, "\(path).row", 0, rows - 1) }
          if let frRaw = clip["frames"], !(frRaw is NSNull) { _ = try number(frRaw, "\(path).frames", 1, cols) }
          if let fpsRaw = clip["fps"], !(fpsRaw is NSNull) { _ = try number(fpsRaw, "\(path).fps", 1, 30) }
          if let loopRaw = clip["loop"], !(loopRaw is NSNull) { _ = try boolValue(loopRaw, "\(path).loop") }
          refs.append(DynamicAssetRef(rel: rel, sheet: (Int(fw), Int(fh), Int(cols), Int(rows))))
        }
        clipNames.insert(name)
      }
    }

    for key in ["blinkExpression", "defaultExpression"] {
      if let vRaw = d[key], !(vRaw is NSNull) {
        let name = try text(vRaw, "dynamic.\(key)", 32)
        guard exprNames.contains(name) else {
          throw err("character.json: dynamic.\(key) 必须存在于 dynamic.expressions")
        }
      }
    }

    if let statesRaw = d["states"], !(statesRaw is NSNull) {
      guard let states = statesRaw as? [String: Any] else { throw err("character.json: dynamic.states 必须是对象") }
      for (stateName, specRaw) in states {
        guard visualStateNames.contains(stateName) else {
          throw err("character.json: dynamic.states 的状态名不合法: \(stateName)")
        }
        guard let spec = specRaw as? [String: Any] else {
          throw err("character.json: dynamic.states.\(stateName) 必须是对象")
        }
        var hasAny = false
        if let eRaw = spec["expression"], !(eRaw is NSNull) {
          let name = try text(eRaw, "dynamic.states.\(stateName).expression", 32)
          guard exprNames.contains(name) else {
            throw err("character.json: dynamic.states.\(stateName).expression 未定义")
          }
          hasAny = true
        }
        if let cRaw = spec["clip"], !(cRaw is NSNull) {
          let name = try text(cRaw, "dynamic.states.\(stateName).clip", 32)
          guard clipNames.contains(name) else {
            throw err("character.json: dynamic.states.\(stateName).clip 未定义")
          }
          hasAny = true
        }
        guard hasAny else { throw err("character.json: dynamic.states.\(stateName) 需要 expression 或 clip") }
      }
    }
    return refs
  }

  private static func imageDimensions(packDir: URL, rel: String) throws -> (Double, Double) {
    guard let url = PackPaths.resolveRegularFile(packDir: packDir, relativePath: rel, allowedExts: ["png", "webp"]) else {
      throw err("素材路径非法、缺失或为符号链接: \(rel)")
    }
    guard let st = PackPaths.lstatStat(url.path) else { throw err("无法读取素材: \(rel)") }
    guard st.st_size > 0, Int64(st.st_size) <= imageMaxBytes else { throw err("图片大小超限或为空: \(rel)") }
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw err("无法解析图片: \(rel)") }
    guard let uti = CGImageSourceGetType(source) as String?, isAllowedImageType(uti) else {
      throw err("图片类型不支持（仅 png/webp 像素数据）: \(rel)")
    }
    guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let pw = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
          let ph = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
          pw > 0, ph > 0 else { throw err("无法读取图片尺寸: \(rel)") }
    guard pw <= imageMaxEdge, ph <= imageMaxEdge, pw * ph <= imageMaxPixels else {
      throw err("图片尺寸超限: \(rel) \(Int(pw))x\(Int(ph))")
    }
    return (pw, ph)
  }

  static func isAllowedImageType(_ uti: String) -> Bool {
    if uti == UTType.png.identifier || uti == UTType.webP.identifier { return true }
    guard let t = UTType(uti) else { return false }
    return t.conforms(to: .png) || t.conforms(to: .webP)
  }

  /// 角色包清单引用的全部相对资源路径（分层图片 + 可选视频 + 可选台词 + dynamic 缩略图/片段）。
  static func assetPaths(manifest: [String: Any]) -> [String] {
    var out = layerImagePaths(manifest: manifest)
    if let video = manifest["video"] as? [String: Any], let src = video["src"] as? String { out.append(src) }
    if let d = manifest["dialogue"] as? String { out.append(d) }
    out.append(contentsOf: dynamicAssetPaths(manifest: manifest))
    return out
  }

  /// 仅静态图层图片（带 variants 的全部变体）。
  static func layerImagePaths(manifest: [String: Any]) -> [String] {
    var out: [String] = []
    if let layers = manifest["layers"] as? [[String: Any]] {
      for l in layers {
        if let src = l["src"] as? String { out.append(src) }
        if let variants = l["variants"] as? [String: Any] {
          for (_, v) in variants { if let s = v as? String { out.append(s) } }
        }
      }
    }
    return out
  }

  /// dynamic 扩展引用的缩略图与片段素材（不参与大图预缩放缓存，避免精灵表帧尺寸被破坏）。
  static func dynamicAssetPaths(manifest: [String: Any]) -> [String] {
    guard let d = manifest["dynamic"] as? [String: Any] else { return [] }
    var out: [String] = []
    if let t = d["thumb"] as? String { out.append(t) }
    if let clips = d["clips"] as? [String: Any] {
      for (_, v) in clips {
        guard let c = v as? [String: Any], let type = c["type"] as? String else { continue }
        if type == "image", let s = c["src"] as? String { out.append(s) }
        if type == "sheet", let s = c["sheet"] as? String { out.append(s) }
      }
    }
    return out
  }

  /// 预缩放缓存处理的图片集合：仅静态图层（动态片段/精灵表按原尺寸使用）。
  static func imagePaths(manifest: [String: Any]) -> [String] {
    layerImagePaths(manifest: manifest).filter { ["png", "webp"].contains(($0 as NSString).pathExtension.lowercased()) }
  }
}

/// 用户本地角色包目录扫描：~/Library/Application Support/Aijiang/characters/<pack-id>/
/// 目录 0700、文件 0600；坏包记录日志并跳过，不影响启动。
enum LocalCharacterPackScanner {
  @discardableResult
  static func ensureDirectory(_ root: URL, log: (String, [String: Any]) -> Void) -> Bool {
    let fm = FileManager.default
    if !fm.fileExists(atPath: root.path) && PackPaths.lstatMode(root.path) == nil {
      do {
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        log("characters-dir", ["path": root.path, "created": true])
      } catch {
        log("characters-dir-rejected", ["path": root.path, "reason": "create-failed", "error": "\(error)"])
        return false
      }
    }
    if PackPaths.isSymlink(root) {
      log("characters-dir-rejected", ["path": root.path, "reason": "symlink"])
      return false
    }
    guard PackPaths.isDirectory(root) else {
      log("characters-dir-rejected", ["path": root.path, "reason": "not-directory"])
      return false
    }
    try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
    log("characters-dir", ["path": root.path, "created": false])
    return true
  }

  static func scan(root: URL, log: (String, [String: Any]) -> Void) -> [CharacterPackInfo] {
    let fm = FileManager.default
    guard ensureDirectory(root, log: log) else { return [] }
    guard let names = try? fm.contentsOfDirectory(atPath: root.path) else { return [] }
    var packs: [CharacterPackInfo] = []
    var rejected = 0
    for name in names.sorted() {
      if name.hasPrefix(".") { continue }
      let dir = root.appendingPathComponent(name, isDirectory: true)
      guard PackPaths.isValidID(name) else {
        if PackPaths.isDirectory(dir) || PackPaths.isSymlink(dir) {
          rejected += 1
          log("character-pack-skipped", ["dir": name, "reason": "invalid-dir-name"])
        }
        continue
      }
      do {
        guard PackPaths.isDirectory(dir), !PackPaths.isSymlink(dir) else {
          throw CharacterPackValidationError("pack 目录必须是普通目录（拒绝符号链接）")
        }
        let manifestURL = dir.appendingPathComponent("character.json")
        guard PackPaths.isRegular(manifestURL) else {
          throw CharacterPackValidationError("character.json 缺失、不是普通文件或为符号链接")
        }
        guard let data = try? Data(contentsOf: manifestURL), data.count <= CharacterPackValidator.manifestMaxBytes else {
          throw CharacterPackValidationError("character.json 无法读取或过大")
        }
        let manifest = try CharacterPackValidator.validate(manifestData: data, dirName: name, packDir: dir, requireIDMatchesDir: true)
        let id = manifest["id"] as? String ?? name
        let displayName = manifest["name"] as? String ?? id
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: manifestURL.path)
        for rel in CharacterPackValidator.assetPaths(manifest: manifest) {
          if let u = PackPaths.resolveRegularFile(packDir: dir, relativePath: rel) {
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: u.path)
          }
        }
        packs.append(CharacterPackInfo(id: id, name: displayName, dirName: name, manifest: manifest, source: "local"))
      } catch {
        rejected += 1
        log("character-pack-rejected", ["dir": name, "source": "local", "reason": "\(error)"])
      }
    }
    packs.sort { $0.id < $1.id }
    log("characters-scan", ["dir": root.path, "accepted": packs.count, "rejected": rejected, "packs": packs.map { $0.id }])
    return packs
  }
}

/// 内置包 + 本地包合并：同名时用户本地优先（覆盖内置），但保留内置默认角色 id 不被覆盖；
/// 列表顺序：内置在前（按 id），本地追加在后（按 id）。
enum CharacterPackCatalog {
  static let builtinDefaultID = "aijiang-original-default"

  /// 设置/引导页展示顺序：本地动态包（priority 高者优先）→ 本地其它包 → 内置包。
  static func sortedForDisplay(_ packs: [CharacterPackInfo]) -> [CharacterPackInfo] {
    let localDynamic = packs.filter { $0.source == "local" && $0.isDynamic }.sorted {
      if $0.dynamicPriority != $1.dynamicPriority { return $0.dynamicPriority > $1.dynamicPriority }
      return $0.id < $1.id
    }
    let localOther = packs.filter { $0.source == "local" && !$0.isDynamic }.sorted { $0.id < $1.id }
    let builtin = packs.filter { $0.source != "local" }.sorted { $0.id < $1.id }
    return localDynamic + localOther + builtin
  }

  /// 本地包里的默认角色：优先动态包（dynamic.priority 高者），其次按 id 排序的其它本地包。
  static func defaultLocalPack(in packs: [CharacterPackInfo]) -> CharacterPackInfo? {
    let locals = packs.filter { $0.source == "local" }
    guard !locals.isEmpty else { return nil }
    return locals.sorted {
      if $0.isDynamic != $1.isDynamic { return $0.isDynamic }
      if $0.isDynamic && $1.isDynamic && $0.dynamicPriority != $1.dynamicPriority {
        return $0.dynamicPriority > $1.dynamicPriority
      }
      return $0.id < $1.id
    }.first
  }

  /// 默认角色规则：本地动态包 → 本地其它包 → 内置原创占位（仅在没有任何本地包时回退）。
  static func defaultPack(in packs: [CharacterPackInfo]) -> CharacterPackInfo? {
    defaultLocalPack(in: packs) ?? packs.first { $0.id == builtinDefaultID } ?? packs.first
  }

  static func merge(builtin: [CharacterPackInfo], local: [CharacterPackInfo], log: (String, [String: Any]) -> Void) -> [CharacterPackInfo] {
    var out = builtin.sorted { $0.id < $1.id }
    var localAppended: [CharacterPackInfo] = []
    var seenLocal = Set<String>()
    for p in local.sorted(by: { $0.id < $1.id }) {
      if PackPaths.reservedBuiltinIDs.contains(p.id) {
        log("character-pack-rejected", ["dir": p.dirName, "source": "local", "packId": p.id, "reason": "reserved-builtin-id"])
        continue
      }
      if !seenLocal.insert(p.id).inserted { continue }
      if let idx = out.firstIndex(where: { $0.id == p.id }) {
        log("character-pack-override", ["packId": p.id, "winner": "local"])
        out[idx] = p
      } else {
        localAppended.append(p)
      }
    }
    let merged = out + localAppended
    log("characters-merged", [
      "total": merged.count,
      "builtin": merged.filter { $0.source == "builtin" }.count,
      "local": merged.filter { $0.source == "local" }.count,
    ])
    return merged
  }
}

/// 大图预缩放缓存：本地角色包启动/切换时把长边超过 maxEdge 的层图等比缩到 ≤maxEdge PNG，
/// 写到 ~/Library/Application Support/Aijiang/cache/characters/<pack-id>/（目录 0700、文件 0600），
/// 不修改用户原始角色包；缓存按清单 + 源文件大小/mtime + maxEdge 指纹复用。
final class CharacterPackCache {
  let root: URL
  let maxEdge: Int
  private let fm = FileManager.default
  static let logicVersion = "v1"

  init(root: URL, maxEdge: Int = 1600) {
    self.root = root.standardizedFileURL
    self.maxEdge = max(256, min(4096, maxEdge))
  }

  static func pixelSize(_ url: URL) -> (Double, Double)? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
          let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
          let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
          w > 0, h > 0 else { return nil }
    return (w, h)
  }

  static func writeThumbnail(src: URL, dst: URL, maxEdge: Int) -> Bool {
    guard let source = CGImageSourceCreateWithURL(src as CFURL, nil) else { return false }
    let opts: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: maxEdge,
      kCGImageSourceShouldCacheImmediately: true,
    ]
    guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) else { return false }
    guard let dest = CGImageDestinationCreateWithURL(dst as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
    CGImageDestinationAddImage(dest, thumb, nil)
    return CGImageDestinationFinalize(dest)
  }

  private func fingerprint(manifest: [String: Any], packDir: URL, images: [String]) -> String {
    let manifestData = (try? JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys])) ?? Data()
    var h = SHA256()
    h.update(data: Data("\(Self.logicVersion)|edge=\(maxEdge)|".utf8))
    h.update(data: manifestData)
    for rel in images {
      let url = packDir.appendingPathComponent(rel)
      let st = PackPaths.lstatStat(url.path)
      let line = "|\(rel):\(st?.st_size ?? 0):\(st?.st_mtimespec.tv_sec ?? 0).\(st?.st_mtimespec.tv_nsec ?? 0)"
      h.update(data: Data(line.utf8))
    }
    return h.finalize().map { String(format: "%02x", $0) }.joined()
  }

  private func tightenDirs(_ dir: URL, upTo stop: URL) {
    var d = dir
    while d.path.hasPrefix(stop.path) && d.path != stop.path {
      try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: d.path)
      let parent = d.deletingLastPathComponent()
      if parent.path == d.path { break }
      d = parent
    }
  }

  /// 返回本地包的有效缓存目录（存在缩放图时可用；未缩放资源回退原目录并由 StageSchemeHandler 兜底）。
  func prepare(pack: CharacterPackInfo, packDir: URL, log: (String, [String: Any]) -> Void) -> URL? {
    let id = pack.id
    guard PackPaths.isValidID(id) else { return nil }
    let images = CharacterPackValidator.imagePaths(manifest: pack.manifest).sorted()
    var toScale: [(rel: String, url: URL)] = []
    for rel in images {
      guard let url = PackPaths.resolveRegularFile(packDir: packDir, relativePath: rel, allowedExts: ["png", "webp"]) else { continue }
      guard let (w, h) = Self.pixelSize(url) else { continue }
      if max(w, h) > Double(maxEdge) { toScale.append((rel, url)) }
    }
    let cachePackDir = root.appendingPathComponent(id, isDirectory: true)
    if toScale.isEmpty {
      if fm.fileExists(atPath: cachePackDir.path) || PackPaths.isSymlink(cachePackDir) { try? fm.removeItem(at: cachePackDir) }
      log("character-cache", ["packId": id, "scaled": 0, "mode": "original", "maxEdge": maxEdge])
      return nil
    }
    let fp = fingerprint(manifest: pack.manifest, packDir: packDir, images: images)
    let fpURL = cachePackDir.appendingPathComponent(".fingerprint")
    if let existing = try? String(contentsOf: fpURL, encoding: .utf8), existing.trimmingCharacters(in: .whitespacesAndNewlines) == fp {
      let allOK = toScale.allSatisfy { PackPaths.resolveRegularFile(packDir: cachePackDir, relativePath: $0.rel, allowedExts: ["png", "webp"]) != nil }
      if allOK {
        log("character-cache", [
          "packId": id, "scaled": toScale.count, "mode": "hit", "maxEdge": maxEdge,
          "cacheDir": cachePackDir.path, "fingerprint": String(fp.prefix(12)),
        ])
        return cachePackDir
      }
    }
    let t0 = Date()
    do {
      if fm.fileExists(atPath: cachePackDir.path) || PackPaths.isSymlink(cachePackDir) { try fm.removeItem(at: cachePackDir) }
      try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
      try fm.createDirectory(at: cachePackDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cachePackDir.path)
      var totalBytes: Int64 = 0
      for item in toScale {
        let dest = cachePackDir.appendingPathComponent(item.rel)
        let parent = dest.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        tightenDirs(parent, upTo: cachePackDir)
        guard Self.writeThumbnail(src: item.url, dst: dest, maxEdge: maxEdge) else {
          throw CharacterPackValidationError("预缩放失败: \(item.rel)")
        }
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dest.path)
        totalBytes += Int64((PackPaths.lstatStat(dest.path)?.st_size) ?? 0)
      }
      try fp.write(to: fpURL, atomically: true, encoding: .utf8)
      try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fpURL.path)
      let ms = Int(Date().timeIntervalSince(t0) * 1000)
      log("character-cache", [
        "packId": id, "scaled": toScale.count, "mode": "built", "maxEdge": maxEdge,
        "cacheDir": cachePackDir.path, "ms": ms, "bytes": totalBytes, "fingerprint": String(fp.prefix(12)),
      ])
      return cachePackDir
    } catch {
      log("character-cache-error", ["packId": id, "error": "\(error)"])
      return nil
    }
  }
}

enum PackResources {
  /// 优先取缓存中的缩放文件，否则回退原包文件；两者都走同一套符号链接/路径校验。
  static func resolve(rel: String, packDir: URL, cacheDir: URL?) -> URL? {
    if let cacheDir = cacheDir, let u = PackPaths.resolveRegularFile(packDir: cacheDir, relativePath: rel) {
      return u
    }
    return PackPaths.resolveRegularFile(packDir: packDir, relativePath: rel)
  }
}
