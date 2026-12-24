import Cocoa
import CoreGraphics
import Foundation
import Testing
@testable import AijiangStage

@Suite struct WallpaperSceneTests {
  @Test func sceneConstantsAndThemeMetadata() {
    #expect(sceneStudyID == "sunlit-study")
    #expect(WallpaperTheme.defaultID == sceneStudyID)
    #expect(sceneStudyGoldenTime == 10.0)
    #expect(sceneStudyStillTime == 10.0)
    #expect(sceneStudyLayerCount == 12)
    let theme = WallpaperTheme.find(sceneStudyID)
    #expect(theme.name == "暖阳书房")
    #expect(theme.isLight)
    #expect(theme.uiAccentHex == 0xFFC27A)
    #expect(theme.summary.contains("午后"))
    #expect(WallpaperTheme.find("aurora-night").id == "sunlit-study")
    #expect(WallpaperTheme.find(" SUNLIT-STUDY ").id == "sunlit-study")
  }

  @Test func sceneStateWireMapping() {
    var s = SceneState()
    #expect(s.localHour == 14.0)
    #expect(s.agentPhase == .idle)
    #expect(s.pomodoroPhase == .off)
    #expect(s.powerMode == .normal)
    s.agentPhase = SceneAgentPhase(rawValue: "running_tool") ?? .idle
    #expect(s.agentPhase == .runningTool)
    #expect(SceneAgentPhase(rawValue: "waiting_approval") == .waitingApproval)
    #expect(SceneAgentPhase(rawValue: "thinking") == .thinking)
    #expect(SceneAgentPhase(rawValue: "done") == .done)
    #expect(SceneAgentPhase(rawValue: "error") == .error)
    #expect(ScenePomodoroPhase(rawValue: "focus") == .focus)
    #expect(ScenePomodoroPhase(rawValue: "break") == .rest)
    #expect(ScenePomodoroPhase(rawValue: "off") == .off)
    #expect(ScenePowerMode(rawValue: "battery") == .battery)
  }

  @Test func qualityTiersAndPolicy() {
    #expect(SceneQualityTier.parse("s0") == .s0)
    #expect(SceneQualityTier.parse("S1") == .s1)
    #expect(SceneQualityTier.parse("S2") == .s2)
    #expect(SceneQualityTier.parse("S3") == .s3)
    #expect(SceneQualityTier.parse("S9") == nil)
    #expect(SceneQualityTier.parse(nil) == nil)
    #expect(SceneQualityTier.s0.fps == 15 && SceneQualityTier.s0.maxPixels == 3_200_000)
    #expect(SceneQualityTier.s1.fps == 12 && SceneQualityTier.s1.maxPixels == 2_400_000)
    #expect(SceneQualityTier.s2.fps == 8 && SceneQualityTier.s2.maxPixels == 1_200_000)
    #expect(SceneQualityTier.s0.backgroundPresentFPS == 15)
    #expect(SceneQualityTier.s3.fps == 0)
    #expect(SceneQualityTier.s0.grain && !SceneQualityTier.s1.grain)
    #expect(SceneQualityTier.s2.foregroundVisible && !SceneQualityTier.s3.foregroundVisible)
    #expect(SceneQualityTier.s0.degraded == .s1)
    #expect(SceneQualityTier.s1.degraded == .s2)
    #expect(SceneQualityTier.s2.degraded == nil)
    // 像素预算公式
    let s0 = SceneQualityPolicy.renderScale(maxPixels: 3_200_000, backingWidth: 3200, backingHeight: 2000)
    #expect(abs(s0 - sqrt(0.5)) < 0.002)
    let small = SceneQualityPolicy.renderScale(maxPixels: 3_200_000, backingWidth: 1600, backingHeight: 1000)
    #expect(abs(small - 1.0) < 0.0001)
    let s1 = SceneQualityPolicy.renderScale(maxPixels: 2_400_000, backingWidth: 3200, backingHeight: 2000)
    #expect(s1 < s0)
    // 3s 均值降档与 10s 滞回
    #expect(SceneQualityPolicy.autoDowngrade(current: .s0, gpuAvgMs: 4.5, secondsSinceLastChange: 11) == .s1)
    #expect(SceneQualityPolicy.autoDowngrade(current: .s0, gpuAvgMs: 4.5, secondsSinceLastChange: 4) == nil)
    #expect(SceneQualityPolicy.autoDowngrade(current: .s0, gpuAvgMs: 6.4, secondsSinceLastChange: 12) == .s2)
    #expect(SceneQualityPolicy.autoDowngrade(current: .s2, gpuAvgMs: 7.5, secondsSinceLastChange: 30) == nil)
    // 绝对 CPU 时间预算（ms/s）自适应降档（ADR-0016）：超 18ms/s 降一档，超 1.8× 直接 S2
    #expect(SceneQualityPolicy.backgroundCPUBudgetMsPerSec == 18.0)
    #expect(SceneQualityPolicy.autoDowngrade(current: .s0, gpuAvgMs: 1.0, secondsSinceLastChange: 11, cpuMsPerSec: 20) == .s1)
    #expect(SceneQualityPolicy.autoDowngrade(current: .s1, gpuAvgMs: 1.0, secondsSinceLastChange: 11, cpuMsPerSec: 20) == .s2)
    #expect(SceneQualityPolicy.autoDowngrade(current: .s0, gpuAvgMs: 1.0, secondsSinceLastChange: 11, cpuMsPerSec: 12) == nil)
    #expect(SceneQualityPolicy.autoDowngrade(current: .s0, gpuAvgMs: 1.0, secondsSinceLastChange: 11, cpuMsPerSec: 36) == .s2)
    #expect(SceneQualityPolicy.autoDowngrade(current: .s2, gpuAvgMs: 1.0, secondsSinceLastChange: 30, cpuMsPerSec: 60) == nil)
    #expect(SceneQualityPolicy.effectiveFPS(tier: .s0, hostFPS: 30) == 15)
    #expect(SceneQualityPolicy.effectiveFPS(tier: .s1, hostFPS: 30) == 12)
    #expect(SceneQualityPolicy.effectiveFPS(tier: .s0, hostFPS: 10) == 10)
    #expect(SceneQualityPolicy.effectiveFPS(tier: .s2, hostFPS: 30) == 8)
    #expect(SceneQualityPolicy.effectiveFPS(tier: .s0, hostFPS: 30, preview: true) == 24)
    #expect(SceneQualityPolicy.effectiveFPS(tier: .s3, hostFPS: 30) == 0)
  }

  @Test func uniformLayoutAndParticleBudget() {
    #expect(MemoryLayout<SceneUniforms>.stride == 112)
    #expect(MemoryLayout<SceneUniforms>.size == 112)
    #expect(MemoryLayout<SpriteUniforms>.stride == 48)
    #expect(MemoryLayout<GPUParticle>.stride == 32)
    #expect(StudyPalette.dustCount == 42)
    #expect(StudyPalette.petalCount == 14)
    #expect(StudyPalette.sparkCount == 12)
    #expect(StudyPalette.particleCount == 68)
    #expect(StudyPalette.particleCount <= 220)
  }

  @Test func optionsParseSceneFlags() {
    let o = LaunchOptions.parse([
      "app", "--scene-engine", "METAL", "--scene-quality", "s1", "--scene-time", "10",
      "--simulate-hour", "21.5", "--simulate-reduce-motion",
      "--wallpaper-snapshot", "/tmp/a.png", "--scene-metrics", "/tmp/m.json",
      "--wallpaper-theme", "aurora-night",
    ])
    #expect(o.sceneEngine == "metal")
    #expect(o.sceneQuality == "S1")
    #expect(o.sceneTime == 10.0)
    #expect(o.simulateHour == 21.5)
    #expect(o.simulateReduceMotion)
    #expect(o.wallpaperSnapshot == "/tmp/a.png")
    #expect(o.sceneMetrics == "/tmp/m.json")
    #expect(o.wallpaperTheme == "aurora-night")
    #expect(LaunchOptions.parse(["app", "--simulate-hour", "-1"]).simulateHour == 23.0)
    #expect(LaunchOptions.parse(["app", "--scene-time=14.5"]).sceneTime == 14.5)
  }

  @Test func shaderSourcePipelineAndNoBlur() {
    let src = SceneShaders.source()
    for fn in ["fullscreenVertex", "sceneStudy", "sceneIllustrated", "spriteVertex", "spriteFragment", "stageDecalStudy", "stageDecalIllustrated", "particleVertex", "particleFragment", "overlayStudy"] {
      #expect(src.contains(fn))
    }
    #expect(!src.lowercased().contains("blur"))
    #expect(src.contains("C_WALL_WARM"))
    #expect(src.contains("C_SAKURA_FAR"))
    #expect(src.contains("C_RUG_LAVENDER"))
    #expect(src.contains("C_WALL_ROSE"))
    #expect(src.contains("C_STAGE_POOL"))
    #expect(src.contains("float4(clamp(")) // 片元输出显式 float4
  }

  @Test func timeOfDayWeightsAndIllustratedAssets() {
    let noon = SceneTimeOfDay.weights(hour: 14)
    #expect(noon.afternoon == 1 && noon.dusk == 0 && noon.night == 0)
    let dusk = SceneTimeOfDay.weights(hour: 17.0)
    #expect(dusk.afternoon > 0 && dusk.dusk > 0 && dusk.night == 0)
    #expect(abs(dusk.afternoon + dusk.dusk + dusk.night - 1.0) < 0.001)
    let evening = SceneTimeOfDay.weights(hour: 20.25)
    #expect(evening.dusk > 0 && evening.night > 0 && evening.afternoon == 0)
    let night = SceneTimeOfDay.weights(hour: 21.0)
    #expect(night.night == 1 && night.afternoon == 0 && night.dusk == 0)
    #expect(SceneTimeOfDay.weights(hour: 2.0).night == 1)
    #expect(SceneTimeOfDay.weights(hour: 6.0).afternoon > 0 && SceneTimeOfDay.weights(hour: 6.0).night > 0)
    #expect(SceneTimeOfDay.weights(hour: 27.0) == SceneTimeOfDay.weights(hour: 3.0))
    // 资源定位：仓库 resources/scenes/sunlit-study 下四份资源齐全（App 打包后同结构）
    let dir = IllustratedSceneAssets.locateDirectory()
    #expect(dir != nil)
    if let dir = dir {
      let fm = FileManager.default
      for f in [IllustratedSceneAssets.afternoonFile, IllustratedSceneAssets.duskFile,
                IllustratedSceneAssets.nightFile, IllustratedSceneAssets.catFile] {
        #expect(fm.fileExists(atPath: dir.appendingPathComponent(f).path))
      }
    }
  }

  @Test func rendererUsesIllustratedArtWhenAssetsPresent() throws {
    let r = try SceneRenderer()
    if IllustratedSceneAssets.locateDirectory() != nil {
      #expect(r.metrics.artMode == "illustrated")
      #expect(r.snapshotOK == false) // 尚未 snapshot
      let s = try #require(r.snapshot(time: sceneStudyGoldenTime, state: SceneState()))
      #expect(s.width == 1600 && s.height == 1000)
      #expect(r.snapshotOK)
    }
  }

  @Test func rendererSnapshotGoldenFrameWarmNonBlankAndAnimated() throws {
    let r = try SceneRenderer()
    let day = SceneState()
    let golden = try #require(r.snapshot(time: sceneStudyGoldenTime, state: day))
    #expect(golden.width == 1600 && golden.height == 1000)
    #expect(golden.meanLuma > 0.50 && golden.meanLuma < 0.93)
    #expect(golden.stdLuma > 0.05)
    // t=10 与 t=14 画面不同（窗帘/云/蒸汽/粒子有动态）
    let later = try #require(r.snapshot(time: 14.0, state: day))
    #expect(abs(later.meanLuma - golden.meanLuma) < 0.05)
    #expect(imagesDiffer(golden.image, later.image))
    // 傍晚变体（18:00–06:00）更暗更暖
    var evening = SceneState()
    evening.localHour = 21.0
    let eve = try #require(r.snapshot(time: sceneStudyGoldenTime, state: evening))
    #expect(eve.meanLuma < golden.meanLuma - 0.01)
    // 番茄钟专注 + Agent 工作中：亮度下降、速度变慢
    var focus = SceneState()
    focus.pomodoroPhase = .focus
    focus.agentPhase = .thinking
    let f = try #require(r.snapshot(time: sceneStudyGoldenTime, state: focus))
    #expect(f.meanLuma < golden.meanLuma - 0.01)
    #expect(r.metrics.snapshotOk)
    #expect(r.tier == .s0)
  }

  @Test func reduceMotionRendererFreezesWithoutParticles() throws {
    let r = try SceneRenderer(reduceMotion: true)
    #expect(r.tier == .s3)
    #expect(r.metrics.fps == 0)
    var s = SceneState()
    s.reduceMotion = true
    let a = try #require(r.snapshot(time: sceneStudyGoldenTime, state: s))
    let b = try #require(r.snapshot(time: sceneStudyGoldenTime, state: s))
    #expect(a.meanLuma == b.meanLuma)
    #expect(!(r.metrics.foregroundVisible))
  }

  @Test func legacyCoreAnimationStillBuildsForSakura() {
    let sakura = WallpaperTheme.find("sakura-dawn")
    let v = CoreAnimationWallpaperBackground(frame: NSRect(x: 0, y: 0, width: 640, height: 400), theme: sakura)
    #expect(v.isBuilt)
    #expect(v.animatedLayerCount > 0)
    #expect(v.isOpaque)
    v.setPlaybackSpeed(0)
    #expect(v.playbackSpeed == 0)
    v.destroy()
    #expect(!v.isBuilt)
  }

  private func imagesDiffer(_ a: CGImage, _ b: CGImage) -> Bool {
    let w = 200
    let h = 125
    guard let da = pixels(a, w: w, h: h), let db = pixels(b, w: w, h: h) else { return true }
    var diff = 0
    for i in 0..<da.count where abs(Int(da[i]) - Int(db[i])) > 8 { diff += 1 }
    return diff > 40
  }

  private func pixels(_ img: CGImage, w: Int, h: Int) -> [UInt8]? {
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    guard let d = ctx.data else { return nil }
    return Array(UnsafeBufferPointer(start: d.assumingMemoryBound(to: UInt8.self), count: w * h * 4))
  }
}
