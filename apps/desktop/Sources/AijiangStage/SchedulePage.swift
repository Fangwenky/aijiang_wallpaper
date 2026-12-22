import SwiftUI

/// 日程页（迭代 8）：待机活动 / 番茄钟 / 定时提醒，沿用夜航玻璃样式。
struct SchedulePage: View {
  @ObservedObject var vm: SettingsViewModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      activityCard
      pomodoroCard
      remindersCard
    }
  }

  // MARK: - 待机活动

  private var activityCard: some View {
    GlassCard {
      VStack(alignment: .leading, spacing: 16) {
        HStack(alignment: .center, spacing: 12) {
          VStack(alignment: .leading, spacing: 2) {
            Text("待机活动").font(.ds(13.5, .medium)).foregroundColor(DS.textPrimary)
            Text("她在桌面待机时会自己找点小事做，切换很轻，不会抢焦点")
              .font(.ds(11.5)).foregroundColor(DS.textSecondary).fixedSize(horizontal: false, vertical: true)
          }
          Spacer()
          Toggle("", isOn: Binding(get: { vm.activitiesEnabled }, set: { vm.setActivitiesEnabled($0) }))
            .labelsHidden().toggleStyle(.switch).tint(vm.accentColor)
        }
        Rectangle().fill(DS.strokeSubtle).frame(height: 1)
        VStack(alignment: .leading, spacing: 10) {
          HStack {
            Text("活动偏好").font(.ds(12.5, .medium)).foregroundColor(DS.textSecondary)
            Spacer()
            HStack(spacing: 6) {
              Circle().fill(vm.accentColor).frame(width: 5, height: 5)
              Text("现在：\(vm.scheduleActivityTitle)").font(.ds(11.5, .medium)).foregroundColor(DS.textPrimary)
            }
          }
          ForEach(SettingsViewModel.weightedActivityIDs, id: \.self) { id in
            weightRow(id)
          }
          Text("权重越高越常出现；0 表示不参与。夜间（22:00–6:00）会安静打瞌睡，空闲时自动休息。")
            .font(.ds(11)).foregroundColor(DS.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .opacity(vm.activitiesEnabled ? 1 : 0.45)
        .allowsHitTesting(vm.activitiesEnabled)
        Rectangle().fill(DS.strokeSubtle).frame(height: 1)
        VStack(spacing: 12) {
          toggleRow(title: "夜间自动休息", caption: "22:00–6:00 自动打瞌睡，不打扰你", isOn: vm.restAtNight, disabled: !vm.activitiesEnabled) {
            vm.setRestAtNight($0)
          }
          toggleRow(title: "空闲时自动休息", caption: "系统空闲（离开电脑）后她会眯一会儿", isOn: vm.restWhenIdle, disabled: !vm.activitiesEnabled) {
            vm.setRestWhenIdle($0)
          }
        }
        .opacity(vm.activitiesEnabled ? 1 : 0.45)
        .allowsHitTesting(vm.activitiesEnabled)
      }
    }
  }

  private func weightRow(_ id: String) -> some View {
    HStack(spacing: 12) {
      Text(ActivityCatalog.title(id))
        .font(.ds(12.5, .medium))
        .foregroundColor(DS.textPrimary)
        .frame(width: 56, alignment: .leading)
      Slider(value: Binding(get: { Double(vm.activityWeight(id)) }, set: { vm.setActivityWeight(id, Int($0.rounded())) }), in: 0...10, step: 1)
        .tint(vm.accentColor)
      Text("\(vm.activityWeight(id))")
        .font(.ds(12, .semibold, mono: true))
        .foregroundColor(vm.activityWeight(id) == 0 ? DS.textTertiary : DS.textPrimary)
        .frame(width: 20, alignment: .trailing)
    }
  }

  // MARK: - 番茄钟

  private var pomodoroCard: some View {
    GlassCard {
      VStack(alignment: .leading, spacing: 16) {
        HStack(alignment: .center, spacing: 12) {
          VStack(alignment: .leading, spacing: 2) {
            Text("番茄钟").font(.ds(13.5, .medium)).foregroundColor(DS.textPrimary)
            Text("专注一阵、休息一下；专注时角色安静陪着你，左上角显示剩余时间")
              .font(.ds(11.5)).foregroundColor(DS.textSecondary).fixedSize(horizontal: false, vertical: true)
          }
          Spacer()
          Toggle("", isOn: Binding(get: { vm.pomodoroEnabled }, set: { vm.setPomodoroEnabled($0) }))
            .labelsHidden().toggleStyle(.switch).tint(vm.accentColor)
        }
        if vm.pomodoroEnabled {
          pomodoroStatus
            .transition(.opacity)
        }
        Rectangle().fill(DS.strokeSubtle).frame(height: 1)
        VStack(alignment: .leading, spacing: 12) {
          HStack(spacing: 16) {
            minuteStepper(title: "专注", value: vm.pomodoroFocusMin, range: 5...120) { vm.setPomodoroFocusMin($0) }
            minuteStepper(title: "休息", value: vm.pomodoroRestMin, range: 1...60) { vm.setPomodoroRestMin($0) }
            Spacer(minLength: 0)
          }
          toggleRow(title: "自动开始下一轮", caption: "休息结束后自动进入下一轮专注；关闭则完成一轮后停止", isOn: vm.pomodoroAutoCycle) {
            vm.setPomodoroAutoCycle($0)
          }
        }
      }
    }
  }

  private var pomodoroStatus: some View {
    HStack(spacing: 14) {
      ZStack {
        Circle().fill(vm.accentColor.opacity(0.14)).frame(width: 34, height: 34)
        Image(systemName: vm.pomodoroPhaseKind == "focus" ? "target" : "cup.and.saucer")
          .font(.system(size: 14, weight: .medium))
          .foregroundColor(vm.accentColor)
      }
      VStack(alignment: .leading, spacing: 5) {
        HStack(spacing: 8) {
          Text(vm.pomodoroPhaseKind == "focus" ? "专注中" : (vm.pomodoroPhaseKind == "break" ? "休息中" : "未开始"))
            .font(.ds(12.5, .semibold)).foregroundColor(DS.textPrimary)
          if !vm.pomodoroRoundText.isEmpty {
            Text(vm.pomodoroRoundText).font(.ds(11.5)).foregroundColor(DS.textSecondary)
          }
          Spacer(minLength: 0)
          Text(vm.pomodoroRemainingText)
            .font(.ds(15, .semibold, mono: true))
            .foregroundColor(vm.accentColor)
        }
        GeometryReader { geo in
          ZStack(alignment: .leading) {
            Capsule().fill(Color.white.opacity(0.10))
            Capsule()
              .fill(LinearGradient(colors: vm.theme.gradientColors, startPoint: .leading, endPoint: .trailing))
              .frame(width: max(0, geo.size.width * CGFloat(vm.pomodoroProgress)))
          }
        }
        .frame(height: 5)
      }
    }
    .padding(12)
    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.input))
    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(DS.strokeSubtle, lineWidth: 1))
  }

  private func minuteStepper(title: String, value: Int, range: ClosedRange<Int>, onChange: @escaping (Int) -> Void) -> some View {
    HStack(spacing: 8) {
      Text(title).font(.ds(12)).foregroundColor(DS.textSecondary)
      TextField("", value: Binding(get: { value }, set: { onChange(max(range.lowerBound, min(range.upperBound, $0))) }), format: .number)
        .textFieldStyle(.plain)
        .font(.ds(12.5, .medium, mono: true))
        .multilineTextAlignment(.trailing)
        .frame(width: 44)
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.input))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(DS.strokeSubtle, lineWidth: 1))
      Stepper("", value: Binding(get: { value }, set: { onChange(max(range.lowerBound, min(range.upperBound, $0))) }), in: range)
        .labelsHidden().tint(vm.accentColor)
      Text("分钟").font(.ds(11.5)).foregroundColor(DS.textTertiary)
    }
  }

  // MARK: - 定时提醒

  private var remindersCard: some View {
    GlassCard {
      VStack(alignment: .leading, spacing: 14) {
        HStack(alignment: .center, spacing: 12) {
          VStack(alignment: .leading, spacing: 2) {
            Text("定时提醒").font(.ds(13.5, .medium)).foregroundColor(DS.textPrimary)
            Text("到点时她会在壁纸上轻声提醒你，可以设成每天或只提醒一次")
              .font(.ds(11.5)).foregroundColor(DS.textSecondary).fixedSize(horizontal: false, vertical: true)
          }
          Spacer()
          Text("\(vm.reminders.count) 条").font(.ds(11.5, .medium, mono: true)).foregroundColor(DS.textTertiary)
        }
        if vm.reminders.isEmpty {
          emptyReminders
        } else {
          VStack(spacing: 8) {
            ForEach(vm.reminders) { item in
              reminderRow(item)
            }
          }
        }
        Rectangle().fill(DS.strokeSubtle).frame(height: 1)
        addForm
        if let err = vm.reminderInlineError {
          InlineErrorView(message: err)
        }
        Rectangle().fill(DS.strokeSubtle).frame(height: 1)
        toggleRow(title: "系统通知", caption: "可选：到点时额外发一条 macOS 通知（首次开启会请求授权，拒绝也不影响气泡提醒）", isOn: vm.systemNotifications) {
          vm.setSystemNotifications($0)
        }
        HStack(spacing: 6) {
          Image(systemName: vm.systemNotifications ? "bell.badge" : "bell.slash")
            .font(.system(size: 10.5))
            .foregroundColor(DS.textTertiary)
          Text(vm.notificationStatusText).font(.ds(11)).foregroundColor(DS.textTertiary)
          Spacer(minLength: 0)
        }
      }
    }
  }

  private var emptyReminders: some View {
    HStack(spacing: 10) {
      Image(systemName: "bell").font(.system(size: 14)).foregroundColor(DS.textTertiary)
      VStack(alignment: .leading, spacing: 2) {
        Text("还没有提醒").font(.ds(12.5, .medium)).foregroundColor(DS.textSecondary)
        Text("在下面写下时间与一句话，她到点会提醒你").font(.ds(11.5)).foregroundColor(DS.textTertiary)
      }
      Spacer(minLength: 0)
    }
    .padding(14)
    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.card.opacity(0.5)))
    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
  }

  private func reminderRow(_ item: ReminderItem) -> some View {
    let enabled = ReminderEngine.isEnabled(item)
    return HStack(spacing: 12) {
      Text(item.time)
        .font(.ds(15, .semibold, mono: true))
        .foregroundColor(enabled ? vm.accentColor : DS.textTertiary)
        .frame(width: 52, alignment: .leading)
      VStack(alignment: .leading, spacing: 2) {
        Text(item.text)
          .font(.ds(12.5, .medium))
          .foregroundColor(enabled ? DS.textPrimary : DS.textSecondary)
          .lineLimit(1)
          .truncationMode(.tail)
        HStack(spacing: 6) {
          Text(vm.reminderRepeatText(item)).font(.ds(11)).foregroundColor(DS.textTertiary)
          Text("·").font(.ds(11)).foregroundColor(DS.textTertiary)
          Text(vm.reminderNextText(item)).font(.ds(11)).foregroundColor(DS.textTertiary)
        }
      }
      Spacer(minLength: 4)
      Toggle("", isOn: Binding(get: { enabled }, set: { vm.setReminderEnabled(item.id, $0) }))
        .labelsHidden().toggleStyle(.switch).controlSize(.mini).tint(vm.accentColor)
      Button(action: { vm.removeReminder(item.id) }) {
        Image(systemName: "trash")
          .font(.system(size: 11.5, weight: .medium))
          .foregroundColor(DS.textTertiary)
          .frame(width: 26, height: 26)
          .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.04)))
      }
      .buttonStyle(.plain)
      .help("删除这条提醒")
      .accessibilityLabel("删除提醒 \(item.time) \(item.text)")
    }
    .padding(.horizontal, 12)
    .frame(minHeight: 48)
    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.card.opacity(0.7)))
    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(DS.strokeSubtle, lineWidth: 1))
    .opacity(enabled ? 1 : 0.72)
  }

  private var addForm: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("添加提醒").font(.ds(12.5, .medium)).foregroundColor(DS.textSecondary)
      HStack(spacing: 8) {
        DatePicker("", selection: Binding(get: { vm.newReminderTime }, set: { vm.newReminderTime = $0 }), displayedComponents: .hourAndMinute)
          .labelsHidden()
          .environment(\.locale, Locale(identifier: "zh_CN"))
        Picker("", selection: Binding(get: { vm.newReminderOnce }, set: { vm.newReminderOnce = $0 })) {
          Text("每天").tag(false)
          Text("一次").tag(true)
        }
        .labelsHidden().pickerStyle(.segmented).frame(width: 108)
        if vm.newReminderOnce {
          DatePicker("", selection: Binding(get: { vm.newReminderDate }, set: { vm.newReminderDate = $0 }), displayedComponents: .date)
            .labelsHidden()
            .environment(\.locale, Locale(identifier: "zh_CN"))
        }
        Spacer(minLength: 0)
      }
      HStack(spacing: 8) {
        TextField("想让她提醒你什么？例如：喝水、站起来活动一下", text: Binding(get: { vm.newReminderText }, set: { vm.newReminderText = $0 }))
          .textFieldStyle(.plain)
          .font(.ds(12.5))
          .padding(.horizontal, 10)
          .frame(height: 32)
          .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(DS.input))
          .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(DS.strokeSubtle, lineWidth: 1))
          .onSubmit { vm.addReminderFromForm() }
        DSButton(title: "添加", icon: "plus", kind: .primary, height: 32, accent: vm.accentColor) {
          vm.addReminderFromForm()
        }
      }
    }
  }

  private func toggleRow(title: String, caption: String, isOn: Bool, disabled: Bool = false, onChange: @escaping (Bool) -> Void) -> some View {
    HStack(alignment: .center, spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.ds(12.5, .medium)).foregroundColor(DS.textPrimary)
        Text(caption).font(.ds(11.5)).foregroundColor(DS.textSecondary).fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 8)
      Toggle("", isOn: Binding(get: { isOn }, set: { onChange($0) }))
        .labelsHidden().toggleStyle(.switch).tint(vm.accentColor).disabled(disabled)
    }
  }
}
