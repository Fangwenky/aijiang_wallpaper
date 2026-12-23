import Cocoa
import Foundation
import Testing
import ConnectorCore
@testable import AijiangStage

private func tmpDir(_ name: String) -> URL {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent("aijiang-tests-\(name)-\(UUID().uuidString)", isDirectory: true)
  try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  return url
}

private func perms(_ path: String) -> Int {
  ((try? FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber)?.intValue) ?? -1
}

@Suite struct UIStateStoreTests {
  @Test func freshInstallNeedsOnboardingAndCompletingWritesSecureState() {
    let dir = tmpDir("uistate-fresh")
    let store = UIStateStore(dir: dir)
    #expect(!store.fileExists)
    #expect(store.needsOnboarding)
    let date = ISO8601DateFormatter().date(from: "2026-12-22T12:00:00Z")!
    #expect(store.markOnboardingCompleted(skipped: false, date: date))
    #expect(store.fileExists)
    #expect(!store.needsOnboarding)
    let st = store.load()
    #expect(st.onboardingVersion == UIStateStore.currentOnboardingVersion)
    #expect(st.skipped == false)
    #expect(st.completedAt?.hasPrefix("2026-12-22") == true)
    // 文件 0600、目录 0700（与 config.json 同级权限约定一致）
    #expect(perms(store.fileURL.path) == 0o600)
    #expect(perms(dir.path) == 0o700)
  }

  @Test func skipIsRecordedAndNotShownAgain() {
    let dir = tmpDir("uistate-skip")
    let store = UIStateStore(dir: dir)
    #expect(store.needsOnboarding)
    #expect(store.markOnboardingCompleted(skipped: true))
    #expect(!store.needsOnboarding)
    #expect(store.load().skipped == true)
    #expect(perms(store.fileURL.path) == 0o600)
  }

  @Test func resetOnboardingRemovesStateAndReopensPrompt() {
    let dir = tmpDir("uistate-reset")
    let store = UIStateStore(dir: dir)
    #expect(store.markOnboardingCompleted(skipped: false))
    #expect(!store.needsOnboarding)
    store.resetOnboarding()
    #expect(!store.fileExists)
    #expect(store.needsOnboarding)
  }

  @Test func corruptStateFallsBackToNeedingOnboarding() {
    let dir = tmpDir("uistate-corrupt")
    let store = UIStateStore(dir: dir)
    try! "{not-json".write(to: store.fileURL, atomically: true, encoding: .utf8)
    #expect(store.needsOnboarding)
    // 仍可覆盖写入合法状态
    #expect(store.markOnboardingCompleted(skipped: false))
    #expect(!store.needsOnboarding)
    #expect(store.load().onboardingVersion == UIStateStore.currentOnboardingVersion)
  }

  @Test func olderOnboardingVersionStillNeedsOnboarding() {
    let dir = tmpDir("uistate-oldver")
    let store = UIStateStore(dir: dir)
    try! "{\"onboardingVersion\":0}".write(to: store.fileURL, atomically: true, encoding: .utf8)
    #expect(store.needsOnboarding)
  }
}

@Suite struct SettingsLogicTests {
  @Test func characterShortNamesAreHuman() {
    #expect(CharacterPresentation.shortName(packID: "aijiang-original-default", name: "AI 酱（原创占位角色）") == "小酱")
    #expect(CharacterPresentation.shortName(packID: "aijiang-original-video-demo", name: "AI 酱（透明视频演示，原创）") == "小酱 · 视频演示")
    #expect(CharacterPresentation.shortName(packID: "claude-chibi", name: "Claude 娘 · Q 版（Claudia idle）") == "Claude 娘 · Q 版")
    #expect(CharacterPresentation.shortName(packID: "x", name: "Kimi 娘 · 全身立绘 (Kimi stand)") == "Kimi 娘 · 全身立绘")
    #expect(CharacterPresentation.shortName(packID: "x", name: "千问娘") == "千问娘")
    #expect(CharacterPresentation.shortName(packID: "x", name: "（只有注记）") == "（只有注记）")
  }

  @Test func rejectedPackReasonsAreLocalized() {
    #expect(RejectedPackReason.human("symlink").contains("符号链接"))
    #expect(RejectedPackReason.human("character.json: 缺失") == "缺少或无法读取 character.json")
    #expect(RejectedPackReason.human("图片尺寸与 canvas 宽高比不一致") == "图片尺寸与画布宽高比不一致")
    #expect(RejectedPackReason.human("") == "角色包格式不正确")
    #expect(!RejectedPackReason.human("其他原因").isEmpty)
  }

  @Test func bubblePresetsDetectAndExposeRanges() {
    #expect(BubblePreset.detect(min: 45, max: 110) == .low)
    #expect(BubblePreset.detect(min: 28, max: 70) == .balanced)
    #expect(BubblePreset.detect(min: 15, max: 40) == .high)
    #expect(BubblePreset.detect(min: 20, max: 60) == .custom)
    #expect(BubblePreset.custom.range == nil)
    #expect(BubblePreset.selectable == [.low, .balanced, .high])
    for p in BubblePreset.selectable {
      #expect(!p.title.isEmpty && !p.subtitle.isEmpty)
      #expect(p.range != nil)
    }
  }

  @Test func agentPresentationUsesPlainLanguage() {
    #expect(AgentPresentation.humanState(.thinking) == "思考中")
    #expect(AgentPresentation.humanState(.running_tool) == "执行工具")
    #expect(AgentPresentation.humanState(.waiting_approval) == "等待确认")
    #expect(AgentPresentation.humanState(.done) == "完成")
    #expect(AgentPresentation.humanState(.error) == "出错")
    #expect(AgentPresentation.humanState(.idle) == "待机")
    #expect(AgentPresentation.sourceDisplay("claude-code") == "Claude Code")
    #expect(AgentPresentation.sourceDisplay("codex") == "Codex")
    #expect(AgentPresentation.sourceDisplay("") == "Agent")
    #expect(AgentPresentation.activeTitle(source: "claude-code", state: .thinking, label: "") == "Claude Code · 正在思考")
    #expect(AgentPresentation.activeTitle(source: "claude-code", state: .running_tool, label: "Bash") == "Claude Code · 正在执行 Bash")
    #expect(AgentPresentation.activeTitle(source: "codex", state: .waiting_approval, label: "") == "Codex · 在等你确认")
    #expect(AgentPresentation.stateColorHex(.waiting_approval) == "#FFC66D")
    #expect(AgentPresentation.stateColorHex(.idle) == "#8A93B2")
  }

  @Test func themeAccentFollowsWallpaperTheme() {
    let study = WallpaperTheme.find("sunlit-study")
    let legacy = WallpaperTheme.find("aurora-night")
    let sakura = WallpaperTheme.find("sakura-dawn")
    #expect(study.uiAccentHex == 0xFFC27A)
    #expect(study.uiAccentAltHex == 0xFF9FB8)
    #expect(legacy.id == study.id)
    #expect(study.uiAccentHex != sakura.uiAccentHex)
    #expect(sakura.uiAccentHex == 0xFF9FB8)
    #expect(study.gradientColors.count >= 2)
    #expect(sakura.gradientColors.count >= 2)
    #expect(study.isLight && !sakura.isLight)
    for t in WallpaperTheme.all {
      #expect(!t.cardSummary.isEmpty)
      #expect(!t.cardSummary.contains("canvas"))
      #expect(!t.cardSummary.contains("DOM"))
    }
  }

  @Test func uiStateStaysOutOfConfigSchema() {
    let dir = tmpDir("config-no-uistate")
    let store = ConfigStore(dir: dir)
    var cfg = store.load()
    cfg.wallpaperTheme = "sunlit-study"
    _ = store.save(cfg)
    // config.json 为 schema v5，且不包含 UI 偏好字段
    let raw = (try? String(contentsOf: store.fileURL, encoding: .utf8)) ?? ""
    #expect(raw.contains("\"configVersion\" : 5") || raw.contains("\"configVersion\":5"))
    #expect(!raw.contains("onboardingVersion"))
    #expect(!raw.contains("completedAt"))
    let ui = UIStateStore(configStore: store)
    #expect(ui.dir.path == store.dir.path)
    #expect(!ui.fileExists)
  }
}
