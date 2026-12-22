import Foundation
import Darwin

public struct ConnectorPaths: Sendable {
  public let home: URL
  public var runDir: URL { home.appendingPathComponent("run", isDirectory: true) }
  public var socketURL: URL { runDir.appendingPathComponent("aijiang.sock") }
  public var agentsDir: URL { home.appendingPathComponent("agents", isDirectory: true) }

  public init(home: URL) {
    self.home = home.standardizedFileURL
  }

  public static func defaultHome(env: [String: String] = ProcessInfo.processInfo.environment) -> URL {
    if let h = env["AIJIANG_HOME"], !h.isEmpty {
      return URL(fileURLWithPath: (h as NSString).expandingTildeInPath, isDirectory: true).standardizedFileURL
    }
    return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).appendingPathComponent(".aijiang", isDirectory: true)
  }

  public func ensureDirectories() throws {
    let fm = FileManager.default
    for dir in [home, runDir, agentsDir] {
      try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
    }
  }
}

public enum StateFileWriter {
  public static func filename(source: String, sessionId: String) -> String {
    "\(AgentSanitize.fileComponent(source))-\(AgentSanitize.fileComponent(sessionId)).json"
  }

  public static func filename(for event: AgentEvent) -> String {
    filename(source: event.source, sessionId: event.sessionId)
  }

  /// 原子写：同目录临时文件（0600）+ rename；目录 0700。
  @discardableResult
  public static func write(event: AgentEvent, paths: ConnectorPaths) throws -> URL {
    try paths.ensureDirectories()
    let enc = JSONEncoder()
    enc.outputFormatting = [.sortedKeys]
    var data = try enc.encode(event)
    data.append(0x0A)
    let dest = paths.agentsDir.appendingPathComponent(filename(for: event))
    let tmp = paths.agentsDir.appendingPathComponent(".\(UUID().uuidString).tmp")
    let fd = open(tmp.path, O_WRONLY | O_CREAT | O_EXCL, mode_t(0o600))
    guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "create tmp failed"]) }
    var ok = true
    data.withUnsafeBytes { raw in
      guard let base = raw.baseAddress else { return }
      var written = 0
      while written < raw.count {
        let n = Darwin.write(fd, base.advanced(by: written), raw.count - written)
        if n <= 0 { ok = false; break }
        written += n
      }
    }
    close(fd)
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmp.path)
    guard ok else {
      unlink(tmp.path)
      throw NSError(domain: NSPOSIXErrorDomain, code: Int(EIO), userInfo: [NSLocalizedDescriptionKey: "write tmp failed"])
    }
    if rename(tmp.path, dest.path) != 0 {
      let err = errno
      unlink(tmp.path)
      throw NSError(domain: NSPOSIXErrorDomain, code: Int(err), userInfo: [NSLocalizedDescriptionKey: "rename failed"])
    }
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dest.path)
    return dest
  }
}

public struct AgentSendOutcome: Equatable, Sendable {
  public let viaSocket: Bool
  public let stateFilePath: String?

  public init(viaSocket: Bool, stateFilePath: String?) {
    self.viaSocket = viaSocket
    self.stateFilePath = stateFilePath
  }
}

public enum AgentSendError: Error, CustomStringConvertible {
  case socketFailed(String)
  case bothFailed(socket: String, file: String)

  public var description: String {
    switch self {
    case .socketFailed(let s): return "socket 发送失败：\(s)"
    case .bothFailed(let socket, let file): return "socket 与状态文件均不可用：socket=\(socket) file=\(file)"
    }
  }
}

/// 事件投递：优先本机 AF_UNIX Socket（校验 ack），失败时原子写状态文件兜底。
/// 供 emit 子命令与 MCP Server 共用，保证两条入口走同一套协议与兜底策略。
public enum AgentEventDispatcher {
  public static func send(
    event: AgentEvent,
    home: URL,
    socketPath: String? = nil,
    noFallback: Bool = false
  ) throws -> AgentSendOutcome {
    let paths = ConnectorPaths(home: home)
    let sock = (socketPath?.isEmpty == false ? socketPath! : paths.socketURL.path)
    do {
      _ = try AgentSocketClient.send(event: event, socketPath: sock)
      return AgentSendOutcome(viaSocket: true, stateFilePath: nil)
    } catch {
      if noFallback {
        throw AgentSendError.socketFailed(String(describing: error))
      }
      do {
        let url = try StateFileWriter.write(event: event, paths: paths)
        return AgentSendOutcome(viaSocket: false, stateFilePath: url.path)
      } catch let writeError {
        throw AgentSendError.bothFailed(socket: String(describing: error), file: String(describing: writeError))
      }
    }
  }
}

public enum AgentEmitterError: Error, CustomStringConvertible {
  case invalidSocketPath
  case connectFailed(Int32)
  case sendFailed(Int32)
  case receiveFailed(Int32)
  case rejected(String)

  public var description: String {
    switch self {
    case .invalidSocketPath: return "invalid socket path"
    case .connectFailed(let e): return "connect failed errno=\(e)"
    case .sendFailed(let e): return "send failed errno=\(e)"
    case .receiveFailed(let e): return "receive failed errno=\(e)"
    case .rejected(let s): return "rejected: \(s)"
    }
  }
}

public enum AgentSocketClient {
  private static func makeAddr(_ path: String) -> sockaddr_un? {
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8CString)
    let cap = MemoryLayout.size(ofValue: addr.sun_path)
    guard bytes.count <= cap else { return nil }
    addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
      ptr.withMemoryRebound(to: CChar.self, capacity: cap) { dst in
        for (i, b) in bytes.enumerated() { dst[i] = b }
      }
    }
    return addr
  }

  public static func send(event: AgentEvent, socketPath: String, timeoutSec: Double = 0.8) throws -> String {
    guard socketPath.utf8.count < 104, var addr = makeAddr(socketPath) else { throw AgentEmitterError.invalidSocketPath }
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { throw AgentEmitterError.connectFailed(errno) }
    defer { close(fd) }
    var one: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    var tv = timeval(tv_sec: Int(timeoutSec), tv_usec: Int32((timeoutSec - floor(timeoutSec)) * 1_000_000))
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    let len = socklen_t(MemoryLayout<sockaddr_un>.size)
    let rc = withUnsafePointer(to: &addr) { ptr in
      ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, len) }
    }
    guard rc == 0 else { throw AgentEmitterError.connectFailed(errno) }
    let enc = JSONEncoder()
    enc.outputFormatting = [.sortedKeys]
    var data = try enc.encode(event)
    data.append(0x0A)
    var sent = 0
    while sent < data.count {
      let n = data.withUnsafeBytes { raw in
        Darwin.send(fd, raw.baseAddress!.advanced(by: sent), data.count - sent, 0)
      }
      if n <= 0 {
        if errno == EINTR { continue }
        throw AgentEmitterError.sendFailed(errno)
      }
      sent += n
    }
    shutdown(fd, SHUT_WR)
    var reply = Data()
    var buf = [UInt8](repeating: 0, count: 1024)
    while reply.count < 4096 {
      let n = buf.withUnsafeMutableBytes { raw in recv(fd, raw.baseAddress, raw.count, 0) }
      if n > 0 { reply.append(buf, count: n); if reply.contains(0x0A) { break } }
      else if n == 0 { break }
      else if errno == EINTR { continue }
      else if errno == EAGAIN || errno == EWOULDBLOCK { break }
      else { throw AgentEmitterError.receiveFailed(errno) }
    }
    let text = String(data: reply, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if let obj = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
       let ok = obj["ok"] as? Bool {
      if ok { return text }
      throw AgentEmitterError.rejected((obj["error"] as? String) ?? "unknown")
    }
    throw AgentEmitterError.receiveFailed(EPROTO)
  }
}

/// 仅 AF_UNIX 的本机 socket 服务：目录 0700、socket 0600、getpeereid 同用户校验、消息大小上限。
final class UnixSocketServer {
  let socketPath: String
  let maxMessageBytes: Int
  private let queue: DispatchQueue
  var onMessage: ((String) -> String)?
  var onReject: ((String) -> Void)?
  private var listenFD: Int32 = -1
  private var source: DispatchSourceRead?

  init(socketPath: String, maxMessageBytes: Int = AgentLimits.maxMessageBytes, queue: DispatchQueue) {
    self.socketPath = socketPath
    self.maxMessageBytes = maxMessageBytes
    self.queue = queue
  }

  private func makeAddr() -> sockaddr_un? {
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(socketPath.utf8CString)
    let cap = MemoryLayout.size(ofValue: addr.sun_path)
    guard bytes.count <= cap else { return nil }
    addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
      ptr.withMemoryRebound(to: CChar.self, capacity: cap) { dst in
        for (i, b) in bytes.enumerated() { dst[i] = b }
      }
    }
    return addr
  }

  func start() -> Bool {
    stop()
    guard var addr = makeAddr() else { onReject?("socket-path-too-long"); return false }
    unlink(socketPath)
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { onReject?("socket-failed:\(errno)"); return false }
    var one: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    let len = socklen_t(MemoryLayout<sockaddr_un>.size)
    let brc = withUnsafePointer(to: &addr) { ptr in
      ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, len) }
    }
    guard brc == 0 else {
      onReject?("bind-failed:\(errno)")
      close(fd)
      return false
    }
    guard chmod(socketPath, mode_t(0o600)) == 0 else {
      onReject?("chmod-failed:\(errno)")
      close(fd); unlink(socketPath)
      return false
    }
    guard listen(fd, 16) == 0 else {
      onReject?("listen-failed:\(errno)")
      close(fd); unlink(socketPath)
      return false
    }
    let flags = fcntl(fd, F_GETFL, 0)
    _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
    listenFD = fd
    let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
    src.setEventHandler { [weak self] in self?.acceptLoop() }
    src.resume()
    source = src
    return true
  }

  func stop() {
    source?.cancel()
    source = nil
    if listenFD >= 0 {
      close(listenFD)
      listenFD = -1
    }
    unlink(socketPath)
  }

  private func acceptLoop() {
    guard listenFD >= 0 else { return }
    while true {
      let cfd = accept(listenFD, nil, nil)
      if cfd < 0 {
        if errno == EAGAIN || errno == EWOULDBLOCK { break }
        if errno == EINTR { continue }
        break
      }
      handleClient(cfd)
    }
  }

  private func handleClient(_ fd: Int32) {
    defer { close(fd) }
    var uid: uid_t = 0
    var gid: gid_t = 0
    guard getpeereid(fd, &uid, &gid) == 0, uid == geteuid() else {
      onReject?("peer-uid-rejected")
      writeAck(fd, "{\"ok\":false,\"error\":\"peer-rejected\"}\n")
      return
    }
    let flags = fcntl(fd, F_GETFL, 0)
    _ = fcntl(fd, F_SETFL, flags & ~O_NONBLOCK)
    var tv = timeval(tv_sec: 0, tv_usec: 400_000)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    var buffer = Data()
    var oversized = false
    var chunk = [UInt8](repeating: 0, count: 4096)
    while true {
      let n = chunk.withUnsafeMutableBytes { raw in recv(fd, raw.baseAddress, raw.count, 0) }
      if n > 0 {
        if buffer.count + n > maxMessageBytes {
          let remaining = maxMessageBytes - buffer.count
          if remaining > 0 { buffer.append(chunk, count: remaining) }
          oversized = true
          break
        }
        buffer.append(chunk, count: n)
        if chunk.prefix(n).contains(0x0A) { break }
      } else if n == 0 {
        break
      } else if errno == EINTR {
        continue
      } else {
        break
      }
    }
    if oversized {
      onReject?("message-too-large")
      writeAck(fd, "{\"ok\":false,\"error\":\"too-large\"}\n")
      return
    }
    guard let text = String(data: buffer, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
      onReject?("empty-message")
      writeAck(fd, "{\"ok\":false,\"error\":\"empty\"}\n")
      return
    }
    let ack = onMessage?(text) ?? "{\"ok\":false,\"error\":\"unavailable\"}\n"
    writeAck(fd, ack.hasSuffix("\n") ? ack : ack + "\n")
  }

  private func writeAck(_ fd: Int32, _ text: String) {
    let data = Data(text.utf8)
    var sent = 0
    while sent < data.count {
      let n = data.withUnsafeBytes { raw in
        Darwin.send(fd, raw.baseAddress!.advanced(by: sent), data.count - sent, 0)
      }
      if n <= 0 { break }
      sent += n
    }
  }
}

public struct ConnectorStatus: Equatable, Sendable {
  public var listening: Bool
  public var socketPath: String
  public var agentsDir: String
  public var socketMode: Int?
  public var activeSessions: Int
  public var stateFileSessions: Int
  public var captureSummary: Bool
  public var aggregate: AggregatedAgentState
}

public final class ConnectorHost {
  public let paths: ConnectorPaths
  private let queue = DispatchQueue(label: "dev.aijiang.connector.host")
  private let callbackQueue: DispatchQueue
  private var aggregator = AgentAggregator()
  private var lastEmitted = AggregatedAgentState()
  private var captureSummary: Bool
  private var server: UnixSocketServer?
  private var dirFD: Int32 = -1
  private var dirSource: DispatchSourceFileSystemObject?
  private var timer: DispatchSourceTimer?
  private var startedFlag = false
  private var invalidLogged: Set<String> = []

  public var onChange: ((AggregatedAgentState) -> Void)?
  public var onDone: ((AgentEvent) -> Void)?
  public var onEventAccepted: ((AgentEvent, String) -> Void)?
  public var onLog: ((String, [String: Any]) -> Void)?

  public init(paths: ConnectorPaths, captureSummary: Bool = false, callbackQueue: DispatchQueue = .main) {
    self.paths = paths
    self.captureSummary = captureSummary
    self.callbackQueue = callbackQueue
  }

  public var isRunning: Bool {
    queue.sync { startedFlag }
  }

  @discardableResult
  public func start() -> Bool {
    queue.sync { startLocked() }
  }

  private func startLocked() -> Bool {
    guard !startedFlag else { return true }
    do {
      try paths.ensureDirectories()
    } catch {
      emitLog("connector-dir-failed", ["error": String(describing: error)])
      return false
    }
    let srv = UnixSocketServer(socketPath: paths.socketURL.path, queue: queue)
    srv.onMessage = { [weak self] line in self?.handleSocketLine(line) ?? "{\"ok\":false,\"error\":\"unavailable\"}\n" }
    srv.onReject = { [weak self] reason in self?.emitLog("connector-socket-rejected", ["reason": reason]) }
    if srv.start() {
      server = srv
    } else {
      // Socket 不可用（如路径过长/权限）时降级：仍监听 agents 状态文件，避免直接不可用。
      emitLog("connector-listen-failed", ["socket": paths.socketURL.path])
    }
    let fd = open(paths.agentsDir.path, O_EVTONLY)
    if fd >= 0 {
      dirFD = fd
      let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .delete, .rename, .extend], queue: queue)
      src.setEventHandler { [weak self] in
        guard let self = self else { return }
        self.reloadStateFiles(now: Date(), emit: true)
      }
      src.resume()
      dirSource = src
    }
    let t = DispatchSource.makeTimerSource(queue: queue)
    t.schedule(deadline: .now() + .milliseconds(500), repeating: .milliseconds(500), leeway: .milliseconds(100))
    t.setEventHandler { [weak self] in self?.tick() }
    t.resume()
    timer = t
    startedFlag = true
    reloadStateFiles(now: Date(), emit: true)
    emitLog("connector-started", ["socket": paths.socketURL.path, "agentsDir": paths.agentsDir.path, "captureSummary": captureSummary])
    return true
  }

  public func stop() {
    queue.sync {
      guard startedFlag else { return }
      startedFlag = false
      timer?.cancel(); timer = nil
      dirSource?.cancel(); dirSource = nil
      if dirFD >= 0 { close(dirFD); dirFD = -1 }
      server?.stop(); server = nil
      unlink(paths.socketURL.path)
      emitLog("connector-stopped", ["socket": paths.socketURL.path])
    }
  }

  public func setCaptureSummary(_ enabled: Bool) {
    queue.sync {
      guard captureSummary != enabled else { return }
      captureSummary = enabled
      emitLog("connector-config", ["captureSummary": enabled])
      reloadStateFiles(now: Date(), emit: true)
    }
  }

  public func refreshNow() {
    queue.sync {
      tick()
    }
  }

  public func currentAggregate() -> AggregatedAgentState {
    queue.sync { aggregator.aggregate(now: Date()) }
  }

  public func status() -> ConnectorStatus {
    queue.sync {
      var mode: Int? = nil
      var st = stat()
      if stat(paths.socketURL.path, &st) == 0 {
        mode = Int(st.st_mode & 0o777)
      }
      let agg = aggregator.aggregate(now: Date())
      let fileCount = aggregator.keys(withPrefix: "file|").count
      return ConnectorStatus(listening: startedFlag && server != nil, socketPath: paths.socketURL.path, agentsDir: paths.agentsDir.path, socketMode: mode, activeSessions: aggregator.sessionCount(), stateFileSessions: fileCount, captureSummary: captureSummary, aggregate: agg)
    }
  }

  private func ack(_ ok: Bool, _ error: String? = nil) -> String {
    var obj: [String: Any] = ["ok": ok]
    if let error = error { obj["error"] = error }
    guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]), let s = String(data: data, encoding: .utf8) else {
      return "{\"ok\":false}\n"
    }
    return s + "\n"
  }

  private func handleSocketLine(_ line: String) -> String {
    let data = Data(line.utf8)
    guard data.count <= AgentLimits.maxMessageBytes else {
      emitLog("agent-event-rejected", ["origin": "socket", "reason": "too-large"])
      return ack(false, "too-large")
    }
    let now = Date()
    do {
      let event = try AgentEventValidator.validate(data: data, now: now, captureSummary: captureSummary)
      guard !event.isExpired(now: now) else {
        emitLog("agent-event-rejected", ["origin": "socket", "reason": "expired"])
        return ack(false, "expired")
      }
      let key = "socket|\(event.source)|\(event.sessionId)"
      accept(event: event, key: key, origin: "socket", expiresAt: event.expiresAt)
      return ack(true)
    } catch let e as AgentValidationError {
      emitLog("agent-event-rejected", ["origin": "socket", "reason": e.description])
      return ack(false, e.description)
    } catch {
      return ack(false, "invalid")
    }
  }

  private func accept(event: AgentEvent, key: String, origin: String, expiresAt: Date) {
    let changed = aggregator.upsert(key: key, event: event, expiresAt: expiresAt)
    guard changed else { return }
    let cbEvent = onEventAccepted
    let cbDone = onDone
    callbackQueue.async {
      cbEvent?(event, origin)
      if event.state == .done { cbDone?(event) }
    }
    emitLog("agent-event", [
      "origin": origin,
      "source": event.source,
      "state": event.state.rawValue,
      "tool": event.toolName ?? "",
      "project": event.project,
      "ttlSec": event.ttlSec,
      "hasSummary": event.summary != nil,
    ])
    emitIfChanged(now: Date())
  }

  private func emitIfChanged(now: Date) {
    let agg = aggregator.aggregate(now: now)
    guard agg != lastEmitted else { return }
    lastEmitted = agg
    let cb = onChange
    callbackQueue.async { cb?(agg) }
  }

  private func tick() {
    let now = Date()
    _ = aggregator.prune(now: now)
    reloadStateFiles(now: now, emit: false)
    emitIfChanged(now: now)
  }

  private func reloadStateFiles(now: Date, emit: Bool) {
    let fm = FileManager.default
    let urls = (try? fm.contentsOfDirectory(at: paths.agentsDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
    var present: Set<String> = []
    for url in urls where url.pathExtension.lowercased() == "json" {
      let name = url.lastPathComponent
      present.insert(name)
      var st = stat()
      guard lstat(url.path, &st) == 0 else { continue }
      guard (st.st_mode & S_IFMT) == S_IFREG else {
        logRejectedOnce(name, "not-regular")
        continue
      }
      guard st.st_size <= AgentLimits.maxMessageBytes else {
        logRejectedOnce(name, "too-large")
        continue
      }
      guard let data = try? Data(contentsOf: url) else { continue }
      do {
        let event = try AgentEventValidator.validate(data: data, now: now, captureSummary: captureSummary)
        let key = "file|\(name)"
        if event.isExpired(now: now) {
          unlink(url.path)
          if aggregator.remove(key: key) {
            emitLog("agent-file-removed", ["file": name, "reason": "expired"])
          }
          emitLog("agent-file-expired", ["file": name])
          invalidLogged.remove(name)
          continue
        }
        let changed = aggregator.upsert(key: key, event: event, expiresAt: event.expiresAt)
        invalidLogged.remove(name)
        if changed {
          let cbEvent = onEventAccepted
          let cbDone = onDone
          callbackQueue.async {
            cbEvent?(event, "file")
            if event.state == .done { cbDone?(event) }
          }
          emitLog("agent-event", [
            "origin": "file",
            "source": event.source,
            "state": event.state.rawValue,
            "tool": event.toolName ?? "",
            "project": event.project,
            "ttlSec": event.ttlSec,
            "hasSummary": event.summary != nil,
          ])
        }
      } catch let e as AgentValidationError {
        logRejectedOnce(name, e.description)
      } catch {
        logRejectedOnce(name, "invalid")
      }
    }
    for key in aggregator.keys(withPrefix: "file|") {
      let name = String(key.dropFirst("file|".count))
      if !present.contains(name) {
        aggregator.remove(key: key)
        emitLog("agent-file-removed", ["file": name, "reason": "deleted"])
      }
    }
    invalidLogged = invalidLogged.intersection(present)
    if emit { emitIfChanged(now: now) }
  }

  private func logRejectedOnce(_ file: String, _ reason: String) {
    guard !invalidLogged.contains(file) else { return }
    invalidLogged.insert(file)
    emitLog("agent-file-rejected", ["file": file, "reason": reason])
  }

  private func emitLog(_ event: String, _ fields: [String: Any]) {
    let cb = onLog
    callbackQueue.async { cb?(event, fields) }
  }
}
