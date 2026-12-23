import SwiftUI
import AppKit

// MARK: - 主题缩略图（纯程序绘制渐变 + 极简光带/花瓣，不使用第三方素材）

struct ThemeThumbnailView: View {
  let theme: WallpaperTheme

  var body: some View {
    GeometryReader { geo in
      let w = geo.size.width
      let h = geo.size.height
      ZStack {
        LinearGradient(colors: [theme.uiTop, theme.uiMid, theme.uiBottom], startPoint: .top, endPoint: .bottom)
        if theme.id == "sunlit-study" {
          studyDecor(w: w, h: h)
        } else if theme.id == "sakura-dawn" {
          sakuraDecor(w: w, h: h)
        } else {
          auroraDecor(w: w, h: h)
        }
      }
      .frame(width: w, height: h)
      .clipped()
    }
    .aspectRatio(16.0 / 10.0, contentMode: .fit)
  }

  @ViewBuilder
  private func auroraDecor(w: CGFloat, h: CGFloat) -> some View {
    ZStack {
      Circle()
        .fill(RadialGradient(colors: [Color(hex: 0x6FA8FF, opacity: 0.35), .clear], center: .center, startRadius: 2, endRadius: max(w, h) * 0.42))
        .frame(width: h * 0.9, height: h * 0.9)
        .offset(x: w * 0.26, y: -h * 0.18)
      Capsule()
        .fill(LinearGradient(colors: [.clear, Color(hex: 0x58E6C8, opacity: 0.55), Color(hex: 0x6FA8FF, opacity: 0.20), .clear], startPoint: .leading, endPoint: .trailing))
        .frame(width: w * 1.4, height: h * 0.20)
        .rotationEffect(.degrees(-16))
        .offset(x: -w * 0.12, y: -h * 0.06)
        .blur(radius: 6)
      Capsule()
        .fill(LinearGradient(colors: [.clear, Color(hex: 0x9D7BFF, opacity: 0.32), .clear], startPoint: .leading, endPoint: .trailing))
        .frame(width: w * 1.2, height: h * 0.14)
        .rotationEffect(.degrees(-12))
        .offset(x: w * 0.10, y: h * 0.10)
        .blur(radius: 5)
      stars(w: w, h: h)
      Circle()
        .fill(Color(hex: 0xE8EEFF, opacity: 0.85))
        .frame(width: 7, height: 7)
        .offset(x: w * 0.28, y: -h * 0.24)
    }
  }

  private func stars(w: CGFloat, h: CGFloat) -> some View {
    let pts: [(CGFloat, CGFloat, CGFloat)] = [
      (0.12, -0.28, 2.0), (0.20, 0.05, 1.5), (0.36, -0.34, 1.6), (0.46, -0.12, 2.2),
      (0.62, -0.30, 1.5), (0.78, -0.20, 1.8), (0.86, 0.04, 1.4), (0.54, 0.22, 1.4),
      (0.08, 0.18, 1.6),
    ]
    return ZStack {
      ForEach(0..<pts.count, id: \.self) { i in
        Circle()
          .fill(Color.white.opacity(0.75))
          .frame(width: pts[i].2 * 2, height: pts[i].2 * 2)
          .offset(x: w * pts[i].0 - w / 2, y: h * pts[i].1)
      }
    }
  }

  @ViewBuilder
  private func sakuraDecor(w: CGFloat, h: CGFloat) -> some View {
    ZStack {
      Circle()
        .fill(RadialGradient(colors: [Color(hex: 0xFFF6E0, opacity: 0.85), Color(hex: 0xFFD6A5, opacity: 0.25), .clear], center: .center, startRadius: 2, endRadius: h * 0.62))
        .frame(width: h * 1.1, height: h * 1.1)
        .offset(x: w * 0.20, y: -h * 0.10)
      Ellipse()
        .fill(Color.white.opacity(0.22))
        .frame(width: w * 0.55, height: h * 0.13)
        .blur(radius: 8)
        .offset(x: -w * 0.18, y: h * 0.26)
      Ellipse()
        .fill(Color.white.opacity(0.16))
        .frame(width: w * 0.42, height: h * 0.10)
        .blur(radius: 6)
        .offset(x: w * 0.22, y: h * 0.14)
      petals(w: w, h: h)
    }
  }

  private func petals(w: CGFloat, h: CGFloat) -> some View {
    let pts: [(CGFloat, CGFloat, Double, CGFloat)] = [
      (-0.34, -0.16, 28, 5), (-0.18, 0.10, -24, 4), (0.04, -0.28, 42, 4.5), (0.16, 0.22, -36, 5),
      (0.34, -0.06, 18, 4), (0.42, 0.24, -12, 3.5), (-0.42, 0.30, 55, 3.5), (0.26, 0.34, 32, 4),
    ]
    return ZStack {
      ForEach(0..<pts.count, id: \.self) { i in
        Capsule()
          .fill(Color(hex: 0xFFF2F6, opacity: 0.85))
          .frame(width: pts[i].3 * 2.0, height: pts[i].3)
          .rotationEffect(.degrees(pts[i].2))
          .offset(x: w * (pts[i].0 + 0.5) - w / 2, y: h * pts[i].1)
      }
    }
  }

  // MARK: - 暖阳书房缩略插画（纯 Shape 拼合，无外部素材）

  @ViewBuilder
  private func studyDecor(w: CGFloat, h: CGFloat) -> some View {
    ZStack {
      // 奶油墙（左）+ 玫瑰墙（右）
      HStack(spacing: 0) {
        Rectangle().fill(LinearGradient(colors: [Color(hex: 0xFFF7EA), Color(hex: 0xF3DCC2)], startPoint: .top, endPoint: .bottom))
        Rectangle().fill(LinearGradient(colors: [Color(hex: 0xD8A79B), Color(hex: 0xBB8E8E)], startPoint: .top, endPoint: .bottom))
      }
      // 木地板
      VStack(spacing: 0) {
        Spacer()
        Rectangle().fill(LinearGradient(colors: [Color(hex: 0xE9BC8F), Color(hex: 0xD2A070)], startPoint: .top, endPoint: .bottom))
          .frame(height: h * 0.28)
        Rectangle().fill(Color(hex: 0xFFF3E2))
          .frame(height: 3)
          .offset(y: -h * 0.28)
      }
      // 飘窗（天空 / 樱林小丘 / 太阳 / 木格）
      ZStack {
        RoundedRectangle(cornerRadius: 3)
          .fill(LinearGradient(colors: [Color(hex: 0x8FD3F4), Color(hex: 0xFFF0D2)], startPoint: .top, endPoint: .bottom))
        Ellipse().fill(Color(hex: 0xFFC2D2, opacity: 0.92))
          .frame(width: w * 0.30, height: h * 0.16)
          .offset(y: h * 0.18)
        Circle().fill(Color(hex: 0xFFF6D6, opacity: 0.9))
          .frame(width: w * 0.075, height: w * 0.075)
          .offset(x: -w * 0.15, y: -h * 0.14)
        Rectangle().fill(Color(hex: 0xB9845C)).frame(width: 3)
        Rectangle().fill(Color(hex: 0xB9845C)).frame(height: 3)
        RoundedRectangle(cornerRadius: 3).stroke(Color(hex: 0xB9845C), lineWidth: 5)
      }
      .frame(width: w * 0.52, height: h * 0.50)
      .offset(x: -w * 0.18, y: -h * 0.14)
      // 纱帘
      Capsule().fill(Color(hex: 0xFFFBF2, opacity: 0.85))
        .frame(width: w * 0.07, height: h * 0.62)
        .offset(x: -w * 0.43, y: -h * 0.08)
      Capsule().fill(Color(hex: 0xFFFBF2, opacity: 0.82))
        .frame(width: w * 0.07, height: h * 0.60)
        .offset(x: w * 0.05, y: -h * 0.09)
      // 飘窗垫 + 睡猫
      ZStack {
        RoundedRectangle(cornerRadius: 6).fill(Color(hex: 0xFFF7EA))
          .frame(width: w * 0.56, height: h * 0.12)
        CatSilhouette()
          .frame(width: w * 0.17, height: h * 0.14)
          .offset(x: -w * 0.02, y: -h * 0.055)
      }
      .offset(x: -w * 0.16, y: h * 0.16)
      // 墙面搁板 + 书
      ZStack {
        RoundedRectangle(cornerRadius: 2).fill(Color(hex: 0xB9845C))
          .frame(width: w * 0.23, height: 4)
        HStack(alignment: .bottom, spacing: 3) {
          ForEach(0..<5, id: \.self) { i in
            RoundedRectangle(cornerRadius: 1)
              .fill([Color(hex: 0xFFB7A8), Color(hex: 0xF6A5BC), Color(hex: 0x9AD3A0), Color(hex: 0xFFD98A), Color(hex: 0xD9C8F2)][i])
              .frame(width: 5, height: [12, 15, 11, 14, 10][i])
          }
        }
        .offset(y: -10)
      }
      .offset(x: w * 0.27, y: -h * 0.17)
      // 落地灯
      ZStack {
        Capsule().fill(Color(hex: 0xFFE0A6))
          .frame(width: w * 0.075, height: h * 0.15)
          .offset(y: -h * 0.14)
        Rectangle().fill(Color(hex: 0xB9845C))
          .frame(width: 3, height: h * 0.28)
          .offset(y: h * 0.02)
      }
      .offset(x: w * 0.40, y: h * 0.03)
      // 圆地毯
      Ellipse()
        .fill(LinearGradient(colors: [Color(hex: 0xD9C8F2), Color(hex: 0xFFF2E0)], startPoint: .leading, endPoint: .trailing))
        .frame(width: w * 0.40, height: h * 0.13)
        .overlay(Ellipse().stroke(Color(hex: 0xFFB7A8), lineWidth: 3))
        .offset(x: w * 0.22, y: h * 0.37)
      // 矮桌 + 茶杯 + 饼干
      ZStack {
        Ellipse().fill(Color(hex: 0xB9845C))
          .frame(width: w * 0.24, height: h * 0.10)
        Rectangle().fill(Color(hex: 0x8A5A3C))
          .frame(width: 3, height: h * 0.10)
          .offset(y: h * 0.07)
        Circle().fill(Color(hex: 0xFFFBF2))
          .frame(width: 9, height: 9)
          .offset(y: -h * 0.02)
        Circle().fill(Color(hex: 0xE8B888))
          .frame(width: 5, height: 5)
          .offset(x: 11, y: -h * 0.015)
      }
      .offset(x: -w * 0.28, y: h * 0.32)
      // 绿植
      ZStack {
        Capsule().fill(Color(hex: 0x6FB58A))
          .frame(width: w * 0.045, height: h * 0.15)
          .rotationEffect(.degrees(-20))
          .offset(x: -w * 0.025, y: -h * 0.10)
        Capsule().fill(Color(hex: 0x9AD3A0))
          .frame(width: w * 0.045, height: h * 0.15)
          .rotationEffect(.degrees(20))
          .offset(x: w * 0.025, y: -h * 0.10)
        RoundedRectangle(cornerRadius: 3).fill(Color(hex: 0xFFF2E0))
          .frame(width: w * 0.07, height: h * 0.08)
          .offset(y: h * 0.03)
      }
      .offset(x: w * 0.02, y: h * 0.24)
    }
  }
}

private struct CatSilhouette: View {
  var body: some View {
    GeometryReader { g in
      let w = g.size.width
      let h = g.size.height
      ZStack {
        Ellipse().fill(Color(hex: 0xF3A65B))
          .frame(width: w, height: h * 0.62)
          .position(x: w * 0.52, y: h * 0.66)
        Triangle().fill(Color(hex: 0xF3A65B))
          .frame(width: w * 0.18, height: h * 0.24)
          .position(x: w * 0.16, y: h * 0.26)
        Triangle().fill(Color(hex: 0xF3A65B))
          .frame(width: w * 0.18, height: h * 0.24)
          .position(x: w * 0.34, y: h * 0.26)
        Circle().fill(Color(hex: 0xF3A65B))
          .frame(width: w * 0.40, height: w * 0.40)
          .position(x: w * 0.25, y: h * 0.46)
        Ellipse().fill(Color(hex: 0xFFF1DC))
          .frame(width: w * 0.24, height: h * 0.16)
          .position(x: w * 0.25, y: h * 0.56)
        Capsule().fill(Color(hex: 0xF3A65B))
          .frame(width: w * 0.22, height: h * 0.16)
          .rotationEffect(.degrees(38))
          .position(x: w * 0.86, y: h * 0.72)
      }
    }
  }
}

private struct Triangle: Shape {
  func path(in r: CGRect) -> Path {
    var p = Path()
    p.move(to: CGPoint(x: r.midX, y: r.minY))
    p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
    p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
    p.closeSubpath()
    return p
  }
}

// MARK: - 主题卡片

struct ThemeCard: View {
  let theme: WallpaperTheme
  let selected: Bool
  let accent: Color
  let onTap: () -> Void
  @ObservedObject private var hoverModel = HoverModel()
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var hovering: Bool { hoverModel.hovering }

  var body: some View {
    Button(action: onTap) {
      VStack(alignment: .leading, spacing: 0) {
        ZStack(alignment: .topTrailing) {
          ThemeThumbnailView(theme: theme)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 1))
          if selected {
            ZStack {
              Circle().fill(accent).frame(width: 20, height: 20)
              Image(systemName: "checkmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(DS.onAccent)
            }
            .padding(8)
          }
        }
        VStack(alignment: .leading, spacing: 2) {
          Text(theme.name)
            .font(.ds(13.5, .semibold))
            .foregroundColor(selected ? accent : DS.textPrimary)
          Text(theme.cardSummary)
            .font(.ds(11.5))
            .foregroundColor(DS.textSecondary)
            .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 12)
      }
      .background(
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .fill(selected ? accent.opacity(0.08) : (hovering ? DS.cardHover : DS.card))
      )
      .overlay(
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .stroke(selected ? accent : (hovering ? DS.strokeStrong : DS.strokeSubtle), lineWidth: selected ? 2 : 1)
      )
      .shadow(color: selected ? accent.opacity(0.28) : .clear, radius: 14, x: 0, y: 4)
      .offset(y: hovering && !reduceMotion ? -2 : 0)
      .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
    .buttonStyle(.plain)
    .onHover { hoverModel.hovering = $0 }
    .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hoverModel.hovering)
    .accessibilityLabel("\(theme.name)，\(theme.cardSummary)")
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

// MARK: - 角色卡片

struct CharacterCardView: View {
  let pack: CharacterPackInfo
  let shortName: String
  let image: NSImage?
  let selected: Bool
  let switching: Bool
  let accent: Color
  let onTap: () -> Void
  @ObservedObject private var hoverModel = HoverModel()
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var hovering: Bool { hoverModel.hovering }

  var body: some View {
    Button(action: onTap) {
      VStack(spacing: 4) {
        ZStack(alignment: .bottom) {
          if let img = image {
            Image(nsImage: img)
              .resizable()
              .interpolation(.high)
              .aspectRatio(contentMode: .fit)
              .frame(maxWidth: .infinity, maxHeight: 78, alignment: .bottom)
              .padding(.bottom, 2)
          } else {
            ZStack {
              RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(LinearGradient(colors: [accent.opacity(0.18), DS.input], startPoint: .topLeading, endPoint: .bottomTrailing))
              Text(String(shortName.prefix(1)))
                .font(.ds(22, .semibold))
                .foregroundColor(DS.textSecondary)
            }
            .frame(height: 78)
          }
          if switching {
            ProgressView().controlSize(.small).scaleEffect(0.8)
          }
        }
        .frame(height: 80)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .topLeading) {
          HStack(spacing: 3) {
            sourceBadge
            if pack.isDynamic { dynamicBadge }
          }
          .padding(6)
        }
        .overlay(alignment: .topTrailing) {
          if selected { checkBadge.padding(6) }
        }
        Text(shortName)
          .font(.ds(11.5, selected ? .semibold : .medium))
          .foregroundColor(selected ? accent : DS.textSecondary)
          .lineLimit(1)
          .minimumScaleFactor(0.8)
          .truncationMode(.tail)
          .padding(.horizontal, 4)
      }
      .padding(.horizontal, 6)
      .padding(.top, 6)
      .padding(.bottom, 8)
      .frame(height: 124)
      .background(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .fill(selected ? accent.opacity(0.08) : (hovering ? DS.cardHover : DS.card))
      )
      .overlay(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .stroke(selected ? accent : DS.strokeSubtle, lineWidth: selected ? 2 : 1)
      )
      .offset(y: hovering && !reduceMotion ? -2 : 0)
      .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
    .buttonStyle(.plain)
    .onHover { hoverModel.hovering = $0 }
    .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hoverModel.hovering)
    .help("\(pack.name)（\(pack.source == "local" ? "本地" : "内置")\(pack.isDynamic ? " · 动态角色" : "")）")
    .accessibilityLabel("\(shortName)，\(pack.source == "local" ? "本地角色包" : "内置角色")\(pack.isDynamic ? "，动态角色" : "")")
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private var sourceBadge: some View {
    Text(pack.source == "local" ? "本地" : "内置")
      .font(.ds(9.5, .semibold))
      .foregroundColor(pack.source == "local" ? accent : DS.textSecondary)
      .padding(.horizontal, 5)
      .frame(height: 16)
      .background(Capsule().fill(pack.source == "local" ? accent.opacity(0.16) : Color.white.opacity(0.12)))
  }

  private var dynamicBadge: some View {
    Text("动态")
      .font(.ds(9.5, .semibold))
      .foregroundColor(DS.onAccent)
      .padding(.horizontal, 5)
      .frame(height: 16)
      .background(Capsule().fill(accent))
  }

  private var checkBadge: some View {
    ZStack {
      Circle().fill(accent).frame(width: 16, height: 16)
      Image(systemName: "checkmark")
        .font(.system(size: 8, weight: .bold))
        .foregroundColor(DS.onAccent)
    }
  }
}

// MARK: - 空状态卡（虚线描边）

struct EmptyStateCard: View {
  let icon: String
  let title: String
  let message: String
  let accent: Color
  var primaryTitle: String? = nil
  var primaryAction: (() -> Void)? = nil
  var secondaryTitle: String? = nil
  var secondaryAction: (() -> Void)? = nil

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .top, spacing: 12) {
        Image(systemName: icon)
          .font(.system(size: 22, weight: .regular))
          .foregroundColor(DS.textSecondary)
          .frame(width: 28)
        VStack(alignment: .leading, spacing: 3) {
          Text(title)
            .font(.ds(13.5, .medium))
            .foregroundColor(DS.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
          Text(message)
            .font(.ds(11.5))
            .foregroundColor(DS.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      HStack(spacing: 8) {
        if let p = primaryTitle, let act = primaryAction {
          DSButton(title: p, icon: "folder", kind: .primary, accent: accent, action: act)
        }
        if let s = secondaryTitle, let act = secondaryAction {
          DSButton(title: s, icon: "arrow.clockwise", kind: .secondary, accent: accent, action: act)
        }
      }
      .padding(.leading, 40)
    }
    .padding(20)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(DS.card.opacity(0.6)))
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .strokeBorder(Color.white.opacity(0.14), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
    )
  }
}

// MARK: - 内联错误 / 图标

struct InlineErrorView: View {
  let message: String

  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: "exclamationmark.triangle.fill")
        .font(.system(size: 11, weight: .semibold))
      Text(message)
        .font(.ds(11.5))
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }
    .foregroundColor(DS.danger)
  }
}

struct AppIconView: View {
  let accent: Color

  var body: some View {
    ZStack {
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .fill(LinearGradient(colors: [Color(hex: 0x16224A), Color(hex: 0x070B1A)], startPoint: .topLeading, endPoint: .bottomTrailing))
      Circle()
        .fill(RadialGradient(colors: [accent.opacity(0.65), .clear], center: .center, startRadius: 2, endRadius: 34))
        .frame(width: 62, height: 62)
      Image(systemName: "sparkles")
        .font(.system(size: 26, weight: .medium))
        .foregroundColor(.white)
      Circle().fill(Color.white.opacity(0.9)).frame(width: 4, height: 4).offset(x: 18, y: -18)
      Circle().fill(Color.white.opacity(0.7)).frame(width: 2.5, height: 2.5).offset(x: -20, y: 14)
    }
    .frame(width: 64, height: 64)
    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.10), lineWidth: 1))
    .shadow(color: accent.opacity(0.20), radius: 12, x: 0, y: 6)
  }
}
