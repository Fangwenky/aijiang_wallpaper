import SwiftUI
import AppKit

struct OnboardingView: View {
  @ObservedObject var vm: OnboardingViewModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    ZStack {
      GlassBackground()
      HStack(spacing: 0) {
        visualArea
        contentArea
      }
    }
    .preferredColorScheme(.dark)
  }

  private var visualArea: some View {
    VStack {
      Spacer()
      ZStack {
        GeometryReader { _ in
          OnboardingPreviewRepresentable(vm: vm)
        }
        VStack {
          Spacer()
          HStack {
            Text("\(vm.theme.name) · \(vm.activePackShortName)")
              .font(.ds(12, .medium))
              .foregroundColor(DS.textPrimary)
              .padding(.horizontal, 12)
              .frame(height: 28)
              .background(Capsule().fill(Color.black.opacity(0.55)))
            Spacer()
          }
        }
        .padding(14)
      }
      .aspectRatio(16.0 / 10.0, contentMode: .fit)
      .padding(.horizontal, 28)
      .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 1))
      .shadow(color: .black.opacity(0.50), radius: 28, x: 0, y: 20)
      .padding(.horizontal, 28)
      Spacer()
      HStack(spacing: 8) {
        Image(systemName: "sparkles").font(.system(size: 11)).foregroundColor(vm.accentColor)
        Text("AI 酱壁纸引擎").font(.ds(11.5, .medium)).foregroundColor(DS.textTertiary)
        Spacer()
      }
      .padding(.horizontal, 32)
      .padding(.bottom, 28)
    }
    .frame(width: 380)
    .frame(maxHeight: .infinity)
  }

  private var contentArea: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Spacer()
        if vm.step < vm.totalSteps - 1 {
          Button("跳过") { vm.finish(skipped: true) }
            .buttonStyle(.plain)
            .font(.ds(11.5))
            .foregroundColor(DS.textTertiary)
            .accessibilityLabel("跳过引导")
        }
      }
      .frame(height: 28)
      .padding(.top, 16)
      Spacer().frame(height: 16)
      Group {
        switch vm.step {
        case 0: welcomeStep
        case 1: themeStep
        case 2: characterStep
        case 3: agentStep
        default: finishStep
        }
      }
      .id(vm.step)
      .transition(.opacity.combined(with: reduceMotion ? .identity : .offset(x: 16)))
      .frame(maxWidth: .infinity, alignment: .leading)
      Spacer(minLength: 16)
      bottomBar
    }
    .padding(.horizontal, 40)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: vm.step)
  }

  private var bottomBar: some View {
    HStack(spacing: 8) {
      ForEach(0..<vm.totalSteps, id: \.self) { i in
        Capsule()
          .fill(i == vm.step ? vm.accentColor : Color.white.opacity(0.16))
          .frame(width: i == vm.step ? 18 : 6, height: 6)
      }
      Spacer()
      if vm.step > 0 {
        DSButton(title: "上一步", kind: .secondary, height: 34, accent: vm.accentColor) { vm.back() }
      }
      DSButton(title: vm.primaryTitle, kind: .primary, height: 34, accent: vm.accentColor) { vm.next() }
    }
    .padding(.bottom, 26)
  }

  // MARK: - Step 0 欢迎

  private var welcomeStep: some View {
    VStack(alignment: .leading, spacing: 18) {
      Text("欢迎来到你的新壁纸")
        .font(.ds(28, .semibold))
        .foregroundColor(DS.textPrimary)
      VStack(alignment: .leading, spacing: 14) {
        featureRow(icon: "paintpalette", text: "好看的动态壁纸，整屏都是画面")
        featureRow(icon: "heart", text: "角色会说话、会陪你、能养好感")
        featureRow(icon: "sparkles", text: "连接本机 Agent，壁纸上就能看到她的工作状态")
      }
      Text("只需几步，挑一张壁纸和一位角色；之后随时可以在菜单栏「AI 酱」图标里调整。")
        .font(.ds(11.5))
        .foregroundColor(DS.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private func featureRow(icon: String, text: String) -> some View {
    HStack(alignment: .center, spacing: 12) {
      Image(systemName: icon)
        .font(.system(size: 15, weight: .medium))
        .foregroundColor(vm.accentColor)
        .frame(width: 22)
      Text(text).font(.ds(13)).foregroundColor(DS.textPrimary).fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }
  }

  // MARK: - Step 1 主题

  private var themeStep: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("挑一张你喜欢的壁纸").font(.ds(22, .semibold)).foregroundColor(DS.textPrimary)
      Text("两套主题都是程序绘制的动态壁纸，选中就会立即生效。")
        .font(.ds(12.5)).foregroundColor(DS.textSecondary)
      LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
        ForEach(WallpaperTheme.all, id: \.id) { theme in
          ThemeCard(theme: theme, selected: theme.id == vm.themeID, accent: vm.accentColor) {
            vm.selectTheme(theme.id)
          }
        }
      }
    }
  }

  // MARK: - Step 2 角色

  private var characterStep: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("让她成为你的桌面伙伴").font(.ds(22, .semibold)).foregroundColor(DS.textPrimary)
      Text("选一位你喜欢的 AI 娘；也可以把自己的角色包放进角色文件夹。")
        .font(.ds(12.5)).foregroundColor(DS.textSecondary)
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 10) {
          ForEach(vm.packs, id: \.id) { pack in
            CharacterCardView(pack: pack, shortName: vm.shortName(pack), image: vm.thumbnails[pack.id],
                              selected: pack.id == vm.activePackID, switching: false,
                              accent: vm.accentColor) {
              vm.selectCharacter(pack.id)
            }
            .frame(width: 96)
          }
        }
        .padding(.vertical, 2)
      }
      .frame(height: 130)
      if vm.showEmptyLocalState {
        EmptyStateCard(icon: "photo.on.rectangle.angled",
                       title: "现在先用内置的原创角色「\(vm.activePackShortName)」",
                       message: "想换成你喜欢的 AI 娘？点「打开角色文件夹」把角色包放进去，再点「重新扫描」即可。",
                       accent: vm.accentColor,
                       primaryTitle: "打开角色文件夹", primaryAction: { vm.openCharactersFolder() },
                       secondaryTitle: vm.rescanning ? "扫描中…" : "重新扫描", secondaryAction: { vm.rescanCharacters() })
      } else {
        Text("已找到 \(vm.packs.count) 个角色（本地 \(vm.localPackCount) 个\(vm.dynamicPackCount > 0 ? " · 动态 \(vm.dynamicPackCount) 个" : "")）· 已优先展示本地 AI 娘，点卡片即可切换")
          .font(.ds(11.5)).foregroundColor(DS.textTertiary)
      }
    }
  }

  // MARK: - Step 3 Agent 提示

  private var agentStep: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("连接你的 Agent（可选）").font(.ds(22, .semibold)).foregroundColor(DS.textPrimary)
      Text("如果你在用 Claude Code，她可以在壁纸上替你看着进度：思考中、执行工具、等待确认，一眼就能看到。")
        .font(.ds(12.5)).foregroundColor(DS.textSecondary).fixedSize(horizontal: false, vertical: true)
      VStack(alignment: .leading, spacing: 10) {
        onboardingStep(1, "复制命令", "把接入配置放进剪贴板")
        onboardingStep(2, "在终端执行", "先预览改动，确认后加 --confirm 并自动备份")
        onboardingStep(3, "回到壁纸看效果", "任务状态会出现在壁纸右上角与角色身上")
      }
      Text(vm.claudeCommandPreview)
        .font(.ds(11.5, mono: true))
        .foregroundColor(DS.textSecondary)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.input))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(DS.strokeSubtle, lineWidth: 1))
      HStack(spacing: 10) {
        DSButton(title: vm.copiedFlash ? "已复制 ✓" : "复制命令", icon: vm.copiedFlash ? nil : "doc.on.doc",
                 kind: .secondary, height: 30, accent: vm.accentColor) { vm.copyClaudeCommand() }
        Text("不接也完全不影响使用；不会自动修改你的 ~/.claude 配置。")
          .font(.ds(11.5)).foregroundColor(DS.textTertiary).fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  private func onboardingStep(_ n: Int, _ title: String, _ caption: String) -> some View {
    HStack(alignment: .center, spacing: 10) {
      ZStack {
        Circle().fill(vm.accentColor.opacity(0.16)).frame(width: 20, height: 20)
        Text("\(n)").font(.ds(11, .semibold, mono: true)).foregroundColor(vm.accentColor)
      }
      Text(title).font(.ds(12.5, .medium)).foregroundColor(DS.textPrimary)
      Text(caption).font(.ds(11.5)).foregroundColor(DS.textSecondary).lineLimit(1)
      Spacer(minLength: 0)
    }
  }

  // MARK: - Step 4 快捷键 / 停用还原

  private var finishStep: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("已经就位").font(.ds(22, .semibold)).foregroundColor(DS.textPrimary)
      Text("当前壁纸：\(vm.theme.name) · \(vm.activePackShortName)")
        .font(.ds(12.5)).foregroundColor(DS.textSecondary)
      GlassCard(padding: 16) {
        VStack(alignment: .leading, spacing: 14) {
          shortcutRow(keys: ["✦"], icon: "sparkles", text: "菜单栏图标：打开设置、切换主题/角色、暂停或停用")
          shortcutRow(keys: ["⌥", "⌘", "D"], icon: "moon", text: "停用壁纸，立刻回到你原本的壁纸")
          shortcutRow(keys: ["⌥", "⌘", "P"], icon: "pause", text: "暂停 / 继续动画")
        }
      }
      Text("想安静工作时按 ⌥⌘D 就能回到原壁纸；退出应用也会自动还原。")
        .font(.ds(11.5)).foregroundColor(DS.textSecondary).fixedSize(horizontal: false, vertical: true)
    }
  }

  private func shortcutRow(keys: [String], icon: String, text: String) -> some View {
    HStack(alignment: .center, spacing: 12) {
      Image(systemName: icon)
        .font(.system(size: 14, weight: .medium))
        .foregroundColor(vm.accentColor)
        .frame(width: 20)
      HStack(spacing: 4) {
        ForEach(Array(keys.enumerated()), id: \.offset) { _, k in
          Text(k)
            .font(.ds(11.5, .semibold, mono: true))
            .foregroundColor(DS.textPrimary)
            .padding(.horizontal, 6)
            .frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(DS.strokeSubtle, lineWidth: 1))
        }
      }
      .frame(minWidth: 68, alignment: .leading)
      Text(text).font(.ds(12.5)).foregroundColor(DS.textPrimary).fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }
  }
}

struct OnboardingPreviewRepresentable: NSViewRepresentable {
  @ObservedObject var vm: OnboardingViewModel

  final class Coordinator {
    weak var vm: OnboardingViewModel?
    init(vm: OnboardingViewModel) { self.vm = vm }
  }

  func makeCoordinator() -> Coordinator { Coordinator(vm: vm) }

  func makeNSView(context: Context) -> WallpaperPreviewView {
    let v = WallpaperPreviewView(frame: NSRect(x: 0, y: 0, width: 340, height: 212))
    v.translatesAutoresizingMaskIntoConstraints = true
    DispatchQueue.main.async { [weak vm] in vm?.attachPreview(v) }
    return v
  }

  func updateNSView(_ nsView: WallpaperPreviewView, context: Context) {
    DispatchQueue.main.async { [weak vm] in vm?.syncPreview() }
  }

  static func dismantleNSView(_ nsView: WallpaperPreviewView, coordinator: Coordinator) {
    coordinator.vm?.detachPreview(nsView)
  }
}
