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
    guard let version = raw["formatVersion"] as? NSNumber, !isJSONBool(version), version.doubleValue == 1 else {
      throw err("character.json: 仅支持 formatVersion 1")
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
    var imagePaths: [String] = []
    for (i, item) in layers.enumerated() {
      let path = "layers[\(i)]"
      guard let l = item as? [String: Any] else { throw err("character.json: \(path) 必须是对象") }
      let lid = try text(l["id"], "\(path).id", 64)
      guard layerIDs.insert(lid).inserted else { throw err("character.json: 图层 id 重复: \(lid)") }
      _ = try number(l["z"], "\(path).z", -1000, 1000)
      let hasSrc = l["src"] != nil
      let hasVariants = l["variants"] != nil
      if hasSrc && hasVariants { throw err("character.json: \(path) 不能同时提供 src 与 variants") }
      if hasSrc {
        let src = try PackPaths.safeRelativePath(l["src"], field: "\(path).src", exts: ["png", "webp"])
        imagePaths.append(src)
      } else if hasVariants {
        guard let variants = l["variants"] as? [String: Any], variants.count >= 1, variants.count <= 8 else {
          throw err("character.json: \(path).variants 必须是非空对象（≤8 个变体）")
        }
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
      let aspect = pw / ph
      guard abs(aspect - canvasAspect) / canvasAspect <= aspectTolerance else {
        throw err("图片宽高比与 canvas 不一致: \(rel) (\(Int(pw))x\(Int(ph)) vs \(Int(cw))x\(Int(ch)))")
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

  static func isAllowedImageType(_ uti: String) -> Bool {
    if uti == UTType.png.identifier || uti == UTType.webP.identifier { return true }
    guard let t = UTType(uti) else { return false }
    return t.conforms(to: .png) || t.conforms(to: .webP)
  }

  /// 角色包清单引用的全部相对资源路径（分层图片 + 可选视频 + 可选台词）。
  static func assetPaths(manifest: [String: Any]) -> [String] {
    var out: [String] = []
    if let layers = manifest["layers"] as? [[String: Any]] {
      for l in layers {
        if let src = l["src"] as? String { out.append(src) }
        if let variants = l["variants"] as? [String: Any] {
          for (_, v) in variants { if let s = v as? String { out.append(s) } }
        }
      }
    }
    if let video = manifest["video"] as? [String: Any], let src = video["src"] as? String { out.append(src) }
    if let d = manifest["dialogue"] as? String { out.append(d) }
    return out
  }

  static func imagePaths(manifest: [String: Any]) -> [String] {
    assetPaths(manifest: manifest).filter { ["png", "webp"].contains(($0 as NSString).pathExtension.lowercased()) }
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
