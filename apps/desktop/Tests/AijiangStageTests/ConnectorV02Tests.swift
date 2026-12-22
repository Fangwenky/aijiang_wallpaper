import Cocoa
import Darwin
import Foundation
import Testing
@testable import AijiangStage
import ConnectorCore

private func v02TmpDir(_ name: String) -> URL {
  let url = URL(fileURLWithPath: "/tmp/aijiang-\(name)-\(UUID().uuidString.prefix(8))", isDirectory: true)
  try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  return url
}

private func v02Mode(_ path: String) -> Int? {
  var st = stat()
  guard stat(path, &st) == 0 else { return nil }
  return Int(st.st_mode & 0o777)
}

private func v02WaitUntil(_ timeout: Double = 3.0, _ cond: @escaping () -> Bool) async -> Bool {
  let deadline = Date().addingTimeInterval(timeout)
  while Date() < deadline {
    if cond() { return true }
    try? await Task.sleep(nanoseconds: 40_000_000)
  }
  return cond()
}

private func v02JSONLine(_ line: String) -> [String: Any] {
  (try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]) ?? [:]
}

@Suite struct CodexAdapterTests {
  @Test func notifyPayloadParsesWhitelistAndMapper() throws {
    let payload: [String: Any] = [
      "type": "agent-turn-complete",
      "thread-id": "01a15188-thread",
      "turn-id": "turn-9",
      "cwd": "/Users/me/private/my_project",
      "client": "codex-tui",
      "input-messages": ["secret prompt"],
      "last-assistant-message": "secret assistant output",
    ]
    let data = try JSONSerialization.data(withJSONObject: payload)
    let p = try #require(CodexNotifyPayload.parse(data: data))
    #expect(p.type == "agent-turn-complete")
    #expect(p.threadId == "01a15188-thread")
    #expect(p.turnId == "turn-9")
    #expect(p.cwd == "/Users/me/private/my_project")
    #expect(p.client == "codex-tui")
    #expect(CodexNotifyPayload.parse(data: Data("{not-json".utf8)) == nil)
    #expect(CodexNotifyPayload.parse(data: Data(repeating: 0x41, count: 2 * 1024 * 1024)) == nil)

    #expect(CodexNotifyMapper.state(forType: "agent-turn-complete") == .done)
    #expect(CodexNotifyMapper.state(forType: "AGENT-TURN-COMPLETE") == .done)
    #expect(CodexNotifyMapper.state(forType: "session-end") == .idle)
    #expect(CodexNotifyMapper.state(forType: "turn-aborted") == .idle)
    #expect(CodexNotifyMapper.state(forType: "approval-requested") == .waiting_approval)
    #expect(CodexNotifyMapper.state(forType: "nope") == nil)
    #expect(CodexNotifyMapper.state(forType: nil) == nil)
    #expect(CodexNotifyMapper.defaultTTL(for: .done) == 8)
    #expect(CodexNotifyMapper.defaultTTL(for: .idle) == 5)

    let agentPath = "/Applications/AI 酱.app/Contents/MacOS/aijiang-agent"
    #expect(CodexNotifyMapper.notifyArguments(agentPath: agentPath) == [agentPath, "emit", "--source", "codex", "--event", "agent-turn-complete"])
    let toml = CodexNotifyMapper.notifyTOML(agentPath: agentPath)
    #expect(toml.hasPrefix("notify = [\""))
    #expect(toml.contains("\"emit\", \"--source\", \"codex\", \"--event\", \"agent-turn-complete\"]"))
    #expect(CodexNotifyMapper.parseStringArray(toml) == CodexNotifyMapper.notifyArguments(agentPath: agentPath))
    let tricky = CodexNotifyMapper.notifyTOML(agentPath: "/tmp/a\"b\\c d")
    #expect(CodexNotifyMapper.parseStringArray(tricky) == ["/tmp/a\"b\\c d", "emit", "--source", "codex", "--event", "agent-turn-complete"])
    #expect(CodexNotifyMapper.parseStringArray("[1, 2]") == nil)
    #expect(CodexNotifyMapper.parseStringArray("not-an-array") == nil)
  }

  @Test func notifyEmitMapsDoneIdleAndNeverLeaksMessageContent() throws {
    let home = v02TmpDir("codexemit")
    defer { try? FileManager.default.removeItem(at: home) }
    let payload: [String: Any] = [
      "type": "agent-turn-complete",
      "thread-id": "01a15188-thread",
      "turn-id": "turn-9",
      "cwd": "/Users/me/private/my_project",
      "client": "codex-tui",
      "input-messages": ["secret prompt"],
      "last-assistant-message": "secret assistant output",
    ]
    let json = String(data: try JSONSerialization.data(withJSONObject: payload), encoding: .utf8) ?? ""
    var err = ""
    // Codex notify 的真实调用形态：argv 末尾追加一个 JSON 参数。
    let code = AgentCLI.run(
      arguments: ["aijiang-agent", "emit", "--source", "codex", "--event", "agent-turn-complete", "--home", home.path, json],
      stdinData: Data(),
      env: [:],
      stdout: { _ in },
      stderr: { err += $0 }
    )
    #expect(code == 0)
    #expect(err.isEmpty)
    let file = home.appendingPathComponent("agents/codex-01a15188-thread.json")
    #expect(FileManager.default.fileExists(atPath: file.path))
    #expect(v02Mode(file.path) == 0o600)
    #expect(v02Mode(home.appendingPathComponent("agents").path) == 0o700)
    let raw = try String(contentsOf: file, encoding: .utf8)
    #expect(!raw.contains("secret"))
    #expect(!raw.contains("input-messages"))
    #expect(!raw.contains("last-assistant-message"))
    let ev = try AgentEventValidator.validate(data: Data(raw.utf8), captureSummary: true)
    #expect(ev.source == "codex")
    #expect(ev.state == .done)
    #expect(ev.sessionId == "01a15188-thread")
    #expect(ev.project == "my_project")
    #expect(ev.ttlSec == 8)
    #expect(ev.summary == nil)

    // 只给 payload（type=session-end）也按 payload type 映射为 idle（不含 --event）
    let idlePayload = String(data: try JSONSerialization.data(withJSONObject: ["type": "session-end", "thread-id": "01a15188-thread", "cwd": "/tmp/my_project"]), encoding: .utf8) ?? ""
    let codeIdle = AgentCLI.run(
      arguments: ["aijiang-agent", "emit", "--source", "codex", "--home", home.path, idlePayload],
      stdinData: Data(),
      env: [:],
      stdout: { _ in },
      stderr: { err += $0 }
    )
    #expect(codeIdle == 0)
    let idle = try AgentEventValidator.validate(data: Data(contentsOf: file))
    #expect(idle.state == .idle)
    #expect(idle.ttlSec == 5)

    // Codex hooks（stdin JSON，支持 thread_id / hook_event_name）→ Stop = done
    let hookStdin = try JSONSerialization.data(withJSONObject: [
      "thread_id": "codex-hook-1",
      "cwd": "/tmp/hook_project",
      "hook_event_name": "Stop",
      "last_assistant_message": "secret hook output",
    ])
    let hookCode = AgentCLI.run(
      arguments: ["aijiang-agent", "emit", "--source", "codex", "--event", "Stop", "--home", home.path],
      stdinData: hookStdin,
      env: [:],
      stdout: { _ in },
      stderr: { err += $0 }
    )
    #expect(hookCode == 0)
    let hookFile = home.appendingPathComponent("agents/codex-codex-hook-1.json")
    #expect(FileManager.default.fileExists(atPath: hookFile.path))
    let hookRaw = try String(contentsOf: hookFile, encoding: .utf8)
    #expect(!hookRaw.contains("secret hook output"))
    let hookEv = try AgentEventValidator.validate(data: Data(hookRaw.utf8))
    #expect(hookEv.source == "codex")
    #expect(hookEv.state == .done)
    #expect(hookEv.project == "hook_project")

    // hook 模式下未知事件不阻塞 Agent：退出 0、stderr 提示、不写文件
    err = ""
    let unknownCode = AgentCLI.run(
      arguments: ["aijiang-agent", "emit", "--source", "codex", "--event", "bogus-event", "--home", home.path],
      stdinData: Data(),
      env: [:],
      stdout: { _ in },
      stderr: { err += $0 }
    )
    #expect(unknownCode == 0)
    #expect(err.contains("未知 hook 事件"))
    #expect(!FileManager.default.fileExists(atPath: home.appendingPathComponent("agents/codex-default.json").path))
  }

  @Test func configInstallerPreviewsBacksUpRefusesConflictAndReplaces() throws {
    let dir = v02TmpDir("codexcfg")
    defer { try? FileManager.default.removeItem(at: dir) }

    // 不存在的文件：预览不创建；--confirm 创建并插到最前
    let fresh = dir.appendingPathComponent("nested/config.toml")
    let p0 = try CodexConfigInstaller.install(targetURL: fresh, agentPath: "/tmp/aijiang agent", confirm: false, now: Date(timeIntervalSince1970: 2000))
    #expect(p0.changed && !p0.wrote && !p0.conflict)
    #expect(!FileManager.default.fileExists(atPath: fresh.path))
    let w0 = try CodexConfigInstaller.install(targetURL: fresh, agentPath: "/tmp/aijiang agent", confirm: true, now: Date(timeIntervalSince1970: 2000))
    #expect(w0.wrote)
    let text0 = try String(contentsOf: fresh, encoding: .utf8)
    #expect(text0.hasPrefix("notify = [\"/tmp/aijiang agent\", \"emit\", \"--source\", \"codex\", \"--event\", \"agent-turn-complete\"]\n"))
    #expect(v02Mode(fresh.path) == 0o600)
    let again = try CodexConfigInstaller.install(targetURL: fresh, agentPath: "/tmp/aijiang agent", confirm: false, now: Date(timeIntervalSince1970: 2001))
    #expect(!again.changed && !again.wrote)

    // 保留已有配置：notify 插入到所有 [table] 之前，--confirm 先备份
    let target = dir.appendingPathComponent("config.toml")
    let existing = "model = \"gpt-5\"\n\n[tui]\nnotifications = true\n"
    try Data(existing.utf8).write(to: target)
    let agentPath = "/Applications/AI 酱.app/Contents/MacOS/aijiang-agent"
    let preview = try CodexConfigInstaller.install(targetURL: target, agentPath: agentPath, confirm: false, now: Date(timeIntervalSince1970: 3000))
    #expect(preview.changed && !preview.wrote && !preview.conflict)
    #expect(preview.diff.contains("+notify = ["))
    #expect(try String(contentsOf: target, encoding: .utf8) == existing)
    #expect(!FileManager.default.fileExists(atPath: preview.backupPath ?? ""))
    let written = try CodexConfigInstaller.install(targetURL: target, agentPath: agentPath, confirm: true, now: Date(timeIntervalSince1970: 3000))
    #expect(written.wrote)
    let backupPath = try #require(written.backupPath)
    #expect(backupPath.contains("config.toml.bak-3000"))
    #expect(v02Mode(backupPath) == 0o600)
    #expect(try String(contentsOf: URL(fileURLWithPath: backupPath), encoding: .utf8) == existing)
    let merged = try String(contentsOf: target, encoding: .utf8)
    let notifyLine = CodexNotifyMapper.notifyTOML(agentPath: agentPath)
    #expect(merged.hasPrefix(notifyLine + "\n"))
    #expect(merged.contains("model = \"gpt-5\""))
    #expect(merged.contains("[tui]\nnotifications = true"))
    #expect(merged.range(of: notifyLine)!.lowerBound < merged.range(of: "[tui]")!.lowerBound)

    // 已有其他 notify：默认冲突不覆盖，--replace 才替换（仍备份）
    let other = dir.appendingPathComponent("other.toml")
    let otherText = "notify = [\"/usr/local/bin/my-notify\"]\n[tui]\nnotifications = true\n"
    try Data(otherText.utf8).write(to: other)
    let conflictPreview = try CodexConfigInstaller.install(targetURL: other, agentPath: "/tmp/agent", confirm: false)
    #expect(conflictPreview.changed && conflictPreview.conflict && !conflictPreview.wrote)
    #expect(conflictPreview.existingNotifyLine?.contains("my-notify") == true)
    let conflictConfirm = try CodexConfigInstaller.install(targetURL: other, agentPath: "/tmp/agent", confirm: true)
    #expect(conflictConfirm.conflict && !conflictConfirm.wrote)
    #expect(try String(contentsOf: other, encoding: .utf8) == otherText)
    let replaced = try CodexConfigInstaller.install(targetURL: other, agentPath: "/tmp/agent", confirm: true, replace: true, now: Date(timeIntervalSince1970: 4000))
    #expect(replaced.wrote && replaced.conflict)
    let replacedText = try String(contentsOf: other, encoding: .utf8)
    #expect(replacedText.hasPrefix("notify = [\"/tmp/agent\", \"emit\""))
    #expect(!replacedText.contains("my-notify"))
    #expect(replacedText.contains("[tui]\nnotifications = true"))
    #expect(FileManager.default.fileExists(atPath: other.path + ".bak-4000"))

    // 等价的 notify 数组（仅空白差异）视为已配置
    let same = dir.appendingPathComponent("same.toml")
    let spaced = "notify = [ \"/tmp/agent\" ,\"emit\",\"--source\",\"codex\",\"--event\",\"agent-turn-complete\"]\n[tui]\n"
    try Data(spaced.utf8).write(to: same)
    let samePreview = try CodexConfigInstaller.install(targetURL: same, agentPath: "/tmp/agent", confirm: false)
    #expect(!samePreview.changed && !samePreview.conflict)

    // 多行 notify 视为冲突（不自动重排）
    let multi = dir.appendingPathComponent("multi.toml")
    try Data("notify = [\n  \"/usr/local/bin/x\"\n]\n".utf8).write(to: multi)
    let multiPreview = try CodexConfigInstaller.install(targetURL: multi, agentPath: "/tmp/agent", confirm: false)
    #expect(multiPreview.conflict)

    // 目录目标拒绝
    #expect(throws: CodexConfigInstallError.self) {
      _ = try CodexConfigInstaller.install(targetURL: dir, agentPath: "/tmp/agent", confirm: false)
    }
  }

  @Test func hooksCodexCLISnippetPreviewConfirmAndHooksFormat() throws {
    let dir = v02TmpDir("codexcli")
    defer { try? FileManager.default.removeItem(at: dir) }
    let agentPath = "/Applications/AI 酱.app/Contents/MacOS/aijiang-agent"
    var out = ""
    var err = ""

    // 默认打印 Codex notify 接入片段
    let snippetCode = AgentCLI.run(arguments: ["aijiang-agent", "hooks", "codex", "--agent-path", agentPath], stdout: { out += $0 }, stderr: { err += $0 })
    #expect(snippetCode == 0)
    #expect(err.isEmpty)
    #expect(out.contains(CodexNotifyMapper.notifyTOML(agentPath: agentPath)))
    #expect(out.contains("hooks codex --target"))
    #expect(out.contains("--format hooks"))
    #expect(out.contains("hooks.json"))

    // --format hooks 输出 Codex hooks JSON（6 事件，source codex）
    out = ""
    let hooksCode = AgentCLI.run(arguments: ["aijiang-agent", "hooks", "codex", "--format", "hooks", "--agent-path", agentPath], stdout: { out += $0 }, stderr: { err += $0 })
    #expect(hooksCode == 0)
    let hooksJSON = try #require(try JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any])
    let hooks = try #require(hooksJSON["hooks"] as? [String: Any])
    for event in ["UserPromptSubmit", "PreToolUse", "PostToolUse", "PermissionRequest", "Stop", "SessionEnd"] {
      #expect(hooks[event] != nil)
    }
    #expect(hooks["Notification"] == nil)
    let stop = try #require((hooks["Stop"] as? [[String: Any]])?.first)
    let stopHook = try #require((stop["hooks"] as? [[String: Any]])?.first)
    let stopCmd = try #require(stopHook["command"] as? String)
    #expect(stopCmd.contains("emit --source codex --event Stop"))
    #expect(stopCmd.hasPrefix("'/Applications/AI 酱.app/Contents/MacOS/aijiang-agent'"))
    let sessionEnd = try #require((hooks["SessionEnd"] as? [[String: Any]])?.first)
    let sessionHook = try #require((sessionEnd["hooks"] as? [[String: Any]])?.first)
    #expect(sessionHook["timeout"] as? Int == 3)

    // 预览 diff 不改文件；--confirm 备份并写入
    let target = dir.appendingPathComponent("config.toml")
    let existing = "model = \"gpt-5\"\n[tui]\nnotifications = true\n"
    try Data(existing.utf8).write(to: target)
    out = ""
    err = ""
    let previewCode = AgentCLI.run(arguments: ["aijiang-agent", "hooks", "codex", "--agent-path", agentPath, "--target", target.path], stdout: { out += $0 }, stderr: { err += $0 })
    #expect(previewCode == 0)
    #expect(out.contains("预览模式：未修改任何文件"))
    #expect(out.contains("+notify = ["))
    #expect(try String(contentsOf: target, encoding: .utf8) == existing)
    out = ""
    let confirmCode = AgentCLI.run(arguments: ["aijiang-agent", "hooks", "codex", "--agent-path", agentPath, "--target", target.path, "--confirm"], stdout: { out += $0 }, stderr: { err += $0 })
    #expect(confirmCode == 0)
    #expect(out.contains("已写入"))
    #expect(out.contains("已备份原配置"))
    let written = try String(contentsOf: target, encoding: .utf8)
    #expect(written.contains(CodexNotifyMapper.notifyTOML(agentPath: agentPath)))
    #expect(written.contains(existing))
    out = ""
    let noopCode = AgentCLI.run(arguments: ["aijiang-agent", "hooks", "codex", "--agent-path", agentPath, "--target", target.path, "--confirm"], stdout: { out += $0 }, stderr: { err += $0 })
    #expect(noopCode == 0)
    #expect(out.contains("无需修改"))

    // 已有其他 notify：--confirm 不带 --replace 退出 1 且不改文件；--replace 才写
    let other = dir.appendingPathComponent("other.toml")
    let otherText = "notify = [\"/usr/local/bin/my-notify\"]\n"
    try Data(otherText.utf8).write(to: other)
    out = ""
    err = ""
    let conflictCode = AgentCLI.run(arguments: ["aijiang-agent", "hooks", "codex", "--agent-path", agentPath, "--target", other.path, "--confirm"], stdout: { out += $0 }, stderr: { err += $0 })
    #expect(conflictCode == 1)
    #expect(out.contains("检测到已有的 notify 配置"))
    #expect(out.contains("--replace"))
    #expect(try String(contentsOf: other, encoding: .utf8) == otherText)
    out = ""
    let replaceCode = AgentCLI.run(arguments: ["aijiang-agent", "hooks", "codex", "--agent-path", agentPath, "--target", other.path, "--confirm", "--replace"], stdout: { out += $0 }, stderr: { err += $0 })
    #expect(replaceCode == 0)
    #expect(try String(contentsOf: other, encoding: .utf8).contains(CodexNotifyMapper.notifyTOML(agentPath: agentPath)))

    // --format hooks 写入 ~/.codex/hooks.json（与 Claude Code 同形、source=codex）
    let hooksTarget = dir.appendingPathComponent("hooks.json")
    out = ""
    let hooksWriteCode = AgentCLI.run(arguments: ["aijiang-agent", "hooks", "codex", "--format", "hooks", "--agent-path", agentPath, "--target", hooksTarget.path, "--confirm"], stdout: { out += $0 }, stderr: { err += $0 })
    #expect(hooksWriteCode == 0)
    #expect(out.contains("/hooks"))
    let writtenHooks = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: hooksTarget)) as? [String: Any])
    #expect(writtenHooks["hooks"] != nil)
    #expect(v02Mode(hooksTarget.path) == 0o600)

    // 未知格式退出 2
    let badFormat = AgentCLI.run(arguments: ["aijiang-agent", "hooks", "codex", "--format", "xml"], stdout: { _ in }, stderr: { _ in })
    #expect(badFormat == 2)
  }
}

@Suite struct MCPServerTests {
  @Test func handshakeListsToolsReportsValidatesAndSendsTieredErrors() throws {
    let home = v02TmpDir("mcp")
    defer { try? FileManager.default.removeItem(at: home) }
    let now = Date(timeIntervalSince1970: 1_766_400_000)
    var emitted: [AgentEvent] = []
    let config = MCPServerConfig(source: "mcp", sessionId: "mcp-test", project: "/Users/me/private/demo", home: home)
    let server = MCPServer(config: config) { event in
      emitted.append(event)
      return "mock"
    }

    let initLine = try #require(server.handleLine("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"protocolVersion\":\"2025-06-18\",\"capabilities\":{},\"clientInfo\":{\"name\":\"t\",\"version\":\"1\"}}}", now: now))
    let initObj = v02JSONLine(initLine)
    #expect(initObj["jsonrpc"] as? String == "2.0")
    #expect(initObj["id"] as? Int == 1)
    let initResult = try #require(initObj["result"] as? [String: Any])
    #expect(initResult["protocolVersion"] as? String == "2025-06-18")
    #expect((initResult["capabilities"] as? [String: Any])?["tools"] != nil)
    let serverInfo = try #require(initResult["serverInfo"] as? [String: Any])
    #expect(serverInfo["name"] as? String == "aijiang-agent")
    #expect(serverInfo["version"] as? String == AgentCLIVersion.version)
    #expect(server.handleLine("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}", now: now) == nil)
    let olderInit = try #require(server.handleLine("{\"jsonrpc\":\"2.0\",\"id\":\"x\",\"method\":\"initialize\",\"params\":{\"protocolVersion\":\"2025-03-26\"}}", now: now))
    #expect((v02JSONLine(olderInit)["result"] as? [String: Any])?["protocolVersion"] as? String == "2025-03-26")
    let unknownVersion = try #require(server.handleLine("{\"jsonrpc\":\"2.0\",\"id\":\"y\",\"method\":\"initialize\",\"params\":{\"protocolVersion\":\"1999-01-01\"}}", now: now))
    #expect((v02JSONLine(unknownVersion)["result"] as? [String: Any])?["protocolVersion"] as? String == MCPServer.defaultProtocolVersion)

    let listLine = try #require(server.handleLine("{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/list\"}", now: now))
    let listResult = try #require(v02JSONLine(listLine)["result"] as? [String: Any])
    let tools = try #require(listResult["tools"] as? [[String: Any]])
    #expect(tools.compactMap { $0["name"] as? String } == ["aijiang_report_status", "aijiang_notify_done"])
    let schema = try #require(tools.first?["inputSchema"] as? [String: Any])
    #expect((schema["required"] as? [String]) == ["state"])
    let stateEnum = try #require((schema["properties"] as? [String: Any])?["state"] as? [String: Any])
    #expect((stateEnum["enum"] as? [String]) == ["thinking", "running_tool", "waiting_approval", "done", "error", "idle"])

    // tools/call report_status
    let callLine = try #require(server.handleLine("{\"jsonrpc\":\"2.0\",\"id\":3,\"method\":\"tools/call\",\"params\":{\"name\":\"aijiang_report_status\",\"arguments\":{\"state\":\"running_tool\",\"tool_name\":\"Bash\",\"project\":\"/Users/me/secret/my_proj\",\"summary\":\"run tests\"}}}", now: now))
    let callResult = try #require(v02JSONLine(callLine)["result"] as? [String: Any])
    #expect(callResult["isError"] as? Bool == false)
    #expect(emitted.count == 1)
    let ev = try #require(emitted.first)
    #expect(ev.v == 1)
    #expect(ev.source == "mcp")
    #expect(ev.sessionId == "mcp-test")
    #expect(ev.state == .running_tool)
    #expect(ev.toolName == "Bash")
    #expect(ev.project == "my_proj")
    #expect(ev.summary == "run tests")
    #expect(ev.ttlSec == 120)
    #expect(ev.ts == 1_766_400_000)

    // tools/call notify_done
    let doneLine = try #require(server.handleLine("{\"jsonrpc\":\"2.0\",\"id\":4,\"method\":\"tools/call\",\"params\":{\"name\":\"aijiang_notify_done\",\"arguments\":{}}}", now: now))
    let doneResult = try #require(v02JSONLine(doneLine)["result"] as? [String: Any])
    #expect(doneResult["isError"] as? Bool == false)
    #expect(emitted.count == 2)
    #expect(emitted.last?.state == .done)
    #expect(emitted.last?.ttlSec == 8)
    #expect(emitted.last?.project == "demo")
    let doneContent = try #require((doneResult["content"] as? [[String: Any]])?.first?["text"] as? String)
    #expect(doneContent.contains("任务完成"))

    // 非法 state / 类型错误：工具结果 isError=true，且不发送事件
    let badState = try #require(server.handleLine("{\"jsonrpc\":\"2.0\",\"id\":5,\"method\":\"tools/call\",\"params\":{\"name\":\"aijiang_report_status\",\"arguments\":{\"state\":\"bogus\"}}}", now: now))
    #expect((v02JSONLine(badState)["result"] as? [String: Any])?["isError"] as? Bool == true)
    let badSummary = try #require(server.handleLine("{\"jsonrpc\":\"2.0\",\"id\":6,\"method\":\"tools/call\",\"params\":{\"name\":\"aijiang_notify_done\",\"arguments\":{\"summary\":123}}}", now: now))
    #expect((v02JSONLine(badSummary)["result"] as? [String: Any])?["isError"] as? Bool == true)
    let badArgs = try #require(server.handleLine("{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"tools/call\",\"params\":{\"name\":\"aijiang_notify_done\",\"arguments\":[]}}", now: now))
    #expect(v02JSONLine(badArgs)["error"] != nil)
    #expect(emitted.count == 2)

    // 协议错误
    let unknownTool = try #require(server.handleLine("{\"jsonrpc\":\"2.0\",\"id\":8,\"method\":\"tools/call\",\"params\":{\"name\":\"nope\",\"arguments\":{}}}", now: now))
    #expect((v02JSONLine(unknownTool)["error"] as? [String: Any])?["code"] as? Int == -32602)
    let unknownMethod = try #require(server.handleLine("{\"jsonrpc\":\"2.0\",\"id\":9,\"method\":\"resources/list\"}", now: now))
    #expect((v02JSONLine(unknownMethod)["error"] as? [String: Any])?["code"] as? Int == -32601)
    let parseError = try #require(server.handleLine("{not-json", now: now))
    let parseObj = v02JSONLine(parseError)
    #expect((parseObj["error"] as? [String: Any])?["code"] as? Int == -32700)
    #expect(parseObj["id"] is NSNull)
    let missingMethod = try #require(server.handleLine("{\"jsonrpc\":\"2.0\",\"id\":10}", now: now))
    #expect((v02JSONLine(missingMethod)["error"] as? [String: Any])?["code"] as? Int == -32600)
    let notObject = try #require(server.handleLine("[1,2,3]", now: now))
    #expect((v02JSONLine(notObject)["error"] as? [String: Any])?["code"] as? Int == -32600)
    let ping = try #require(server.handleLine("{\"jsonrpc\":\"2.0\",\"id\":11,\"method\":\"ping\"}", now: now))
    #expect(v02JSONLine(ping)["result"] != nil)
    // 无 id 的通知即使未知方法也不回复
    #expect(server.handleLine("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/cancelled\",\"params\":{}}", now: now) == nil)
    #expect(server.handleLine("   ", now: now) == nil)

    // 投递失败返回 isError=true
    let failing = MCPServer(config: config) { _ in throw AgentSendError.socketFailed("boom") }
    let failedLine = try #require(failing.handleLine("{\"jsonrpc\":\"2.0\",\"id\":12,\"method\":\"tools/call\",\"params\":{\"name\":\"aijiang_notify_done\",\"arguments\":{}}}", now: now))
    let failedResult = try #require(v02JSONLine(failedLine)["result"] as? [String: Any])
    #expect(failedResult["isError"] as? Bool == true)
    let failedText = (failedResult["content"] as? [[String: Any]])?.first?["text"] as? String ?? ""
    #expect(failedText.contains("上报失败"))

    // 参数清洗：超长 summary/工具名截断、不合法 source 拒绝
    _ = server.handleLine("{\"jsonrpc\":\"2.0\",\"id\":13,\"method\":\"tools/call\",\"params\":{\"name\":\"aijiang_report_status\",\"arguments\":{\"state\":\"error\",\"summary\":\"\(String(repeating: "x", count: 300))\",\"project\":\"/a/b/c\"}}}", now: now)
    #expect(emitted.last?.summary?.count == AgentLimits.maxSummaryChars)
    #expect(emitted.last?.project == "c")
  }

  @Test func mcpStdioEndToEndFallsBackToFileAndDeliversThroughSocket() async throws {
    let home = v02TmpDir("mcphome")
    defer { try? FileManager.default.removeItem(at: home) }
    let lines = [
      "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"protocolVersion\":\"2025-03-26\"}}",
      "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}",
      "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\",\"params\":{\"name\":\"aijiang_report_status\",\"arguments\":{\"state\":\"thinking\",\"project\":\"demo\"}}}",
      "{\"jsonrpc\":\"2.0\",\"id\":3,\"method\":\"tools/call\",\"params\":{\"name\":\"aijiang_notify_done\",\"arguments\":{}}}",
    ].joined(separator: "\n") + "\n"
    var out = ""
    var err = ""
    let code = AgentCLI.run(
      arguments: ["aijiang-agent", "mcp", "--home", home.path, "--session-id", "mcp-s1", "--source", "codex", "--project", "fallback-demo"],
      stdinData: Data(lines.utf8),
      env: [:],
      stdout: { out += $0 },
      stderr: { err += $0 }
    )
    #expect(code == 0)
    #expect(err.isEmpty)
    let outLines = out.split(separator: "\n").map(String.init)
    #expect(outLines.count == 3) // notifications/initialized 不产生响应
    for line in outLines {
      let obj = v02JSONLine(line)
      #expect(obj["jsonrpc"] as? String == "2.0")
      #expect(obj["id"] != nil)
    }
    // 最后一次 tools/call（notify_done）覆盖同一 session 的状态文件（socket 未启动 → 文件兜底）
    let file = home.appendingPathComponent("agents/codex-mcp-s1.json")
    #expect(FileManager.default.fileExists(atPath: file.path))
    #expect(v02Mode(file.path) == 0o600)
    let ev = try AgentEventValidator.validate(data: Data(contentsOf: file))
    #expect(ev.source == "codex")
    #expect(ev.state == .done)
    #expect(ev.sessionId == "mcp-s1")
    #expect(ev.project == "fallback-demo")
    #expect(ev.ttlSec == 8)

    // Host 启动后，MCP 经 Unix Socket 投递（不再写状态文件）
    let paths = ConnectorPaths(home: home)
    let host = ConnectorHost(paths: paths, captureSummary: true, callbackQueue: DispatchQueue(label: "aijiang.test.mcp.socket"))
    #expect(host.start())
    defer { host.stop() }
    let lines2 = "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":\"aijiang_report_status\",\"arguments\":{\"state\":\"running_tool\",\"tool_name\":\"Edit\",\"project\":\"proj2\"}}}\n"
    var out2 = ""
    let code2 = AgentCLI.run(
      arguments: ["aijiang-agent", "mcp", "--home", home.path, "--session-id", "mcp-s2", "--source", "codex"],
      stdinData: Data(lines2.utf8),
      env: [:],
      stdout: { out2 += $0 },
      stderr: { _ in }
    )
    #expect(code2 == 0)
    #expect(out2.contains("\"isError\":false"))
    #expect(await v02WaitUntil {
      let a = host.currentAggregate()
      return a.state == .running_tool && a.topTool == "Edit" && a.topSession == "mcp-s2" && a.topSource == "codex"
    })
    #expect(!FileManager.default.fileExists(atPath: home.appendingPathComponent("agents/codex-mcp-s2.json").path))

    // 通用状态文件：外部脚本直接原子写 JSON 也被监听（source=codex 同样工作）
    let scriptFile = paths.agentsDir.appendingPathComponent("codex-script-1.json")
    let scriptObj: [String: Any] = [
      "v": 1, "source": "codex", "session_id": "script-1", "state": "waiting_approval",
      "project": "script-project", "ts": Int(Date().timeIntervalSince1970), "ttl_sec": 30,
    ]
    let tmp = paths.agentsDir.appendingPathComponent(".script.tmp")
    try JSONSerialization.data(withJSONObject: scriptObj).write(to: tmp)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmp.path)
    _ = rename(tmp.path, scriptFile.path)
    #expect(await v02WaitUntil { host.currentAggregate().state == .waiting_approval && host.currentAggregate().topSession == "script-1" })
    #expect(v02Mode(scriptFile.path) == 0o600)
    #expect(host.currentAggregate().topSource == "codex")
  }
}
