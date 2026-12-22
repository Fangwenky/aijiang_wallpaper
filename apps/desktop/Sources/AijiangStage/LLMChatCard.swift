import SwiftUI

/// 设置窗口「陪伴」页的「AI 对话（实验）」卡片（迭代 10，夜航玻璃风格）。
/// 默认关闭；API Key 只写 macOS 钥匙串；卡片明确列出会发送/不会发送的字段。
struct LLMChatCard: View {
  @ObservedObject var vm: SettingsViewModel

  private static let sentFields: [String] = [
    "角色人设 prompt（下方可编辑）",
    "当前时间（时:分 + 时段）",
    "她的状态与当前活动（如待机 / 专注 / 休息）",
    "好感度等级、触发方式（偶尔说话 / 点击）、最近话题分类",
    "模型名与生成参数（温度、最大长度）",
  ]

  var body: some View {
    GlassCard {
      VStack(alignment: .leading, spacing: 16) {
        header
        privacyBox
        baseURLField
        modelField
        apiKeyField
        personaField
        tuningRow
        actionRow
        if let err = vm.llmInlineError {
          InlineErrorView(message: err)
        }
        testResultView
      }
    }
  }

  // MARK: - 头部

  private var header: some View {
    HStack(alignment: .center, spacing: 12) {
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 8) {
          Text("AI 对话（实验）")
            .font(.ds(13.5, .medium))
            .foregroundColor(DS.textPrimary)
          Text(vm.llmEnabled ? "已开启 · 仅请求你的端点" : "默认关闭 · 不联网")
            .font(.ds(10, .semibold))
            .foregroundColor(DS.textSecondary)
            .padding(.horizontal, 7)
            .frame(height: 18)
            .background(Capsule().fill(Color.white.opacity(0.08)))
            .overlay(Capsule().stroke(DS.strokeSubtle, lineWidth: 1))
        }
        Text("开启后，她偶尔说话和点击互动会由你自备的 OpenAI 兼容 AI 生成，而不是只念固定台词；失败会自动回退本地台词。")
          .font(.ds(11.5))
          .foregroundColor(DS.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 8)
      Toggle("", isOn: Binding(get: { vm.llmEnabled }, set: { vm.setLLMEnabled($0) }))
        .labelsHidden()
        .toggleStyle(.switch)
        .tint(vm.accentColor)
        .accessibilityLabel("开启 AI 对话")
    }
  }

  // MARK: - 隐私与字段说明

  private var privacyBox: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        Image(systemName: "lock.shield.fill")
          .font(.system(size: 11, weight: .medium))
          .foregroundColor(vm.accentColor)
        Text("隐私优先 · 只在你开启后请求你填写的端点")
          .font(.ds(11.5, .semibold))
          .foregroundColor(DS.textPrimary)
      }
      Text("API Key 只保存在 macOS 钥匙串，不写入 config.json、日志或诊断信息；默认不会连接 MiniMax 或任何第三方服务。")
        .font(.ds(11))
        .foregroundColor(DS.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
      Rectangle().fill(DS.strokeSubtle).frame(height: 1)
      Text("会发送给端点的字段")
        .font(.ds(11, .semibold))
        .foregroundColor(DS.textSecondary)
      VStack(alignment: .leading, spacing: 4) {
        ForEach(Self.sentFields, id: \.self) { line in
          HStack(alignment: .top, spacing: 6) {
            Circle().fill(vm.accentColor.opacity(0.8)).frame(width: 4, height: 4).padding(.top, 5)
            Text(line)
              .font(.ds(11))
              .foregroundColor(DS.textSecondary)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
      }
      Text("不会发送：Agent 工作状态与内容、文件与路径、项目名、聊天记录、系统信息。")
        .font(.ds(11))
        .foregroundColor(DS.textTertiary)
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.03)))
    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(DS.strokeSubtle, lineWidth: 1))
  }

  // MARK: - 表单字段

  private var baseURLField: some View {
    VStack(alignment: .leading, spacing: 6) {
      fieldLabel("Base URL", caption: "OpenAI 兼容端点；填到 /v1 或完整 …/v1/chat/completions 均可。仅允许 https://，本地模型可用 http://127.0.0.1 或 http://localhost。")
      TextField("https://api.openai.com/v1", text: Binding(get: { vm.llmBaseURL }, set: { vm.llmBaseURL = $0 }))
        .modifier(DSFieldStyle())
        .accessibilityLabel("Base URL")
    }
  }

  private var modelField: some View {
    VStack(alignment: .leading, spacing: 6) {
      fieldLabel("模型", caption: "服务商或本地模型支持的模型名，例如 gpt-4o-mini、qwen2.5、llama3.1。")
      TextField("例如 gpt-4o-mini", text: Binding(get: { vm.llmModel }, set: { vm.llmModel = $0 }))
        .modifier(DSFieldStyle())
        .accessibilityLabel("模型名称")
    }
  }

  private var apiKeyField: some View {
    VStack(alignment: .leading, spacing: 6) {
      fieldLabel("API Key", caption: "只保存到 macOS 钥匙串；输入框内容不会写入任何配置文件或日志。")
      HStack(spacing: 8) {
        Group {
          if vm.llmRevealKey {
            TextField(vm.llmHasKey ? "已保存在钥匙串 · 输入新的 Key 可替换" : "sk-…（只保存在 macOS 钥匙串）",
                      text: Binding(get: { vm.llmKeyInput }, set: { vm.llmKeyInput = $0 }))
          } else {
            SecureField(vm.llmHasKey ? "已保存在钥匙串 · 输入新的 Key 可替换" : "sk-…（只保存在 macOS 钥匙串）",
                        text: Binding(get: { vm.llmKeyInput }, set: { vm.llmKeyInput = $0 }))
          }
        }
        .modifier(DSFieldStyle())
        .accessibilityLabel("API Key")
        Button(action: { vm.llmRevealKey.toggle() }) {
          Image(systemName: vm.llmRevealKey ? "eye.slash" : "eye")
            .font(.system(size: 12, weight: .medium))
            .foregroundColor(DS.textSecondary)
            .frame(width: 30, height: 32)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(DS.input))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(DS.strokeSubtle, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(vm.llmRevealKey ? "隐藏 API Key" : "显示 API Key（仅屏幕可见，不写日志）")
        .accessibilityLabel(vm.llmRevealKey ? "隐藏 API Key" : "显示 API Key")
      }
      HStack(spacing: 8) {
        Circle()
          .fill(vm.llmHasKey ? DS.success : DS.textTertiary)
          .frame(width: 6, height: 6)
        Text(vm.llmKeyStatusText)
          .font(.ds(11))
          .foregroundColor(vm.llmHasKey ? DS.textSecondary : DS.textTertiary)
        Spacer(minLength: 8)
        let trimmedKey = vm.llmKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        DSButton(title: "保存到钥匙串", icon: "key.fill", kind: .secondary, height: 28, accent: vm.accentColor) {
          _ = vm.saveLLMKey()
        }
        .disabled(trimmedKey.isEmpty)
        .opacity(trimmedKey.isEmpty ? 0.5 : 1)
        if vm.llmHasKey {
          DSButton(title: "清除", icon: "trash", kind: .ghost, height: 28, accent: vm.accentColor) {
            vm.clearLLMKey()
          }
        }
      }
    }
  }

  private var personaField: some View {
    VStack(alignment: .leading, spacing: 6) {
      fieldLabel("角色人设 prompt", caption: "告诉她是什么性格、怎么说话。留空则使用默认人设；最多 1000 字。")
      TextEditor(text: Binding(get: { vm.llmPersona }, set: { vm.llmPersona = $0 }))
        .font(.ds(12.5))
        .foregroundColor(DS.textPrimary)
        .scrollContentBackground(.hidden)
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .frame(height: 92, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.input))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(DS.strokeSubtle, lineWidth: 1))
        .accessibilityLabel("角色人设")
      HStack {
        Spacer()
        Text("\(vm.llmPersona.count)/\(LLMDefaults.maxPersonaLength)")
          .font(.ds(10.5, mono: true))
          .foregroundColor(vm.llmPersona.count > LLMDefaults.maxPersonaLength ? DS.danger : DS.textTertiary)
      }
    }
  }

  private var tuningRow: some View {
    VStack(alignment: .leading, spacing: 10) {
      fieldLabel("调用频率与温度", caption: "每次触发只发一个请求（单飞），沿用气泡冷却并受每小时上限约束；失败后退避 30 秒，避免误刷额度。")
      HStack(spacing: 28) {
        HStack(spacing: 8) {
          Text("每小时最多")
            .font(.ds(12))
            .foregroundColor(DS.textSecondary)
          Text("\(vm.llmMaxPerHour)")
            .font(.ds(12.5, .semibold, mono: true))
            .foregroundColor(DS.textPrimary)
            .frame(minWidth: 24, alignment: .trailing)
          Stepper("", value: Binding(get: { vm.llmMaxPerHour }, set: { vm.llmMaxPerHour = max(1, min(120, $0)) }), in: 1...120)
            .labelsHidden()
            .tint(vm.accentColor)
          Text("次")
            .font(.ds(11.5))
            .foregroundColor(DS.textTertiary)
        }
        HStack(spacing: 8) {
          Text("温度")
            .font(.ds(12))
            .foregroundColor(DS.textSecondary)
          Slider(value: Binding(get: { vm.llmTemperature }, set: { vm.llmTemperature = ($0 * 10).rounded() / 10 }), in: 0...2, step: 0.1)
            .frame(width: 110)
            .tint(vm.accentColor)
          Text(String(format: "%.1f", vm.llmTemperature))
            .font(.ds(12.5, .semibold, mono: true))
            .foregroundColor(DS.textPrimary)
            .frame(width: 30, alignment: .trailing)
        }
        Spacer(minLength: 0)
      }
    }
  }

  private var actionRow: some View {
    HStack(spacing: 8) {
      DSButton(title: "保存设置", icon: "checkmark.circle", kind: .primary, accent: vm.accentColor) {
        _ = vm.commitLLMSettings()
      }
      DSButton(title: "测试连接", icon: "antenna.radiowaves.left.and.right", kind: .secondary, accent: vm.accentColor) {
        vm.testLLMConnection()
      }
      .disabled(vm.llmTestState.isTesting)
      .opacity(vm.llmTestState.isTesting ? 0.6 : 1)
      Spacer(minLength: 8)
      Text("修改后点「保存设置」生效")
        .font(.ds(11))
        .foregroundColor(DS.textTertiary)
    }
  }

  @ViewBuilder
  private var testResultView: some View {
    switch vm.llmTestState {
    case .idle:
      EmptyView()
    case .testing:
      HStack(spacing: 6) {
        ProgressView().controlSize(.small).scaleEffect(0.75)
        Text("正在测试连接…")
          .font(.ds(11.5))
          .foregroundColor(DS.textSecondary)
      }
    case .success(let reply, let ms):
      HStack(alignment: .top, spacing: 6) {
        Image(systemName: "checkmark.circle.fill")
          .font(.system(size: 11.5, weight: .semibold))
        Text("连接成功 · \(ms) ms · 模型回复：\(reply)")
          .font(.ds(11.5))
          .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 0)
      }
      .foregroundColor(DS.success)
    case .failure(let message):
      InlineErrorView(message: message)
    }
  }

  // MARK: - 小部件

  private func fieldLabel(_ title: String, caption: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(title)
        .font(.ds(12.5, .medium))
        .foregroundColor(DS.textPrimary)
      Text(caption)
        .font(.ds(11))
        .foregroundColor(DS.textTertiary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}

private struct DSFieldStyle: ViewModifier {
  func body(content: Content) -> some View {
    content
      .textFieldStyle(.plain)
      .font(.ds(12.5, .medium, mono: true))
      .foregroundColor(DS.textPrimary)
      .padding(.horizontal, 10)
      .frame(height: 32)
      .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(DS.input))
      .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(DS.strokeSubtle, lineWidth: 1))
  }
}
