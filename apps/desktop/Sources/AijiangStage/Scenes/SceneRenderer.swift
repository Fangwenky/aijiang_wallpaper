import Foundation
import Metal
import QuartzCore
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import AppKit

struct SceneUniforms {
  var resolution: SIMD2<Float>
  var time: Float
  var aspect: Float
  var state0: SIMD4<Float> // agentWork, waitMix, focusMix, eveningMix
  var state1: SIMD4<Float> // doneAge, errorAge, levelupAge, breakMix
  var state2: SIMD4<Float> // snowGain, satMix, rippleHarm, globalDim
  var cam: SIMD4<Float>    // camU, camV, breath, grainFlag
  var anchor: SIMD4<Float> // ax, ay, poolRx, poolRy
  var misc: SIMD4<Float>   // octaveScale, particleMix, sparkAge, spare
}

struct SpriteUniforms {
  var rect: SIMD4<Float>
  var params: SIMD4<Float>
  var motion: SIMD4<Float>
}

struct GPUParticle {
  var a: SIMD4<Float> // baseU, baseV, sizePx, seed
  var b: SIMD4<Float> // speed, alpha, phase, kind
}

struct SceneSnapshot {
  let image: CGImage
  let meanLuma: Double
  let stdLuma: Double
  let width: Int
  let height: Int
}

struct SceneMetrics {
  var sceneID: String = sceneStudyID
  var engine: String = "metal"
  var tier: String = "S0"
  var renderScale: Double = 0
  var renderWidth: Int = 0
  var renderHeight: Int = 0
  var drawableWidth: Int = 0
  var drawableHeight: Int = 0
  var fps: Int = 0
  var drawCalls: Int = 0
  var particles: Int = 0
  var gpuMsAvg: Double = 0
  var gpuMsP95: Double = 0
  /// 渲染队列每帧 CPU 毫秒与折算每秒 CPU 毫秒（绝对口径，ADR-0016）
  var cpuMsPerFrame: Double = 0
  var cpuMsPerSec: Double = 0
  var frames: Int = 0
  var snapshotOk: Bool = false
  var foregroundVisible: Bool = false
  var artMode: String = "procedural"
}

/// 暖阳书房原生 Metal 场景渲染器：单个全屏场景 pass 直接编码到 CAMetalLayer drawable（renderScale 渲染尺寸，
/// ≤3.2MP）+ 烘焙贴图平面 + GPU 实例粒子 + 舞台贴花 + 乘法 overlay；无离屏纹理、无 post pass、无 blur、无 MSAA/深度。
/// 线程模型：创建/销毁在主线程；所有每帧工作与状态平滑在专用串行队列，无逐帧堆分配。
final class SceneRenderer {
  enum InitError: Error, CustomStringConvertible {
    case noDevice, noQueue, shaderCompile(String), pipeline(String)
    var description: String {
      switch self {
      case .noDevice: return "no-metal-device"
      case .noQueue: return "no-command-queue"
      case .shaderCompile(let m): return "shader-compile: \(m)"
      case .pipeline(let m): return "pipeline: \(m)"
      }
    }
  }

  let device: MTLDevice
  private let commandQueue: MTLCommandQueue
  private let pipelineScene: MTLRenderPipelineState
  private let pipelineSceneIllustrated: MTLRenderPipelineState?
  private let pipelineSprite: MTLRenderPipelineState
  private let pipelineDecal: MTLRenderPipelineState
  private let pipelineDecalIllustrated: MTLRenderPipelineState?
  private let illustratedArt: IllustratedSceneAssets.Textures?
  private let useIllustrated: Bool
  private let pipelineParticleAdd: MTLRenderPipelineState
  private let pipelineParticleAlpha: MTLRenderPipelineState
  private let pipelineOverlay: MTLRenderPipelineState
  private let sampler: MTLSamplerState
  private let sprites: [BakedSprite]
  private let spriteFront: [BakedSprite]
  private let spriteBack: [BakedSprite]
  private let particleBuffer: MTLBuffer
  private let uniformBuffers: [MTLBuffer]
  private let spriteBuffers: [MTLBuffer]
  private let dustCountBase = StudyPalette.dustCount
  private let petalCountBase = StudyPalette.petalCount
  private let sparkCountBase = StudyPalette.sparkCount
  private let preview: Bool
  private let fixedTime: Double?
  private let forcedTier: SceneQualityTier?
  private let reduceMotion: Bool
  private let renderQueue = DispatchQueue(label: "ai.aijiang.scene.render", qos: .userInitiated)
  private let lock = NSLock()

  // MARK: queue-local state
  private var attachedLayer: CAMetalLayer?
  private var drawableSizePx = CGSize(width: 0, height: 0)
  private var timer: DispatchSourceTimer?
  private var timerFPS = 0
  private var lastTick: CFTimeInterval = 0
  private var time: Double = 0
  private var speedQ: Double = 1.0
  private var tierQ: SceneQualityTier
  private var lastTierChange: CFTimeInterval = 0
  private var needsSingleRender = true
  private var frameCount = 0
  private var gpuSamples: [Double] = []
  private var pendingGpuMs: [Double] = []
  private var cpuSamples: [Double] = []
  private var pendingCpuMs: [Double] = []
  private var lastCompletionAt: CFTimeInterval = 0
  private var scenePassDesc: MTLRenderPassDescriptor?
  private var scaledW = 0
  private var scaledH = 0
  private var anchorQ = SIMD2<Float>(0.78, 0.925)

  // smoothed state values
  private var curWork: Double = 0
  private var curWait: Double = 0
  private var curFocus: Double = 0
  private var curBreak: Double = 0
  private var curEvening: Double = 0
  private var curDusk: Float = 0
  private var curNight: Float = 0
  private var tgtDusk: Float = 0
  private var tgtNight: Float = 0
  private var tgtWork: Double = 0
  private var tgtWait: Double = 0
  private var tgtFocus: Double = 0
  private var tgtBreak: Double = 0
  private var tgtEvening: Double = 0
  private var curState = SceneState()
  private var doneAt: CFTimeInterval?
  private var errorAt: CFTimeInterval?
  private var levelupAt: CFTimeInterval?
  private var pulseActive = false

  // public metrics (lock-protected copies)
  private var _metrics = SceneMetrics()
  private var _speed: Double = 1.0
  private var _tier: SceneQualityTier = .s0
  private var _snapshotOk = false

  var onTierChanged: ((SceneQualityTier) -> Void)?
  var log: ((String, [String: Any]) -> Void)?

  init(preview: Bool = false, forcedTier: SceneQualityTier? = nil, fixedTime: Double? = nil, reduceMotion: Bool = false) throws {
    guard let device = MTLCreateSystemDefaultDevice() else { throw InitError.noDevice }
    guard let queue = device.makeCommandQueue() else { throw InitError.noQueue }
    self.device = device
    self.commandQueue = queue
    self.preview = preview
    self.fixedTime = fixedTime
    self.forcedTier = forcedTier
    self.reduceMotion = reduceMotion
    let tier = forcedTier ?? .s0
    self.tierQ = tier
    self._tier = tier
    let library: MTLLibrary
    do {
      library = try device.makeLibrary(source: SceneShaders.source(), options: nil)
    } catch {
      throw InitError.shaderCompile(String(describing: error))
    }
    func makePipeline(vertex: String, fragment: String, blending: Bool, additive: Bool = false) throws -> MTLRenderPipelineState {
      let d = MTLRenderPipelineDescriptor()
      d.vertexFunction = library.makeFunction(name: vertex)
      d.fragmentFunction = library.makeFunction(name: fragment)
      let ca = d.colorAttachments[0]!
      ca.pixelFormat = .bgra8Unorm
      if blending {
        ca.isBlendingEnabled = true
        ca.rgbBlendOperation = .add
        ca.alphaBlendOperation = .add
        ca.sourceRGBBlendFactor = .one
        ca.destinationRGBBlendFactor = additive ? .one : .oneMinusSourceAlpha
        ca.sourceAlphaBlendFactor = .one
        ca.destinationAlphaBlendFactor = additive ? .one : .oneMinusSourceAlpha
      }
      do { return try device.makeRenderPipelineState(descriptor: d) } catch {
        throw InitError.pipeline("\(vertex)/\(fragment): \(error)")
      }
    }
    let loadedArt = IllustratedSceneAssets.load(device: device)
    self.illustratedArt = loadedArt
    self.useIllustrated = loadedArt != nil
    if loadedArt != nil {
      self.pipelineSceneIllustrated = try makePipeline(vertex: "fullscreenVertex", fragment: "sceneIllustrated", blending: false)
      self.pipelineDecalIllustrated = try makePipeline(vertex: "fullscreenVertex", fragment: "stageDecalIllustrated", blending: true)
      self.pipelineScene = try makePipeline(vertex: "fullscreenVertex", fragment: "sceneStudy", blending: false)
    } else {
      self.pipelineSceneIllustrated = nil
      self.pipelineDecalIllustrated = nil
      self.pipelineScene = try makePipeline(vertex: "fullscreenVertex", fragment: "sceneStudy", blending: false)
    }
    self.pipelineSprite = try makePipeline(vertex: "spriteVertex", fragment: "spriteFragment", blending: true)
    self.pipelineDecal = try makePipeline(vertex: "fullscreenVertex", fragment: "stageDecalStudy", blending: true)
    self.pipelineParticleAdd = try makePipeline(vertex: "particleVertex", fragment: "particleFragment", blending: true, additive: true)
    self.pipelineParticleAlpha = try makePipeline(vertex: "particleVertex", fragment: "particleFragment", blending: true)
    func makeOverlayPipeline() throws -> MTLRenderPipelineState {
      let d = MTLRenderPipelineDescriptor()
      d.vertexFunction = library.makeFunction(name: "fullscreenVertex")
      d.fragmentFunction = library.makeFunction(name: "overlayStudy")
      let ca = d.colorAttachments[0]!
      ca.pixelFormat = .bgra8Unorm
      ca.isBlendingEnabled = true
      ca.rgbBlendOperation = .add
      ca.alphaBlendOperation = .add
      ca.sourceRGBBlendFactor = .zero
      ca.destinationRGBBlendFactor = .sourceColor
      ca.sourceAlphaBlendFactor = .zero
      ca.destinationAlphaBlendFactor = .one
      do { return try device.makeRenderPipelineState(descriptor: d) } catch {
        throw InitError.pipeline("fullscreenVertex/overlayStudy: \(error)")
      }
    }
    self.pipelineOverlay = try makeOverlayPipeline()

    let sd = MTLSamplerDescriptor()
    sd.minFilter = .linear
    sd.magFilter = .linear
    sd.sAddressMode = .clampToEdge
    sd.tAddressMode = .clampToEdge
    sd.normalizedCoordinates = true
    guard let samp = device.makeSamplerState(descriptor: sd) else { throw InitError.pipeline("sampler") }
    self.sampler = samp

    if let art = loadedArt {
      // illustrated mode: single AI-painted cat sprite (breathing + tail sway) over the painted room
      let cat = BakedSprite(id: "illustrated-cat", texture: art.cat, rect: IllustratedSceneLayout.catRect,
                            depth: 0.2, brightness: 1.0, motion: IllustratedSceneLayout.catMotion, rows: 8)
      self.sprites = [cat]
      self.spriteFront = []
      self.spriteBack = [cat]
    } else {
      let baked = ProceduralSprites.bakeAll(device: device)
      self.sprites = baked
      self.spriteFront = baked.filter { $0.id.hasPrefix("foreground") }
      self.spriteBack = baked.filter { !$0.id.hasPrefix("foreground") }
    }

    // static particle buffer: dust, petals, sparks
    var particles: [GPUParticle] = []
    var rng = Self.SplitMix(seed: 0x5EED2026)
    for _ in 0..<StudyPalette.dustCount {
      let u = Float(rng.range(0.07, 0.78))
      let v = Float(rng.range(0.14, 0.86))
      let size = Float(rng.range(1.0, 2.2))
      let seed = Float(rng.next())
      let alpha = Float(rng.range(0.20, 0.50))
      let phase = Float(rng.range(0.0, 6.2831853))
      particles.append(GPUParticle(a: SIMD4(u, v, size, seed), b: SIMD4(0, alpha, phase, 0)))
    }
    for _ in 0..<StudyPalette.petalCount {
      let u = Float(rng.range(0.0, 1.0))
      let v = Float(rng.range(0.0, 1.0))
      let size = Float(rng.range(5.0, 8.5))
      let seed = Float(rng.next())
      let alpha = Float(rng.range(0.45, 0.72))
      let phase = Float(rng.range(0.0, 6.2831853))
      let speed = Float(rng.range(10.0, 18.0))
      particles.append(GPUParticle(a: SIMD4(u, v, size, seed), b: SIMD4(speed, alpha, phase, 1)))
    }
    for _ in 0..<StudyPalette.sparkCount {
      let seed = Float(rng.next())
      let size = Float(rng.range(1.5, 2.5))
      let alpha = Float(rng.range(0.55, 0.75))
      let angle = Float(rng.range(0.0, 6.2831853))
      particles.append(GPUParticle(a: SIMD4(0, 0, size, seed), b: SIMD4(0, alpha, angle, 6)))
    }
    guard let pbuf = device.makeBuffer(bytes: particles, length: particles.count * MemoryLayout<GPUParticle>.stride, options: .storageModeShared) else {
      throw InitError.pipeline("particle-buffer")
    }
    self.particleBuffer = pbuf
    var ubs: [MTLBuffer] = []
    var sbs: [MTLBuffer] = []
    for _ in 0..<3 {
      guard let ub = device.makeBuffer(length: MemoryLayout<SceneUniforms>.stride, options: .storageModeShared),
            let sb = device.makeBuffer(length: MemoryLayout<SpriteUniforms>.stride * 20, options: .storageModeShared) else {
        throw InitError.pipeline("uniform-buffer")
      }
      ubs.append(ub)
      sbs.append(sb)
    }
    self.uniformBuffers = ubs
    self.spriteBuffers = sbs
    if reduceMotion {
      self.tierQ = .s3
      self._tier = .s3
    }
    self._metrics = SceneMetrics(tier: self.tierQ.rawValue, fps: self.tierQ.fps)
    self._metrics.artMode = self.useIllustrated ? "illustrated" : "procedural"
  }

  private struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> Double {
      state &+= 0x9E3779B97F4A7C15
      var z = state
      z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
      z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
      z = z ^ (z >> 31)
      return Double(z >> 11) / Double(1 << 53)
    }
    mutating func range(_ a: Double, _ b: Double) -> Double { a + (b - a) * next() }
  }

  // MARK: - public API (main thread)

  var playbackSpeed: Double {
    lock.lock(); defer { lock.unlock() }
    return _speed
  }

  var tier: SceneQualityTier {
    lock.lock(); defer { lock.unlock() }
    return _tier
  }

  var metrics: SceneMetrics {
    lock.lock(); defer { lock.unlock() }
    return _metrics
  }

  var renderScale: Double { metrics.renderScale }

  var snapshotOK: Bool {
    lock.lock(); defer { lock.unlock() }
    return _snapshotOk
  }

  func attach(layer: CAMetalLayer) {
    layer.device = device
    layer.pixelFormat = .bgra8Unorm
    layer.isOpaque = true
    layer.framebufferOnly = true
    layer.maximumDrawableCount = 3
    layer.contentsGravity = .resize
    layer.presentsWithTransaction = false
    layer.displaySyncEnabled = false
    layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
    renderQueue.async { [weak self] in
      guard let self = self else { return }
      self.attachedLayer = layer
      self.needsSingleRender = true
      self.updateTimer()
    }
  }

  func setDrawableSize(_ size: CGSize) {
    renderQueue.async { [weak self] in
      guard let self = self else { return }
      let w = max(2, size.width.rounded())
      let h = max(2, size.height.rounded())
      if self.drawableSizePx != CGSize(width: w, height: h) {
        self.drawableSizePx = CGSize(width: w, height: h)
        self.attachedLayer?.drawableSize = self.drawableSizePx
        self.needsSingleRender = true
        self.renderSingleIfNeeded()
      }
    }
  }

  func setPlaybackSpeed(_ speed: Double) {
    let s = max(0.0, min(2.0, speed))
    lock.lock(); _speed = s; lock.unlock()
    renderQueue.async { [weak self] in
      guard let self = self else { return }
      self.speedQ = s
      if s > 0 { self.lastTick = 0 }
      self.needsSingleRender = true
      self.updateTimer()
    }
  }

  func setStageAnchor(x: Float, y: Float) {
    let a = SIMD2<Float>(x, y)
    renderQueue.async { [weak self] in
      guard let self = self else { return }
      self.anchorQ = a
      if self.timer == nil { self.renderSingleIfNeeded() }
    }
  }

  func applyState(_ state: SceneState) {
    renderQueue.async { [weak self] in
      guard let self = self else { return }
      let oldReduce = self.curState.reduceMotion
      self.curState = state
      self.tgtWork = (state.agentPhase == .thinking || state.agentPhase == .runningTool) ? 1.0 : 0.0
      self.tgtWait = state.agentPhase == .waitingApproval ? 1.0 : 0.0
      self.tgtFocus = state.pomodoroPhase == .focus ? 1.0 : 0.0
      self.tgtBreak = state.pomodoroPhase == .rest ? 1.0 : 0.0
      let h = state.localHour
      let evening = (h >= 18.0 || h < 6.0) ? 1.0 : 0.0
      self.tgtEvening = evening
      let weights = SceneTimeOfDay.weights(hour: h)
      self.tgtDusk = weights.dusk
      self.tgtNight = weights.night
      if oldReduce != state.reduceMotion {
        self.needsSingleRender = true
        self.updateTimer()
      } else if self.timer == nil {
        self.renderSingleIfNeeded()
      }
    }
  }

  func triggerPulse(_ kind: ScenePulseKind) {
    renderQueue.async { [weak self] in
      guard let self = self else { return }
      let now = CACurrentMediaTime()
      switch kind {
      case .agentDone: self.doneAt = now; self.pulseActive = true
      case .agentError: self.errorAt = now; self.pulseActive = true
      case .levelUp: self.levelupAt = now; self.pulseActive = true
      }
      self.needsSingleRender = true
      if self.timer == nil { self.renderSingleIfNeeded() }
    }
  }

  func setForcedTier(_ tier: SceneQualityTier?) {
    renderQueue.async { [weak self] in
      guard let self = self else { return }
      let t = tier ?? self.forcedTier ?? .s0
      self.tierQ = self.reduceMotion ? .s3 : t
      self.updatePublicTier()
      self.needsSingleRender = true
      self.updateTimer()
    }
  }

  /// 离屏渲染指定时间/状态的静帧（1600×1000 逻辑基准，与 live 同一着色器与后期）。
  func snapshot(time t: Double, state: SceneState, width: Int = 1600, height: Int = 1000) -> SceneSnapshot? {
    var result: SceneSnapshot?
    renderQueue.sync {
      result = self.renderSnapshotLocked(time: t, state: state, width: width, height: height)
    }
    if let r = result {
      lock.lock(); _snapshotOk = true; _metrics.snapshotOk = true; lock.unlock()
      _ = r
    }
    return result
  }

  func stop() {
    renderQueue.async { [weak self] in
      guard let self = self else { return }
      self.timer?.cancel()
      self.timer = nil
      self.timerFPS = 0
      self.attachedLayer = nil
      self.scenePassDesc = nil
    }
  }

  // MARK: - render loop (queue only)

  private func updatePublicTier() {
    lock.lock()
    _tier = tierQ
    _metrics.tier = tierQ.rawValue
    _metrics.fps = effectiveFPS()
    lock.unlock()
  }

  private var effectiveMaxPixels: Double {
    if preview { return 450_000 }
    return tierQ.maxPixels
  }

  private func effectiveFPS() -> Int {
    if reduceMotion || curState.reduceMotion { return 0 }
    if tierQ == .s3 { return 0 }
    if preview { return 24 }
    return tierQ.fps
  }

  private func shouldAnimate() -> Bool {
    guard attachedLayer != nil else { return false }
    guard fixedTime == nil else { return false }
    guard !reduceMotion && !curState.reduceMotion else { return false }
    guard tierQ != .s3 else { return false }
    return speedQ > 0 && effectiveFPS() > 0
  }

  private func updateTimer() {
    if shouldAnimate() {
      let fps = effectiveFPS()
      if timer == nil {
        let t = DispatchSource.makeTimerSource(queue: renderQueue)
        let interval = Int((1_000_000_000.0 / Double(max(1, fps))).rounded())
        t.schedule(deadline: .now() + .milliseconds(8), repeating: .nanoseconds(interval), leeway: .milliseconds(1))
        t.setEventHandler { [weak self] in self?.tick() }
        timer = t
        timerFPS = fps
        lastTick = 0
        t.resume()
      } else if timerFPS != fps {
        let interval = Int((1_000_000_000.0 / Double(max(1, fps))).rounded())
        timer?.schedule(deadline: .now(), repeating: .nanoseconds(interval), leeway: .milliseconds(1))
        timerFPS = fps
      }
      lock.lock(); _metrics.fps = fps; lock.unlock()
    } else {
      timer?.cancel()
      timer = nil
      timerFPS = 0
      if needsSingleRender {
        needsSingleRender = false
        if fixedTime != nil { time = fixedTime ?? 0 }
        if reduceMotion || curState.reduceMotion { time = sceneStudyStillTime }
        if tierQ == .s3 && fixedTime == nil && !reduceMotion && !curState.reduceMotion { time = sceneStudyStillTime }
        renderFrame()
      }
    }
  }

  private func renderSingleIfNeeded() {
    guard !shouldAnimate(), attachedLayer != nil else { return }
    if fixedTime != nil { time = fixedTime ?? 0 }
    if reduceMotion || curState.reduceMotion { time = sceneStudyStillTime }
    if tierQ == .s3 && fixedTime == nil { time = sceneStudyStillTime }
    renderFrame()
    needsSingleRender = false
  }

  private func tick() {
    let now = CACurrentMediaTime()
    if lastTick == 0 { lastTick = now; if lastTierChange == 0 { lastTierChange = now } }
    let dt = min(max(now - lastTick, 0.0), 0.12)
    lastTick = now
    advance(dt: dt)
    // 实测本帧渲染线程 CPU 时间（绝对口径）：用于按 ms/s 预算自适应降档
    let cpuStart = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
    renderFrame()
    let cpuNs = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) &- cpuStart
    pendingCpuMs.append(Double(cpuNs) / 1_000_000.0)
    drainCompletedGPU()
  }

  private func advance(dt: Double) {
    let k = 1.0 - exp(-dt / 0.5)
    curWork += (tgtWork - curWork) * k
    curWait += (tgtWait - curWait) * k
    curFocus += (tgtFocus - curFocus) * k
    curBreak += (tgtBreak - curBreak) * k
    curEvening += (tgtEvening - curEvening) * k
    curDusk += (tgtDusk - curDusk) * Float(k)
    curNight += (tgtNight - curNight) * Float(k)
    let timeScale = (1.0 + 0.12 * curWork) * (1.0 - 0.38 * curFocus) * (1.0 - 0.15 * curEvening)
    time += dt * speedQ * timeScale
  }

  private func makeUniforms(resolution: SIMD2<Float>, time t: Double, work: Double, wait: Double,
                            focus: Double, evening: Double, brk: Double,
                            doneAge: Double, errorAge: Double, levelupAge: Double,
                            density: Float, dim: Double, sparkAge: Double,
                            dusk: Float = 0, night: Float = 0) -> SceneUniforms {
    // illustrated mode: time-of-day lighting comes from the painted variants; procedural fallback keeps binary evening grade
    let gradeEvening = useIllustrated ? 0.0 : evening
    let camX: Float = useIllustrated ? dusk : 0
    let camY: Float = useIllustrated ? night : 0
    var u = SceneUniforms(
      resolution: resolution,
      time: Float(t),
      aspect: Float(resolution.x / max(1, resolution.y)),
      state0: SIMD4<Float>(Float(work), Float(wait), Float(focus), Float(gradeEvening)),
      state1: SIMD4<Float>(Float(doneAge), Float(errorAge), Float(levelupAge), Float(brk)),
      state2: SIMD4<Float>(1.0, Float(-0.06 * focus + 0.04 * brk), 1.0, Float(dim)),
      cam: SIMD4<Float>(camX, camY, 0, tierQ.grain ? 1.0 : 0.0),
      anchor: SIMD4<Float>(anchorQ.x, anchorQ.y, 0.20, 0.045),
      misc: SIMD4<Float>(tierQ.octaveScale, density, Float(sparkAge), 0)
    )
    u.cam.w = (tierQ.grain && !preview) ? 1.0 : 0.0
    return u
  }

  private func currentAges(now: CFTimeInterval) -> (done: Double, error: Double, levelup: Double, dim: Double, spark: Double) {
    var doneAge = -1.0, errorAge = -1.0, levelupAge = -1.0
    if let t0 = doneAt { let a = now - t0; if a < 1.5 { doneAge = a } else { doneAt = nil } }
    if let t0 = errorAt { let a = now - t0; if a < 2.0 { errorAge = a } else { errorAt = nil } }
    if let t0 = levelupAt { let a = now - t0; if a < 1.5 { levelupAge = a } else { levelupAt = nil } }
    var errorDim = 1.0
    if errorAge >= 0 {
      if errorAge < 0.8 {
        errorDim = 0.90
      } else {
        let x = min(1.0, (errorAge - 0.8) / 1.2)
        errorDim = 0.90 + 0.10 * (1.0 - pow(1.0 - x, 3.0))
      }
    }
    let dim = (1.0 - 0.10 * curFocus) * (1.0 + 0.06 * curBreak) * errorDim
    var sparkAge = -1.0
    if doneAge >= 0 && doneAge < 1.2 { sparkAge = doneAge }
    else if levelupAge >= 0 && levelupAge < 1.2 { sparkAge = levelupAge }
    return (doneAge, errorAge, levelupAge, dim, sparkAge)
  }

  private func particleDensity() -> Float {
    var d = Float(tierQ.particleScale)
    if preview { d *= 0.5 }
    d *= Float(1.0 - 0.45 * curFocus)
    return max(0.0, min(1.0, d))
  }

  private func renderFrame() {
    guard let layer = attachedLayer else { return }
    var dw = Int(drawableSizePx.width)
    var dh = Int(drawableSizePx.height)
    if dw < 2 || dh < 2 {
      let ds = layer.drawableSize
      dw = Int(ds.width); dh = Int(ds.height)
    }
    guard dw >= 2, dh >= 2 else { needsSingleRender = true; return }
    let scale = SceneQualityPolicy.renderScale(maxPixels: effectiveMaxPixels, backingWidth: Double(dw), backingHeight: Double(dh))
    let ow = max(2, Int((Double(dw) * scale).rounded()))
    let oh = max(2, Int((Double(dh) * scale).rounded()))
    // single pass draws directly into the layer drawable at renderScale; Core Animation
    // composites it to the full backing size, keeping pixels within the S0-S2 budget.
    let target = CGSize(width: ow, height: oh)
    if layer.drawableSize != target {
      layer.drawableSize = target
      drawableSizePx = CGSize(width: dw, height: dh)
    }
    guard let drawable = layer.nextDrawable() else { return }

    let now = CACurrentMediaTime()
    let ages = currentAges(now: now)
    let density = particleDensity()
    let uniforms = makeUniforms(
      resolution: SIMD2<Float>(Float(ow), Float(oh)), time: time,
      work: curWork, wait: curWait, focus: curFocus, evening: curEvening, brk: curBreak,
      doneAge: ages.done, errorAge: ages.error, levelupAge: ages.levelup,
      density: density, dim: ages.dim, sparkAge: ages.spark,
      dusk: curDusk, night: curNight)

    guard let cb = commandQueue.makeCommandBuffer() else { return }
    // ring-buffered uniform blocks: avoids per-sprite setVertexBytes copies
    let ring = frameCount % uniformBuffers.count
    let uBuf = uniformBuffers[ring]
    let sBuf = spriteBuffers[ring]
    var uc = uniforms
    uc.resolution = SIMD2<Float>(Float(ow), Float(oh))
    uc.aspect = Float(ow) / Float(max(1, oh))
    uBuf.contents().copyMemory(from: &uc, byteCount: MemoryLayout<SceneUniforms>.stride)
    // single scene pass: scene → sprites → decals → particles → foreground → overlay
    if scenePassDesc == nil { scenePassDesc = MTLRenderPassDescriptor() }
    let sd = scenePassDesc!
    sd.colorAttachments[0].texture = drawable.texture
    sd.colorAttachments[0].loadAction = .clear
    sd.colorAttachments[0].storeAction = .store
    sd.colorAttachments[0].clearColor = MTLClearColor(red: 1.0, green: 0.95, blue: 0.88, alpha: 1.0)
    var draws = 0
    if let enc = cb.makeRenderCommandEncoder(descriptor: sd) {
      draws = encodeScene(enc, uniformBuffer: uBuf, spriteBuffer: sBuf, resolution: SIMD2<Float>(Float(ow), Float(oh)), density: density,
                          foreground: tierQ.foregroundVisible && !preview && !reduceMotion && !curState.reduceMotion)
      enc.endEncoding()
    }
    cb.present(drawable)
    cb.addCompletedHandler { [weak self] buffer in
      let gpuMs = (buffer.gpuEndTime - buffer.gpuStartTime) * 1000.0
      guard gpuMs > 0 && gpuMs < 70, let self = self else { return }
      self.lock.lock()
      self.pendingGpuMs.append(gpuMs)
      if self.pendingGpuMs.count > 120 { self.pendingGpuMs.removeFirst(self.pendingGpuMs.count - 120) }
      self.lock.unlock()
    }
    cb.commit()
    frameCount += 1
    scaledW = ow
    scaledH = oh
    lock.lock()
    _metrics.renderScale = Double(ow) / Double(dw)
    _metrics.renderWidth = ow
    _metrics.renderHeight = oh
    _metrics.drawableWidth = dw
    _metrics.drawableHeight = dh
    _metrics.frames = frameCount
    _metrics.drawCalls = draws
    _metrics.particles = Int(Float(dustCountBase + petalCountBase) * density) + sparkCountBase
    _metrics.foregroundVisible = tierQ.foregroundVisible && !preview
    _metrics.fps = effectiveFPS()
    lock.unlock()
  }

  private func encodeScene(_ enc: MTLRenderCommandEncoder, uniformBuffer: MTLBuffer, spriteBuffer: MTLBuffer,
                           resolution: SIMD2<Float>, density: Float, foreground: Bool) -> Int {
    let stride = MemoryLayout<SpriteUniforms>.stride
    let raw = spriteBuffer.contents()
    var draws = 0
    enc.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(resolution.x), height: Double(resolution.y), znear: 0, zfar: 1))
    // shared bindings: scene uniforms for fragment(0)/vertex(1)/fragment(1), sampler once
    enc.setFragmentBuffer(uniformBuffer, offset: 0, index: 0)
    enc.setVertexBuffer(uniformBuffer, offset: 0, index: 1)
    enc.setFragmentBuffer(uniformBuffer, offset: 0, index: 1)
    enc.setFragmentSamplerState(sampler, index: 0)
    let illustrated = useIllustrated && pipelineSceneIllustrated != nil && illustratedArt != nil
    var slot = 0
    let drawSpriteList: ([BakedSprite]) -> Void = { list in
      enc.setRenderPipelineState(self.pipelineSprite)
      for s in list {
        var su = SpriteUniforms(rect: s.rect, params: SIMD4<Float>(s.depth, s.brightness, 0, 0), motion: s.motion)
        memcpy(raw.advanced(by: slot * stride), &su, stride)
        enc.setVertexBuffer(spriteBuffer, offset: slot * stride, index: 0)
        enc.setFragmentTexture(s.texture, index: 0)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: (s.rows + 1) * 2, instanceCount: 1)
        slot += 1
        draws += 1
      }
    }
    let drawDecal: (MTLRenderPipelineState) -> Void = { pipeline in
      enc.setRenderPipelineState(pipeline)
      let decalY = max(0, Int((0.54 * Double(resolution.y)).rounded(.down)) - 1)
      enc.setScissorRect(MTLScissorRect(x: 0, y: decalY, width: Int(resolution.x), height: max(1, Int(resolution.y) - decalY)))
      enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
      enc.setScissorRect(MTLScissorRect(x: 0, y: 0, width: Int(resolution.x), height: Int(resolution.y)))
      draws += 1
    }
    // 1) fullscreen background: AI-painted illustration (3 time variants) or procedural fallback
    if illustrated, let ps = pipelineSceneIllustrated, let art = illustratedArt {
      enc.setRenderPipelineState(ps)
      enc.setFragmentTexture(art.afternoon, index: 0)
      enc.setFragmentTexture(art.dusk, index: 1)
      enc.setFragmentTexture(art.night, index: 2)
      enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
      draws += 1
      // 2) stage decals under the cat sprite (cat shadow / stage pool / floor shimmer / steam / ripple)
      if let pd = pipelineDecalIllustrated { drawDecal(pd) }
      // 3) AI-painted sleeping cat sprite (breathing + tail sway) over its decal shadow
      drawSpriteList(spriteBack)
    } else {
      enc.setRenderPipelineState(pipelineScene)
      enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
      draws += 1
      // 2) baked procedural sprites (behind stage)
      drawSpriteList(spriteBack)
      // 3) stage decals (rug / pool / shadow / rim / reflection / steam / ripple)
      drawDecal(pipelineDecal)
    }
    // 4) particles
    enc.setVertexBuffer(particleBuffer, offset: 0, index: 0)
    let dustN = min(dustCountBase, max(1, Int(Float(dustCountBase) * density)))
    let petalN = Int(Float(petalCountBase) * density)
    enc.setRenderPipelineState(pipelineParticleAdd)
    enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: dustN, baseInstance: 0)
    draws += 1
    if petalN > 0 {
      enc.setRenderPipelineState(pipelineParticleAlpha)
      enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: petalN, baseInstance: dustCountBase)
      draws += 1
    }
    enc.setRenderPipelineState(pipelineParticleAdd)
    // sparks drawn only when a pulse is active
    let now = CACurrentMediaTime()
    let ageDone = doneAt.map { now - $0 } ?? -1
    let ageLevel = levelupAt.map { now - $0 } ?? -1
    let sparkOn = (ageDone >= 0 && ageDone < 1.2) || (ageLevel >= 0 && ageLevel < 1.2)
    if sparkOn || pulseActive {
      enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: sparkCountBase, baseInstance: dustCountBase + petalCountBase)
      draws += 1
    }
    // 5) foreground sprites (procedural fallback only; hidden in preview / reduce-motion / S3)
    if foreground && !illustrated {
      drawSpriteList(spriteFront)
    }
    // 6) overlay: multiply scrims + vignette, grain + dither (same pass, no extra target)
    enc.setRenderPipelineState(pipelineOverlay)
    enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    draws += 1
    return draws
  }

  private func drainCompletedGPU() {
    lock.lock()
    let pending = pendingGpuMs
    pendingGpuMs.removeAll(keepingCapacity: true)
    lock.unlock()
    guard !pending.isEmpty else { return }
    // 3s 滑动窗口（按当前档位呈现帧率换算样本数；15fps → 45 帧）
    let windowCount = max(30, effectiveFPS() * 3)
    for gpuMs in pending {
      gpuSamples.append(gpuMs)
      if gpuSamples.count > windowCount { gpuSamples.removeFirst(gpuSamples.count - windowCount) }
    }
    lock.lock()
    let cpuPending = pendingCpuMs
    pendingCpuMs.removeAll(keepingCapacity: true)
    lock.unlock()
    for cpuMs in cpuPending {
      cpuSamples.append(cpuMs)
      if cpuSamples.count > windowCount { cpuSamples.removeFirst(cpuSamples.count - windowCount) }
    }
    let avg: Double
    let p95: Double
    if gpuSamples.isEmpty {
      avg = 0; p95 = 0
    } else {
      avg = gpuSamples.reduce(0, +) / Double(gpuSamples.count)
      let sorted = gpuSamples.sorted()
      p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
    }
    let cpuAvgFrame = cpuSamples.isEmpty ? 0 : cpuSamples.reduce(0, +) / Double(cpuSamples.count)
    let cpuPerSec = cpuAvgFrame * Double(max(0, effectiveFPS()))
    lock.lock()
    _metrics.gpuMsAvg = (avg * 1000).rounded() / 1000
    _metrics.gpuMsP95 = (p95 * 1000).rounded() / 1000
    _metrics.cpuMsPerFrame = (cpuAvgFrame * 1000).rounded() / 1000
    _metrics.cpuMsPerSec = (cpuPerSec * 10).rounded() / 10
    _metrics.frames = frameCount
    lock.unlock()
    let now = CACurrentMediaTime()
    if forcedTier == nil, gpuSamples.count >= 30, now - lastTierChange >= 10.0, !preview, tierQ != .s3,
       let next = SceneQualityPolicy.autoDowngrade(current: tierQ, gpuAvgMs: avg, secondsSinceLastChange: now - lastTierChange, cpuMsPerSec: cpuPerSec) {
      tierQ = next
      lastTierChange = now
      gpuSamples.removeAll(keepingCapacity: true)
      cpuSamples.removeAll(keepingCapacity: true)
      updatePublicTier()
      updateTimer()
      onTierChanged?(next)
      log?("scene-quality-changed", ["tier": next.rawValue, "gpuAvgMs": avg, "cpuMsPerSec": cpuPerSec, "reason": "auto-downgrade"])
    }
  }

  // MARK: - snapshot (offscreen, deterministic)

  private func renderSnapshotLocked(time t: Double, state: SceneState, width: Int, height: Int) -> SceneSnapshot? {
    let w = max(16, width), h = max(16, height)
    let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
    desc.usage = [.renderTarget, .shaderRead]
    desc.storageMode = .shared
    guard let sceneTex = device.makeTexture(descriptor: desc) else { return nil }

    let work = (state.agentPhase == .thinking || state.agentPhase == .runningTool) ? 1.0 : 0.0
    let wait = state.agentPhase == .waitingApproval ? 1.0 : 0.0
    let focus = state.pomodoroPhase == .focus ? 1.0 : 0.0
    let brk = state.pomodoroPhase == .rest ? 1.0 : 0.0
    let evening = (state.localHour >= 18.0 || state.localHour < 6.0) ? 1.0 : 0.0
    let weights = SceneTimeOfDay.weights(hour: state.localHour)
    let dim = (1.0 - 0.10 * focus) * (1.0 + 0.06 * brk)
    let density: Float = (preview || reduceMotion || state.reduceMotion) ? 0.0 : tierQ.particleScale
    let u = makeUniforms(resolution: SIMD2<Float>(Float(w), Float(h)), time: t,
                         work: work, wait: wait, focus: focus, evening: evening, brk: brk,
                         doneAge: -1, errorAge: -1, levelupAge: -1, density: density, dim: dim, sparkAge: -1,
                         dusk: weights.dusk, night: weights.night)
    guard let cb = commandQueue.makeCommandBuffer() else { return nil }
    let sd = MTLRenderPassDescriptor()
    sd.colorAttachments[0].texture = sceneTex
    sd.colorAttachments[0].loadAction = .clear
    sd.colorAttachments[0].storeAction = .store
    sd.colorAttachments[0].clearColor = MTLClearColor(red: 1.0, green: 0.95, blue: 0.88, alpha: 1.0)
    if let enc = cb.makeRenderCommandEncoder(descriptor: sd) {
      var uu = u
      uu.cam.w = tierQ.grain ? 1.0 : 0.0
      guard let ub = device.makeBuffer(length: MemoryLayout<SceneUniforms>.stride, options: .storageModeShared),
            let sb = device.makeBuffer(length: MemoryLayout<SpriteUniforms>.stride * 20, options: .storageModeShared) else { return nil }
      ub.contents().copyMemory(from: &uu, byteCount: MemoryLayout<SceneUniforms>.stride)
      _ = encodeScene(enc, uniformBuffer: ub, spriteBuffer: sb, resolution: SIMD2<Float>(Float(w), Float(h)), density: density,
                      foreground: tierQ.foregroundVisible && !preview && !reduceMotion && !state.reduceMotion)
      enc.endEncoding()
    }
    cb.commit()
    cb.waitUntilCompleted()

    var bytes = [UInt8](repeating: 0, count: w * h * 4)
    sceneTex.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
    guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
    let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
          let img = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                            space: cs, bitmapInfo: info, provider: provider, decode: nil,
                            shouldInterpolate: true, intent: .defaultIntent) else { return nil }
    // luminance stats (subsampled)
    var sum = 0.0, sum2 = 0.0, n = 0.0
    var i = 0
    let step = 4 * 37
    while i + 2 < bytes.count {
      let b = Double(bytes[i]) / 255.0, g = Double(bytes[i + 1]) / 255.0, r = Double(bytes[i + 2]) / 255.0
      let lum = 0.299 * r + 0.587 * g + 0.114 * b
      sum += lum; sum2 += lum * lum; n += 1
      i += step
    }
    let mean = n > 0 ? sum / n : 0
    let variance = n > 0 ? max(0, sum2 / n - mean * mean) : 0
    return SceneSnapshot(image: img, meanLuma: mean, stdLuma: sqrt(variance), width: w, height: h)
  }

  static func writePNG(_ image: CGImage, to url: URL) -> Bool {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
    CGImageDestinationAddImage(dest, image, nil)
    return CGImageDestinationFinalize(dest)
  }
}
