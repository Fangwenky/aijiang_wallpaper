import Cocoa
import Foundation
import Testing
@testable import AijiangStage

private func tmpDir(_ name: String) -> URL {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent("aijiang-tests-\(name)-\(UUID().uuidString)", isDirectory: true)
  try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  return url
}

@Suite struct WallpaperThemeTests {
  @Test func themeRegistryHasOriginalThemesAndFallback() {
    #expect(WallpaperTheme.all.count >= 2)
    #expect(Set(WallpaperTheme.all.map { $0.id }).count == WallpaperTheme.all.count)
    #expect(WallpaperTheme.isValid(WallpaperTheme.defaultID))
    #expect(WallpaperTheme.defaultID == "sunlit-study")
    #expect(WallpaperTheme.find("sunlit-study").id == "sunlit-study")
    #expect(WallpaperTheme.find("sakura-dawn").id == "sakura-dawn")
    // 旧主题 id 自动迁移到暖阳书房（不留在可选列表、不报错）
    #expect(!WallpaperTheme.all.contains(where: { $0.id == "aurora-night" }))
    #expect(WallpaperTheme.isValid("aurora-night"))
    #expect(WallpaperTheme.find("aurora-night").id == "sunlit-study")
    #expect(WallpaperTheme.find("does-not-exist").id == WallpaperTheme.defaultID)
    #expect(WallpaperTheme.find(nil).id == WallpaperTheme.defaultID)
    #expect(WallpaperTheme.all.allSatisfy { $0.uiAccentHex != 0 && $0.uiAccentAltHex != 0 })
    for t in WallpaperTheme.all {
      #expect(!t.name.isEmpty && !t.summary.isEmpty)
      #expect(t.baseNSColor.alphaComponent > 0.99)
    }
  }

  @Test func defaultWallpaperWindowLevelBetweenSystemWallpaperAndFinderIcons() {
    let desktop = Int(CGWindowLevelForKey(.desktopWindow))
    let icon = Int(CGWindowLevelForKey(.desktopIconWindow))
    let stage = Int(StageWindow.level(floating: false).rawValue)
    #expect(stage == desktop + 1)
    #expect(stage > desktop)
    #expect(stage < icon)
    #expect(Int(StageWindow.level(floating: true).rawValue) == 3)
  }

  @Test func configStoreMigratesToV3AndValidatesTheme() {
    let dir = tmpDir("config-v3")
    let store = ConfigStore(dir: dir)
    // 旧版 schema v2 配置：保留原有字段并迁移到 v3，缺省主题为 nil（运行时回退默认主题）
    let v2 = """
    {"configVersion":2,"characterPack":"aijiang-original-default","renderer":"css","fps":30,"bubble":{"enabled":true,"minIntervalSec":20}}
    """
    try! v2.write(to: store.fileURL, atomically: true, encoding: .utf8)
    let loaded = store.load()
    #expect(loaded.configVersion == 5)
    #expect(loaded.characterPack == "aijiang-original-default")
    #expect(loaded.bubble?.minIntervalSec == 20)
    #expect(loaded.wallpaperTheme == nil)
    #expect(store.migratedOnLoad)
    // 写入合法主题 → 持久化并可读回
    var cfg = loaded
    cfg.wallpaperTheme = "sakura-dawn"
    let saved = store.save(cfg)
    #expect(saved.wallpaperTheme == "sakura-dawn")
    #expect(store.load().wallpaperTheme == "sakura-dawn")
    // 非法主题被规范化清除
    cfg.wallpaperTheme = "../evil"
    let normalized = store.save(cfg)
    #expect(normalized.wallpaperTheme == nil)
    #expect(store.load().wallpaperTheme == nil)
    // 旧配置 aurora-night 自动迁移为 sunlit-study，不报错
    cfg.wallpaperTheme = "aurora-night"
    let migrated = store.save(cfg)
    #expect(migrated.wallpaperTheme == "sunlit-study")
    #expect(store.load().wallpaperTheme == "sunlit-study")
    // 默认主题写入 config 后保持
    cfg.wallpaperTheme = nil
    let def = store.save(cfg)
    #expect(def.wallpaperTheme == nil)
    #expect(WallpaperTheme.find(def.wallpaperTheme).id == "sunlit-study")
  }
}
