import Cocoa
import SwiftUI
import ConnectorCore

/// 首次启动引导视图模型：步骤、主题/角色选择（写入 config.json 既有字段）、空状态与目录入口、Agent 提示。
final class OnboardingViewModel: ObservableObject {
  weak var controller: StageController?
  let totalSteps = 5

  @Published var step = 0
  @Published var themeID: String = WallpaperTheme.defaultID
  @Published var packs: [CharacterPackInfo] = []
  @Published var activePackID: String = ""
  @Published var thumbnails: [String: NSImage] = [:]
  @Published var copiedFlash = false
  @Published var rescanning = false
  @Published var accentColor: Color = WallpaperTheme.find(nil).accentColor

  private var copiedWork: DispatchWorkItem?
  private weak var previewRef: WallpaperPreviewView?
  var active = false

  init(controller: StageController) {
    self.controller = controller
    self.themeID = controller.settingsThemeID()
    self.accentColor = WallpaperTheme.find(self.themeID).accentColor
    syncState()
  }

  var theme: WallpaperTheme { WallpaperTheme.find(themeID) }
  var activePack: CharacterPackInfo? { packs.first(where: { $0.id == activePackID }) }
  var localPackCount: Int { packs.filter { $0.source == "local" }.count }
  var dynamicPackCount: Int { packs.filter { $0.isDynamic }.count }
  var showEmptyLocalState: Bool { localPackCount == 0 }
  var activePackShortName: String {
    if let p = activePack { return CharacterPresentation.shortName(packID: p.id, name: p.name) }
    return "小酱"
  }

  func shortName(_ pack: CharacterPackInfo) -> String {
    CharacterPresentation.shortName(packID: pack.id, name: pack.name)
  }

  var primaryTitle: String {
    switch step {
    case 0: return "开始"
    case 1: return "下一步：选角色"
    case 2: return "下一步：接入 Agent"
    case 3: return "下一步：快捷键"
    default: return "开始陪伴"
    }
  }

  var claudeCommandPreview: String {
    let agentPath = controller?.agentExecutablePath() ?? "aijiang-agent"
    let quoted = HookGenerator.shellQuote(agentPath)
    return "\(quoted) hooks claude-code --target ~/.claude/settings.json --confirm"
  }

  func syncState() {
    guard let c = controller else { return }
    packs = CharacterPackCatalog.sortedForDisplay(c.packs)
    activePackID = c.activePack?.id ?? ""
    themeID = c.settingsThemeID()
    accentColor = WallpaperTheme.find(themeID).accentColor
    loadThumbnails()
    syncPreview()
  }

  func refresh() {
    syncState()
  }

  private func loadThumbnails() {
    guard let c = controller else { return }
    for pack in packs {
      if thumbnails[pack.id] != nil { continue }
      if let hit = CharacterThumbnailLoader.shared.cached(packID: pack.id) {
        thumbnails[pack.id] = hit
        continue
      }
      let pd = c.originalPackDir(for: pack)
      let cd = c.cacheDir(for: pack)
      CharacterThumbnailLoader.shared.load(pack: pack, packDir: pd, cacheDir: cd) { [weak self] img in
        guard let self = self, let img = img, self.thumbnails[pack.id] == nil else { return }
        self.thumbnails[pack.id] = img
      }
    }
  }

  // MARK: - 预览

  func attachPreview(_ view: WallpaperPreviewView) {
    previewRef = view
    syncPreview()
  }

  func detachPreview(_ view: WallpaperPreviewView) {
    view.stop()
    if previewRef === view { previewRef = nil }
  }

  var previewView: WallpaperPreviewView? { previewRef }

  func syncPreview() {
    guard let view = previewRef else { return }
    guard active, let c = controller else {
      view.stop()
      return
    }
    let theme = WallpaperTheme.find(themeID)
    if let pack = c.packs.first(where: { $0.id == activePackID }) ?? c.activePack {
      if view.themeID != theme.id || view.characterPackID != pack.id || !view.isAnimating {
        view.configure(theme: theme, pack: pack, packDir: c.originalPackDir(for: pack), cacheDir: c.cacheDir(for: pack))
      }
    } else {
      view.configure(theme: theme, pack: nil, packDir: nil)
    }
  }

  func stopPreview() {
    previewRef?.stop()
  }

  // MARK: - 动作

  func selectTheme(_ id: String) {
    guard let c = controller else { return }
    let t = WallpaperTheme.find(id)
    guard t.id != c.settingsThemeID() else { return }
    c.updateWallpaperTheme(t.id)
    syncState()
  }

  func selectCharacter(_ id: String) {
    guard let c = controller, let pack = packs.first(where: { $0.id == id }) else { return }
    guard pack.id != c.activePack?.id else { return }
    c.updateUserConfig { $0.characterPack = pack.id; $0.characterPackExplicit = true }
    syncState()
  }

  func rescanCharacters() {
    guard let c = controller else { return }
    rescanning = true
    c.rescanCharacterPacks()
    syncState()
    rescanning = false
  }

  func openCharactersFolder() {
    guard let url = controller?.prepareCharactersDirectory() else { return }
    NSWorkspace.shared.open(url)
  }

  func copyClaudeCommand() {
    guard let c = controller else { return }
    let agentPath = c.agentExecutablePath()
    let snippet = HookGenerator.claudeCodeJSON(agentPath: agentPath)
    let quoted = HookGenerator.shellQuote(agentPath)
    let guide = """
    AI 酱壁纸 · Claude Code 接入（3 步）
    ① 备份现有配置（如文件不存在可跳过）：
       cp ~/.claude/settings.json ~/.claude/settings.json.bak
    ② 把下面的 hooks 配置合并进 ~/.claude/settings.json（保留已有内容）；也可以直接在终端执行安全写入：
       \(quoted) hooks claude-code --target ~/.claude/settings.json            # 只预览 diff
       \(quoted) hooks claude-code --target ~/.claude/settings.json --confirm  # 确认后先备份再写入
    ③ 重启 Claude Code；执行工具时壁纸角色会在 1 秒内切换状态，TTL 结束自动回落待机。

    \(snippet)
    """
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.setString(guide, forType: .string)
    copiedWork?.cancel()
    copiedFlash = true
    let work = DispatchWorkItem { [weak self] in self?.copiedFlash = false }
    copiedWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: work)
  }

  func back() {
    if step > 0 { step -= 1 }
  }

  func next() {
    if step < totalSteps - 1 {
      step += 1
    } else {
      finish(skipped: false)
    }
  }

  func finish(skipped: Bool) {
    controller?.finishOnboarding(skipped: skipped)
  }
}

/// 首次引导窗口：普通 level 0、可关闭不可缩放、居中、不置顶；完成后写 ui-state.json（不改 config.json schema）。
final class OnboardingWindowController: NSObject, NSWindowDelegate {
  weak var controller: StageController?
  let vm: OnboardingViewModel
  private(set) var window: NSWindow!
  private var hosting: NSHostingController<OnboardingView>!
  private var didPosition = false
  private var didApplyStartStep = false

  init(controller: StageController) {
    self.controller = controller
    self.vm = OnboardingViewModel(controller: controller)
    super.init()
    buildWindow()
  }

  deinit {
    vm.stopPreview()
    window?.delegate = nil
  }

  private func buildWindow() {
    let w = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 880, height: 560),
      styleMask: [.titled, .closable, .fullSizeContentView],
      backing: .buffered,
      defer: false
    )
    w.title = "欢迎使用 AI 酱壁纸"
    w.level = .normal
    w.collectionBehavior = [.managed]
    w.isReleasedWhenClosed = false
    w.hidesOnDeactivate = false
    w.titleVisibility = .hidden
    w.titlebarAppearsTransparent = true
    w.isMovableByWindowBackground = true
    w.appearance = NSAppearance(named: .darkAqua)
    w.isOpaque = false
    w.backgroundColor = .clear
    w.delegate = self
    window = w
    hosting = NSHostingController(rootView: OnboardingView(vm: vm))
    hosting.sizingOptions = []
    hosting.view.wantsLayer = true
    w.contentViewController = hosting
    // 避免被 NSHostingController 的理想尺寸挤压，固定为设计稿 880×560。
    w.setFrame(NSRect(x: 0, y: 0, width: 880, height: 560), display: false)
  }

  func show(startStep: Int) {
    if !didApplyStartStep {
      vm.step = max(0, min(vm.totalSteps - 1, startStep))
      didApplyStartStep = true
    }
    vm.refresh()
    if !didPosition, let screen = controller?.preferredWindowScreen() {
      let vf = screen.visibleFrame
      let x = vf.midX - window.frame.width / 2
      let y = vf.midY - window.frame.height / 2
      window.setFrameOrigin(NSPoint(x: round(x), y: round(y)))
      didPosition = true
    }
    vm.active = true
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    vm.syncPreview()
  }

  func close(skipped: Bool) {
    vm.active = false
    vm.stopPreview()
    window?.delegate = nil
    window?.orderOut(nil)
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    controller?.finishOnboarding(skipped: true)
    return false
  }

  /// 应用内引导自检：步骤切换 / 主题与角色选择 / 完成写 ui-state / 可重新查看 / 跳过路径。
  func runSelfTest() {
    guard let c = controller else { return }
    func log(_ event: String, _ fields: [String: Any]) { c.logEvent(event, fields) }
    let store = UIStateStore(configStore: c.configStore)
    let needsBefore = store.needsOnboarding
    vm.step = 0
    vm.next()
    let step1 = vm.step == 1
    let other = WallpaperTheme.all.first(where: { $0.id != c.settingsThemeID() }) ?? WallpaperTheme.all[0]
    vm.selectTheme(other.id)
    let themeOK = c.settingsThemeID() == other.id && vm.themeID == other.id
    if let pack = vm.packs.first(where: { $0.id != c.activePack?.id }) {
      vm.selectCharacter(pack.id)
    }
    let charOK = c.activePack?.id == vm.activePackID && !vm.activePackShortName.isEmpty
    log("onboarding-selftest-steps", [
      "ok": step1 && themeOK && charOK,
      "step1": step1,
      "themeOK": themeOK,
      "charOK": charOK,
      "localCount": vm.localPackCount,
      "dynamicCount": vm.dynamicPackCount,
      "emptyState": vm.showEmptyLocalState,
    ])
    // 完成 → 写 ui-state.json
    vm.finish(skipped: false)
    let exists = store.fileExists
    let perms = (try? FileManager.default.attributesOfItem(atPath: store.fileURL.path)[.posixPermissions] as? NSNumber)?.intValue ?? -1
    let st = store.load()
    let completedOK = exists && perms == 0o600 && st.onboardingVersion == UIStateStore.currentOnboardingVersion && !store.needsOnboarding && st.skipped == false
    log("onboarding-selftest-completed", [
      "ok": needsBefore && completedOK,
      "needsBefore": needsBefore,
      "fileExists": exists,
      "mode": String(format: "%04o", perms),
      "onboardingVersion": st.onboardingVersion ?? 0,
      "completedAt": st.completedAt ?? "",
      "skipped": st.skipped ?? false,
    ])
    // 重新查看：强制打开
    vm.step = 0
    c.showOnboarding(force: true)
    let reopened = c.onboardingController?.window.isVisible == true
    log("onboarding-selftest-reopen", ["ok": reopened, "visible": reopened])
    // 跳过路径（用独立临时 store 验证，不污染当前状态）
    let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("aijiang-uistate-selftest-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    let tmpStore = UIStateStore(dir: tmpDir)
    tmpStore.resetOnboarding()
    let skipNeeds = tmpStore.needsOnboarding
    let skipWrote = tmpStore.markOnboardingCompleted(skipped: true)
    let skipState = tmpStore.load()
    let skipPerms = (try? FileManager.default.attributesOfItem(atPath: tmpStore.fileURL.path)[.posixPermissions] as? NSNumber)?.intValue ?? -1
    let skipOK = skipNeeds && skipWrote && !tmpStore.needsOnboarding && skipState.skipped == true && skipPerms == 0o600
    try? FileManager.default.removeItem(at: tmpDir)
    log("onboarding-selftest-skip", ["ok": skipOK, "needsBefore": skipNeeds, "skipped": skipState.skipped ?? false, "mode": String(format: "%04o", skipPerms)])
    log("onboarding-selftest", ["ok": step1 && themeOK && charOK && needsBefore && completedOK && reopened && skipOK])
    c.onboardingController?.close(skipped: true)
  }
}
