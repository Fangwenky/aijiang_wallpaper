import Cocoa
import Darwin
import Foundation
import Testing
@testable import AijiangStage
import ConnectorCore

private func shortTmpDir(_ name: String) -> URL {
  let url = URL(fileURLWithPath: "/tmp/aijiang-\(name)-\(UUID().uuidString.prefix(8))", isDirectory: true)
  try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  return url
}

private func mode(_ path: String) -> Int? {
  var st = stat()
  guard stat(path, &st) == 0 else { return nil }
  return Int(st.st_mode & 0o777)
}

private func waitUntil(_ timeout: Double = 3.0, _ cond: @escaping () -> Bool) async -> Bool {
  let deadline = Date().addingTimeInterval(timeout)
  while Date() < deadline {
    if cond() { return true }
    try? await Task.sleep(nanoseconds: 40_000_000)
  }
  return cond()
}

private final class Recorder: @unchecked Sendable {
  private let lock = NSLock()
  private var _events: [(AgentEvent, String)] = []
  private var _done: [AgentEvent] = []
  private var _aggs: [AggregatedAgentState] = []
  func addEvent(_ e: AgentEvent, _ origin: String) { lock.lock(); _events.append((e, origin)); lock.unlock() }
  func addDone(_ e: AgentEvent) { lock.lock(); _done.append(e); lock.unlock() }
  func addAgg(_ a: AggregatedAgentState) { lock.lock(); _aggs.append(a); lock.unlock() }
  var events: [(AgentEvent, String)] { lock.lock(); defer { lock.unlock() }; return _events }
  var done: [AgentEvent] { lock.lock(); defer { lock.unlock() }; return _done }
  var aggs: [AggregatedAgentState] { lock.lock(); defer { lock.unlock() }; return _aggs }
}

private func rawSocketSend(socketPath: String, text: String, timeoutSec: Double = 1.0) -> String {
  let fd = socket(AF_UNIX, SOCK_STREAM, 0)
  guard fd >= 0 else { return "" }
  defer { close(fd) }
  var addr = sockaddr_un()
  addr.sun_family = sa_family_t(AF_UNIX)
  let bytes = Array(socketPath.utf8CString)
  let cap = MemoryLayout.size(ofValue: addr.sun_path)
  withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
    ptr.withMemoryRebound(to: CChar.self, capacity: cap) { dst in
      for (i, b) in bytes.enumerated() where i < cap { dst[i] = b }
    }
  }
  let len = socklen_t(MemoryLayout<sockaddr_un>.size)
  let rc = withUnsafePointer(to: &addr) { ptr in
    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, len) }
  }
  guard rc == 0 else { return "" }
  let data = Data(text.utf8)
  _ = data.withUnsafeBytes { raw in Darwin.send(fd, raw.baseAddress!, raw.count, 0) }
  shutdown(fd, SHUT_WR)
  var tv = timeval(tv_sec: 1, tv_usec: 0)
  setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
  var buf = [UInt8](repeating: 0, count: 512)
  let n = buf.withUnsafeMutableBytes { raw in recv(fd, raw.baseAddress, raw.count, 0) }
  guard n > 0 else { return "" }
  return String(bytes: buf.prefix(n), encoding: .utf8) ?? ""
}

@Suite struct AgentProtocolTests {
  @Test func validatorFiltersFieldsAndDropsSummaryByDefault() throws {
    let now = Date(timeIntervalSince1970: 1_766_400_000)
    let obj: [String: Any] = [
      "v": 1,
      "source": "claude-code",
      "session_id": "abc-123",
      "state": "running_tool",
      "project": "/Users/someone/secret/aijiang_wallpaper",
      "tool_name": "Bash",
      "summary": "rm secret token",
      "ts": Int(now.timeIntervalSince1970),
      "ttl_sec": 120,
      "prompt": "do not collect me",
      "tool_input": ["command": "cat secret"],
    ]
    let data = try JSONSerialization.data(withJSONObject: obj)
    let ev = try AgentEventValidator.validate(data: data, now: now, captureSummary: false)
    #expect(ev.source == "claude-code")
    #expect(ev.sessionId == "abc-123")
    #expect(ev.state == .running_tool)
    #expect(ev.project == "aijiang_wallpaper") // 仅目录名，不保留完整路径
    #expect(ev.toolName == "Bash")
    #expect(ev.summary == nil) // 默认不采集 summary
    #expect(ev.ttlSec == 120)

    let withSummary = try AgentEventValidator.validate(data: data, now: now, captureSummary: true)
    #expect(withSummary.summary == "rm secret token")

    // 重新编码只含 schema 字段，绝不包含 prompt/tool_input
    let enc = String(data: try JSONEncoder().encode(ev), encoding: .utf8) ?? ""
    #expect(!enc.contains("prompt"))
    #expect(!enc.contains("tool_input"))
    #expect(!enc.contains("secret token"))
  }

  @Test func validatorRejectsInvalidOrOversizedMessages() throws {
    let now = Date()
    func data(_ dict: [String: Any]) throws -> Data { try JSONSerialization.data(withJSONObject: dict) }
    let base: [String: Any] = ["v": 1, "source": "test", "session_id": "s1", "state": "thinking", "project": "p", "ts": Int(now.timeIntervalSince1970), "ttl_sec": 10]

    var bad = base; bad["v"] = 2
    #expect(throws: AgentValidationError.unsupportedVersion) { try AgentEventValidator.validate(data: try data(bad), now: now) }
    bad = base; bad["state"] = "bogus"
    #expect(throws: AgentValidationError.invalidField("state")) { try AgentEventValidator.validate(data: try data(bad), now: now) }
    bad = base; bad["source"] = "../bad"
    #expect(throws: AgentValidationError.invalidField("source")) { try AgentEventValidator.validate(data: try data(bad), now: now) }
    bad = base; bad["session_id"] = "a/b"
    #expect(throws: AgentValidationError.invalidField("session_id")) { try AgentEventValidator.validate(data: try data(bad), now: now) }
    bad = base; bad["ttl_sec"] = 0
    #expect(throws: AgentValidationError.invalidField("ttl_sec")) { try AgentEventValidator.validate(data: try data(bad), now: now) }
    let huge = Data(repeating: 0x41, count: AgentLimits.maxMessageBytes + 1)
    #expect(throws: AgentValidationError.tooLarge) { try AgentEventValidator.validate(data: huge, now: now) }
    let badJSON = Data("{not-json".utf8)
    #expect(throws: AgentValidationError.invalidJSON) { try AgentEventValidator.validate(data: badJSON, now: now) }
  }

  @Test func validatorClampsFutureTimestampAndTTL() throws {
    let now = Date(timeIntervalSince1970: 1_766_400_000)
    let farFuture = Int(now.timeIntervalSince1970) + 9999
    let data = try JSONSerialization.data(withJSONObject: ["v": 1, "source": "test", "session_id": "s1", "state": "thinking", "project": "p", "ts": farFuture, "ttl_sec": 999999])
    let ev = try AgentEventValidator.validate(data: data, now: now)
    #expect(ev.ts == Int(now.timeIntervalSince1970))
    #expect(ev.ttlSec == AgentLimits.maxTTLSec)
  }

  @Test func aggregatorPriorityCountAndExpiry() {
    let now = Date(timeIntervalSince1970: 1_766_400_000)
    var agg = AgentAggregator()
    func ev(_ s: String, _ state: AgentState, _ ts: Int, ttl: Int = 120, tool: String? = nil) -> AgentEvent {
      AgentEvent(source: "claude-code", sessionId: s, state: state, project: "proj", toolName: tool, ts: ts, ttlSec: ttl)
    }
    agg.upsert(key: "a", event: ev("a", .thinking, 1), expiresAt: now.addingTimeInterval(100))
    agg.upsert(key: "b", event: ev("b", .running_tool, 2, tool: "Bash"), expiresAt: now.addingTimeInterval(100))
    var a = agg.aggregate(now: now)
    #expect(a.state == .running_tool)
    #expect(a.activeCount == 2)
    #expect(a.label == "2 个任务进行中")

    agg.upsert(key: "c", event: ev("c", .waiting_approval, 3), expiresAt: now.addingTimeInterval(100))
    a = agg.aggregate(now: now)
    #expect(a.state == .waiting_approval)
    #expect(a.activeCount == 3)
    #expect(a.label.contains("3 个任务"))

    agg.remove(key: "c")
    a = agg.aggregate(now: now)
    #expect(a.state == .running_tool)
    #expect(a.label == "2 个任务进行中")

    agg.remove(key: "b")
    a = agg.aggregate(now: now)
    #expect(a.state == .thinking)
    #expect(a.activeCount == 1)
    #expect(a.label == "思考中")

    let pruned = agg.prune(now: now.addingTimeInterval(101))
    #expect(pruned)
    #expect(agg.aggregate(now: now.addingTimeInterval(101)).state == .idle)
  }

  @Test func hookConfigHasExpectedEventsAndSafeCommands() throws {
    let cfg = HookGenerator.claudeCodeConfig(agentPath: "/Applications/AI 酱.app/Contents/MacOS/aijiang-agent")
    let hooks = try #require(cfg["hooks"] as? [String: Any])
    for event in ["UserPromptSubmit", "PreToolUse", "PostToolUse", "PermissionRequest", "Notification", "Stop", "SessionEnd"] {
      #expect(hooks[event] != nil)
    }
    let pre = try #require(hooks["PreToolUse"] as? [[String: Any]])
    let entry = try #require(pre.first)
    #expect(entry["matcher"] as? String == "*")
    let inner = try #require((entry["hooks"] as? [[String: Any]])?.first)
    let cmd = try #require(inner["command"] as? String)
    #expect(cmd.contains("emit --source claude-code --event PreToolUse"))
    #expect(cmd.hasPrefix("'/Applications/AI 酱.app/Contents/MacOS/aijiang-agent'"))
    #expect(inner["timeout"] as? Int == 5)

    let stop = try #require((hooks["Stop"] as? [[String: Any]])?.first)
    #expect(stop["matcher"] == nil)
    #expect(HookGenerator.claudeCodeJSON(agentPath: "/tmp/agent").contains("\"hooks\""))

    #expect(HookGenerator.shellQuote("/tmp/a'b") == "'/tmp/a'\\''b'")
    #expect(HookGenerator.shellQuote("/tmp/plain-agent") == "/tmp/plain-agent")
    #expect(HookGenerator.shellQuote("/tmp/a b") == "'/tmp/a b'")
  }

  @Test func hookMapperCoversEventsAndDefaultTTLs() {
    #expect(ClaudeHookMapper.state(forEvent: "UserPromptSubmit") == .thinking)
    #expect(ClaudeHookMapper.state(forEvent: "PreToolUse") == .running_tool)
    #expect(ClaudeHookMapper.state(forEvent: "PostToolUse") == .thinking)
    #expect(ClaudeHookMapper.state(forEvent: "PostToolUseFailure") == .error)
    #expect(ClaudeHookMapper.state(forEvent: "PermissionRequest") == .waiting_approval)
    #expect(ClaudeHookMapper.state(forEvent: "Notification") == .waiting_approval)
    #expect(ClaudeHookMapper.state(forEvent: "Stop") == .done)
    #expect(ClaudeHookMapper.state(forEvent: "SessionEnd") == .idle)
    #expect(ClaudeHookMapper.state(forEvent: "Unknown") == nil)
    #expect(ClaudeHookMapper.defaultTTL(for: .done) == 8)
    #expect(ClaudeHookMapper.defaultTTL(for: .idle) == 5)
    #expect(ClaudeHookMapper.defaultTTL(for: .running_tool) == 120)
  }

  @Test func hookPayloadParsesOnlyWhitelistedFields() throws {
    let payload: [String: Any] = [
      "session_id": "sess-9",
      "cwd": "/Users/me/private/project",
      "tool_name": "Bash",
      "hook_event_name": "PreToolUse",
      "prompt": "secret prompt",
      "tool_input": ["command": "cat passwd"],
      "tool_response": ["output": "secret output"],
      "transcript_path": "/Users/me/.claude/projects/x.jsonl",
    ]
    let data = try JSONSerialization.data(withJSONObject: payload)
    let parsed = try #require(ClaudeHookPayload.parse(data: data))
    #expect(parsed.sessionId == "sess-9")
    #expect(parsed.cwd == "/Users/me/private/project")
    #expect(parsed.toolName == "Bash")
    #expect(parsed.eventName == "PreToolUse")
    #expect(ClaudeHookPayload.parse(data: Data(repeating: 0x41, count: 2 * 1024 * 1024)) == nil)
  }

  @Test func hookInstallerPreviewBackupAndMerge() throws {
    let dir = shortTmpDir("hooks")
    defer { try? FileManager.default.removeItem(at: dir) }
    let target = dir.appendingPathComponent("settings.json")
    let existing = "{\n  \"permissions\" : {\n    \"allow\" : [\"Read\"]\n  },\n  \"hooks\" : {\n    \"PreToolUse\" : [\n      {\n        \"matcher\" : \"Bash\",\n        \"hooks\" : [\n          {\n            \"type\" : \"command\",\n            \"command\" : \"/usr/local/bin/existing-hook\"\n          }\n        ]\n      }\n    ]\n  }\n}\n"
    try Data(existing.utf8).write(to: target)
    let preview = try HookInstaller.install(targetURL: target, agentPath: "/tmp/aijiang-agent", confirm: false, now: Date(timeIntervalSince1970: 1000))
    #expect(preview.changed)
    #expect(!preview.wrote)
    #expect(preview.backupPath?.contains("settings.json.bak-1000") == true)
    #expect(preview.diff.contains("+") && preview.diff.contains("-"))
    #expect(try String(contentsOf: target, encoding: .utf8) == existing) // 预览不改文件
    #expect(!FileManager.default.fileExists(atPath: preview.backupPath ?? ""))

    let installed = try HookInstaller.install(targetURL: target, agentPath: "/tmp/aijiang-agent", confirm: true, now: Date(timeIntervalSince1970: 1000))
    #expect(installed.wrote)
    #expect(FileManager.default.fileExists(atPath: installed.backupPath ?? ""))
    #expect(mode(installed.backupPath ?? "") == 0o600)
    let mergedData = try Data(contentsOf: target)
    let merged = try #require(try JSONSerialization.jsonObject(with: mergedData) as? [String: Any])
    #expect(merged["permissions"] != nil) // 保留用户其他配置
    let hooks = try #require(merged["hooks"] as? [String: Any])
    let pre = try #require(hooks["PreToolUse"] as? [[String: Any]])
    #expect(pre.count == 2) // 保留原有 Bash matcher + 追加 * matcher
    #expect(hooks["Stop"] != nil)
    #expect(try String(contentsOf: URL(fileURLWithPath: installed.backupPath ?? ""), encoding: .utf8) == existing)

    let again = try HookInstaller.install(targetURL: target, agentPath: "/tmp/aijiang-agent", confirm: false, now: Date(timeIntervalSince1970: 1001))
    #expect(!again.changed)
    let badTarget = dir.appendingPathComponent("bad.json")
    try Data("[1,2,3]".utf8).write(to: badTarget)
    #expect(throws: HookInstallError.self) { try HookInstaller.install(targetURL: badTarget, agentPath: "/tmp/agent", confirm: false) }
  }
}

@Suite struct ConnectorHostTests {
  @Test func cliFallbackMapsHookPayloadWithoutSensitiveFields() async throws {
    let home = shortTmpDir("cli")
    defer { try? FileManager.default.removeItem(at: home) }
    let payload: [String: Any] = [
      "session_id": "hook-sess-1",
      "cwd": "/Users/me/private/my_project",
      "hook_event_name": "PreToolUse",
      "tool_name": "Bash",
      "tool_input": ["command": "echo top-secret"],
      "prompt": "secret prompt",
    ]
    let stdin = try JSONSerialization.data(withJSONObject: payload)
    var out = ""
    var err = ""
    let code = AgentCLI.run(
      arguments: ["aijiang-agent", "emit", "--source", "claude-code", "--event", "PreToolUse", "--home", home.path],
      stdinData: stdin,
      env: [:],
      stdout: { out += $0 },
      stderr: { err += $0 }
    )
    #expect(code == 0)
    #expect(err.isEmpty)
    let agentsDir = home.appendingPathComponent("agents")
    #expect(mode(agentsDir.path) == 0o700)
    let file = agentsDir.appendingPathComponent("claude-code-hook-sess-1.json")
    #expect(FileManager.default.fileExists(atPath: file.path))
    #expect(mode(file.path) == 0o600)
    let raw = try String(contentsOf: file, encoding: .utf8)
    #expect(raw.contains("\"state\":\"running_tool\"") || raw.contains("\"state\" : \"running_tool\""))
    #expect(raw.contains("my_project"))
    #expect(!raw.contains("top-secret"))
    #expect(!raw.contains("secret prompt"))
    #expect(!raw.contains("tool_input"))
    #expect(!raw.contains("transcript_path"))
    #expect(!raw.contains("\"summary\""))
    let parsed = try AgentEventValidator.validate(data: Data(raw.utf8), captureSummary: true)
    #expect(parsed.state == .running_tool)
    #expect(parsed.project == "my_project")
    #expect(parsed.toolName == "Bash")
    #expect(parsed.sessionId == "hook-sess-1")
    #expect(parsed.summary == nil)

    // done / idle 默认短 TTL
    let stopJSON = try JSONSerialization.data(withJSONObject: ["session_id": "hook-sess-1", "hook_event_name": "Stop", "cwd": "/tmp/proj"])
    #expect(AgentCLI.run(arguments: ["aijiang-agent", "emit", "--source", "claude-code", "--event", "Stop", "--home", home.path], stdinData: stopJSON, env: [:], stdout: { _ in }, stderr: { _ in }) == 0)
    let done = try AgentEventValidator.validate(data: Data(contentsOf: file))
    #expect(done.state == .done)
    #expect(done.ttlSec == 8)
  }

  @Test func hostSocketPermissionsAggregationTTLAndSummary() async throws {
    let home = shortTmpDir("host")
    defer { try? FileManager.default.removeItem(at: home) }
    let paths = ConnectorPaths(home: home)
    let rec = Recorder()
    let host = ConnectorHost(paths: paths, captureSummary: false, callbackQueue: DispatchQueue(label: "aijiang.test.cb"))
    host.onEventAccepted = { e, o in rec.addEvent(e, o) }
    host.onDone = { e in rec.addDone(e) }
    host.onChange = { a in rec.addAgg(a) }
    #expect(host.start())
    defer { host.stop() }

    #expect(mode(paths.home.path) == 0o700)
    #expect(mode(paths.runDir.path) == 0o700)
    #expect(mode(paths.agentsDir.path) == 0o700)
    #expect(mode(paths.socketURL.path) == 0o600)
    #expect(host.status().listening)
    #expect(host.status().socketMode == 0o600)

    let now = Int(Date().timeIntervalSince1970)
    func send(_ session: String, _ state: AgentState, ttl: Int = 120, tool: String? = nil, summary: String? = nil) throws {
      let ev = AgentEvent(source: "claude-code", sessionId: session, state: state, project: "proj", toolName: tool, summary: summary, ts: now, ttlSec: ttl)
      _ = try AgentSocketClient.send(event: ev, socketPath: paths.socketURL.path)
    }

    try send("s1", .thinking)
    #expect(await waitUntil { host.currentAggregate().state == .thinking })
    #expect(host.currentAggregate().label == "思考中")

    try send("s2", .running_tool, tool: "Bash")
    #expect(await waitUntil { host.currentAggregate().state == .running_tool && host.currentAggregate().activeCount == 2 })
    #expect(host.currentAggregate().label == "2 个任务进行中")

    try send("s3", .waiting_approval, summary: "secret summary")
    #expect(await waitUntil { host.currentAggregate().state == .waiting_approval })
    #expect(host.currentAggregate().activeCount == 3)
    #expect(host.currentAggregate().label.contains("3 个任务"))
    #expect(host.currentAggregate().summary == nil) // summary 默认丢弃

    host.setCaptureSummary(true)
    try send("s4", .done, summary: "tests passed")
    #expect(await waitUntil { rec.done.count == 1 })
    #expect(host.currentAggregate().state == .waiting_approval) // 高优先级等待确认仍胜出
    let doneEvents = rec.events.filter { $0.0.state == .done }
    #expect(doneEvents.first?.0.summary == "tests passed")
    #expect(doneEvents.first?.1 == "socket")

    // 非法 JSON / 无效 state 被拒绝且不破坏现有聚合
    let ackBad = rawSocketSend(socketPath: paths.socketURL.path, text: "{\"v\":1,\"source\":\"x\",\"session_id\":\"s9\",\"state\":\"bogus\",\"ts\":\(now),\"ttl_sec\":10}\n")
    #expect(ackBad.contains("\"ok\":false"))
    let ackHuge = rawSocketSend(socketPath: paths.socketURL.path, text: String(repeating: "A", count: AgentLimits.maxMessageBytes + 10) + "\n")
    #expect(ackHuge.contains("too-large"))
    #expect(host.currentAggregate().state == .waiting_approval)

    // 清空会话后测 TTL 自动回落
    host.stop()
    let rec2 = Recorder()
    let host2 = ConnectorHost(paths: paths, captureSummary: false, callbackQueue: DispatchQueue(label: "aijiang.test.cb2"))
    host2.onChange = { a in rec2.addAgg(a) }
    #expect(host2.start())
    defer { host2.stop() }
    let t = Int(Date().timeIntervalSince1970)
    let short = AgentEvent(source: "test", sessionId: "ttl", state: .thinking, project: "p", ts: t, ttlSec: 1)
    _ = try AgentSocketClient.send(event: short, socketPath: paths.socketURL.path)
    #expect(await waitUntil { host2.currentAggregate().state == .thinking })
    #expect(await waitUntil(3.0) { host2.currentAggregate().state == .idle })
    #expect(await waitUntil(3.0) { rec2.aggs.last?.state == .idle })
  }

  @Test func stateFilesAreWatchedCleanedAndDeduplicated() async throws {
    let home = shortTmpDir("files")
    defer { try? FileManager.default.removeItem(at: home) }
    let paths = ConnectorPaths(home: home)
    let rec = Recorder()
    let host = ConnectorHost(paths: paths, captureSummary: false, callbackQueue: DispatchQueue(label: "aijiang.test.files"))
    host.onDone = { e in rec.addDone(e) }
    host.onChange = { a in rec.addAgg(a) }
    #expect(host.start())
    defer { host.stop() }

    let now = Int(Date().timeIntervalSince1970)
    let ev = AgentEvent(source: "codex", sessionId: "file-s1", state: .done, project: "proj", ts: now, ttlSec: 30)
    let url = try StateFileWriter.write(event: ev, paths: paths)
    #expect(mode(url.path) == 0o600)
    #expect(await waitUntil { host.currentAggregate().state == .done })
    #expect(await waitUntil { rec.done.count == 1 })
    // 多次 tick 不重复触发 done 经验
    host.refreshNow()
    try? await Task.sleep(nanoseconds: 650_000_000)
    #expect(rec.done.count == 1)

    // 过期状态文件被清理
    let oldTs = Int(Date().timeIntervalSince1970) - 100
    let stale = AgentEvent(source: "codex", sessionId: "stale", state: .running_tool, project: "p", ts: oldTs, ttlSec: 1)
    let staleURL = try StateFileWriter.write(event: stale, paths: paths)
    #expect(await waitUntil(2.0) { !FileManager.default.fileExists(atPath: staleURL.path) })
    #expect(host.currentAggregate().state == .done)

    // 符号链接不被跟随/解析
    let outside = home.appendingPathComponent("outside.json")
    let link = paths.agentsDir.appendingPathComponent("link.json")
    try Data("{\"v\":1}".utf8).write(to: outside)
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
    host.refreshNow()
    #expect(host.status().stateFileSessions == 1)

    // 删除文件后会话移除，聚合回落到 idle（done 文件已过期前先删除）
    try FileManager.default.removeItem(at: url)
    #expect(await waitUntil(2.0) { host.currentAggregate().state == .idle })
  }

  @Test func hostDegradesToFileWatcherWhenSocketPathTooLong() async throws {
    let base = shortTmpDir("degrade")
    let home = base.appendingPathComponent(String(repeating: "x", count: 80), isDirectory: true)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: base) }
    let paths = ConnectorPaths(home: home)
    #expect(paths.socketURL.path.utf8.count > 103)
    let now = Int(Date().timeIntervalSince1970)
    let ev = AgentEvent(source: "codex", sessionId: "long-path", state: .thinking, project: "p", ts: now, ttlSec: 30)
    _ = try StateFileWriter.write(event: ev, paths: paths)
    let rec = Recorder()
    let host = ConnectorHost(paths: paths, captureSummary: false, callbackQueue: DispatchQueue(label: "aijiang.test.degrade"))
    host.onChange = { a in rec.addAgg(a) }
    #expect(host.start())
    defer { host.stop() }
    let st = host.status()
    #expect(!st.listening)
    #expect(st.socketMode == nil)
    #expect(await waitUntil { host.currentAggregate().state == .thinking })
    #expect(host.currentAggregate().activeCount == 1)
  }

  @Test func configStoreValidatesMigratesAndTightensPermissions() throws {
    let dir = shortTmpDir("config")
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = ConfigStore(dir: dir)
    store.ensureDirPermissions()
    let legacy = "{\n  \"renderer\": \"pixi\",\n  \"fps\": 999,\n  \"idleSec\": 0,\n  \"bubble\": { \"minIntervalSec\": 100, \"maxIntervalSec\": 10, \"cooldownSec\": -5, \"durationMs\": 10 },\n  \"dialoguePath\": \"relative.json\",\n  \"characterPack\": \"  aijiang-original-default  \",\n  \"unknown\": \"ignored\"\n}\n"
    try Data(legacy.utf8).write(to: store.fileURL)
    let loaded = store.load()
    #expect(store.migratedOnLoad)
    #expect(loaded.configVersion == 3)
    #expect(loaded.renderer == "pixi")
    #expect(loaded.fps == 60)
    #expect(loaded.idleSec == 1)
    #expect(loaded.bubble?.minIntervalSec == 100)
    #expect(loaded.bubble?.maxIntervalSec == 100) // max < min 时收紧到 min
    #expect(loaded.bubble?.cooldownSec == 0)
    #expect(loaded.bubble?.durationMs == 800)
    #expect(loaded.dialoguePath == nil)
    #expect(loaded.characterPack == "aijiang-original-default")
    #expect(mode(store.fileURL.path) == 0o600)
    #expect(mode(dir.path) == 0o700)
    let rewritten = try String(contentsOf: store.fileURL, encoding: .utf8)
    #expect(rewritten.contains("\"configVersion\" : 3"))
    #expect(!rewritten.contains("unknown"))

    let saved = store.save(UserConfig(configVersion: nil, characterPack: nil, renderer: "evil", fps: -10, idleSec: 999999, bubble: nil, dialoguePath: "~/x.json", agentConnector: AgentConnectorUserConfig(captureSummary: true, doneXp: 999)))
    #expect(saved.renderer == nil)
    #expect(saved.fps == 1)
    #expect(saved.idleSec == 86400)
    #expect(saved.dialoguePath?.hasSuffix("/x.json") == true)
    #expect(saved.agentConnector?.doneXp == 100)
    #expect(saved.agentConnector?.captureSummary == true)
    #expect(mode(store.fileURL.path) == 0o600)

    // 损坏 JSON 不覆盖现场
    let dir2 = shortTmpDir("badconfig")
    defer { try? FileManager.default.removeItem(at: dir2) }
    let store2 = ConfigStore(dir: dir2)
    try Data("{broken".utf8).write(to: store2.fileURL)
    let fallback = store2.load()
    #expect(store2.lastLoadError == "invalid-json")
    #expect(fallback.configVersion == 3)
    #expect(try String(contentsOf: store2.fileURL, encoding: .utf8) == "{broken")
  }

  @Test func agentDoneAwardsAffectionXpWithoutCountingClicks() {
    let dir = shortTmpDir("agentxp")
    defer { try? FileManager.default.removeItem(at: dir) }
    var rules = AffectionRules()
    rules.agentDoneXP = 12
    let store = AffectionStore(dbURL: dir.appendingPathComponent("affection.sqlite"), rules: rules)
    let g = store.addAgentDone()
    #expect(g?.source == "agent-done")
    #expect(g?.gained == 12)
    #expect(store.state.totalXP == 12)
    #expect(store.state.clicks == 0)
    #expect(store.state.companionSeconds == 0)
    store.close()
  }
}
