import Foundation

/// 隐私相关统一文案（验收 §7.1 第 3 项修订：与迭代 10 可选 LLM 对话能力保持一致）。
/// 口径：默认不联网、不上传任何数据；系统通知默认关闭；AI 对话默认关闭，
/// 开启后 API Key 只存 macOS 钥匙串、只请求用户自己配置的 OpenAI 兼容端点、
/// 只发送白名单字段；日志不记录 API Key 与对话正文。
struct PrivacyHighlight: Identifiable, Equatable {
  let id: String
  let icon: String
  let title: String
  let detail: String
}

enum PrivacyCopy {
  static let subtitle = "默认不联网，数据留在这台 Mac 上"

  static let highlights: [PrivacyHighlight] = [
    PrivacyHighlight(
      id: "offline",
      icon: "wifi.slash",
      title: "默认不联网、不上传",
      detail: "无遥测、无崩溃上报；系统通知默认关闭，不主动连接任何服务，也不上传任何数据。"
    ),
    PrivacyHighlight(
      id: "keychain",
      icon: "key.fill",
      title: "API Key 只存 macOS 钥匙串",
      detail: "AI 对话默认关闭；开启后只请求你自己配置的 OpenAI 兼容端点，Key 不写入配置文件、日志或诊断信息。"
    ),
    PrivacyHighlight(
      id: "whitelist",
      icon: "paperplane",
      title: "只发白名单字段",
      detail: "开启 AI 对话后只发送人设、时间时段、状态活动、好感度等级、触发方式、话题分类；不发送 Agent 内容、文件路径、聊天记录。"
    ),
    PrivacyHighlight(
      id: "agent-minimal",
      icon: "eye.slash",
      title: "Agent 只记四样",
      detail: "状态、工具名、项目目录名、时间戳。"
    ),
  ]

  static let fullExplanation: [String] = [
    "• 默认不联网、不上传任何数据：无遥测、无崩溃上报；系统通知默认关闭，仅在「日程」页手动开启后发送本地通知。",
    "• 连接器仅使用本机 Unix Socket（AF_UNIX，目录权限 0700、通道 0600）与 ~/.aijiang/agents/*.json 状态文件（目录 0700）；不监听任何 TCP/UDP 端口。",
    "• Agent 默认最小采集：状态、工具名、项目目录名、时间戳；summary 需显式开启；不采集 prompt、命令参数、文件内容、完整路径。",
    "• AI 对话默认关闭；开启后 API Key 只保存在 macOS 钥匙串（service org.aijiang.wallpaper.llm），不写入 config.json、日志或诊断信息，可随时在「陪伴」页清除。",
    "• 开启 AI 对话后，应用只请求你自己配置的 OpenAI 兼容端点（仅 https:// 或本机回环 http://）；请求体只含白名单字段：角色人设、当前时间与时段、状态与活动、好感度等级、触发方式、最近话题分类及模型参数。",
    "• 不会发送 Agent 内容、文件路径、项目名、聊天记录与系统信息；日志不记录 API Key 与对话正文，仅记录长度、耗时、模型名与触发方式。",
    "• 壁纸主题与内置角色均由本机程序绘制或随应用分发，应用不下载、不上传任何素材。",
  ]

  // 关于页汇总
  static let aboutTitle = "隐私"
  static let aboutSummary = "默认不联网、不上传；AI 对话默认关闭，开启后 API Key 只存 macOS 钥匙串、只请求你自己配置的端点。"

  // 陪伴页「AI 对话（实验）」卡片
  static let llmPrivacySummary = "API Key 只保存在 macOS 钥匙串，不写入 config.json、日志或诊断信息；日志不记录 Key 与对话正文；默认不会连接 MiniMax 或任何第三方服务。"
  static let llmSentFields: [String] = [
    "角色人设 prompt（下方可编辑）",
    "当前时间（时:分 + 时段）",
    "她的状态与当前活动（如待机 / 专注 / 休息）",
    "好感度等级、触发方式（偶尔说话 / 点击）、最近话题分类",
    "模型名与生成参数（温度、最大长度）",
  ]
  static let llmNotSent = "不会发送：Agent 内容、文件路径、项目名、聊天记录、系统信息。"
  static let llmBadgeOff = "默认关闭 · 不联网"
  static let llmBadgeOn = "已开启 · 仅请求你的端点"
}
