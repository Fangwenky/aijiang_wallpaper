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

  /// 背景场景呈现帧率（角色/气泡/HUD 层由独立 WebKit 进程按宿主目标 30fps 驱动，不受此限制）。
  /// v0.3 迭代 2 收尾：实测 30fps→15fps 使待机 CPU 下降约 1.5–2.0pp，慢速氛围动态观感无损失（见报告）。
  var fps: Int {
    switch self {
    case .s0: return 15
    case .s1: return 12
    case .s2: return 8
    case .s3: return 0
    }
  }

  /// 档位说明（文档/日志）——背景呈现频率与逻辑档位解耦后的取值。
  var backgroundPresentFPS: Int { fps }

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

  /// 背景场景绝对 CPU 时间预算（ms/s，渲染队列每帧 CPU × 呈现帧率）。S0 15fps 约 1.2ms/帧 ≈ 18ms/s；
  /// 慢设备超过预算即自动降档（S0→S1→S2），避免硬撑高帧率（ADR-0016）。
  static let backgroundCPUBudgetMsPerSec: Double = 18.0

  /// 3s 滑动均值（辅助）自动降档：GPU >4ms 降一档 / >6ms 直接 S2；CPU ms/s 超绝对预算降一档 / >1.8× 直接 S2；带 10s 滞回。
  static func autoDowngrade(current: SceneQualityTier, gpuAvgMs: Double, secondsSinceLastChange: Double,
                            cpuMsPerSec: Double = 0, cpuBudgetMsPerSec: Double = backgroundCPUBudgetMsPerSec) -> SceneQualityTier? {
    guard secondsSinceLastChange >= 10.0 else { return nil }
    if gpuAvgMs > 6.0 { return current == .s2 ? nil : .s2 }
    if gpuAvgMs > 4.0 { return current.degraded }
    if cpuBudgetMsPerSec > 0 && cpuMsPerSec > cpuBudgetMsPerSec {
      if cpuMsPerSec > cpuBudgetMsPerSec * 1.8 { return current == .s2 ? nil : .s2 }
      return current.degraded
    }
    return nil
  }

  /// 帧率：取档位帧率与宿主目标帧率较小值（宿主 15/0 仍可约束）。
  static func effectiveFPS(tier: SceneQualityTier, hostFPS: Int, preview: Bool = false) -> Int {
    if tier == .s3 { return 0 }
    if preview { return 24 }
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
  static let creamTop: UInt32 = 0xFFF9F0
  static let creamMid: UInt32 = 0xF8E9D8
  static let wallWarm: UInt32 = 0xF3DFCB
  static let wallRose: UInt32 = 0xD9A9B0
  static let wallRoseDeep: UInt32 = 0xB98592
  static let wallShadow: UInt32 = 0x8F6B82
  static let mistWarm: UInt32 = 0xFFF4E6
  // 窗外午后天空
  static let skyTop: UInt32 = 0x83C6EF
  static let skyMid: UInt32 = 0xC4E8F6
  static let skyLow: UInt32 = 0xFFEFD2
  static let sunCore: UInt32 = 0xFFF7DE
  static let sunGlow: UInt32 = 0xFFDFA6
  // 窗外远景樱林与屋顶
  static let sakuraFar: UInt32 = 0xFFC6D8
  static let sakuraMid: UInt32 = 0xF2A4BD
  static let sakuraDeep: UInt32 = 0xD984A6
  static let roofFar: UInt32 = 0xC9A3A8
  // 木色（窗框/地板/书桌）
  static let woodLight: UInt32 = 0xE0AE7C
  static let woodFrame: UInt32 = 0xBE8A60
  static let woodDark: UInt32 = 0x8C5C3E
  static let woodDeep: UInt32 = 0x5E3A29
  static let floorLight: UInt32 = 0xEBC092
  static let floorMid: UInt32 = 0xE1B184
  static let floorDark: UInt32 = 0xD4A173
  // 窗帘/织物/地毯
  static let curtain: UInt32 = 0xFFFCF5
  static let curtainShade: UInt32 = 0xE7D6C4
  static let rugCream: UInt32 = 0xFFF5E8
  static let rugPeach: UInt32 = 0xFFB6A5
  static let rugLavender: UInt32 = 0xD1C2EE
  static let rugMint: UInt32 = 0xA6DDD0
  // 猫咪
  static let catOrange: UInt32 = 0xF2A45C
  static let catCream: UInt32 = 0xFFF3E2
  static let catPink: UInt32 = 0xFFB0BE
  static let catStripe: UInt32 = 0xD88246
  // 绿植
  static let leafLight: UInt32 = 0x9CD7A5
  static let leafMid: UInt32 = 0x69B085
  static let leafDark: UInt32 = 0x407A5C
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
  static let shadowTint: UInt32 = 0x5E3B45
  static let highTint: UInt32 = 0xFFF1D6
  static let wallTint: UInt32 = 0x9E6B7E

  /// 粒子数量（§5.1.5）：浮尘 42 / 花瓣 14 / 光点 12 = 68（≤220）。
  static let dustCount = 42
  static let petalCount = 14
  static let sparkCount = 12

  static var particleCount: Int { dustCount + petalCount + sparkCount }
}
