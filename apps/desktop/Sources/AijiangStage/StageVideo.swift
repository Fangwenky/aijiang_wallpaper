import AVFoundation
import Cocoa

struct VideoLayerSpec {
  let src: String
  let mode: String
  let loop: Bool
  let fps: Int
  let scale: Double
  let opacity: Double
  let anchorX: Double
  let anchorY: Double
}

enum VideoLayerSpecParser {
  /// 严格解析 character.json 的 video 字段；路径仅允许包内相对路径且为 mp4/mov（HEVC with alpha）。
  static func parse(manifest: [String: Any], packDir: URL) -> (spec: VideoLayerSpec?, url: URL?, error: String?) {
    guard let raw = manifest["video"] as? [String: Any] else { return (nil, nil, "none") }
    guard let src = raw["src"] as? String, !src.isEmpty, src.count <= 160 else { return (nil, nil, "invalid-src") }
    if src.hasPrefix("/") || src.contains("://") || src.hasPrefix("data:") || src.split(separator: "/").contains("..") || src.split(separator: "\\").contains("..") {
      return (nil, nil, "unsafe-path")
    }
    let ext = (src as NSString).pathExtension.lowercased()
    guard ext == "mp4" || ext == "mov" else { return (nil, nil, "unsupported-container") }
    let mode = (raw["mode"] as? String) ?? "background"
    guard mode == "background" || mode == "replace" else { return (nil, nil, "invalid-mode") }
    let loop = (raw["loop"] as? Bool) ?? true
    let fpsRaw = (raw["fps"] as? NSNumber)?.intValue ?? 30
    let fps = max(1, min(60, fpsRaw))
    let scaleRaw = (raw["scale"] as? NSNumber)?.doubleValue ?? 1.0
    let scale = max(0.1, min(4.0, scaleRaw))
    let opacityRaw = (raw["opacity"] as? NSNumber)?.doubleValue ?? 1.0
    let opacity = max(0.0, min(1.0, opacityRaw))
    let anchorDict = raw["anchor"] as? [String: Any]
    let ax = max(0.0, min(1.0, (anchorDict?["x"] as? NSNumber)?.doubleValue ?? 0.5))
    let ay = max(0.0, min(1.0, (anchorDict?["y"] as? NSNumber)?.doubleValue ?? 0.5))
    let normalizedPack = packDir.standardizedFileURL
    let fileURL = normalizedPack.appendingPathComponent(src).standardizedFileURL
    guard fileURL.path.hasPrefix(normalizedPack.path + "/") else { return (nil, nil, "path-escape") }
    guard FileManager.default.fileExists(atPath: fileURL.path), FileManager.default.isReadableFile(atPath: fileURL.path) else {
      return (nil, nil, "file-missing")
    }
    return (VideoLayerSpec(src: src, mode: mode, loop: loop, fps: fps, scale: scale, opacity: opacity, anchorX: ax, anchorY: ay), fileURL, nil)
  }
}

/// 原生透明视频层：AVPlayerLayer + AVPlayerLooper 承载 HEVC with alpha（hvc1）mp4/mov。
/// 位于 WKWebView 之下（background 模式在 PNG 后面；replace 模式由渲染层隐藏 PNG 主体）；
/// 状态机非 standby 时暂停解码，失败/缺失时回调上层回退到分层 PNG。
final class StageVideoLayer: NSObject {
  let spec: VideoLayerSpec
  let fileURL: URL
  let container: NSView
  private let playerLayer: AVPlayerLayer
  private var queuePlayer: AVQueuePlayer?
  private var singlePlayer: AVPlayer?
  private var looper: AVPlayerLooper?
  private var currentItem: AVPlayerItem?
  private var statusObservation: NSKeyValueObservation?
  private var queueObservation: NSKeyValueObservation?
  private var endObserver: NSObjectProtocol?
  private var readyNotified = false
  private var observedItemID: ObjectIdentifier?
  private var pendingLayout: (left: Double, top: Double, width: Double, height: Double, viewHeight: Double)?
  private(set) var failed = false
  private(set) var started = false
  private var active = false
  private var lastReason = ""
  var onItemReady: ((Double, Int) -> Void)?
  var onItemFailed: ((String) -> Void)?

  init(spec: VideoLayerSpec, fileURL: URL) {
    self.spec = spec
    self.fileURL = fileURL
    self.container = NSView(frame: .zero)
    self.playerLayer = AVPlayerLayer()
    super.init()
    container.wantsLayer = true
    container.layer?.backgroundColor = NSColor.clear.cgColor
    container.layer?.masksToBounds = false
    container.isHidden = true
    playerLayer.backgroundColor = NSColor.clear.cgColor
    playerLayer.videoGravity = .resizeAspect
    playerLayer.opacity = Float(spec.opacity)
    container.layer?.addSublayer(playerLayer)
  }

  /// 将视频容器插到窗口内容视图最底层（WKWebView 之下）。
  func attach(to contentView: NSView) {
    if container.superview !== contentView {
      container.removeFromSuperview()
      contentView.addSubview(container, positioned: .below, relativeTo: contentView.subviews.first)
    }
  }

  func updateLayout(left: Double, top: Double, width: Double, height: Double, viewHeight: Double) {
    pendingLayout = (left, top, width, height, viewHeight)
    applyFrame()
  }

  private func applyFrame() {
    guard let l = pendingLayout else { return }
    let w = max(1, l.width * spec.scale)
    let h = max(1, l.height * spec.scale)
    let ax = l.left + l.width * spec.anchorX
    let ayTop = l.top + l.height * spec.anchorY
    let x = ax - w * spec.anchorX
    let yTop = ayTop - h * spec.anchorY
    let yBottom = l.viewHeight - yTop - h
    container.frame = NSRect(x: x, y: yBottom, width: w, height: h)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    playerLayer.frame = container.bounds
    CATransaction.commit()
  }

  private func observeItem(_ item: AVPlayerItem) {
    let id = ObjectIdentifier(item)
    if observedItemID == id { return }
    observedItemID = id
    statusObservation?.invalidate()
    statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
      DispatchQueue.main.async {
        guard let self = self, !self.failed else { return }
        switch item.status {
        case .readyToPlay:
          if !self.readyNotified {
            self.readyNotified = true
            let duration = item.duration.seconds.isFinite ? item.duration.seconds : -1
            let tracks = item.tracks.filter { $0.assetTrack?.mediaType == .video }.count
            self.onItemReady?(duration, tracks)
          }
        case .failed:
          self.failed = true
          self.onItemFailed?(item.error?.localizedDescription ?? "player item failed")
        default:
          break
        }
      }
    }
  }

  private func buildPlayerIfNeeded() -> Bool {
    if currentItem != nil { return true }
    if spec.loop {
      let queue = AVQueuePlayer()
      queue.isMuted = true
      queue.automaticallyWaitsToMinimizeStalling = false
      queuePlayer = queue
      let template = AVPlayerItem(url: fileURL)
      currentItem = template
      looper = AVPlayerLooper(player: queue, templateItem: template)
      playerLayer.player = queue
      queueObservation = queue.observe(\.currentItem, options: [.new]) { [weak self] queue, _ in
        DispatchQueue.main.async {
          guard let self = self, !self.failed, let item = queue.currentItem else { return }
          self.observeItem(item)
          if item.status == .readyToPlay, !self.readyNotified {
            self.readyNotified = true
            let duration = item.duration.seconds.isFinite ? item.duration.seconds : -1
            let tracks = item.tracks.filter { $0.assetTrack?.mediaType == .video }.count
            self.onItemReady?(duration, tracks)
          }
        }
      }
    } else {
      let item = AVPlayerItem(url: fileURL)
      currentItem = item
      observeItem(item)
      let player = AVPlayer(playerItem: item)
      player.isMuted = true
      player.automaticallyWaitsToMinimizeStalling = false
      singlePlayer = player
      playerLayer.player = player
      endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
        self?.singlePlayer?.pause()
      }
    }
    return true
  }

  private func currentPlayer() -> AVPlayer? {
    queuePlayer ?? singlePlayer
  }

  /// active = 宿主当前是否处于可见待机（standby 且 fps > 0）；其余状态（锁屏/遮挡/空闲/电池/暂停）暂停解码。
  func setActive(_ shouldPlay: Bool, reason: String) {
    guard !failed else { return }
    lastReason = reason
    active = shouldPlay
    if shouldPlay {
      if !started {
        guard pendingLayout != nil else { return }
        guard buildPlayerIfNeeded() else { return }
        started = true
        container.isHidden = false
        currentPlayer()?.play()
      } else {
        container.isHidden = false
        currentPlayer()?.play()
      }
    } else {
      currentPlayer()?.pause()
    }
  }

  func progressInfo() -> [String: Any] {
    guard let player = currentPlayer() else { return [:] }
    let item = player.currentItem ?? currentItem
    let sec = player.currentTime().seconds
    return [
      "time": sec.isFinite ? sec : -1,
      "rate": player.rate,
      "status": item?.status.rawValue ?? -1,
      "active": active,
      "reason": lastReason,
      "failed": failed,
    ]
  }

  func destroy() {
    statusObservation?.invalidate()
    statusObservation = nil
    queueObservation?.invalidate()
    queueObservation = nil
    if let obs = endObserver {
      NotificationCenter.default.removeObserver(obs)
      endObserver = nil
    }
    if let looper = looper {
      looper.disableLooping()
      self.looper = nil
    }
    queuePlayer?.pause()
    singlePlayer?.pause()
    playerLayer.player = nil
    queuePlayer?.removeAllItems()
    queuePlayer = nil
    singlePlayer = nil
    currentItem = nil
    container.removeFromSuperview()
  }

  deinit {
    destroy()
  }
}
