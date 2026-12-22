import SwiftUI
import AppKit

struct SettingsRootView: View {
  @ObservedObject var vm: SettingsViewModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    ZStack(alignment: .bottom) {
      GlassBackground()
      HStack(spacing: 0) {
        SettingsSidebarView(vm: vm)
        contentArea
      }
      if let toast = vm.toast {
        ToastView(toast: toast, accent: vm.accentColor)
          .padding(.bottom, 20)
          .transition(.opacity.combined(with: reduceMotion ? .identity : .offset(y: 6)))
          .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: toast)
          .zIndex(10)
      }
    }
    .preferredColorScheme(.dark)
  }

  private var contentArea: some View {
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 4) {
        Text(vm.page.title)
          .font(.ds(22, .semibold))
          .foregroundColor(DS.textPrimary)
        Text(vm.page.subtitle)
          .font(.ds(12.5))
          .foregroundColor(DS.textSecondary)
      }
      .padding(.top, 48)
      .padding(.horizontal, 28)
      .padding(.bottom, 16)

      ScrollView(.vertical, showsIndicators: false) {
        Group {
          switch vm.page {
          case .appearance:
            AppearancePage(vm: vm)
          case .companion:
            CompanionPage(vm: vm)
          case .schedule:
            SchedulePage(vm: vm)
          case .agent:
            AgentPage(vm: vm)
          case .privacy:
            PrivacyPage(vm: vm)
          case .about:
            AboutPage(vm: vm)
          }
        }
        .id(vm.page)
        .transition(.opacity.combined(with: reduceMotion ? .identity : .offset(y: 6)))
        .padding(.horizontal, 28)
        .padding(.bottom, 64)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: vm.page)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}

struct SettingsSidebarView: View {
  @ObservedObject var vm: SettingsViewModel

  private var runDotColor: Color {
    if vm.runStateText == "已停用" { return DS.textTertiary }
    if vm.runStateText == "已暂停" { return DS.stateWaiting }
    return vm.accentColor
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Spacer().frame(height: 56)
      VStack(spacing: 4) {
        ForEach(SettingsPage.allCases) { page in
          SidebarItemView(page: page, selected: vm.page == page, accent: vm.accentColor) {
            if vm.page != page {
              vm.page = page
              vm.syncPreviewIfNeeded()
            }
          }
        }
      }
      .padding(.horizontal, 10)
      Spacer(minLength: 12)
      VStack(alignment: .leading, spacing: 8) {
        Rectangle().fill(DS.strokeSubtle).frame(height: 1).padding(.horizontal, 4)
        HStack(spacing: 8) {
          Circle().fill(runDotColor).frame(width: 6, height: 6)
          Text(vm.runStateText)
            .font(.ds(11.5, .medium))
            .foregroundColor(DS.textSecondary)
        }
        Text("v\(vm.version)")
          .font(.ds(11))
          .foregroundColor(DS.textTertiary)
      }
      .padding(.horizontal, 22)
      .padding(.bottom, 20)
    }
    .frame(width: 196)
    .frame(maxHeight: .infinity, alignment: .topLeading)
    .background(Color.white.opacity(0.018))
    .overlay(alignment: .trailing) {
      Rectangle().fill(DS.strokeSubtle).frame(width: 1)
    }
  }
}

struct SidebarItemView: View {
  let page: SettingsPage
  let selected: Bool
  let accent: Color
  let action: () -> Void
  @ObservedObject private var hoverModel = HoverModel()
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var hovering: Bool { hoverModel.hovering }

  var body: some View {
    Button(action: action) {
      HStack(spacing: 10) {
        Image(systemName: page.icon)
          .font(.system(size: 14, weight: .medium))
          .frame(width: 16)
          .foregroundColor(selected ? accent : DS.textSecondary)
        Text(page.title)
          .font(.ds(12.5, selected ? .semibold : .medium))
          .foregroundColor(selected ? DS.textPrimary : DS.textSecondary)
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 12)
      .frame(height: 36)
      .background(
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .fill(selected ? accent.opacity(0.15) : (hovering ? DS.cardHover : Color.clear))
      )
      .overlay(alignment: .leading) {
        if selected {
          RoundedRectangle(cornerRadius: 2, style: .continuous)
            .fill(accent)
            .frame(width: 3, height: 18)
        }
      }
      .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
    .buttonStyle(.plain)
    .onHover { hoverModel.hovering = $0 }
    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: selected)
    .accessibilityLabel(page.title)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

struct WallpaperPreviewRepresentable: NSViewRepresentable {
  @ObservedObject var vm: SettingsViewModel

  final class Coordinator {
    weak var vm: SettingsViewModel?
    init(vm: SettingsViewModel) { self.vm = vm }
  }

  func makeCoordinator() -> Coordinator { Coordinator(vm: vm) }

  func makeNSView(context: Context) -> WallpaperPreviewView {
    let v = WallpaperPreviewView(frame: NSRect(x: 0, y: 0, width: 600, height: 375))
    v.translatesAutoresizingMaskIntoConstraints = true
    DispatchQueue.main.async { [weak vm] in
      vm?.attachPreview(v)
    }
    return v
  }

  func updateNSView(_ nsView: WallpaperPreviewView, context: Context) {
    DispatchQueue.main.async { [weak vm] in
      vm?.syncPreviewIfNeeded(force: false)
    }
  }

  static func dismantleNSView(_ nsView: WallpaperPreviewView, coordinator: Coordinator) {
    coordinator.vm?.detachPreview(nsView)
  }
}
