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
    #expect(WallpaperTheme.find("aurora-night").id == "aurora-night")
    #expect(WallpaperTheme.find("sakura-dawn").id == "sakura-dawn")
    #expect(WallpaperTheme.find("does-not-exist").id == WallpaperTheme.defaultID)
    #expect(WallpaperTheme.find(nil).id == WallpaperTheme.defaultID)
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
    #expect(loaded.configVersion == 3)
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
  }
}
