import SwiftUI
import AppKit
import ConnectorCore

/// 设计 token（夜航玻璃 Night Glass）：颜色 / 字号 / 圆角 / 间距 / 动效。
enum DS {
  static let canvas = Color(hex: 0x070B1A)
  static let glassTint = Color(hex: 0x090E20, opacity: 0.72)
  static let glassSolid = Color(hex: 0x0C1228)
  static let card = Color.white.opacity(0.045)
  static let cardHover = Color.white.opacity(0.075)
  static let input = Color.white.opacity(0.06)
  static let elevated = Color(hex: 0x10162C, opacity: 0.94)
  static let strokeSubtle = Color.white.opacity(0.08)
  static let strokeStrong = Color.white.opacity(0.16)
  static let textPrimary = Color(hex: 0xF4F7FF)
  static let textSecondary = Color(hex: 0xB8C2E0)
  static let textTertiary = Color(hex: 0x7E89AD)
  static let onAccent = Color(hex: 0x06231F)
  static let success = Color(hex: 0x5BE49B)
  static let danger = Color(hex: 0xFF7A8A)
  static let warnText = Color(hex: 0xFFD08F)
  static let warnBG = Color(hex: 0xFFC66D, opacity: 0.12)
  static let warnStroke = Color(hex: 0xFFC66D, opacity: 0.35)
  static let stateThinking = Color(hex: 0x6EE7D3)
  static let stateRunning = Color(hex: 0x7FB4FF)
  static let stateWaiting = Color(hex: 0xFFC66D)
  static let stateDone = Color(hex: 0x5BE49B)
  static let stateError = Color(hex: 0xFF7A8A)
  static let stateIdle = Color(hex: 0x8A93B2)

  static func stateColor(_ state: AgentState) -> Color {
    switch state {
    case .thinking: return stateThinking
    case .running_tool: return stateRunning
    case .waiting_approval: return stateWaiting
    case .done: return stateDone
    case .error: return stateError
    default: return stateIdle
    }
  }
}

extension Color {
  init(hex: UInt32, opacity: Double = 1) {
    self.init(.sRGB,
              red: Double((hex >> 16) & 0xff) / 255.0,
              green: Double((hex >> 8) & 0xff) / 255.0,
              blue: Double(hex & 0xff) / 255.0,
              opacity: opacity)
  }
}

extension WallpaperTheme {
  var uiAccentHex: UInt32 { id == "sakura-dawn" ? 0xFF9FB8 : 0x6EE7D3 }
  var accentColor: Color { Color(hex: uiAccentHex) }
  var accentSoftColor: Color { accentColor.opacity(id == "sakura-dawn" ? 0.16 : 0.14) }
  var accentGlowColor: Color { accentColor.opacity(id == "sakura-dawn" ? 0.30 : 0.28) }
  var gradientColors: [Color] {
    id == "sakura-dawn" ? [Color(hex: 0xFF9FB8), Color(hex: 0xFFD6A5)] : [Color(hex: 0x58E6C8), Color(hex: 0x6FA8FF)]
  }
  var uiTop: Color { Color(nsColor: NSColor(cgColor: skyTop) ?? .black) }
  var uiMid: Color { Color(nsColor: NSColor(cgColor: skyMid) ?? .black) }
  var uiBottom: Color { Color(nsColor: NSColor(cgColor: skyBottom) ?? .black) }
  var cardSummary: String {
    switch id {
    case "aurora-night": return "深蓝夜空 · 流动极光 · 星群与流星"
    case "sakura-dawn": return "暖色晨霞 · 云海 · 飘落花瓣"
    default: return summary
    }
  }
}

extension Font {
  static func ds(_ size: CGFloat, _ weight: Font.Weight = .regular, mono: Bool = false) -> Font {
    mono ? .system(size: size, weight: weight, design: .monospaced) : .system(size: size, weight: weight)
  }
}

// MARK: - 材质 / 卡片 / 按钮

struct GlassBackground: View {
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  var body: some View {
    ZStack {
      if reduceTransparency {
        DS.glassSolid
      } else {
        VisualEffectBackground()
        DS.glassTint
        // 克制的主题高光：只在右上角留一点夜航气（不抢内容）
        RadialGradient(colors: [Color(hex: 0x6FA8FF, opacity: 0.10), .clear],
                       center: .topTrailing, startRadius: 20, endRadius: 520)
        LinearGradient(colors: [DS.canvas.opacity(0.20), DS.canvas.opacity(0.55)],
                       startPoint: .top, endPoint: .bottom)
      }
    }
    .ignoresSafeArea()
  }
}

struct VisualEffectBackground: NSViewRepresentable {
  func makeNSView(context: Context) -> NSVisualEffectView {
    let v = NSVisualEffectView()
    v.material = .underWindowBackground
    v.blendingMode = .behindWindow
    v.state = .active
    v.wantsLayer = true
    return v
  }
  func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct GlassCard<Content: View>: View {
  var padding: CGFloat = 20
  @ViewBuilder var content: () -> Content

  var body: some View {
    content()
      .padding(padding)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        RoundedRectangle(cornerRadius: 16, style: .continuous)
          .fill(DS.card)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 16, style: .continuous)
          .stroke(DS.strokeSubtle, lineWidth: 1)
      )
  }
}

enum DSButtonKind {
  case primary
  case secondary
  case ghost
  case dangerText
}

final class HoverModel: ObservableObject {
  @Published var hovering = false
}

struct DSButton: View {
  let title: String
  var icon: String? = nil
  var kind: DSButtonKind = .secondary
  var height: CGFloat = 30
  var accent: Color
  let action: () -> Void
  @ObservedObject private var hoverModel = HoverModel()
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var hovering: Bool { hoverModel.hovering }

  private var textColor: Color {
    switch kind {
    case .primary: return DS.onAccent
    case .secondary: return DS.textPrimary
    case .ghost: return hovering ? DS.textPrimary : DS.textSecondary
    case .dangerText: return hovering ? DS.danger : DS.textSecondary
    }
  }

  private var bgColor: Color {
    switch kind {
    case .primary: return accent.opacity(hovering ? 0.90 : 1.0)
    case .secondary: return hovering ? DS.cardHover : DS.input
    case .ghost: return hovering ? DS.cardHover : .clear
    case .dangerText: return hovering ? DS.danger.opacity(0.12) : .clear
    }
  }

  private var strokeColor: Color {
    switch kind {
    case .primary: return .clear
    case .secondary: return hovering ? DS.strokeStrong : DS.strokeSubtle
    default: return .clear
    }
  }

  var body: some View {
    Button(action: action) {
      HStack(spacing: 6) {
        if let icon = icon {
          Image(systemName: icon).font(.system(size: 11.5, weight: .semibold))
        }
        Text(title).font(.ds(12.5, .semibold))
      }
      .foregroundColor(textColor)
      .padding(.horizontal, kind == .ghost || kind == .dangerText ? 8 : 14)
      .frame(height: height)
      .background(Capsule().fill(bgColor))
      .overlay(Capsule().stroke(strokeColor, lineWidth: 1))
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .onHover { h in hoverModel.hovering = h }
    .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hoverModel.hovering)
    .accessibilityLabel(title)
  }
}

struct BannerView: View {
  let title: String
  var message: String
  var icon: String = "exclamationmark.triangle.fill"

  var body: some View {
    HStack(alignment: .top, spacing: 10) {
      Image(systemName: icon)
        .font(.system(size: 13, weight: .semibold))
        .foregroundColor(DS.stateWaiting)
        .padding(.top, 1)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.ds(13, .medium)).foregroundColor(DS.textPrimary)
        if !message.isEmpty {
          Text(message).font(.ds(11.5)).foregroundColor(DS.textSecondary).fixedSize(horizontal: false, vertical: true)
        }
      }
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.warnBG))
    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(DS.warnStroke, lineWidth: 1))
  }
}

struct ToastMessage: Equatable, Identifiable {
  enum Kind { case success, info, error }
  let id = UUID()
  let text: String
  var kind: Kind = .success
}

struct ToastView: View {
  let toast: ToastMessage
  let accent: Color

  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: iconName)
        .font(.system(size: 14, weight: .semibold))
        .foregroundColor(iconColor)
      Text(toast.text)
        .font(.ds(12.5, .medium))
        .foregroundColor(DS.textPrimary)
        .lineLimit(1)
    }
    .padding(.horizontal, 14)
    .frame(height: 34)
    .background(Capsule().fill(DS.elevated))
    .overlay(Capsule().stroke(Color.white.opacity(0.10), lineWidth: 1))
    .shadow(color: .black.opacity(0.45), radius: 16, x: 0, y: 8)
    .accessibilityElement(children: .combine)
    .accessibilityLabel(toast.text)
  }

  private var iconName: String {
    switch toast.kind {
    case .success: return "checkmark.circle.fill"
    case .info: return "info.circle.fill"
    case .error: return "exclamationmark.circle.fill"
    }
  }

  private var iconColor: Color {
    switch toast.kind {
    case .success: return DS.success
    case .info: return accent
    case .error: return DS.danger
    }
  }
}

/// 分段胶囊选择器（气泡频率、渲染后端、帧率）。
struct SegmentedOption<T: Hashable>: Identifiable {
  let value: T
  let title: String
  var subtitle: String? = nil
  var id: T { value }
}

struct PillSegmented<T: Hashable>: View {
  let options: [SegmentedOption<T>]
  let selection: T
  let accent: Color
  let onSelect: (T) -> Void

  var body: some View {
    HStack(spacing: 6) {
      ForEach(options) { opt in
        let selected = opt.value == selection
        Button {
          onSelect(opt.value)
        } label: {
          VStack(spacing: 1) {
            Text(opt.title)
              .font(.ds(12.5, selected ? .semibold : .medium))
              .foregroundColor(selected ? accent : DS.textSecondary)
            if let sub = opt.subtitle {
              Text(sub).font(.ds(10.5)).foregroundColor(selected ? accent.opacity(0.85) : DS.textTertiary)
            }
          }
          .frame(maxWidth: .infinity)
          .frame(height: opt.subtitle == nil ? 28 : 42)
          .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
              .fill(selected ? accent.opacity(0.14) : DS.input)
          )
          .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
              .stroke(selected ? accent.opacity(0.65) : DS.strokeSubtle, lineWidth: selected ? 1.5 : 1)
          )
          .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
    }
  }
}

/// 折叠区标题行（高级 / 连接器详情 / 完整说明 / 被拒绝角色包）。
struct DisclosureRow: View {
  let title: String
  var hint: String? = nil
  let expanded: Bool
  let accent: Color
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 8) {
        Image(systemName: "chevron.right")
          .font(.system(size: 10.5, weight: .semibold))
          .foregroundColor(DS.textTertiary)
          .rotationEffect(.degrees(expanded ? 90 : 0))
        Text(title).font(.ds(13, .medium)).foregroundColor(DS.textPrimary)
        Spacer(minLength: 0)
        if let hint = hint {
          Text(hint).font(.ds(11.5)).foregroundColor(DS.textTertiary)
        }
      }
      .frame(height: 28)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(title)
    .accessibilityValue(expanded ? "已展开" : "已折叠")
  }
}

struct SectionHeader: View {
  let title: String
  var trailing: String? = nil

  var body: some View {
    HStack(alignment: .firstTextBaseline) {
      Text(title).font(.ds(15, .semibold)).foregroundColor(DS.textPrimary)
      Spacer(minLength: 0)
      if let trailing = trailing {
        Text(trailing).font(.ds(12.5)).foregroundColor(DS.textTertiary)
      }
    }
  }
}

/// 状态点（Agent 状态 / 运行状态）；等待确认与思考中带呼吸脉冲（Reduce Motion 时静止）。
/// 用 CALayer 动画实现（只动 opacity/transform，不持续重绘 SwiftUI）。
struct StatusDot: View {
  let color: Color
  var pulse = false
  var size: CGFloat = 8

  var body: some View {
    PulsingDotRepresentable(color: NSColor(color), pulse: pulse, size: size)
      .frame(width: size, height: size)
      .accessibilityHidden(true)
  }
}

struct PulsingDotRepresentable: NSViewRepresentable {
  let color: NSColor
  let pulse: Bool
  let size: CGFloat

  final class DotView: NSView {
    let dotLayer = CALayer()
    override init(frame frameRect: NSRect) {
      super.init(frame: frameRect)
      wantsLayer = true
      layer?.addSublayer(dotLayer)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) not implemented") }
    override func layout() {
      super.layout()
      dotLayer.frame = bounds
      dotLayer.cornerRadius = bounds.width / 2
    }
  }

  func makeNSView(context: Context) -> DotView {
    let v = DotView(frame: NSRect(x: 0, y: 0, width: size, height: size))
    v.dotLayer.backgroundColor = color.cgColor
    return v
  }

  func updateNSView(_ nsView: DotView, context: Context) {
    nsView.dotLayer.backgroundColor = color.cgColor
    let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    nsView.dotLayer.removeAnimation(forKey: "pulse")
    if pulse && !reduce {
      let anim = CABasicAnimation(keyPath: "opacity")
      anim.fromValue = 1.0
      anim.toValue = 0.45
      anim.duration = 0.8
      anim.autoreverses = true
      anim.repeatCount = .infinity
      anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      nsView.dotLayer.add(anim, forKey: "pulse")
    }
  }
}
