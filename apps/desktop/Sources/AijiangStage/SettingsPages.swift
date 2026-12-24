import SwiftUI
import AppKit

// MARK: - 外观页

struct AppearancePage: View {
  @ObservedObject var vm: SettingsViewModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    VStack(alignment: .leading, spacing: 22) {
      previewBox
      themeSection
      characterSection
      if !vm.rejectedPacks.isEmpty { rejectedSection }
      advancedSection
    }
  }

  private var previewBox: some View {
    ZStack {
      GeometryReader { _ in
        WallpaperPreviewRepresentable(vm: vm)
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
      VStack {
        HStack {
          Spacer()
          HStack(spacing: 6) {
            Circle().fill(vm.accentColor).frame(width: 6, height: 6)
            Text("实时预览")
              .font(.ds(11.5, .medium))
              .foregroundColor(DS.textPrimary)
          }
          .padding(.horizontal, 10)
          .frame(height: 26)
          .background(Capsule().fill(Color.black.opacity(0.55)))
        }
        Spacer()
      }
      .padding(14)
    }
    .aspectRatio(16.0 / 10.0, contentMode: .fit)
    .frame(maxWidth: .infinity)
    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 1))
    .shadow(color: .black.opacity(0.50), radius: 26, x: 0, y: 18)
  }

  private var themeSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      SectionHeader(title: "壁纸主题", trailing: "共 \(WallpaperTheme.all.count) 套")
      LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], spacing: 16) {
        ForEach(WallpaperTheme.all, id: \.id) { theme in
          ThemeCard(theme: theme, selected: theme.id == vm.themeID, accent: vm.accentColor) {
            vm.selectTheme(theme.id)
          }
        }
      }
    }
  }

  private var characterSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .center, spacing: 10) {
        Text("角色").font(.ds(15, .semibold)).foregroundColor(DS.textPrimary)
        Text("共 \(vm.packs.count) 个 · 内置 \(vm.builtinPackCount) · 本地 \(vm.localPackCount)\(vm.dynamicPackCount > 0 ? " · 动态 \(vm.dynamicPackCount)" : "")")
          .font(.ds(12.5))
          .foregroundColor(DS.textTertiary)
        Spacer(minLength: 4)
        if vm.rescanning {
          ProgressView().controlSize(.small).scaleEffect(0.75)
        }
        DSButton(title: "打开角色文件夹", icon: "folder", kind: .secondary, height: 28, accent: vm.accentColor) {
          vm.openCharactersFolder()
        }
      }
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 92, maximum: 112), spacing: 12)], spacing: 12) {
        ForEach(vm.packs, id: \.id) { pack in
          CharacterCardView(pack: pack, shortName: vm.shortName(pack), image: vm.thumbnails[pack.id],
                            selected: pack.id == vm.activePackID, switching: vm.switchingPackID == pack.id,
                            accent: vm.accentColor) {
            vm.selectCharacter(pack.id)
          }
        }
      }
      if vm.showEmptyLocalState {
        EmptyStateCard(icon: "photo.on.rectangle.angled",
                       title: "还没有添加本地角色包（当前使用内置原创角色「\(vm.activePackShortName)」）",
                       message: "把角色包文件夹放进「角色」目录后，点「重新扫描」即可出现。",
                       accent: vm.accentColor,
                       primaryTitle: "打开角色文件夹", primaryAction: { vm.openCharactersFolder() },
                       secondaryTitle: "重新扫描", secondaryAction: { vm.rescanCharacters() })
      }
    }
  }

  private var rejectedSection: some View {
    GlassCard(padding: 16) {
      VStack(alignment: .leading, spacing: 8) {
        DisclosureRow(title: "\(vm.rejectedPacks.count) 个角色包未加载（查看原因）",
                      expanded: vm.showRejectedPacks, accent: vm.accentColor) {
          vm.showRejectedPacks.toggle()
        }
        if vm.showRejectedPacks {
          VStack(alignment: .leading, spacing: 6) {
            ForEach(vm.rejectedPacks) { r in
              HStack(alignment: .top, spacing: 8) {
                Text(r.dir).font(.ds(11.5, mono: true)).foregroundColor(DS.textSecondary)
                Text("—").font(.ds(11.5)).foregroundColor(DS.textTertiary)
                Text(r.reason).font(.ds(11.5)).foregroundColor(DS.textSecondary).fixedSize(horizontal: false, vertical: true)
              }
            }
          }
          .padding(.top, 2)
        }
      }
    }
  }

  private var advancedSection: some View {
    GlassCard(padding: 16) {
      VStack(alignment: .leading, spacing: 14) {
        DisclosureRow(title: "高级（渲染与性能）", hint: vm.showAdvanced ? "收起" : "展开",
                      expanded: vm.showAdvanced, accent: vm.accentColor) {
          withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { vm.showAdvanced.toggle() }
        }
        if vm.showAdvanced {
          VStack(alignment: .leading, spacing: 6) {
            Text("渲染方式").font(.ds(12.5, .medium)).foregroundColor(DS.textSecondary)
            PillSegmented(options: vm.rendererOptions(), selection: vm.renderer, accent: vm.accentColor) { vm.setRenderer($0) }
            Text("默认即可；WebGL 在部分机器上耗电更高。")
              .font(.ds(11.5)).foregroundColor(DS.textTertiary)
          }
          VStack(alignment: .leading, spacing: 6) {
            Text("待机流畅度").font(.ds(12.5, .medium)).foregroundColor(DS.textSecondary)
            PillSegmented(options: vm.fpsOptions(), selection: vm.fps, accent: vm.accentColor) { vm.setFPS($0) }
            Text("越高越顺滑，也越耗电；帧率会按绝对 CPU 时间预算自适应，电池供电时自动暂停动画。")
              .font(.ds(11.5)).foregroundColor(DS.textTertiary)
          }
          HStack(spacing: 10) {
            Text("空闲自动暂停").font(.ds(12.5, .medium)).foregroundColor(DS.textSecondary)
            Spacer()
            Stepper(value: Binding(get: { vm.idleSec }, set: { vm.setIdleSec($0) }), in: 10...3600, step: 10) {
              Text("空闲 \(vm.idleSec) 秒后暂停动画").font(.ds(12.5)).foregroundColor(DS.textPrimary)
            }
            .tint(vm.accentColor)
          }
        }
      }
    }
  }
}

// MARK: - 陪伴页

struct CompanionPage: View {
  @ObservedObject var vm: SettingsViewModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      bubbleCard
      dialogueCard
      LLMChatCard(vm: vm)
      affectionCard
    }
  }

  private var bubbleCard: some View {
    GlassCard {
      VStack(alignment: .leading, spacing: 16) {
        HStack(alignment: .center, spacing: 12) {
          VStack(alignment: .leading, spacing: 2) {
            Text("偶尔说说话").font(.ds(13.5, .medium)).foregroundColor(DS.textPrimary)
            Text("她会在桌面上时不时冒出一句话").font(.ds(11.5)).foregroundColor(DS.textSecondary)
          }
          Spacer()
          Toggle("", isOn: Binding(get: { vm.bubbleEnabled }, set: { vm.setBubbleEnabled($0) }))
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(vm.accentColor)
        }
        Rectangle().fill(DS.strokeSubtle).frame(height: 1)
        VStack(alignment: .leading, spacing: 8) {
          Text("说话频率").font(.ds(12.5, .medium)).foregroundColor(DS.textSecondary)
          PillSegmented(options: BubblePreset.selectable.map { SegmentedOption(value: $0, title: $0.title, subtitle: $0.subtitle) },
                        selection: vm.bubblePreset, accent: vm.accentColor) { vm.setBubblePreset($0) }
        }
        VStack(alignment: .leading, spacing: 8) {
          HStack {
            Text("显示时长").font(.ds(12.5, .medium)).foregroundColor(DS.textSecondary)
            Spacer()
            Text(String(format: "%.1f 秒", vm.bubbleDurationSec))
              .font(.ds(12.5, .semibold, mono: true))
              .foregroundColor(DS.textPrimary)
          }
          Slider(value: Binding(get: { vm.bubbleDurationSec }, set: { vm.previewBubbleDuration($0) }),
                 in: 2.0...8.0, step: 0.5,
                 onEditingChanged: { editing in if !editing { vm.commitBubbleDuration() } })
            .tint(vm.accentColor)
        }
        Rectangle().fill(DS.strokeSubtle).frame(height: 1)
        VStack(alignment: .leading, spacing: 12) {
          DisclosureRow(title: "自定义间隔…", expanded: vm.showCustomBubble, accent: vm.accentColor) {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { vm.showCustomBubble.toggle() }
          }
          if vm.showCustomBubble {
            VStack(alignment: .leading, spacing: 10) {
              HStack(spacing: 16) {
                customStepper(title: "最小间隔", value: vm.bubbleMin, range: 1...3600) { newV in
                  _ = vm.setCustomBubble(min: newV, max: vm.bubbleMax, cooldown: vm.bubbleCooldown)
                }
                customStepper(title: "最大间隔", value: vm.bubbleMax, range: 1...7200) { newV in
                  _ = vm.setCustomBubble(min: vm.bubbleMin, max: newV, cooldown: vm.bubbleCooldown)
                }
              }
              HStack(spacing: 16) {
                customStepper(title: "全局冷却", value: vm.bubbleCooldown, range: 0...3600) { newV in
                  vm.setCooldown(newV)
                }
                Spacer()
              }
              if let err = vm.bubbleInlineError {
                InlineErrorView(message: err)
              }
            }
          }
        }
      }
    }
  }

  private func customStepper(title: String, value: Int, range: ClosedRange<Int>, onChange: @escaping (Int) -> Void) -> some View {
    HStack(spacing: 8) {
      Text(title).font(.ds(12)).foregroundColor(DS.textSecondary)
      TextField("", value: Binding(get: { value }, set: { onChange(max(range.lowerBound, min(range.upperBound, $0))) }), format: .number)
        .textFieldStyle(.plain)
        .font(.ds(12.5, .medium, mono: true))
        .multilineTextAlignment(.trailing)
        .frame(width: 48)
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.input))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(DS.strokeSubtle, lineWidth: 1))
      Stepper("", value: Binding(get: { value }, set: { onChange(max(range.lowerBound, min(range.upperBound, $0))) }), in: range)
        .labelsHidden()
        .tint(vm.accentColor)
      Text("秒").font(.ds(11.5)).foregroundColor(DS.textTertiary)
    }
  }

  private var dialogueCard: some View {
    GlassCard {
      VStack(alignment: .leading, spacing: 12) {
        Text("台词来源").font(.ds(13.5, .medium)).foregroundColor(DS.textPrimary)
        HStack(spacing: 8) {
          Image(systemName: "text.bubble")
            .font(.system(size: 12))
            .foregroundColor(DS.textSecondary)
          Text(vm.dialogueDisplayName)
            .font(.ds(12.5, vm.dialoguePath == nil ? .regular : .medium))
            .foregroundColor(vm.dialoguePath == nil ? DS.textSecondary : DS.textPrimary)
            .lineLimit(1)
            .truncationMode(.middle)
            .help(vm.dialoguePath ?? "使用角色自带台词")
          Spacer(minLength: 0)
        }
        if let err = vm.dialogueError {
          InlineErrorView(message: err)
        }
        HStack(spacing: 8) {
          DSButton(title: "选择台词包…", icon: "doc.badge.plus", kind: .secondary, accent: vm.accentColor) {
            vm.chooseDialogue()
          }
          if vm.dialoguePath != nil {
            DSButton(title: "恢复默认", kind: .ghost, accent: vm.accentColor) {
              vm.clearDialogue()
            }
          }
          Spacer(minLength: 0)
        }
      }
    }
  }

  private var affectionCard: some View {
    GlassCard {
      VStack(alignment: .leading, spacing: 16) {
        HStack(spacing: 16) {
          ZStack {
            Circle().stroke(Color.white.opacity(0.10), lineWidth: 3)
            Circle()
              .trim(from: 0, to: CGFloat(vm.affectionFraction))
              .stroke(AngularGradient(gradient: Gradient(colors: vm.theme.gradientColors + [vm.theme.gradientColors[0]]), center: .center),
                      style: StrokeStyle(lineWidth: 3, lineCap: .round))
              .rotationEffect(.degrees(-90))
            Text("Lv.\(vm.affection.level)")
              .font(.ds(13, .semibold, mono: true))
              .foregroundColor(DS.textPrimary)
          }
          .frame(width: 44, height: 44)
          VStack(alignment: .leading, spacing: 6) {
            Text("\(vm.activePackShortName) 的好感度")
              .font(.ds(13.5, .semibold))
              .foregroundColor(DS.textPrimary)
            GeometryReader { geo in
              ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.10))
                Capsule()
                  .fill(LinearGradient(colors: vm.theme.gradientColors, startPoint: .leading, endPoint: .trailing))
                  .frame(width: max(0, geo.size.width * CGFloat(vm.affectionFraction)))
              }
            }
            .frame(height: 6)
            Text("\(vm.affection.xpInLevel) / \(vm.affection.xpNeeded) XP · 还差 \(vm.affectionXpRemaining) XP 升级")
              .font(.ds(11.5))
              .foregroundColor(DS.textSecondary)
          }
        }
        Rectangle().fill(DS.strokeSubtle).frame(height: 1)
        HStack(spacing: 0) {
          statColumn(value: "\(vm.affection.clicks)", label: "互动次数")
          statColumn(value: "\(vm.affection.companionSeconds / 60)", label: "陪伴分钟")
          statColumn(value: "\(vm.affection.totalXP)", label: "累计 XP")
        }
        HStack {
          Spacer()
          DSButton(title: "重置好感度…", icon: "arrow.counterclockwise", kind: .dangerText, accent: vm.accentColor) {
            vm.resetAffection()
          }
        }
      }
    }
  }

  private func statColumn(value: String, label: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(value).font(.ds(15, .semibold, mono: true)).foregroundColor(DS.textPrimary)
      Text(label).font(.ds(11.5)).foregroundColor(DS.textSecondary)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

// MARK: - Agent 联动页

struct AgentPage: View {
  @ObservedObject var vm: SettingsViewModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private static let timeFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "HH:mm"
    return f
  }()

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      statusCard
      legendSection
      connectCards
      summaryCard
      detailsCard
    }
  }

  private var statusCard: some View {
    GlassCard {
      VStack(alignment: .leading, spacing: 12) {
        HStack(alignment: .center, spacing: 12) {
          StatusDot(color: vm.agentStatusColor,
                    pulse: vm.agentState == .waiting_approval || vm.agentState == .thinking,
                    size: 10)
          VStack(alignment: .leading, spacing: 3) {
            Text(vm.agentStatusTitle)
              .font(.ds(13.5, .semibold))
              .foregroundColor(DS.textPrimary)
            Text(vm.agentStatusSubtitle)
              .font(.ds(11.5))
              .foregroundColor(DS.textSecondary)
              .fixedSize(horizontal: false, vertical: true)
          }
          Spacer(minLength: 4)
          if let d = vm.agentUpdatedAt {
            Text("最近更新 \(Self.timeFormatter.string(from: d))")
              .font(.ds(11.5))
              .foregroundColor(DS.textTertiary)
          }
        }
        if vm.connectorDegraded {
          BannerView(title: "本机通道未启动，已自动改用备用方式，不影响使用", message: "")
        }
      }
    }
  }

  private var legendSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        ForEach(Array(vm.agentLegend.enumerated()), id: \.offset) { _, item in
          HStack(spacing: 5) {
            Circle().fill(item.1).frame(width: 6, height: 6)
            Text(item.0).font(.ds(11.5, .medium)).foregroundColor(DS.textSecondary)
          }
          .padding(.horizontal, 9)
          .frame(height: 24)
          .background(Capsule().fill(Color.white.opacity(0.05)))
          .overlay(Capsule().stroke(DS.strokeSubtle, lineWidth: 1))
        }
        Spacer(minLength: 0)
      }
      Text("等待确认时会轻微闪动提醒").font(.ds(11.5)).foregroundColor(DS.textTertiary)
    }
  }

  private var connectCards: some View {
    VStack(spacing: 18) {
      integrationCard(
        icon: "terminal.fill",
        title: "接入 Claude Code",
        badge: "Hooks",
        steps: [
          (1, "复制接入指引", "只会把接入配置放进剪贴板，不会改动任何文件"),
          (2, "在终端执行", "去掉 --confirm 可只预览 diff；写入前自动备份 ~/.claude/settings.json"),
          (3, "回到壁纸看效果", "任务开始时，壁纸右上角与角色都会给出状态提示"),
        ],
        command: vm.claudeCommandPreview,
        copied: vm.copiedFlash,
        idleTitle: "复制命令",
        copiedTitle: "已复制 ✓",
        footnote: "不会自动修改你的 ~/.claude 配置",
        action: { vm.copyClaudeCommand() }
      )
      integrationCard(
        icon: "chevron.left.forwardslash.chevron.right",
        title: "接入 Codex CLI",
        badge: "notify",
        steps: [
          (1, "复制接入指引", "含 notify 写入命令与可选 hooks.json；不会自动修改任何文件"),
          (2, "在终端执行", "默认只预览 diff；--confirm 才先备份 ~/.codex/config.toml 再写入顶层 notify"),
          (3, "重启 Codex 看效果", "每轮结束壁纸显示「完成了」并加好感度；可选 hooks 还能看到执行过程"),
        ],
        command: vm.codexCommandPreview,
        copied: vm.codexCopiedFlash,
        idleTitle: "复制 Codex 指令",
        copiedTitle: "已复制 ✓",
        footnote: "已有其他 notify 时默认不覆盖（需 --replace）",
        action: { vm.copyCodexCommand() }
      )
      genericCard
    }
  }

  private func integrationCard(
    icon: String,
    title: String,
    badge: String,
    steps: [(Int, String, String)],
    command: String,
    copied: Bool,
    idleTitle: String,
    copiedTitle: String,
    footnote: String,
    action: @escaping () -> Void
  ) -> some View {
    GlassCard {
      VStack(alignment: .leading, spacing: 14) {
        HStack(alignment: .center, spacing: 10) {
          ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
              .fill(vm.accentColor.opacity(0.14))
              .frame(width: 28, height: 28)
            Image(systemName: icon)
              .font(.system(size: 12.5, weight: .semibold))
              .foregroundColor(vm.accentColor)
          }
          Text(title).font(.ds(13.5, .semibold)).foregroundColor(DS.textPrimary)
          Text(badge)
            .font(.ds(10.5, .medium, mono: true))
            .foregroundColor(vm.accentColor)
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(Capsule().fill(vm.accentColor.opacity(0.12)))
            .overlay(Capsule().stroke(vm.accentColor.opacity(0.22), lineWidth: 1))
          Spacer(minLength: 0)
          Text("3 步").font(.ds(11)).foregroundColor(DS.textTertiary)
        }
        VStack(alignment: .leading, spacing: 10) {
          ForEach(steps, id: \.0) { step in
            stepRow(step.0, step.1, caption: step.2)
          }
        }
        commandBox(command)
        HStack(spacing: 10) {
          DSButton(title: copied ? copiedTitle : idleTitle,
                   icon: copied ? nil : "doc.on.doc",
                   kind: .primary, height: 32, accent: vm.accentColor, action: action)
          Text(footnote).font(.ds(11.5)).foregroundColor(DS.textTertiary)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 0)
        }
      }
    }
  }

  private var genericCard: some View {
    GlassCard {
      VStack(alignment: .leading, spacing: 14) {
        HStack(alignment: .center, spacing: 10) {
          ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
              .fill(vm.accentColor.opacity(0.14))
              .frame(width: 28, height: 28)
            Image(systemName: "puzzlepiece.extension.fill")
              .font(.system(size: 12.5, weight: .semibold))
              .foregroundColor(vm.accentColor)
          }
          Text("其他 Agent · MCP / CLI / 状态文件").font(.ds(13.5, .semibold)).foregroundColor(DS.textPrimary)
          Spacer(minLength: 0)
          Text("通用").font(.ds(11)).foregroundColor(DS.textTertiary)
        }
        Text("任何支持 MCP 的 Agent（Claude Code、Codex、Cursor、Gemini CLI…）都能通过 stdio MCP Server 主动上报状态；不支持 MCP 的脚本可以用命令行或状态文件。")
          .font(.ds(12)).foregroundColor(DS.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 8) {
          capabilityChip("MCP Server", value: "aijiang-agent mcp")
          capabilityChip("工具", value: "report_status · notify_done")
          capabilityChip("状态文件", value: "~/.aijiang/agents/*.json")
        }
        commandBox(vm.mcpCommandPreview + "\n" + vm.cliCommandPreview)
        HStack(spacing: 10) {
          DSButton(title: vm.mcpCopiedFlash ? "已复制 ✓" : "复制 MCP 配置",
                   icon: vm.mcpCopiedFlash ? nil : "doc.on.doc",
                   kind: .secondary, height: 32, accent: vm.accentColor) {
            vm.copyMCPConfig()
          }
          Text("仅本机 Unix Socket 与状态文件，不监听网络端口").font(.ds(11.5)).foregroundColor(DS.textTertiary)
          Spacer(minLength: 0)
        }
      }
    }
  }

  private func capabilityChip(_ title: String, value: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(title).font(.ds(10.5, .medium)).foregroundColor(DS.textTertiary)
      Text(value)
        .font(.ds(10.5, .medium, mono: true))
        .foregroundColor(DS.textSecondary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
    .padding(.horizontal, 10)
    .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.035)))
    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(DS.strokeSubtle, lineWidth: 1))
  }

  private func commandBox(_ text: String) -> some View {
    Text(text)
      .font(.ds(11.5, mono: true))
      .foregroundColor(DS.textSecondary)
      .textSelection(.enabled)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(12)
      .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.input))
      .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(DS.strokeSubtle, lineWidth: 1))
  }

  private func stepRow(_ n: Int, _ title: String, caption: String) -> some View {
    HStack(alignment: .top, spacing: 10) {
      ZStack {
        Circle().fill(vm.accentColor.opacity(0.16)).frame(width: 20, height: 20)
        Text("\(n)").font(.ds(11, .semibold, mono: true)).foregroundColor(vm.accentColor)
      }
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.ds(12.5, .medium)).foregroundColor(DS.textPrimary)
        Text(caption).font(.ds(11.5)).foregroundColor(DS.textSecondary).fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 0)
    }
  }

  private var summaryCard: some View {
    GlassCard(padding: 16) {
      HStack(alignment: .center, spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          Text("允许把任务摘要显示在壁纸上").font(.ds(13, .medium)).foregroundColor(DS.textPrimary)
          Text("默认关闭。开启后仅在壁纸上显示你 Agent 报告的一行摘要，只保存在本机。")
            .font(.ds(11.5)).foregroundColor(DS.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 8)
        Toggle("", isOn: Binding(get: { vm.captureSummary }, set: { vm.setSummary($0) }))
          .labelsHidden()
          .toggleStyle(.switch)
          .tint(vm.accentColor)
      }
    }
  }

  private var detailsCard: some View {
    GlassCard(padding: 16) {
      VStack(alignment: .leading, spacing: 10) {
        DisclosureRow(title: "连接器详情",
                      hint: vm.connectorDegraded ? "备用模式" : (vm.connectorListening ? "仅本机通信" : "未监听"),
                      expanded: vm.showConnectorDetails, accent: vm.accentColor) {
          withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { vm.showConnectorDetails.toggle() }
        }
        if vm.showConnectorDetails {
          VStack(alignment: .leading, spacing: 10) {
            detailRow("本机通道地址", vm.socketPath)
            detailRow("状态文件目录", vm.agentsDir)
            detailRow("访问权限", "目录 0700 · 通道 \(vm.socketModeText)")
            HStack {
              Spacer()
              DSButton(title: "打开连接器目录", icon: "folder", kind: .secondary, height: 28, accent: vm.accentColor) {
                vm.openConnectorDir()
              }
            }
          }
        }
      }
    }
  }

  private func detailRow(_ label: String, _ value: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(label).font(.ds(11.5)).foregroundColor(DS.textTertiary)
      Text(value)
        .font(.ds(11.5, mono: true))
        .foregroundColor(DS.textSecondary)
        .lineLimit(1)
        .truncationMode(.middle)
        .textSelection(.enabled)
    }
  }
}

// MARK: - 隐私与数据页

struct PrivacyPage: View {
  @ObservedObject var vm: SettingsViewModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      conclusionCard
      dataCard
      fullExplanationCard
    }
  }

  private var conclusionCard: some View {
    GlassCard {
      VStack(alignment: .leading, spacing: 16) {
        ForEach(PrivacyCopy.highlights) { row in
          privacyRow(icon: row.icon, title: row.title, detail: row.detail)
        }
      }
    }
  }

  private func privacyRow(icon: String, title: String, detail: String) -> some View {
    HStack(alignment: .top, spacing: 12) {
      Image(systemName: icon)
        .font(.system(size: 16, weight: .medium))
        .foregroundColor(vm.accentColor)
        .frame(width: 22)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.ds(13, .medium)).foregroundColor(DS.textPrimary)
        Text(detail).font(.ds(11.5)).foregroundColor(DS.textSecondary).fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 0)
    }
  }

  private var dataCard: some View {
    GlassCard {
      VStack(alignment: .leading, spacing: 14) {
        Text("数据位置").font(.ds(13.5, .semibold)).foregroundColor(DS.textPrimary)
        pathRow(label: "应用数据", path: vm.appDataPath, actionTitle: "打开文件夹") { vm.openAppDataDir() }
        pathRow(label: "连接器数据", path: vm.connectorDataPath, actionTitle: "打开文件夹") { vm.openConnectorDir() }
        VStack(alignment: .leading, spacing: 4) {
          Text("好感度存档").font(.ds(12.5, .medium)).foregroundColor(DS.textSecondary)
          HStack(spacing: 8) {
            Text("affection.sqlite").font(.ds(11.5, mono: true)).foregroundColor(DS.textSecondary)
            Spacer(minLength: 0)
            Text("本地 SQLite，自动备份").font(.ds(11.5)).foregroundColor(DS.textTertiary)
          }
        }
      }
    }
  }

  private func pathRow(label: String, path: String, actionTitle: String, action: @escaping () -> Void) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(label).font(.ds(12.5, .medium)).foregroundColor(DS.textSecondary)
      HStack(spacing: 10) {
        Text(path)
          .font(.ds(11.5, mono: true))
          .foregroundColor(DS.textSecondary)
          .lineLimit(1)
          .truncationMode(.middle)
          .textSelection(.enabled)
        Spacer(minLength: 4)
        DSButton(title: actionTitle, icon: "folder", kind: .secondary, height: 28, accent: vm.accentColor, action: action)
      }
    }
  }

  private var fullExplanationCard: some View {
    GlassCard(padding: 16) {
      VStack(alignment: .leading, spacing: 10) {
        DisclosureRow(title: "查看完整说明", expanded: vm.showFullPrivacy, accent: vm.accentColor) {
          withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { vm.showFullPrivacy.toggle() }
        }
        if vm.showFullPrivacy {
          VStack(alignment: .leading, spacing: 8) {
            ForEach(PrivacyCopy.fullExplanation, id: \.self) { line in
              Text(line)
            }
          }
          .font(.ds(11.5))
          .foregroundColor(DS.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
        }
      }
    }
  }
}

// MARK: - 关于页

struct AboutPage: View {
  @ObservedObject var vm: SettingsViewModel

  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      HStack(spacing: 18) {
        AppIconView(accent: vm.accentColor)
        VStack(alignment: .leading, spacing: 4) {
          Text("AI 酱壁纸引擎").font(.ds(22, .semibold)).foregroundColor(DS.textPrimary)
          Text("v\(vm.version)").font(.ds(12.5)).foregroundColor(DS.textSecondary)
          Text("把 AI 娘做成活的动态壁纸").font(.ds(12.5)).foregroundColor(DS.textSecondary)
        }
        Spacer()
      }
      GlassCard {
        VStack(alignment: .leading, spacing: 14) {
          infoRow(label: "项目地址") {
            DSButton(title: "Fangwenky/aijiang_wallpaper", icon: "arrow.up.right.square", kind: .ghost, height: 26, accent: vm.accentColor) {
              vm.openProjectURL()
            }
          }
          Rectangle().fill(DS.strokeSubtle).frame(height: 1)
          infoRow(label: "许可证") {
            Text("MIT（仅引擎代码）").font(.ds(12.5)).foregroundColor(DS.textPrimary)
          }
          Rectangle().fill(DS.strokeSubtle).frame(height: 1)
          VStack(alignment: .leading, spacing: 3) {
            Text("素材").font(.ds(11.5)).foregroundColor(DS.textTertiary)
            Text("内置角色与壁纸主题均为项目原创绘制；本地角色包由用户自备，不随应用分发。")
              .font(.ds(12.5))
              .foregroundColor(DS.textSecondary)
              .fixedSize(horizontal: false, vertical: true)
          }
          Rectangle().fill(DS.strokeSubtle).frame(height: 1)
          VStack(alignment: .leading, spacing: 3) {
            Text(PrivacyCopy.aboutTitle).font(.ds(11.5)).foregroundColor(DS.textTertiary)
            Text(PrivacyCopy.aboutSummary)
              .font(.ds(12.5))
              .foregroundColor(DS.textSecondary)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
      }
      HStack(spacing: 12) {
        DSButton(title: "重新查看引导", icon: "sparkles", kind: .secondary, height: 32, accent: vm.accentColor) {
          vm.showOnboardingAgain()
        }
        Spacer()
        Text("通过 GitHub Releases 发布更新").font(.ds(11.5)).foregroundColor(DS.textTertiary)
      }
    }
  }

  private func infoRow<Content: View>(label: String, @ViewBuilder content: () -> Content) -> some View {
    HStack(alignment: .center, spacing: 12) {
      Text(label).font(.ds(11.5)).foregroundColor(DS.textTertiary).frame(width: 64, alignment: .leading)
      content()
      Spacer(minLength: 0)
    }
  }
}
