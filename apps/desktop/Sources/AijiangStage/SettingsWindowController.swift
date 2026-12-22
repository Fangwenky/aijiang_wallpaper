import Cocoa
import UniformTypeIdentifiers
import ConnectorCore

private final class FlippedDocumentView: NSView {
  override var isFlipped: Bool { true }
}

/// 最小可用设置面板：原生 AppKit 普通窗口（level = .normal，不置顶、不常驻浮层）。
/// 配置读写全部经 StageController → ConfigStore（schema v2 校验/迁移）。
final class SettingsWindowController: NSObject, NSWindowDelegate {
  weak var controller: StageController?
  private(set) var window: NSWindow!
  private var scrollView: NSScrollView!
  private var docView: FlippedDocumentView!
  private var stackView: NSStackView!
  private var didPosition = false

  private var characterPopup: NSPopUpButton!
  private var themePopup: NSPopUpButton!
  private var themeSummaryLabel: NSTextField!
  private var wallpaperFormLabel: NSTextField!
  private var previewView: WallpaperPreviewView!
  private var rendererPopup: NSPopUpButton!
  private var fpsPopup: NSPopUpButton!
  private var bubbleCheckbox: NSButton!
  private var bubbleMinField: NSTextField!
  private var bubbleMaxField: NSTextField!
  private var bubbleCooldownField: NSTextField!
  private var dialogueLabel: NSTextField!
  private var affectionLabel: NSTextField!
  private var connectorStatusLabel: NSTextField!
  private var connectorSessionLabel: NSTextField!
  private var connectorSocketLabel: NSTextField!
  private var connectorAgentsLabel: NSTextField!
  private var summaryCheckbox: NSButton!
  private var copyFeedbackLabel: NSTextField!
  private var saveStatusLabel: NSTextField!
  private var dataDirLabel: NSTextField!

  private let rendererTitles = ["自动（默认 CSS）", "CSS 合成", "PixiJS WebGL", "Canvas2D"]
  private let rendererValues = ["auto", "css", "pixi", "canvas"]

  init(controller: StageController) {
    self.controller = controller
    super.init()
    buildWindow()
    refresh()
  }

  deinit {
    previewView?.stop()
    window?.delegate = nil
  }

  // MARK: - Window

  private func buildWindow() {
    let w = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 620, height: 900),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered,
      defer: false
    )
    w.title = "AI 酱壁纸 · 设置"
    w.level = .normal // 普通窗口，绝不置顶
    w.collectionBehavior = [.managed]
    w.isReleasedWhenClosed = false
    w.hidesOnDeactivate = false
    w.minSize = NSSize(width: 540, height: 520)
    w.delegate = self
    window = w

    guard let content = w.contentView else { return }
    let scroll = NSScrollView()
    scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.drawsBackground = false
    scroll.borderType = .noBorder
    content.addSubview(scroll)
    NSLayoutConstraint.activate([
      scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
      scroll.topAnchor.constraint(equalTo: content.topAnchor),
      scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
    ])

    self.scrollView = scroll
    let doc = FlippedDocumentView()
    doc.translatesAutoresizingMaskIntoConstraints = true
    self.docView = doc
    scroll.documentView = doc
    let stack = NSStackView()
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 7
    stack.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 20, right: 20)
    stack.translatesAutoresizingMaskIntoConstraints = false
    self.stackView = stack
    doc.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
      stack.topAnchor.constraint(equalTo: doc.topAnchor),
    ])

    // 角色与外观
    addSection(stack, "角色与外观")
    characterPopup = NSPopUpButton()
    characterPopup.target = self
    characterPopup.action = #selector(characterChanged)
    characterPopup.widthAnchor.constraint(equalToConstant: 300).isActive = true
    stack.addArrangedSubview(makeRow("角色包", [characterPopup]))

    rendererPopup = NSPopUpButton()
    rendererPopup.addItems(withTitles: rendererTitles)
    rendererPopup.target = self
    rendererPopup.action = #selector(rendererChanged)
    rendererPopup.widthAnchor.constraint(equalToConstant: 300).isActive = true
    stack.addArrangedSubview(makeRow("渲染后端", [rendererPopup]))

    fpsPopup = NSPopUpButton()
    for v in [15, 24, 30, 60] {
      fpsPopup.addItem(withTitle: "\(v) fps")
      fpsPopup.lastItem?.tag = v
    }
    fpsPopup.target = self
    fpsPopup.action = #selector(fpsChanged)
    fpsPopup.widthAnchor.constraint(equalToConstant: 140).isActive = true
    stack.addArrangedSubview(makeRow("待机帧率上限", [fpsPopup]))

    // 壁纸形态与主题（自绘壁纸层：整屏动态背景 + 角色）
    addSection(stack, "壁纸主题与预览")
    wallpaperFormLabel = makeWrappingLabel("", width: 520)
    stack.addArrangedSubview(wallpaperFormLabel)
    themePopup = NSPopUpButton()
    themePopup.target = self
    themePopup.action = #selector(themeChanged)
    themePopup.widthAnchor.constraint(equalToConstant: 300).isActive = true
    stack.addArrangedSubview(makeRow("壁纸主题", [themePopup]))
    themeSummaryLabel = makeWrappingLabel("", width: 520)
    stack.addArrangedSubview(themeSummaryLabel)
    previewView = WallpaperPreviewView(frame: NSRect(x: 0, y: 0, width: 520, height: 150))
    previewView.translatesAutoresizingMaskIntoConstraints = false
    previewView.widthAnchor.constraint(equalToConstant: 520).isActive = true
    previewView.heightAnchor.constraint(equalToConstant: 150).isActive = true
    stack.addArrangedSubview(previewView)
    let wallpaperHint = makeWrappingLabel("预览：左侧/整屏为动态壁纸主题背景，右侧为当前角色包。默认形态是自绘壁纸层——整屏动态画面就是壁纸本身（位于系统壁纸之上、桌面图标与普通窗口之下），空白区域鼠标穿透、不抢焦点。", width: 520)
    stack.addArrangedSubview(wallpaperHint)

    // 气泡
    addSection(stack, "气泡说话")
    bubbleCheckbox = NSButton(checkboxWithTitle: "启用气泡台词（桌面层内 DOM，不抢焦点）", target: self, action: #selector(bubbleToggled))
    stack.addArrangedSubview(bubbleCheckbox)
    bubbleMinField = numberField(width: 70)
    bubbleMaxField = numberField(width: 70)
    bubbleCooldownField = numberField(width: 70)
    let bubbleApply = NSButton(title: "应用气泡设置", target: self, action: #selector(bubbleApply))
    bubbleApply.bezelStyle = .rounded
    stack.addArrangedSubview(makeRow("说话间隔（秒）", [makeInlineLabel("最小"), bubbleMinField, makeInlineLabel("最大"), bubbleMaxField]))
    stack.addArrangedSubview(makeRow("全局冷却 / 显示", [makeInlineLabel("冷却"), bubbleCooldownField, makeInlineLabel("秒"), bubbleApply]))

    // 台词包覆盖
    addSection(stack, "台词包覆盖")
    dialogueLabel = NSTextField(labelWithString: "")
    dialogueLabel.lineBreakMode = .byTruncatingMiddle
    dialogueLabel.textColor = .secondaryLabelColor
    dialogueLabel.font = .systemFont(ofSize: 12)
    dialogueLabel.widthAnchor.constraint(equalToConstant: 310).isActive = true
    let chooseDialogue = NSButton(title: "选择 JSON…", target: self, action: #selector(chooseDialogue))
    chooseDialogue.bezelStyle = .rounded
    let clearDialogue = NSButton(title: "清除覆盖", target: self, action: #selector(clearDialogue))
    clearDialogue.bezelStyle = .rounded
    stack.addArrangedSubview(makeRow("当前覆盖", [dialogueLabel, chooseDialogue, clearDialogue]))
    let dialogueHint = makeWrappingLabel("优先级：CLI --dialogue > 此处选择 > 应用数据目录 dialogue.json；未覆盖时使用角色包台词。", width: 520)
    stack.addArrangedSubview(dialogueHint)

    // 好感度
    addSection(stack, "好感度")
    affectionLabel = NSTextField(labelWithString: "")
    affectionLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
    affectionLabel.widthAnchor.constraint(equalToConstant: 360).isActive = true
    let resetButton = NSButton(title: "重置好感度…", target: self, action: #selector(resetAffection))
    resetButton.bezelStyle = .rounded
    stack.addArrangedSubview(makeRow("当前状态", [affectionLabel, resetButton]))

    // Agent 连接器
    addSection(stack, "Agent 连接器（本机 Unix Socket · 仅本机）")
    connectorStatusLabel = valueLabel()
    connectorSessionLabel = valueLabel()
    connectorSocketLabel = valueLabel(selectable: true)
    connectorAgentsLabel = valueLabel(selectable: true)
    stack.addArrangedSubview(makeRow("监听状态", [connectorStatusLabel]))
    stack.addArrangedSubview(makeRow("当前聚合", [connectorSessionLabel]))
    stack.addArrangedSubview(makeRow("Socket 路径", [connectorSocketLabel]))
    stack.addArrangedSubview(makeRow("状态文件目录", [connectorAgentsLabel]))
    summaryCheckbox = NSButton(checkboxWithTitle: "允许采集可选 summary（默认关闭；仅本机保存与显示）", target: self, action: #selector(summaryToggled))
    stack.addArrangedSubview(summaryCheckbox)
    let copyGuide = NSButton(title: "复制 Claude Code 接入指引", target: self, action: #selector(copyClaudeGuide))
    copyGuide.bezelStyle = .rounded
    copyFeedbackLabel = NSTextField(labelWithString: "")
    copyFeedbackLabel.font = .systemFont(ofSize: 11)
    copyFeedbackLabel.textColor = .secondaryLabelColor
    stack.addArrangedSubview(makeRow("3 步接入", [copyGuide, copyFeedbackLabel]))
    let connectorHint = makeWrappingLabel("只采集：状态枚举、工具名、项目目录名、时间戳；不采集 prompt、命令参数、文件内容、完整路径。一键复制只放入剪贴板，不会自动修改 ~/.claude。", width: 520)
    stack.addArrangedSubview(connectorHint)

    // 隐私与数据
    addSection(stack, "隐私与数据目录")
    let privacy = makeWrappingLabel("""
    • 默认无遥测、无网络请求、无崩溃上报；MVP 全部功能本地运行。
    • 连接器仅 AF_UNIX 本机 socket（0600，目录 0700）与 ~/.aijiang/agents/*.json（目录 0700）；不监听任何 TCP/UDP 端口。
    • Agent 默认最小采集：状态、工具名、项目目录名、时间戳；summary 需显式开启；不采集 prompt、命令参数、文件内容、完整路径。
    • 密钥不写入配置文件；本版本不保存任何 API Key。
    """, width: 520)
    stack.addArrangedSubview(privacy)
    dataDirLabel = makeWrappingLabel("", width: 520)
    dataDirLabel.isSelectable = true
    stack.addArrangedSubview(dataDirLabel)
    let openConfig = NSButton(title: "打开应用数据目录", target: self, action: #selector(openConfigDir))
    openConfig.bezelStyle = .rounded
    let openAgents = NSButton(title: "打开连接器目录", target: self, action: #selector(openAgentsDir))
    openAgents.bezelStyle = .rounded
    stack.addArrangedSubview(makeRow("本地数据", [openConfig, openAgents]))

    // 关于
    addSection(stack, "关于")
    let about = makeWrappingLabel("AI 酱壁纸引擎 v\(StageInfo.version)（v0.1 迭代 4）· MIT · 原生 Swift + WKWebView + Core Animation · 默认自绘壁纸层（整屏动态背景 + 角色；不修改系统壁纸）。GitHub: Fangwenky/aijiang_wallpaper", width: 520)
    stack.addArrangedSubview(about)

    saveStatusLabel = NSTextField(labelWithString: "")
    saveStatusLabel.font = .systemFont(ofSize: 11)
    saveStatusLabel.textColor = .secondaryLabelColor
    stack.addArrangedSubview(saveStatusLabel)

    // 文档视图高度由内容撑开并可滚动（见 updateDocumentFrame）
    updateDocumentFrame()
  }

  private func updateDocumentFrame() {
    guard let doc = docView, let stack = stackView, let scroll = scrollView else { return }
    let clip = scroll.contentView.bounds.size
    let width = max(560, clip.width > 1 ? clip.width : 620)
    let minHeight = clip.height > 1 ? clip.height : 760
    doc.frame = NSRect(x: 0, y: 0, width: width, height: minHeight)
    doc.layoutSubtreeIfNeeded()
    let fit = stack.fittingSize.height
    let height = max(fit, minHeight)
    if abs(doc.frame.height - height) > 0.5 {
      doc.frame = NSRect(x: 0, y: 0, width: width, height: height)
    }
    doc.layoutSubtreeIfNeeded()
  }

  func windowDidResize(_ notification: Notification) {
    updateDocumentFrame()
  }

  private func addSection(_ stack: NSStackView, _ title: String) {
    if !stack.arrangedSubviews.isEmpty {
      let sep = NSBox()
      sep.boxType = .separator
      sep.translatesAutoresizingMaskIntoConstraints = false
      sep.widthAnchor.constraint(equalToConstant: 548).isActive = true
      stack.addArrangedSubview(sep)
      stack.setCustomSpacing(12, after: sep)
    }
    let label = NSTextField(labelWithString: title)
    label.font = .systemFont(ofSize: 13, weight: .semibold)
    label.textColor = .labelColor
    stack.addArrangedSubview(label)
    stack.setCustomSpacing(8, after: label)
  }

  private func makeRow(_ title: String, _ views: [NSView]) -> NSStackView {
    let label = NSTextField(labelWithString: title)
    label.font = .systemFont(ofSize: 12)
    label.textColor = .secondaryLabelColor
    label.alignment = .right
    label.widthAnchor.constraint(equalToConstant: 140).isActive = true
    let row = NSStackView(views: [label] + views)
    row.orientation = .horizontal
    row.alignment = .centerY
    row.spacing = 8
    return row
  }

  private func makeInlineLabel(_ text: String) -> NSTextField {
    let l = NSTextField(labelWithString: text)
    l.font = .systemFont(ofSize: 12)
    l.textColor = .secondaryLabelColor
    return l
  }

  private func makeWrappingLabel(_ text: String, width: CGFloat) -> NSTextField {
    let l = NSTextField(wrappingLabelWithString: text)
    l.font = .systemFont(ofSize: 12)
    l.textColor = .secondaryLabelColor
    l.isSelectable = false
    l.maximumNumberOfLines = 0
    l.lineBreakMode = .byWordWrapping
    l.preferredMaxLayoutWidth = width
    l.widthAnchor.constraint(equalToConstant: width).isActive = true
    return l
  }

  private func valueLabel(selectable: Bool = false) -> NSTextField {
    let l = NSTextField(labelWithString: "")
    l.font = .systemFont(ofSize: 12)
    l.lineBreakMode = .byTruncatingMiddle
    l.widthAnchor.constraint(equalToConstant: 390).isActive = true
    l.isSelectable = selectable
    return l
  }

  private func numberField(width: CGFloat) -> NSTextField {
    let f = NSTextField(string: "")
    f.alignment = .right
    f.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
    f.widthAnchor.constraint(equalToConstant: width).isActive = true
    return f
  }

  func show() {
    refresh()
    updateDocumentFrame()
    if !didPosition, let screen = controller?.preferredWindowScreen() {
      let vf = screen.visibleFrame
      var wf = window.frame
      // 默认高度 900，但不超出当前屏幕可见区域，保证小屏仍可滚动访问全部内容
      let maxH = max(520, vf.height - 40)
      if wf.height > maxH {
        wf.size.height = maxH
        window.setFrame(wf, display: false)
      }
      let x = vf.midX - wf.width / 2
      let y = vf.midY - wf.height / 2
      window.setFrameOrigin(NSPoint(x: round(x), y: round(y)))
      didPosition = true
    }
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }

  func closeWindow() {
    previewView?.stop()
    window?.orderOut(nil)
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    previewView?.stop()
    sender.orderOut(nil)
    return false
  }

  // MARK: - Refresh

  func refresh() {
    guard window != nil, let c = controller else { return }
    let cfg = c.userConfig

    characterPopup.removeAllItems()
    for pack in c.packs {
      characterPopup.addItem(withTitle: pack.name)
      characterPopup.lastItem?.representedObject = pack.id
    }
    if let active = c.activePack?.id, let idx = c.packs.firstIndex(where: { $0.id == active }) {
      characterPopup.selectItem(at: idx)
    }

    // 壁纸形态与主题
    let modeText = c.settingsWallpaperMode() == "overlay"
      ? "透明叠加层（内部对照模式 --wallpaper-mode overlay）"
      : "自绘壁纸层：不透明整屏窗口，完整动态背景 + 角色（默认；系统壁纸之上、桌面图标与普通窗口之下）"
    wallpaperFormLabel.stringValue = modeText
    themePopup.removeAllItems()
    for theme in WallpaperTheme.all {
      themePopup.addItem(withTitle: theme.name)
      themePopup.lastItem?.representedObject = theme.id
    }
    let currentTheme = WallpaperTheme.find(c.settingsThemeID())
    if let idx = themePopup.itemArray.firstIndex(where: { ($0.representedObject as? String) == currentTheme.id }) {
      themePopup.selectItem(at: idx)
    }
    themeSummaryLabel.stringValue = currentTheme.summary
    if let pack = c.activePack {
      let packDir = c.originalPackDir(for: pack)
      let cacheDir = c.cacheDir(for: pack)
      previewView.configure(theme: currentTheme, pack: pack, packDir: packDir, cacheDir: cacheDir)
    } else {
      previewView.configure(theme: currentTheme, pack: nil, packDir: nil)
    }

    let r = c.settingsRendererSetting()
    if let idx = rendererValues.firstIndex(of: r) {
      rendererPopup.selectItem(at: idx)
    } else {
      rendererPopup.selectItem(at: 0)
    }

    let fps = c.settingsFPS()
    if let idx = fpsPopup.itemArray.firstIndex(where: { $0.tag == fps }) {
      fpsPopup.selectItem(at: idx)
    } else {
      fpsPopup.addItem(withTitle: "\(fps) fps")
      fpsPopup.lastItem?.tag = fps
      fpsPopup.selectItem(at: fpsPopup.numberOfItems - 1)
    }

    let b = cfg.bubble
    bubbleCheckbox.state = (b?.enabled ?? true) ? .on : .off
    bubbleMinField.stringValue = String(b?.minIntervalSec ?? 28)
    bubbleMaxField.stringValue = String(b?.maxIntervalSec ?? 70)
    bubbleCooldownField.stringValue = String(b?.cooldownSec ?? 6)

    if let p = cfg.dialoguePath {
      dialogueLabel.stringValue = p
    } else {
      dialogueLabel.stringValue = "未覆盖（使用角色包台词）"
    }

    summaryCheckbox.state = (cfg.agentConnector?.captureSummary ?? false) ? .on : .off

    let base = c.configStore.dir.path
    let home = c.connectorHost?.paths.home.path ?? ConnectorPaths.defaultHome().path
    dataDirLabel.stringValue = "应用数据：\(base)\n连接器目录：\(home)（run/ 与 agents/，均 0700）"

    refreshAffection()
    refreshConnectorStatus()
    updateDocumentFrame()
  }

  func refreshAffection() {
    guard window != nil, let store = controller?.affectionStore else { return }
    let st = store.state
    affectionLabel.stringValue = "Lv.\(st.level) · \(st.xpInLevel)/\(st.xpNeeded) XP · 累计 \(st.totalXP) XP\n互动 \(st.clicks) 次 · 陪伴 \(st.companionSeconds / 60) 分钟"
  }

  func refreshConnectorStatus() {
    guard window != nil else { return }
    guard let host = controller?.connectorHost else {
      connectorStatusLabel.stringValue = "连接器未启动"
      connectorSessionLabel.stringValue = "—"
      connectorSocketLabel.stringValue = "—"
      connectorAgentsLabel.stringValue = "—"
      return
    }
    let st = host.status()
    if st.listening {
      let mode = st.socketMode.map { String(format: "%04o", $0) } ?? "----"
      connectorStatusLabel.stringValue = "监听中（仅本机 AF_UNIX，权限 \(mode)）· 状态文件会话 \(st.stateFileSessions)"
    } else {
      connectorStatusLabel.stringValue = "未监听（socket 启动失败）"
    }
    let agg = st.aggregate
    if agg.state.isActive {
      connectorSessionLabel.stringValue = "\(agg.state.rawValue) · \(agg.label.isEmpty ? agg.state.rawValue : agg.label) · 进行中 \(agg.activeCount) / 会话 \(agg.sessionCount)"
    } else {
      connectorSessionLabel.stringValue = "待机（无活跃 Agent 会话）"
    }
    connectorSocketLabel.stringValue = st.socketPath
    connectorAgentsLabel.stringValue = "\(st.agentsDir)（\(st.stateFileSessions) 个活跃状态文件）"
  }

  func refreshLive() {
    guard window != nil, window.isVisible else { return }
    refreshAffection()
    refreshConnectorStatus()
  }

  private func flash(_ msg: String) {
    saveStatusLabel.stringValue = msg
    saveStatusLabel.textColor = .secondaryLabelColor
    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
      if self?.saveStatusLabel.stringValue == msg { self?.saveStatusLabel.stringValue = "" }
    }
  }

  // MARK: - Actions

  @objc private func themeChanged() {
    guard let id = themePopup.selectedItem?.representedObject as? String else { return }
    controller?.updateWallpaperTheme(id)
    refresh()
    flash("已切换壁纸主题：\(WallpaperTheme.find(id).name)")
  }

  @objc private func characterChanged() {
    guard let id = characterPopup.selectedItem?.representedObject as? String else { return }
    controller?.updateUserConfig { $0.characterPack = id }
    refresh()
    flash("已切换角色：\(characterPopup.titleOfSelectedItem ?? id)")
  }

  @objc private func rendererChanged() {
    let idx = rendererPopup.indexOfSelectedItem
    guard idx >= 0, idx < rendererValues.count else { return }
    let value = rendererValues[idx]
    controller?.updateUserConfig { $0.renderer = value }
    flash("已保存渲染后端：\(value)（已重建舞台）")
  }

  @objc private func fpsChanged() {
    let fps = fpsPopup.selectedItem?.tag ?? 30
    controller?.updateUserConfig { $0.fps = fps }
    flash("已保存帧率：\(fps) fps")
  }

  @objc private func bubbleToggled() {
    let on = bubbleCheckbox.state == .on
    controller?.updateUserConfig { cfg in
      var b = cfg.bubble ?? BubbleUserConfig()
      b.enabled = on
      cfg.bubble = b
    }
    flash(on ? "已启用气泡" : "已关闭气泡")
  }

  @objc private func bubbleApply() {
    guard let minV = Int(bubbleMinField.stringValue.trimmingCharacters(in: .whitespaces)), let maxV = Int(bubbleMaxField.stringValue.trimmingCharacters(in: .whitespaces)), let cd = Int(bubbleCooldownField.stringValue.trimmingCharacters(in: .whitespaces)), minV > 0, maxV > 0, cd >= 0 else {
      flash("请输入有效的秒数（整数）")
      return
    }
    if minV > maxV {
      flash("最小间隔不能大于最大间隔")
      return
    }
    controller?.updateUserConfig { cfg in
      var b = cfg.bubble ?? BubbleUserConfig()
      b.enabled = (b.enabled ?? true)
      b.minIntervalSec = minV
      b.maxIntervalSec = maxV
      b.cooldownSec = cd
      cfg.bubble = b
    }
    refresh()
    flash("已保存气泡频率：\(minV)–\(maxV) s，冷却 \(cd) s")
  }

  @objc private func chooseDialogue() {
    guard let window = window else { return }
    let panel = NSOpenPanel()
    panel.title = "选择台词包 JSON"
    panel.allowedContentTypes = [UTType.json]
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    panel.beginSheetModal(for: window) { [weak self] response in
      guard response == .OK, let url = panel.url else { return }
      self?.controller?.updateUserConfig { $0.dialoguePath = url.path }
      self?.refresh()
      self?.flash("已保存台词包覆盖（已重建舞台）")
    }
  }

  @objc private func clearDialogue() {
    controller?.updateUserConfig { $0.dialoguePath = nil }
    refresh()
    flash("已清除台词包覆盖")
  }

  @objc private func resetAffection() {
    controller?.confirmAndResetAffection(source: "settings")
    refreshAffection()
    refreshConnectorStatus()
  }

  @objc private func summaryToggled() {
    let on = summaryCheckbox.state == .on
    controller?.updateUserConfig { cfg in
      var a = cfg.agentConnector ?? AgentConnectorUserConfig()
      a.captureSummary = on
      cfg.agentConnector = a
    }
    refreshConnectorStatus()
    flash(on ? "已允许 summary（仅本机；后续事件生效）" : "已关闭 summary（默认）")
  }

  @objc private func copyClaudeGuide() {
    guard let c = controller else { return }
    let agentPath = c.agentExecutablePath()
    let snippet = HookGenerator.claudeCodeJSON(agentPath: agentPath)
    let quoted = HookGenerator.shellQuote(agentPath)
    let guide = """
    AI 酱壁纸 · Claude Code 接入（3 步）
    ① 备份现有配置（如文件不存在可跳过）：
       cp ~/.claude/settings.json ~/.claude/settings.json.bak
    ② 把下面的 hooks 配置合并进 ~/.claude/settings.json（保留已有内容）；也可以复制 agent 到 PATH，或直接在终端执行安全写入：
       \(quoted) hooks claude-code --target ~/.claude/settings.json            # 只预览 diff
       \(quoted) hooks claude-code --target ~/.claude/settings.json --confirm  # 确认后先备份再写入
    ③ 重启 Claude Code；执行工具时壁纸角色会在 1 秒内切换状态，TTL 结束自动回落待机。

    \(snippet)
    """
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.setString(guide, forType: .string)
    copyFeedbackLabel.stringValue = "已复制（含 Hook JSON 与 3 步）"
    DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
      if self?.copyFeedbackLabel.stringValue == "已复制（含 Hook JSON 与 3 步）" {
        self?.copyFeedbackLabel.stringValue = ""
      }
    }
  }

  @objc private func openConfigDir() {
    guard let c = controller else { return }
    c.configStore.ensureDirPermissions()
    NSWorkspace.shared.open(c.configStore.dir)
  }

  @objc private func openAgentsDir() {
    guard let c = controller else { return }
    let home = c.connectorHost?.paths.home ?? ConnectorPaths.defaultHome()
    try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    NSWorkspace.shared.open(home)
  }

  // MARK: - 应用内自检（--settings-selftest；不使用任何 OS 鼠标/键盘注入）

  private func collectControlTexts(_ view: NSView) -> [String] {
    var out: [String] = []
    if let tf = view as? NSTextField, !tf.stringValue.isEmpty { out.append(tf.stringValue) }
    if let btn = view as? NSButton, !btn.title.isEmpty { out.append(btn.title) }
    if let pop = view as? NSPopUpButton, let t = pop.titleOfSelectedItem { out.append(t) }
    for sub in view.subviews { out += collectControlTexts(sub) }
    return out
  }

  private func snapshotPasteboard(_ pb: NSPasteboard) -> [[(NSPasteboard.PasteboardType, Data)]] {
    (pb.pasteboardItems ?? []).map { item in
      item.types.compactMap { t in item.data(forType: t).map { (t, $0) } }
    }
  }

  private func restorePasteboard(_ pb: NSPasteboard, _ saved: [[(NSPasteboard.PasteboardType, Data)]]) {
    pb.clearContents()
    guard !saved.isEmpty else { return }
    let items: [NSPasteboardItem] = saved.map { pairs in
      let it = NSPasteboardItem()
      for (t, d) in pairs { it.setData(d, forType: t) }
      return it
    }
    pb.writeObjects(items)
  }

  func runSelfTest() {
    guard let c = controller else { return }
    func log(_ event: String, _ fields: [String: Any]) { c.logEvent(event, fields) }

    // 窗口属性与内容
    let texts = stackView.arrangedSubviews.flatMap { collectControlTexts($0) }
    func has(_ s: String) -> Bool { texts.contains { $0.contains(s) } }
    let sections = ["角色与外观", "壁纸主题与预览", "气泡说话", "台词包覆盖", "好感度", "Agent 连接器", "隐私与数据目录", "关于"]
    let sectionsOK = sections.allSatisfy(has)
    let privacyOK = has("无遥测") && has("不采集 prompt") && has("summary 需显式开启")
    let aboutOK = has("v0.1.0") && has("Fangwenky/aijiang_wallpaper")
    let levelOK = window.level == .normal && window.level.rawValue == 0
    let behaviorOK = window.collectionBehavior.contains(.managed) && !window.hidesOnDeactivate
    let screenOK = window.screen != nil && window.screen == c.preferredWindowScreen()
    let st = c.connectorHost?.status()
    let connectorOK = connectorStatusLabel.stringValue.contains("监听中") && connectorStatusLabel.stringValue.contains("0600") && connectorSocketLabel.stringValue == (st?.socketPath ?? "") && connectorAgentsLabel.stringValue.hasPrefix(st?.agentsDir ?? "??")
    log("settings-selftest-window", [
      "ok": levelOK && behaviorOK && window.isVisible && sectionsOK && privacyOK && aboutOK && connectorOK,
      "level": Int(window.level.rawValue),
      "levelOK": levelOK,
      "behaviorOK": behaviorOK,
      "visible": window.isVisible,
      "screenOK": screenOK,
      "width": Int(window.frame.width),
      "height": Int(window.frame.height),
      "sectionsOK": sectionsOK,
      "privacyOK": privacyOK,
      "aboutOK": aboutOK,
      "connectorOK": connectorOK,
      "connectorStatus": connectorStatusLabel.stringValue,
      "socketShown": connectorSocketLabel.stringValue,
      "agentsShown": connectorAgentsLabel.stringValue,
    ])

    // 角色
    let charTitle = characterPopup.titleOfSelectedItem ?? ""
    let charCount = characterPopup.numberOfItems
    characterChanged()
    log("settings-selftest-character", ["ok": charCount >= 1 && charTitle.contains("AI 酱"), "count": charCount, "selected": charTitle, "pack": c.activePack?.id ?? ""])

    // 迭代 5：本地角色包可在设置下拉选中并持久化到 config.json；菜单「角色」子菜单也能切回原角色
    let localPacks = c.packs.filter { $0.source == "local" }
    if let local = localPacks.first {
      let originalId = c.activePack?.id ?? ""
      let popupHasLocal = characterPopup.itemArray.contains { ($0.representedObject as? String) == local.id }
      if let idx = characterPopup.itemArray.firstIndex(where: { ($0.representedObject as? String) == local.id }) {
        characterPopup.selectItem(at: idx)
        characterChanged()
      }
      let switchedActive = c.activePack?.id == local.id
      let switchedConfig = c.userConfig.characterPack == local.id
      let persisted = c.configStore.load().characterPack == local.id
      let stagePackOK = !c.stages.isEmpty && c.stages.values.allSatisfy { $0.packID == local.id }
      let menuHasLocal = c.characterMenu?.items.contains(where: { ($0.representedObject as? String) == local.id && $0.action != nil }) ?? false
      var restoredByMenu = false
      if let item = c.characterMenu?.items.first(where: { ($0.representedObject as? String) == originalId }), let action = item.action {
        _ = NSApp.sendAction(action, to: item.target, from: item)
        restoredByMenu = c.activePack?.id == originalId && c.userConfig.characterPack == originalId && c.configStore.load().characterPack == originalId
      }
      if !restoredByMenu, let idx = characterPopup.itemArray.firstIndex(where: { ($0.representedObject as? String) == originalId }) {
        characterPopup.selectItem(at: idx)
        characterChanged()
      }
      refresh()
      let restored = c.activePack?.id == originalId && c.userConfig.characterPack == originalId && c.configStore.load().characterPack == originalId
      log("settings-selftest-local-character", [
        "ok": popupHasLocal && switchedActive && switchedConfig && persisted && stagePackOK && menuHasLocal && restoredByMenu && restored,
        "selected": local.id,
        "original": originalId,
        "localCount": localPacks.count,
        "popupHasLocal": popupHasLocal,
        "switchedActive": switchedActive,
        "switchedConfig": switchedConfig,
        "persisted": persisted,
        "stagePackOK": stagePackOK,
        "menuHasLocal": menuHasLocal,
        "restoredByMenu": restoredByMenu,
        "restored": restored,
      ])
    } else {
      log("settings-selftest-local-character", ["ok": true, "skipped": "no-local-packs", "localCount": 0])
    }

    // 壁纸形态 / 主题切换 / 实时预览（应用内控件动作，不注入 OS 输入）
    let themeCount = themePopup.numberOfItems
    let startTheme = c.settingsThemeID()
    let modeOK = c.settingsWallpaperMode() == "self-drawn"
    let stageOpaqueOK = !c.stages.isEmpty && c.stages.values.allSatisfy { $0.window.isOpaque && $0.hasBackground && $0.backgroundThemeID == startTheme }
    let previewOK = previewView.themeID == startTheme && previewView.characterPackID == (c.activePack?.id ?? "") && previewView.characterLayerCount > 0 && previewView.isAnimating
    let formTextOK = wallpaperFormLabel.stringValue.contains("自绘壁纸层")
    let other = WallpaperTheme.all.first(where: { $0.id != startTheme }) ?? WallpaperTheme.all[0]
    if let idx = themePopup.itemArray.firstIndex(where: { ($0.representedObject as? String) == other.id }) { themePopup.selectItem(at: idx) }
    themeChanged()
    let switchedTheme = c.settingsThemeID()
    let switchedConfig = c.userConfig.wallpaperTheme
    let switchedStage = !c.stages.isEmpty && c.stages.values.allSatisfy { $0.backgroundThemeID == other.id && $0.window.isOpaque }
    let switchedPreview = previewView.themeID == other.id
    let persisted = c.configStore.load().wallpaperTheme
    if let idx = themePopup.itemArray.firstIndex(where: { ($0.representedObject as? String) == startTheme }) { themePopup.selectItem(at: idx) }
    themeChanged()
    let restoredTheme = c.settingsThemeID()
    let restoredPreview = previewView.themeID == startTheme
    let themeOK = themeCount == WallpaperTheme.all.count && themeCount >= 2 && switchedTheme == other.id && switchedConfig == other.id && persisted == other.id && switchedStage && switchedPreview && restoredTheme == startTheme && restoredPreview
    log("settings-selftest-wallpaper", [
      "ok": modeOK && stageOpaqueOK && previewOK && formTextOK && themeOK,
      "mode": c.settingsWallpaperMode(),
      "modeOK": modeOK,
      "stageOpaqueOK": stageOpaqueOK,
      "previewOK": previewOK,
      "formTextOK": formTextOK,
      "themeCount": themeCount,
      "startTheme": startTheme,
      "switchedTheme": switchedTheme,
      "switchedStage": switchedStage,
      "switchedPreview": switchedPreview,
      "restoredTheme": restoredTheme,
      "themeOK": themeOK,
      "previewThemeId": previewView.themeID,
      "previewPackId": previewView.characterPackID,
      "previewLayers": previewView.characterLayerCount,
      "previewAnimating": previewView.isAnimating,
    ])

    // 帧率
    if let idx = fpsPopup.itemArray.firstIndex(where: { $0.tag == 24 }) { fpsPopup.selectItem(at: idx) }
    fpsChanged()
    let fps24 = c.settingsFPS()
    if let idx = fpsPopup.itemArray.firstIndex(where: { $0.tag == 30 }) { fpsPopup.selectItem(at: idx) }
    fpsChanged()
    let fps30 = c.settingsFPS()
    log("settings-selftest-fps", ["ok": fps24 == 24 && fps30 == 30, "set24": fps24, "restored": fps30])

    // 渲染后端（canvas → 恢复 css）
    if let idx = rendererValues.firstIndex(of: "canvas") { rendererPopup.selectItem(at: idx) }
    rendererChanged()
    let rCanvas = c.settingsRendererSetting()
    if let idx = rendererValues.firstIndex(of: "css") { rendererPopup.selectItem(at: idx) }
    rendererChanged()
    let rCss = c.settingsRendererSetting()
    refresh()
    log("settings-selftest-renderer", ["ok": rCanvas == "canvas" && rCss == "css", "set": rCanvas, "restored": rCss])

    // 气泡开关与频率
    bubbleCheckbox.state = .off
    bubbleToggled()
    let offOK = c.userConfig.bubble?.enabled == false
    bubbleCheckbox.state = .on
    bubbleToggled()
    bubbleMinField.stringValue = "20"
    bubbleMaxField.stringValue = "50"
    bubbleCooldownField.stringValue = "5"
    bubbleApply()
    let b = c.userConfig.bubble
    let appliedOK = b?.enabled == true && b?.minIntervalSec == 20 && b?.maxIntervalSec == 50 && b?.cooldownSec == 5
    bubbleMinField.stringValue = "28"
    bubbleMaxField.stringValue = "70"
    bubbleCooldownField.stringValue = "6"
    bubbleApply()
    let restored = c.userConfig.bubble
    let restoredOK = restored?.enabled == true && restored?.minIntervalSec == 28 && restored?.maxIntervalSec == 70 && restored?.cooldownSec == 6
    log("settings-selftest-bubble", ["ok": offOK && appliedOK && restoredOK, "offOK": offOK, "appliedOK": appliedOK, "restoredOK": restoredOK])

    // summary 开关（默认关闭 → 开 → 关）
    summaryCheckbox.state = .on
    summaryToggled()
    let summaryOn = c.userConfig.agentConnector?.captureSummary == true && (c.connectorHost?.status().captureSummary ?? false)
    summaryCheckbox.state = .off
    summaryToggled()
    let summaryOff = c.userConfig.agentConnector?.captureSummary != true && !(c.connectorHost?.status().captureSummary ?? true)
    log("settings-selftest-summary", ["ok": summaryOn && summaryOff, "onOK": summaryOn, "offOK": summaryOff])

    // 台词包覆盖：设置路径 → 显示 → 清除（文件选择面板本身需用户操作，此处走同一配置生效路径）
    let tmp = NSTemporaryDirectory() + "aijiang-dialogue-selftest-\(ProcessInfo.processInfo.processIdentifier).json"
    let created = !FileManager.default.fileExists(atPath: tmp)
    let fixture = "{\"format\":\"aijiang-dialogue\",\"version\":1,\"options\":{\"enabled\":true},\"lines\":{}}"
    try? fixture.write(toFile: tmp, atomically: true, encoding: .utf8)
    c.updateUserConfig { $0.dialoguePath = tmp }
    refresh()
    let labelShows = dialogueLabel.stringValue.contains("aijiang-dialogue-selftest")
    let savedPath = c.userConfig.dialoguePath == tmp
    clearDialogue()
    let cleared = c.userConfig.dialoguePath == nil && dialogueLabel.stringValue.contains("未覆盖")
    if created { try? FileManager.default.removeItem(atPath: tmp) }
    log("settings-selftest-dialogue", ["ok": savedPath && labelShows && cleared, "saved": savedPath, "labelShows": labelShows, "cleared": cleared])

    // 一键复制接入指引（临时使用剪贴板后恢复原内容）
    let pb = NSPasteboard.general
    let savedPB = snapshotPasteboard(pb)
    copyClaudeGuide()
    let guide = pb.string(forType: .string) ?? ""
    restorePasteboard(pb, savedPB)
    let copyOK = guide.contains("Claude Code 接入（3 步）") && guide.contains("PreToolUse") && guide.contains("aijiang-agent") && guide.contains("settings.json")
    let feedback = copyFeedbackLabel.stringValue
    log("settings-selftest-copy", ["ok": copyOK, "length": guide.count, "feedback": feedback, "hasGuide": guide.contains("Claude Code 接入（3 步）"), "hasHook": guide.contains("PreToolUse")])

    // 重置好感度：菜单项 action 分发 + 设置按钮，双方确认弹窗内容经 override 检查（不弹真实模态框）
    var seenAlerts: [[String: Any]] = []
    c.resetConfirmOverride = { alert in
      let buttons = alert.buttons.map { $0.title }
      seenAlerts.append(["message": alert.messageText, "info": alert.informativeText, "buttons": buttons])
      return true
    }
    _ = c.affectionStore?.addAgentDone()
    let menuBefore = c.affectionStore?.state.totalXP ?? 0
    if let item = c.resetAffectionItem, let action = item.action {
      _ = NSApp.sendAction(action, to: item.target, from: item)
    }
    let menuAfter = c.affectionStore?.state.totalXP ?? -1
    let menuAlert = seenAlerts.last ?? [:]
    _ = c.affectionStore?.addAgentDone()
    let setBefore = c.affectionStore?.state.totalXP ?? 0
    resetAffection()
    let setAfter = c.affectionStore?.state.totalXP ?? -1
    let setAlert = seenAlerts.last ?? [:]
    c.resetConfirmOverride = nil
    let menuButtons = (menuAlert["buttons"] as? [String]) ?? []
    let alertOK = (menuAlert["message"] as? String) == "重置好感度？" && menuButtons.joined(separator: ",") == "重置,取消" && (setAlert["message"] as? String) == "重置好感度？"
    log("settings-selftest-reset", [
      "ok": alertOK && menuBefore > 0 && menuAfter == 0 && setBefore > 0 && setAfter == 0,
      "alertOK": alertOK,
      "menuBefore": menuBefore,
      "menuAfter": menuAfter,
      "setBefore": setBefore,
      "setAfter": setAfter,
      "menuMessage": (menuAlert["message"] as? String) ?? "",
      "menuButtons": menuButtons.joined(separator: " / "),
    ])

    refresh()
    log("settings-selftest-done", ["ok": true])
  }

}
