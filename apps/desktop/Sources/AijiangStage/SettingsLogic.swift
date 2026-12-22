import Foundation
import ConnectorCore

/// 面向用户的角色短名：去掉冗长署名/括号注记；内置角色用更亲切的称呼。
enum CharacterPresentation {
  static func shortName(packID: String, name: String) -> String {
    if packID == "aijiang-original-default" { return "小酱" }
    if packID == "aijiang-original-video-demo" { return "小酱 · 视频演示" }
    var s = name
    for (open, close) in [("（", "）"), ("(", ")")] {
      if let r = s.range(of: open) {
        if let c = s.range(of: close, range: r.lowerBound..<s.endIndex) {
          s.removeSubrange(r.lowerBound..<c.upperBound)
        } else {
          s.removeSubrange(r.lowerBound..<s.endIndex)
        }
      }
    }
    s = s.replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    return s.isEmpty ? name : s
  }
}

/// 被拒绝的本地角色包：校验原因 → 中文可读说明。
enum RejectedPackReason {
  static func human(_ raw: String) -> String {
    switch raw {
    case "symlink": return "目录是符号链接，出于安全原因未加载"
    case "reserved-builtin-id": return "占用了内置角色的保留名称"
    case "not-directory": return "不是文件夹"
    case "create-failed": return "无法创建角色目录"
    case "invalid-dir-name": return "文件夹名不符合角色包命名规则"
    default:
      if raw.contains("character.json") { return "缺少或无法读取 character.json" }
      if raw.contains("宽高比") || raw.contains("canvas") { return "图片尺寸与画布宽高比不一致" }
      if raw.contains("图片") || raw.contains("素材") || raw.contains("PNG") || raw.contains("WebP") { return "图片格式不支持或已损坏" }
      return raw.isEmpty ? "角色包格式不正确" : raw
    }
  }
}

/// 气泡说话频率：分段预设（映射到既有 config.json 的 min/maxIntervalSec）。
enum BubblePreset: String, CaseIterable {
  case low
  case balanced
  case high
  case custom

  static let selectable: [BubblePreset] = [.low, .balanced, .high]

  var title: String {
    switch self {
    case .low: return "少"
    case .balanced: return "适中"
    case .high: return "多"
    case .custom: return "自定义"
    }
  }

  var subtitle: String {
    switch self {
    case .low: return "45–110 秒"
    case .balanced: return "28–70 秒"
    case .high: return "15–40 秒"
    case .custom: return "手动设置"
    }
  }

  var range: (min: Int, max: Int)? {
    switch self {
    case .low: return (45, 110)
    case .balanced: return (28, 70)
    case .high: return (15, 40)
    case .custom: return nil
    }
  }

  static func detect(min: Int, max: Int) -> BubblePreset {
    for p in selectable {
      if let r = p.range, r.min == min, r.max == max { return p }
    }
    return .custom
  }
}

/// Agent 状态 → 人话文案。
enum AgentPresentation {
  static func humanState(_ state: AgentState) -> String {
    switch state {
    case .thinking: return "思考中"
    case .running_tool: return "执行工具"
    case .waiting_approval: return "等待确认"
    case .done: return "完成"
    case .error: return "出错"
    case .idle: return "待机"
    }
  }

  static func sourceDisplay(_ raw: String) -> String {
    switch raw.lowercased() {
    case "claude-code", "claude_code", "claudecode": return "Claude Code"
    case "codex": return "Codex"
    default: return raw.isEmpty ? "Agent" : raw
    }
  }

  static func activeTitle(source: String, state: AgentState, label: String) -> String {
    let src = sourceDisplay(source)
    switch state {
    case .thinking:
      return "\(src) · 正在思考"
    case .running_tool:
      return "\(src) · 正在执行 \(label.isEmpty ? "工具" : label)"
    case .waiting_approval:
      return "\(src) · 在等你确认"
    case .done:
      return "\(src) · 完成了"
    case .error:
      return "\(src) · 出错了"
    default:
      return "\(src) · \(humanState(state))"
    }
  }

  static func stateColorHex(_ state: AgentState) -> String {
    switch state {
    case .thinking: return "#6EE7D3"
    case .running_tool: return "#7FB4FF"
    case .waiting_approval: return "#FFC66D"
    case .done: return "#5BE49B"
    case .error: return "#FF7A8A"
    default: return "#8A93B2"
    }
  }
}
