import Foundation

enum StageInfo {
  static let version = "0.2.0-dev"
  static let stageName = "AI 酱舞台"
  /// 加固：只允许这些白名单消息类型从 WebView 进入宿主（PLAN 7.4.1 S2）。
  static let allowedMessageTypes: Set<String> = ["ready", "fps", "click", "bubble", "log", "error", "llm-request"]
}
