import Foundation

/// 场景状态（宿主 → 背景，按状态变化推送，不逐帧）。
enum SceneAgentPhase: String {
  case idle, thinking
  case runningTool = "running_tool"
  case waitingApproval = "waiting_approval"
  case done, error
}

enum ScenePomodoroPhase: String {
  case off, focus
  case rest = "break"
}

enum ScenePowerMode: String {
  case normal, battery, lowPower = "lowpower"
}

struct SceneState: Equatable {
  var localHour: Double = 14
  var agentPhase: SceneAgentPhase = .idle
  var pomodoroPhase: ScenePomodoroPhase = .off
  var activityId: String = "idle"
  var powerMode: ScenePowerMode = .normal
  var reduceMotion: Bool = false
  init() {}
}

enum ScenePulseKind {
  case agentDone, agentError, levelUp
}

/// 场景质量档位（§3.10）：S0 完整 / S1 均衡 / S2 省电 / S3 冻结。
enum SceneQualityTier: String, CaseIterable {
  case s0 = "S0"
  case s1 = "S1"
  case s2 = "S2"
  case s3 = "S3"

  var fps: Int {
    switch self {
    case .s0: return 30
    case .s1: return 24
    case .s2: return 15
    case .s3: return 0
    }
  }

  var maxPixels: Double {
    switch self {
    case .s0, .s3: return 3_200_000
    case .s1: return 2_400_000
    case .s2: return 1_200_000
    }
  }

  var octaveScale: Float {
    switch self {
    case .s0, .s3: return 1.0
    case .s1: return 0.75
    case .s2: return 0.5
    }
  }

  var particleScale: Float {
    switch self {
    case .s0, .s3: return 1.0
    case .s1: return 0.8
    case .s2: return 0.5
    }
  }

  var grain: Bool { self == .s0 }

  var alwaysFreeze: Bool { self == .s3 }

  var foregroundVisible: Bool { self != .s3 }

  /// 自动降档下一档（S0→S1→S2；S2 不再自动降，S3 为冻结态）。
  var degraded: SceneQualityTier? {
    switch self {
    case .s0: return .s1
    case .s1: return .s2
    default: return nil
    }
  }

  static func parse(_ raw: String?) -> SceneQualityTier? {
    guard let raw = raw?.uppercased() else { return nil }
    return SceneQualityTier(rawValue: raw)
  }
}

/// 场景状态映射与降档策略（纯函数，便于单测）。
enum SceneQualityPolicy {
  /// 像素预算公式：renderScale = min(userScale, sqrt(maxPixels / backingPixels))。
  static func renderScale(maxPixels: Double, backingWidth: Double, backingHeight: Double, userScale: Double = 1.0) -> Double {
    let backing = max(1.0, backingWidth * backingHeight)
    let budget = sqrt(maxPixels / backing)
    return max(0.10, min(userScale, min(1.0, budget)))
  }

  /// 3s 滑动均值（辅助）自动降档：>4ms 降一档；>6ms 直接 S2；带 10s 滞回。
  static func autoDowngrade(current: SceneQualityTier, gpuAvgMs: Double, secondsSinceLastChange: Double) -> SceneQualityTier? {
    guard secondsSinceLastChange >= 10.0 else { return nil }
    if gpuAvgMs > 6.0 { return current == .s2 ? nil : .s2 }
    if gpuAvgMs > 4.0 { return current.degraded }
    return nil
  }

  /// 帧率：取档位帧率与宿主目标帧率较小值（宿主 15/0 仍可约束）。
  static func effectiveFPS(tier: SceneQualityTier, hostFPS: Int, preview: Bool = false) -> Int {
    if tier == .s3 { return 0 }
    if preview { return min(24, tier.fps == 0 ? 24 : tier.fps) }
    return max(1, min(tier.fps, max(1, hostFPS)))
  }
}

/// 暖阳书房场景常量（默认主题 sunlit-study，午后书房 · 飘窗暖阳）。
let sceneStudyID = "sunlit-study"
let sceneStudyGoldenTime = 10.0
let sceneStudyStillTime = 10.0
/// 语义层数（供既有 --wallpaper-selftest 的 animatedLayers > 0 兼容，等于 L0–L11 层数）。
let sceneStudyLayerCount = 12

/// 暖阳书房调色板（design/wallpaper-engine-scenes.md §5.1，全部原创程序化绘制）。
enum StudyPalette {
  // 墙面与柔和暖光
  static let creamTop: UInt32 = 0xFFF7EA
  static let creamMid: UInt32 = 0xF8E6CF
  static let wallWarm: UInt32 = 0xF3DCC2
  static let wallRose: UInt32 = 0xD8A79B
  static let wallRoseDeep: UInt32 = 0xBB8E8E
  // 窗外午后天空
  static let skyTop: UInt32 = 0x8FD3F4
  static let skyMid: UInt32 = 0xC9ECF8
  static let skyLow: UInt32 = 0xFFF0D2
  static let sunCore: UInt32 = 0xFFF6D6
  static let sunGlow: UInt32 = 0xFFE2A8
  // 窗外远景樱林与屋顶
  static let sakuraFar: UInt32 = 0xFFC2D2
  static let sakuraMid: UInt32 = 0xF6A5BC
  static let roofFar: UInt32 = 0xD9A7A0
  // 木色（窗框/地板/书桌）
  static let woodLight: UInt32 = 0xDCA774
  static let woodFrame: UInt32 = 0xB9845C
  static let woodDark: UInt32 = 0x8A5A3C
  static let woodDeep: UInt32 = 0x5E3A28
  static let floorLight: UInt32 = 0xE9BC8F
  static let floorMid: UInt32 = 0xDFAF80
  static let floorDark: UInt32 = 0xD2A070
  // 窗帘/织物/地毯
  static let curtain: UInt32 = 0xFFFBF2
  static let curtainShade: UInt32 = 0xEADBC8
  static let rugCream: UInt32 = 0xFFF2E0
  static let rugPeach: UInt32 = 0xFFB7A8
  static let rugLavender: UInt32 = 0xD9C8F2
  static let rugMint: UInt32 = 0xA9E1D5
  // 猫咪
  static let catOrange: UInt32 = 0xF3A65B
  static let catCream: UInt32 = 0xFFF1DC
  static let catPink: UInt32 = 0xFFB3BE
  static let catStripe: UInt32 = 0xD98547
  // 绿植
  static let leafLight: UInt32 = 0x9AD3A0
  static let leafMid: UInt32 = 0x6FB58A
  static let leafDark: UInt32 = 0x4A8568
  // 灯光/舞台
  static let lampShade: UInt32 = 0xFFE0A6
  static let lampGlow: UInt32 = 0xFFD17E
  static let lampWarm: UInt32 = 0xFFB866
  static let fairyLight: UInt32 = 0xFFE7A8
  static let stagePool: UInt32 = 0xFFD98A
  static let stagePeach: UInt32 = 0xFFB7A8
  static let stageShadow: UInt32 = 0x3A2420
  static let stageRim: UInt32 = 0xFFE7C2
  static let stageRefl: UInt32 = 0xFFE2B0
  static let stageTint: UInt32 = 0xFFC66D
  // 后期
  static let shadowTint: UInt32 = 0x6B3E3A
  static let highTint: UInt32 = 0xFFE9C8
  static let wallTint: UInt32 = 0x9E5F58

  /// 粒子数量（§5.1.5）：浮尘 42 / 花瓣 14 / 光点 12 = 68（≤220）。
  static let dustCount = 42
  static let petalCount = 14
  static let sparkCount = 12

  static var particleCount: Int { dustCount + petalCount + sparkCount }
}
