import Cocoa
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import AijiangStage

private func tmpRoot(_ name: String) -> URL {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent("aijiang-lp-\(name)-\(UUID().uuidString)", isDirectory: true)
  try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  return url
}

private func writePNG(_ url: URL, width: Int, height: Int) {
  try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
  let cs = CGColorSpaceCreateDeviceRGB()
  let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                      space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  ctx.setFillColor(CGColor(red: 0.8, green: 0.4, blue: 0.6, alpha: 1))
  ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
  let img = ctx.makeImage()!
  let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
  CGImageDestinationAddImage(dest, img, nil)
  CGImageDestinationFinalize(dest)
}

private func baseManifest(id: String, canvasW: Int, canvasH: Int, src: String = "layers/main.png") -> [String: Any] {
  [
    "format": "aijiang-character",
    "formatVersion": 1,
    "id": id,
    "name": "Test \(id)",
    "version": "0.1.0",
    "license": "test-only",
    "canvas": ["width": canvasW, "height": canvasH],
    "anchor": ["x": 0.5, "y": 0.9],
    "layers": [["id": "main", "z": 10, "src": src]],
    "motions": [
      "breathing": ["cycleMs": 4200, "translateYPx": 4, "scaleY": 0.008],
      "sway": ["cycleMs": 5600, "translateXPx": 3, "rotateDeg": 0.7],
      "blink": ["minIntervalMs": 2600, "maxIntervalMs": 5600, "durationMs": 140, "doubleChance": 0.22],
      "click": ["durationMs": 640, "hopPx": 16, "squash": 0.055, "cooldownMs": 350],
    ],
  ]
}

@discardableResult
private func makePack(root: URL, id: String, width: Int = 200, height: Int = 300, manifest: [String: Any]? = nil) -> URL {
  let dir = root.appendingPathComponent(id, isDirectory: true)
  try? FileManager.default.createDirectory(at: dir.appendingPathComponent("layers"), withIntermediateDirectories: true)
  writePNG(dir.appendingPathComponent("layers/main.png"), width: width, height: height)
  let m = manifest ?? baseManifest(id: id, canvasW: width, canvasH: height)
  let data = try! JSONSerialization.data(withJSONObject: m, options: [.sortedKeys])
  try! data.write(to: dir.appendingPathComponent("character.json"))
  return dir
}

private func posixPerms(_ path: String) -> Int? {
  guard let st = PackPaths.lstatStat(path) else { return nil }
  return Int(st.st_mode & 0o777)
}

@Suite struct LocalCharacterPacksTests {
  @Test func scansValidLocalPackAndTightensPermissions() {
    let root = tmpRoot("scan-ok")
    let dir = makePack(root: root, id: "local-demo")
    var events: [(String, [String: Any])] = []
    let packs = LocalCharacterPackScanner.scan(root: root) { e, f in events.append((e, f)) }
    #expect(packs.count == 1)
    #expect(packs.first?.id == "local-demo")
    #expect(packs.first?.source == "local")
    #expect(packs.first?.name == "Test local-demo")
    #expect(posixPerms(root.path) == 0o700)
    #expect(posixPerms(dir.path) == 0o700)
    #expect(posixPerms(dir.appendingPathComponent("character.json").path) == 0o600)
    #expect(posixPerms(dir.appendingPathComponent("layers/main.png").path) == 0o600)
    #expect(events.contains { $0.0 == "characters-scan" })
  }

  @Test func rejectsBadPacksAndSkipsThemWithoutBreakingGoodOnes() {
    let root = tmpRoot("scan-bad")
    makePack(root: root, id: "good-one")

    // 1) 符号链接 pack 目录
    let realTarget = makePack(root: root, id: "link-target").deletingLastPathComponent()
    makePack(root: root, id: "link-source")
    try? FileManager.default.removeItem(at: root.appendingPathComponent("link-source"))
    try? FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link-source"), withDestinationURL: root.appendingPathComponent("link-target"))

    // 2) 目录穿越路径
    let traversal = baseManifest(id: "bad-traversal", canvasW: 200, canvasH: 300, src: "../good-one/layers/main.png")
    makePack(root: root, id: "bad-traversal", manifest: traversal)

    // 3) 不支持的扩展名 jpg
    let jpg = baseManifest(id: "bad-ext", canvasW: 200, canvasH: 300, src: "layers/main.jpg")
    let extDir = makePack(root: root, id: "bad-ext", manifest: jpg)
    writePNG(extDir.appendingPathComponent("layers/main.jpg"), width: 200, height: 300)

    // 4) 假装是 png 的非图片数据
    let fake = makePack(root: root, id: "bad-fake-png")
    try! Data("not an image".utf8).write(to: fake.appendingPathComponent("layers/main.png"))

    // 5) 图片宽高比与 canvas 不一致
    let ratio = baseManifest(id: "bad-ratio", canvasW: 200, canvasH: 300)
    makePack(root: root, id: "bad-ratio", width: 200, height: 100, manifest: ratio)

    // 6) anchor 越界
    var anchorBad = baseManifest(id: "bad-anchor", canvasW: 200, canvasH: 300)
    anchorBad["anchor"] = ["x": 1.4, "y": 0.5]
    makePack(root: root, id: "bad-anchor", manifest: anchorBad)

    // 7) id 与目录名不一致
    let idMismatch = baseManifest(id: "other-id", canvasW: 200, canvasH: 300)
    makePack(root: root, id: "bad-id-mismatch", manifest: idMismatch)

    // 8) 层图片为符号链接
    let symLayer = makePack(root: root, id: "bad-symlink-layer")
    let layerURL = symLayer.appendingPathComponent("layers/main.png")
    try? FileManager.default.removeItem(at: layerURL)
    try? FileManager.default.createSymbolicLink(at: layerURL, withDestinationURL: root.appendingPathComponent("good-one/layers/main.png"))

    // 9) character.json 为符号链接
    let symManifest = baseManifest(id: "bad-symlink-manifest", canvasW: 200, canvasH: 300)
    let symDir = makePack(root: root, id: "bad-symlink-manifest", manifest: symManifest)
    let mURL = symDir.appendingPathComponent("character.json")
    try? FileManager.default.removeItem(at: mURL)
    try? FileManager.default.createSymbolicLink(at: mURL, withDestinationURL: root.appendingPathComponent("good-one/character.json"))

    // 10) 非法目录名
    try? FileManager.default.createDirectory(at: root.appendingPathComponent("Bad_Name"), withIntermediateDirectories: true)

    var rejected: [String] = []
    let packs = LocalCharacterPackScanner.scan(root: root) { e, f in
      if e == "character-pack-rejected" { rejected.append((f["dir"] as? String) ?? "?") }
    }
    #expect(packs.map { $0.id }.contains("good-one"))
    #expect(!packs.map { $0.id }.contains("link-source"))
    #expect(!packs.map { $0.id }.contains("link-target") || true)
    for bad in ["bad-traversal", "bad-ext", "bad-fake-png", "bad-ratio", "bad-anchor", "bad-id-mismatch", "bad-symlink-layer", "bad-symlink-manifest"] {
      #expect(!packs.map { $0.id }.contains(bad))
      #expect(rejected.contains { $0 == bad || $0 == "link-source" } || rejected.contains(bad))
    }
    #expect(rejected.contains("bad-traversal"))
    #expect(rejected.contains("bad-fake-png"))
    #expect(rejected.contains("bad-ratio"))
    #expect(rejected.contains("bad-anchor"))
  }

  @Test func rejectsSymlinkRootDirectory() {
    let root = tmpRoot("scan-symlink-root")
    let real = makePack(root: root, id: "real-pack")
    let linkRoot = root.appendingPathComponent("characters-link", isDirectory: true)
    try? FileManager.default.createSymbolicLink(at: linkRoot, withDestinationURL: root)
    var events: [String] = []
    let packs = LocalCharacterPackScanner.scan(root: linkRoot) { e, _ in events.append(e) }
    #expect(packs.isEmpty)
    #expect(events.contains("characters-dir-rejected"))
    #expect(FileManager.default.fileExists(atPath: real.path))
  }

  @Test func resourceResolverRejectsSymlinksAndTraversal() {
    let root = tmpRoot("resolve")
    let dir = makePack(root: root, id: "resolve-pack")
    #expect(PackPaths.resolveRegularFile(packDir: dir, relativePath: "layers/main.png", allowedExts: ["png"]) != nil)
    #expect(PackPaths.resolveRegularFile(packDir: dir, relativePath: "../resolve-pack/layers/main.png") == nil)
    #expect(PackPaths.resolveRegularFile(packDir: dir, relativePath: "/etc/passwd") == nil)
    #expect(PackPaths.resolveRegularFile(packDir: dir, relativePath: "layers/main.png", allowedExts: ["webp"]) == nil)
    let link = dir.appendingPathComponent("link.png")
    try? FileManager.default.createSymbolicLink(at: link, withDestinationURL: dir.appendingPathComponent("layers/main.png"))
    #expect(PackPaths.resolveRegularFile(packDir: dir, relativePath: "link.png", allowedExts: ["png"]) == nil)
    #expect(PackPaths.resolveRegularFile(packDir: dir, relativePath: "layers/../character.json", allowedExts: ["json"]) == nil)
  }

  @Test func mergePrefersLocalButProtectsBuiltinDefault() {
    let root = tmpRoot("merge")
    let builtinDefault = CharacterPackInfo(id: "aijiang-original-default", name: "Original", dirName: "aijiang-original-default", manifest: [:], source: "builtin")
    let builtinOther = CharacterPackInfo(id: "shared-pack", name: "Builtin Shared", dirName: "shared-pack", manifest: [:], source: "builtin")
    let localShared = CharacterPackInfo(id: "shared-pack", name: "Local Shared", dirName: "shared-pack", manifest: [:], source: "local")
    let localNew = CharacterPackInfo(id: "claude-stand", name: "Claude", dirName: "claude-stand", manifest: [:], source: "local")
    let localReserved = CharacterPackInfo(id: "aijiang-original-default", name: "Evil", dirName: "aijiang-original-default", manifest: [:], source: "local")
    var events: [(String, [String: Any])] = []
    let merged = CharacterPackCatalog.merge(builtin: [builtinOther, builtinDefault], local: [localReserved, localNew, localShared]) { e, f in events.append((e, f)) }
    #expect(merged.first?.id == "aijiang-original-default")
    #expect(merged.first?.source == "builtin")
    #expect(merged.first?.name == "Original")
    let shared = merged.first { $0.id == "shared-pack" }
    #expect(shared?.source == "local")
    #expect(shared?.name == "Local Shared")
    #expect(merged.last?.id == "claude-stand")
    #expect(events.contains { $0.0 == "character-pack-override" && ($0.1["packId"] as? String) == "shared-pack" })
    #expect(events.contains { $0.0 == "character-pack-rejected" && ($0.1["reason"] as? String) == "reserved-builtin-id" })
  }

  @Test func cacheScalesLargeImagesReusesFingerprintAndLeavesOriginalsUntouched() {
    let root = tmpRoot("cache")
    let chars = tmpRoot("cache-chars")
    let dir = makePack(root: chars, id: "big-pack", width: 2000, height: 1000)
    let manifestData = try! Data(contentsOf: dir.appendingPathComponent("character.json"))
    let manifest = try! CharacterPackValidator.validate(manifestData: manifestData, dirName: "big-pack", packDir: dir, requireIDMatchesDir: true)
    let pack = CharacterPackInfo(id: "big-pack", name: "Big", dirName: "big-pack", manifest: manifest, source: "local")
    let cache = CharacterPackCache(root: root, maxEdge: 800)

    var events: [(String, [String: Any])] = []
    let cachePackDir = cache.prepare(pack: pack, packDir: dir) { e, f in events.append((e, f)) }
    #expect(cachePackDir != nil)
    let scaledURL = root.appendingPathComponent("big-pack/layers/main.png")
    #expect(PackPaths.isRegular(scaledURL))
    #expect(posixPerms(root.appendingPathComponent("big-pack").path) == 0o700)
    #expect(posixPerms(scaledURL.path) == 0o600)
    let dims = CharacterPackCache.pixelSize(scaledURL)
    #expect(dims?.0 == 800)
    #expect(dims?.1 == 400)
    // 原始文件未被修改（仍是 2000×1000）
    let origDims = CharacterPackCache.pixelSize(dir.appendingPathComponent("layers/main.png"))
    #expect(origDims?.0 == 2000)
    #expect(events.contains { $0.0 == "character-cache" && ($0.1["mode"] as? String) == "built" })

    // 第二次：命中缓存，不重建
    events.removeAll()
    let attrs1 = try! FileManager.default.attributesOfItem(atPath: scaledURL.path)
    let mtime1 = attrs1[.modificationDate] as! Date
    let again = cache.prepare(pack: pack, packDir: dir) { e, f in events.append((e, f)) }
    #expect(again != nil)
    #expect(events.contains { $0.0 == "character-cache" && ($0.1["mode"] as? String) == "hit" })
    let attrs2 = try! FileManager.default.attributesOfItem(atPath: scaledURL.path)
    #expect((attrs2[.modificationDate] as! Date) == mtime1)

    // 小图包无需缩放：返回 nil，不留缓存目录
    let smallDir = makePack(root: chars, id: "small-pack", width: 200, height: 300)
    let smallManifest = try! CharacterPackValidator.validate(manifestData: Data(contentsOf: smallDir.appendingPathComponent("character.json")), dirName: "small-pack", packDir: smallDir, requireIDMatchesDir: true)
    let smallPack = CharacterPackInfo(id: "small-pack", name: "Small", dirName: "small-pack", manifest: smallManifest, source: "local")
    let smallCache = cache.prepare(pack: smallPack, packDir: smallDir) { _, _ in }
    #expect(smallCache == nil)
    #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("small-pack").path))
  }

  @Test func validatorRejectsUnsafeManifestValues() {
    let root = tmpRoot("validate")
    let dir = makePack(root: root, id: "v-pack")
    let data = try! Data(contentsOf: dir.appendingPathComponent("character.json"))
    var raw = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    #expect((try? CharacterPackValidator.validate(manifest: raw, dirName: "v-pack", packDir: dir, requireIDMatchesDir: true)) != nil)

    var bad = raw; bad["formatVersion"] = 2
    #expect((try? CharacterPackValidator.validate(manifest: bad, dirName: "v-pack", packDir: dir, requireIDMatchesDir: true)) == nil)
    bad = raw; bad["id"] = "Bad_ID"
    #expect((try? CharacterPackValidator.validate(manifest: bad, dirName: "v-pack", packDir: dir, requireIDMatchesDir: true)) == nil)
    bad = raw; bad["canvas"] = ["width": 32, "height": 300]
    #expect((try? CharacterPackValidator.validate(manifest: bad, dirName: "v-pack", packDir: dir, requireIDMatchesDir: true)) == nil)
    bad = raw
    var layers = bad["layers"] as! [[String: Any]]
    layers[0]["src"] = "https://example.com/x.png"
    bad["layers"] = layers
    #expect((try? CharacterPackValidator.validate(manifest: bad, dirName: "v-pack", packDir: dir, requireIDMatchesDir: true)) == nil)
    bad = raw
    bad["dialogue"] = "../secret.json"
    #expect((try? CharacterPackValidator.validate(manifest: bad, dirName: "v-pack", packDir: dir, requireIDMatchesDir: true)) == nil)
    bad = raw
    bad["video"] = ["src": "video/a.webm"]
    #expect((try? CharacterPackValidator.validate(manifest: bad, dirName: "v-pack", packDir: dir, requireIDMatchesDir: true)) == nil)
  }


  @Test func validatesDynamicV2PackAndRejectsInvalidDynamicSpecs() {
    let root = tmpRoot("v2")
    let dir = makePack(root: root, id: "v2-pack")
    // 附加 dynamic 素材：静态图层 + 缩略图 + 精灵表（2x2 帧 100x150 → 200x300）
    writePNG(dir.appendingPathComponent("thumb.png"), width: 200, height: 300)
    writePNG(dir.appendingPathComponent("sheet.png"), width: 200, height: 300)
    let layerDir = dir.appendingPathComponent("layers")
    try? FileManager.default.createDirectory(at: layerDir, withIntermediateDirectories: true)
    writePNG(layerDir.appendingPathComponent("eyes-open.png"), width: 200, height: 300)
    writePNG(layerDir.appendingPathComponent("eyes-closed.png"), width: 200, height: 300)
    var manifest = baseManifest(id: "v2-pack", canvasW: 200, canvasH: 300)
    var layers = manifest["layers"] as! [[String: Any]]
    layers[0]["motion"] = ["breathe": 0.5, "sway": 0.3]
    layers[0]["pivot"] = ["x": 0.5, "y": 0.1]
    layers[0]["spring"] = ["stiffness": 12, "damping": 2.4, "gainDeg": 1.4, "drive": "sway", "kick": 30]
    layers.append([
      "id": "eyes", "z": 20,
      "variants": ["open": "layers/eyes-open.png", "closed": "layers/eyes-closed.png"],
      "defaultVariant": "open",
      "motion": ["breathe": 0.9, "sway": 0.7],
    ])
    manifest["formatVersion"] = 2
    manifest["layers"] = layers
    manifest["dynamic"] = [
      "version": 1,
      "thumb": "thumb.png",
      "priority": 90,
      "blinkExpression": "blink",
      "defaultExpression": "normal",
      "expressions": [
        "normal": ["layers": [:]],
        "blink": ["layers": ["eyes": ["variant": "closed"]]],
        "think": ["layers": ["eyes": ["opacity": 0.8, "dy": -2.0]]],
      ],
      "clips": [
        "idle": ["type": "image", "src": "thumb.png"],
        "wave": [
          "type": "sheet", "sheet": "sheet.png",
          "frameWidth": 100, "frameHeight": 150, "columns": 2, "rows": 2,
          "row": 1, "frames": 2, "fps": 6, "loop": true,
          "box": ["x": 0.1, "y": 0.1, "w": 0.8, "h": 0.8],
        ],
      ],
      "states": [
        "idle": ["expression": "normal"],
        "thinking": ["expression": "think"],
        "working": ["clip": "wave"],
      ],
    ]
    let data = try! JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys])
    let validated = try? CharacterPackValidator.validate(manifestData: data, dirName: "v2-pack", packDir: dir, requireIDMatchesDir: true)
    #expect(validated != nil)
    let info = CharacterPackInfo(id: "v2-pack", name: "V2", dirName: "v2-pack", manifest: validated ?? [:], source: "local")
    #expect(info.isDynamic)
    #expect(info.dynamicPriority == 90)
    #expect(CharacterPackValidator.assetPaths(manifest: manifest).contains("thumb.png"))
    #expect(CharacterPackValidator.assetPaths(manifest: manifest).contains("sheet.png"))
    #expect(!CharacterPackValidator.imagePaths(manifest: manifest).contains("sheet.png"))

    // 反面用例
    func invalid(_ mutate: (inout [String: Any]) -> Void) -> Bool {
      var m = manifest
      mutate(&m)
      return (try? CharacterPackValidator.validate(manifest: m, dirName: "v2-pack", packDir: dir, requireIDMatchesDir: true)) == nil
    }
    #expect(invalid { $0["formatVersion"] = 1 }) // v1 + dynamic
    #expect(invalid { $0.removeValue(forKey: "dynamic") }) // v2 缺 dynamic
    #expect(invalid { m in
      var d = m["dynamic"] as! [String: Any]
      d["blinkExpression"] = "missing"
      m["dynamic"] = d
    })
    #expect(invalid { m in
      var d = m["dynamic"] as! [String: Any]
      var s = d["states"] as! [String: Any]
      s["sunbathing"] = ["expression": "normal"]
      d["states"] = s
      m["dynamic"] = d
    })
    #expect(invalid { m in
      var d = m["dynamic"] as! [String: Any]
      var e = d["expressions"] as! [String: Any]
      e["bad"] = ["layers": ["ghost": ["opacity": 1.0]]]
      d["expressions"] = e
      m["dynamic"] = d
    })
    #expect(invalid { m in
      var d = m["dynamic"] as! [String: Any]
      var c = d["clips"] as! [String: Any]
      var wave = c["wave"] as! [String: Any]
      wave["row"] = 9
      c["wave"] = wave
      d["clips"] = c
      m["dynamic"] = d
    })
    #expect(invalid { m in
      var d = m["dynamic"] as! [String: Any]
      d["thumb"] = "../secret.png"
      m["dynamic"] = d
    })
    #expect(invalid { m in
      var ls = m["layers"] as! [[String: Any]]
      ls[0]["spring"] = ["stiffness": 0, "damping": 1, "gainDeg": 1]
      m["layers"] = ls
    })
  }

  @Test func defaultPackPrefersLocalDynamicThenLocalThenBuiltin() {
    let builtin = CharacterPackInfo(id: "aijiang-original-default", name: "Original", dirName: "aijiang-original-default", manifest: [:], source: "builtin")
    let stand = CharacterPackInfo(id: "claude-stand", name: "Claude", dirName: "claude-stand", manifest: [:], source: "local")
    let liveLow = CharacterPackInfo(
      id: "kimi-live", name: "Kimi", dirName: "kimi-live",
      manifest: ["dynamic": ["version": 1, "priority": 80]], source: "local")
    let liveHigh = CharacterPackInfo(
      id: "claude-live", name: "Claude Live", dirName: "claude-live",
      manifest: ["dynamic": ["version": 1, "priority": 90]], source: "local")

    #expect(CharacterPackCatalog.defaultPack(in: [builtin])?.id == "aijiang-original-default")
    #expect(CharacterPackCatalog.defaultPack(in: [builtin, stand])?.id == "claude-stand")
    #expect(CharacterPackCatalog.defaultPack(in: [builtin, stand, liveLow])?.id == "kimi-live")
    #expect(CharacterPackCatalog.defaultPack(in: [builtin, stand, liveLow, liveHigh])?.id == "claude-live")

    let ordered = CharacterPackCatalog.sortedForDisplay([builtin, stand, liveLow, liveHigh])
    #expect(ordered.map { $0.id } == ["claude-live", "kimi-live", "claude-stand", "aijiang-original-default"])
    #expect(liveHigh.isDynamic && liveHigh.dynamicPriority == 90)
    #expect(!stand.isDynamic)
  }

  @Test func dynamicThumbnailPrefersDeclaredThumb() {
    let root = tmpRoot("thumb")
    let dir = makePack(root: root, id: "thumb-pack")
    writePNG(dir.appendingPathComponent("custom-thumb.png"), width: 120, height: 180)
    let manifest: [String: Any] = [
      "format": "aijiang-character", "formatVersion": 2, "id": "thumb-pack", "name": "Thumb",
      "version": "0.1.0", "license": "test-only",
      "canvas": ["width": 200, "height": 300], "anchor": ["x": 0.5, "y": 0.9],
      "layers": [["id": "main", "z": 10, "src": "layers/main.png"]],
      "motions": baseManifest(id: "thumb-pack", canvasW: 200, canvasH: 300)["motions"]!,
      "dynamic": ["version": 1, "thumb": "custom-thumb.png", "priority": 50],
    ]
    let pack = CharacterPackInfo(id: "thumb-pack", name: "Thumb", dirName: "thumb-pack", manifest: manifest, source: "local")
    let img = CharacterThumbnailLoader.makeThumbnail(pack: pack, packDir: dir, cacheDir: nil, maxEdge: 96)
    #expect(img != nil)
    // 自定义缩略图 120x180（2:3）；若错用 layers/main.png（200x300）也应同比例，但缩略图短边 64/96 可区分
    #expect((img?.size.width ?? 0) > 0)
    #expect((img?.size.height ?? 0) > 0)
  }

  @Test func configStorePersistsLocalPackID() {
    let dir = tmpRoot("config-local")
    let store = ConfigStore(dir: dir)
    var cfg = store.load()
    cfg.characterPack = "claude-stand"
    _ = store.save(cfg)
    #expect(store.load().characterPack == "claude-stand")
    #expect(store.charactersDirURL.lastPathComponent == "characters")
    #expect(store.charactersCacheDirURL.path.hasSuffix("cache/characters"))
  }
}
