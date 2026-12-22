import Foundation

struct LaunchOptions {
  var stageDir: String?
  var character: String?
  var renderer: String?
  var fps: Int = 30
  var idleSec: Int = 60
  var statsPath: String?
  var label: String = "stage"
  var duration: Double?
  var startDisabled = false
  var simulateBattery = false
  var simulateLock = false
  var noHotkeys = false
  var noTray = false
  var simClickDelay: Double?
  var remoteNavTestDelay: Double?
  var layout: String = "default"
  var pixiResolution: Double?
  var canvasResolution: Double?
  var ignoreBattery = false
  var ignoreOcclusion = false
  var level = "desktop"
  var displayFilter: String?
  var verbose = false

  static func parse(_ argv: [String]) -> LaunchOptions {
    var o = LaunchOptions()
    var i = 1
    func takeValue(_ inline: String?) -> String? {
      if let inline = inline { return inline }
      if i + 1 < argv.count {
        i += 1
        return argv[i]
      }
      return nil
    }
    while i < argv.count {
      let arg = argv[i]
      guard arg.hasPrefix("--") else {
        i += 1
        continue
      }
      let body = String(arg.dropFirst(2))
      let parts = body.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
      let key = String(parts[0])
      let inline: String? = parts.count > 1 ? String(parts[1]) : nil
      switch key {
      case "stage-dir": o.stageDir = takeValue(inline)
      case "character": o.character = takeValue(inline)
      case "renderer": o.renderer = takeValue(inline)
      case "fps":
        if let v = takeValue(inline).flatMap(Int.init) { o.fps = v }
      case "idle-sec":
        if let v = takeValue(inline).flatMap(Int.init) { o.idleSec = v }
      case "stats": o.statsPath = takeValue(inline)
      case "label": o.label = takeValue(inline) ?? "stage"
      case "duration":
        if let v = takeValue(inline).flatMap(Double.init) { o.duration = v }
      case "simclick":
        if let v = takeValue(inline).flatMap(Double.init) { o.simClickDelay = v }
      case "test-remote-nav":
        if let v = takeValue(inline).flatMap(Double.init) { o.remoteNavTestDelay = v }
      case "layout": o.layout = takeValue(inline) ?? "default"
      case "level": o.level = takeValue(inline) ?? "desktop"
      case "display": o.displayFilter = takeValue(inline)
      case "pixi-res":
        if let v = takeValue(inline).flatMap(Double.init) { o.pixiResolution = v }
      case "canvas-res":
        if let v = takeValue(inline).flatMap(Double.init) { o.canvasResolution = v }
      case "start-disabled": o.startDisabled = true
      case "simulate-battery": o.simulateBattery = true
      case "simulate-lock": o.simulateLock = true
      case "ignore-battery": o.ignoreBattery = true
      case "ignore-occlusion": o.ignoreOcclusion = true
      case "no-hotkeys": o.noHotkeys = true
      case "no-tray": o.noTray = true
      case "verbose": o.verbose = true
      default: break
      }
      i += 1
    }
    return o
  }

  var rendererRequested: String { renderer ?? "auto" }
}
