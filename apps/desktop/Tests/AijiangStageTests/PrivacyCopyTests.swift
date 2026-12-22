import Testing
@testable import AijiangStage

@Suite struct PrivacyCopyTests {
  private var allCopy: String {
    ([
      PrivacyCopy.subtitle,
      PrivacyCopy.aboutSummary,
      PrivacyCopy.llmPrivacySummary,
      PrivacyCopy.llmNotSent,
      PrivacyCopy.llmBadgeOff,
      PrivacyCopy.llmBadgeOn,
    ]
      + PrivacyCopy.highlights.flatMap { [$0.title, $0.detail] }
      + PrivacyCopy.fullExplanation
      + PrivacyCopy.llmSentFields).joined(separator: "\n")
  }

  @Test func staleStatementsAreGone() {
    let all = allCopy
    for stale in ["不保存密钥", "本版本不保存任何 API Key", "默认无网络请求", "密钥不写入配置文件；本版本不保存"] {
      #expect(!all.contains(stale), "过期表述仍存在：\(stale)")
    }
  }

  @Test func highlightsCoverOfflineNotificationKeychainAndWhitelist() {
    #expect(PrivacyCopy.highlights.count == 4)
    #expect(Set(PrivacyCopy.highlights.map(\.id)).count == PrivacyCopy.highlights.count)
    #expect(PrivacyCopy.highlights.allSatisfy { !$0.icon.isEmpty && !$0.title.isEmpty && !$0.detail.isEmpty })
    let all = allCopy
    for required in [
      "默认不联网", "不上传任何数据", "系统通知默认关闭",
      "API Key 只存 macOS 钥匙串", "AI 对话默认关闭", "OpenAI 兼容端点",
      "白名单字段", "人设", "时间时段", "状态活动", "好感度等级", "触发方式", "话题分类",
    ] {
      #expect(all.contains(required), "缺少关键表述：\(required)")
    }
    #expect(PrivacyCopy.highlights[0].title == "默认不联网、不上传")
    #expect(PrivacyCopy.subtitle.contains("默认不联网"))
    #expect(PrivacyCopy.subtitle.contains("数据留在这台 Mac 上"))
    #expect(SettingsPage.privacy.subtitle == PrivacyCopy.subtitle)
  }

  @Test func whitelistFieldsExclusionsAndLoggingAreExplicit() {
    let full = PrivacyCopy.fullExplanation.joined(separator: "\n")
    for field in ["角色人设", "当前时间与时段", "状态与活动", "好感度等级", "触发方式", "最近话题分类"] {
      #expect(full.contains(field), "完整说明缺少白名单字段：\(field)")
    }
    for field in [
      "角色人设 prompt（下方可编辑）",
      "当前时间（时:分 + 时段）",
      "好感度等级、触发方式（偶尔说话 / 点击）、最近话题分类",
    ] {
      #expect(PrivacyCopy.llmSentFields.contains(field))
    }
    for excluded in ["Agent 内容", "文件路径", "聊天记录"] {
      #expect(full.contains(excluded))
      #expect(PrivacyCopy.llmNotSent.contains(excluded))
    }
    #expect(PrivacyCopy.fullExplanation.allSatisfy { $0.hasPrefix("• ") })
    #expect(PrivacyCopy.fullExplanation.contains { $0.contains("日志不记录 API Key 与对话正文") })
    #expect(PrivacyCopy.fullExplanation.contains { $0.contains("org.aijiang.wallpaper.llm") })
    #expect(PrivacyCopy.fullExplanation.contains { $0.contains("系统通知默认关闭") })
    #expect(PrivacyCopy.llmPrivacySummary.contains("日志不记录 Key 与对话正文"))
    #expect(PrivacyCopy.llmPrivacySummary.contains("macOS 钥匙串"))
    #expect(PrivacyCopy.llmBadgeOff == "默认关闭 · 不联网")
    #expect(PrivacyCopy.llmBadgeOn.contains("仅请求你的端点"))
    #expect(PrivacyCopy.aboutSummary.contains("默认不联网"))
    #expect(PrivacyCopy.aboutSummary.contains("API Key 只存 macOS 钥匙串"))
    #expect(PrivacyCopy.aboutSummary.contains("只请求你自己配置的端点"))
  }
}
