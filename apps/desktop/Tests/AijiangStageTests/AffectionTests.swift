import Cocoa
import Foundation
import Testing
@testable import AijiangStage

private func tmpDir(_ name: String) -> URL {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent("aijiang-tests-\(name)-\(UUID().uuidString)", isDirectory: true)
  try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  return url
}

@Suite struct AffectionTests {
  @Test func rulesProgressAndLevelCurve() {
    #expect(AffectionRules.xpNeeded(forLevel: 1) == 60)
    #expect(AffectionRules.xpNeeded(forLevel: 2) == 100)
    let p0 = AffectionRules.progress(forTotalXP: 0)
    #expect(p0.level == 1)
    #expect(p0.xpInLevel == 0)
    #expect(p0.needed == 60)
    let p1 = AffectionRules.progress(forTotalXP: 59)
    #expect(p1.level == 1)
    #expect(p1.xpInLevel == 59)
    let p2 = AffectionRules.progress(forTotalXP: 60)
    #expect(p2.level == 2)
    #expect(p2.xpInLevel == 0)
    #expect(p2.needed == 100)
    let p3 = AffectionRules.progress(forTotalXP: 60 + 100 + 7)
    #expect(p3.level == 3)
    #expect(p3.xpInLevel == 7)
    #expect(p3.needed == 140)
  }

  @Test func clickAndCompanionAccumulationAndPersistence() {
    let dir = tmpDir("gain")
    let url = dir.appendingPathComponent("affection.sqlite")
    var rules = AffectionRules()
    rules.clickXP = 10
    rules.companionIntervalSec = 30
    rules.companionXPPerInterval = 5
    let store = AffectionStore(dbURL: url, rules: rules)
    #expect(!store.diagnostics.corruptedMainDB)
    for _ in 0..<5 {
      let gain = store.addClick()
      #expect(gain?.source == "click")
      #expect(gain?.gained == 10)
    }
    #expect(store.state.totalXP == 50)
    #expect(store.state.clicks == 5)
    store.addCompanionSeconds(29)
    #expect(store.state.totalXP == 50)
    #expect(store.state.companionSeconds == 29)
    // 1 more second crosses 30s interval -> +5 XP (55 < 60, still Lv.1)
    let g = store.addCompanionSeconds(1)
    #expect(g?.gained == 5)
    #expect(store.state.totalXP == 55)
    #expect(store.state.level == 1)
    #expect(g?.leveledUp == false)
    #expect(store.state.xpInLevel == 55)
    // one more click -> 65 XP -> Lv.2 with 5/100
    let lv = store.addClick()
    #expect(lv?.gained == 10)
    #expect(lv?.totalXP == 65)
    #expect(lv?.level == 2)
    #expect(lv?.leveledUp == true)
    #expect(lv?.xpInLevel == 5)
    store.close()

    let reopened = AffectionStore(dbURL: url, rules: rules)
    #expect(reopened.state.totalXP == 65)
    #expect(reopened.state.clicks == 6)
    #expect(reopened.state.companionSeconds == 30)
    #expect(reopened.state.level == 2)
    #expect(reopened.state.xpInLevel == 5)
    reopened.close()
  }

  @Test func resetClearsStateAndPersists() {
    let dir = tmpDir("reset")
    let url = dir.appendingPathComponent("affection.sqlite")
    let store = AffectionStore(dbURL: url, rules: AffectionRules())
    for _ in 0..<40 { store.addClick() }
    #expect(store.state.totalXP > 0)
    store.addCompanionSeconds(120)
    #expect(store.reset())
    #expect(store.state.totalXP == 0)
    #expect(store.state.clicks == 0)
    #expect(store.state.companionSeconds == 0)
    #expect(store.state.level == 1)
    store.close()
    let reopened = AffectionStore(dbURL: url, rules: AffectionRules())
    #expect(reopened.state.totalXP == 0)
    #expect(reopened.state.level == 1)
    reopened.close()
  }

  @Test func permissionsAreTightened() throws {
    let dir = tmpDir("perms")
    let sub = dir.appendingPathComponent("Aijiang", isDirectory: true)
    let url = sub.appendingPathComponent("affection.sqlite")
    let store = AffectionStore(dbURL: url, rules: AffectionRules())
    store.addClick()
    store.close()
    let dirMode = try FileManager.default.attributesOfItem(atPath: sub.path)[.posixPermissions] as? NSNumber
    let dbMode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
    let bakMode = try FileManager.default.attributesOfItem(atPath: url.path + ".bak")[.posixPermissions] as? NSNumber
    #expect(dirMode?.intValue == 0o700)
    #expect(dbMode?.intValue == 0o600)
    #expect(bakMode?.intValue == 0o600)
  }

  @Test func corruptionRecoversFromBackup() throws {
    let dir = tmpDir("recover")
    let url = dir.appendingPathComponent("affection.sqlite")
    let store = AffectionStore(dbURL: url, rules: AffectionRules())
    for _ in 0..<31 { store.addClick() } // 62 XP -> Lv.2
    #expect(store.state.level == 2)
    store.close()
    #expect(FileManager.default.fileExists(atPath: url.path + ".bak"))
    try Data("not a sqlite database".utf8).write(to: url)
    let recovered = AffectionStore(dbURL: url, rules: AffectionRules())
    #expect(recovered.diagnostics.corruptedMainDB)
    #expect(recovered.diagnostics.recoveredFromBackup)
    #expect(recovered.state.totalXP == 62)
    #expect(recovered.state.level == 2)
    #expect(recovered.state.clicks == 31)
    #expect(recovered.diagnostics.corruptMovedTo != nil)
    recovered.close()
  }

  @Test func corruptionWithoutBackupRecreatesFresh() throws {
    let dir = tmpDir("recreate")
    let url = dir.appendingPathComponent("affection.sqlite")
    FileManager.default.createFile(atPath: url.path, contents: Data("garbage".utf8))
    let store = AffectionStore(dbURL: url, rules: AffectionRules())
    #expect(store.diagnostics.corruptedMainDB)
    #expect(!store.diagnostics.recoveredFromBackup)
    #expect(store.diagnostics.recreatedFresh)
    #expect(store.state.totalXP == 0)
    #expect(store.state.level == 1)
    store.addClick()
    #expect(store.state.totalXP == 2)
    store.close()
  }

  @Test func defaultLaunchLevelIsDesktopNotFloating() {
    let defaults = LaunchOptions.parse(["AijiangStage"])
    #expect(defaults.level == "desktop")
    #expect(defaults.rendererRequested == "auto")
    let floating = LaunchOptions.parse(["AijiangStage", "--level", "floating"])
    #expect(floating.level == "floating")
    let desktopLevel = Int(CGWindowLevelForKey(.desktopWindow)) + 1
    #expect(desktopLevel < CGWindowLevelForKey(.desktopIconWindow))
    #expect(desktopLevel < 0) // 普通窗口层级 0 之下
    #expect(Int(StageWindow.level(floating: false).rawValue) == desktopLevel)
    #expect(Int(StageWindow.level(floating: true).rawValue) == 3)
  }

  @Test func hitMaskOutsideCharacterReturnsFalse() {
    // 100x100 区域全部命中；气泡位于角色包围盒上方（y<0），必须返回 false 不拦截鼠标
    let bits = Data(repeating: 0xFF, count: 800) // 80x80 bits
    let mask = HitMask(x: 100, y: 100, w: 100, h: 100, maskW: 80, maskH: 80, bits: bits)
    #expect(mask.hit(cssX: 150, cssY: 150))
    #expect(!mask.hit(cssX: 150, cssY: 40))
    #expect(!mask.hit(cssX: 150, cssY: 80))
    #expect(!mask.hit(cssX: 20, cssY: 150))
  }

  @Test func videoSpecParserSafetyAndValidation() throws {
    let dir = tmpDir("video")
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("video"), withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: dir.appendingPathComponent("video/a.mp4").path, contents: Data([0]))
    let ok = VideoLayerSpecParser.parse(manifest: ["video": ["src": "video/a.mp4", "mode": "replace", "fps": 15, "scale": 1.2, "opacity": 0.5]], packDir: dir)
    #expect(ok.spec != nil)
    #expect(ok.spec?.mode == "replace")
    #expect(ok.spec?.fps == 15)
    let escape = VideoLayerSpecParser.parse(manifest: ["video": ["src": "../a.mp4"]], packDir: dir)
    #expect(escape.spec == nil)
    #expect(escape.error == "unsafe-path")
    let webm = VideoLayerSpecParser.parse(manifest: ["video": ["src": "video/a.webm"]], packDir: dir)
    #expect(webm.spec == nil)
    #expect(webm.error == "unsupported-container")
    let missing = VideoLayerSpecParser.parse(manifest: ["video": ["src": "video/missing.mp4"]], packDir: dir)
    #expect(missing.spec == nil)
    #expect(missing.error == "file-missing")
    let none = VideoLayerSpecParser.parse(manifest: [:], packDir: dir)
    #expect(none.spec == nil)
    #expect(none.error == "none")
  }
}
