import Foundation
import SQLite3

/// 好感度规则（纯函数，便于单测）：累计经验 totalXP 决定等级与当前等级进度。
struct AffectionRules {
  var clickXP: Int = 2
  var companionXPPerInterval: Int = 5
  var companionIntervalSec: Int = 60
  var agentDoneXP: Int = 10
  static let maxLevel = 99

  static func xpNeeded(forLevel level: Int) -> Int {
    let lv = max(1, level)
    return 60 + (lv - 1) * 40
  }

  static func progress(forTotalXP totalXP: Int) -> (level: Int, xpInLevel: Int, needed: Int) {
    var level = 1
    var remaining = max(0, totalXP)
    while level < maxLevel {
      let need = xpNeeded(forLevel: level)
      if remaining >= need {
        remaining -= need
        level += 1
      } else {
        break
      }
    }
    return (level, remaining, xpNeeded(forLevel: level))
  }
}

struct AffectionState {
  var totalXP: Int = 0
  var clicks: Int = 0
  var companionSeconds: Int = 0
  var level: Int = 1
  var xpInLevel: Int = 0
  var xpNeeded: Int = 60
}

struct AffectionGain {
  let source: String
  let gained: Int
  let previousTotalXP: Int
  let totalXP: Int
  let previousLevel: Int
  let level: Int
  let xpInLevel: Int
  let xpNeeded: Int
  var leveledUp: Bool { level > previousLevel }
  var state: AffectionState
}

struct AffectionDiagnostics {
  var corruptedMainDB = false
  var recoveredFromBackup = false
  var recreatedFresh = false
  var corruptMovedTo: String?
  var error: String?
}

/// 本地好感度存储：SQLite（WAL 关闭、DELETE 日志、synchronous=FULL），
/// 目录 0700 / 数据库与备份 0600；每次写入后通过 sqlite3_backup 原子刷新 .bak，
/// 启动时做 integrity_check，损坏则自动回退备份或重建新库。
final class AffectionStore {
  private var db: OpaquePointer?
  private let dbURL: URL
  private let backupURL: URL
  let rules: AffectionRules
  private(set) var state = AffectionState()
  private(set) var diagnostics = AffectionDiagnostics()

  init(dbURL: URL, rules: AffectionRules = AffectionRules()) {
    self.dbURL = dbURL.standardizedFileURL
    self.backupURL = URL(fileURLWithPath: self.dbURL.path + ".bak")
    self.rules = rules
    ensureDirectory()
    openWithRecovery()
    loadState()
  }

  deinit {
    close()
  }

  private func ensureDirectory() {
    let dir = dbURL.deletingLastPathComponent()
    do {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
    } catch {
      diagnostics.error = "create dir failed: \(error.localizedDescription)"
    }
  }

  private func chmod(_ url: URL, _ mode: Int) {
    try? FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
  }

  private func removeSidecars(for url: URL) {
    for suffix in ["-journal", "-wal", "-shm"] {
      try? FileManager.default.removeItem(atPath: url.path + suffix)
    }
  }

  private func openHandle(_ url: URL) -> OpaquePointer? {
    var handle: OpaquePointer?
    let rc = sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
    guard rc == SQLITE_OK, let handle = handle else {
      if let handle = handle { sqlite3_close(handle) }
      return nil
    }
    sqlite3_busy_timeout(handle, 2000)
    return handle
  }

  private func exec(_ handle: OpaquePointer?, _ sql: String) -> Bool {
    var err: UnsafeMutablePointer<CChar>?
    let rc = sqlite3_exec(handle, sql, nil, nil, &err)
    if let err = err { sqlite3_free(err) }
    return rc == SQLITE_OK
  }

  private func scalarInt(_ handle: OpaquePointer?, _ sql: String) -> Int? {
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt = stmt else { return nil }
    defer { sqlite3_finalize(stmt) }
    guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
    return Int(sqlite3_column_int64(stmt, 0))
  }

  private func integrityCheck(_ handle: OpaquePointer?) -> Bool {
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(handle, "PRAGMA integrity_check;", -1, &stmt, nil) == SQLITE_OK, let stmt = stmt else { return false }
    defer { sqlite3_finalize(stmt) }
    guard sqlite3_step(stmt) == SQLITE_ROW, let c = sqlite3_column_text(stmt, 0) else { return false }
    return String(cString: c).lowercased() == "ok"
  }

  private func ensureSchema(_ handle: OpaquePointer?) -> Bool {
    let schema = """
    PRAGMA journal_mode=DELETE;
    PRAGMA synchronous=FULL;
    CREATE TABLE IF NOT EXISTS affection (
      id INTEGER PRIMARY KEY CHECK (id = 1),
      total_xp INTEGER NOT NULL DEFAULT 0,
      clicks INTEGER NOT NULL DEFAULT 0,
      companion_seconds INTEGER NOT NULL DEFAULT 0,
      updated_at INTEGER NOT NULL DEFAULT 0
    );
    INSERT OR IGNORE INTO affection (id, total_xp, clicks, companion_seconds, updated_at) VALUES (1, 0, 0, 0, 0);
    """
    return exec(handle, schema)
  }

  private func openValid(_ url: URL) -> OpaquePointer? {
    guard FileManager.default.fileExists(atPath: url.path) else { return nil }
    guard let handle = openHandle(url) else { return nil }
    guard integrityCheck(handle), ensureSchema(handle) else {
      sqlite3_close(handle)
      return nil
    }
    return handle
  }

  private func openWithRecovery() {
    // 1) 尝试主库
    if FileManager.default.fileExists(atPath: dbURL.path) {
      if let handle = openValid(dbURL) {
        db = handle
        chmod(dbURL, 0o600)
        if !FileManager.default.fileExists(atPath: backupURL.path) || openValidBackupCheck() == false {
          writeBackup()
        }
        return
      }
      // 主库损坏：先移走保留现场（0600），再尝试备份
      diagnostics.corruptedMainDB = true
      let stamp = Int(Date().timeIntervalSince1970)
      let corruptURL = URL(fileURLWithPath: dbURL.path + ".corrupt-\(stamp)")
      do {
        try? FileManager.default.removeItem(at: corruptURL)
        try FileManager.default.moveItem(at: dbURL, to: corruptURL)
        removeSidecars(for: dbURL)
        chmod(corruptURL, 0o600)
        diagnostics.corruptMovedTo = corruptURL.lastPathComponent
      } catch {
        diagnostics.error = "move corrupt db failed: \(error.localizedDescription)"
        try? FileManager.default.removeItem(at: dbURL)
      }
    }
    // 2) 尝试从备份恢复（主库不存在或已损坏）
    if FileManager.default.fileExists(atPath: backupURL.path) {
      if let restored = openValid(backupURL) {
        // 备份本身可读：用 backup API 从备份写回主库（避免直接拷贝未刷盘的页面）
        sqlite3_close(restored)
        if restoreFromBackup() {
          if let handle = openValid(dbURL) {
            db = handle
            chmod(dbURL, 0o600)
            diagnostics.recoveredFromBackup = true
            return
          }
        }
      }
      // 备份也损坏：移走备份
      let badBackup = URL(fileURLWithPath: backupURL.path + ".corrupt-\(Int(Date().timeIntervalSince1970))")
      try? FileManager.default.moveItem(at: backupURL, to: badBackup)
      chmod(badBackup, 0o600)
    }
    // 3) 新建空白库
    removeSidecars(for: dbURL)
    guard let handle = openHandle(dbURL), ensureSchema(handle) else {
      diagnostics.error = "create fresh db failed"
      return
    }
    db = handle
    chmod(dbURL, 0o600)
    if diagnostics.corruptedMainDB || !diagnostics.corruptedMainDB {
      // 仅当主库曾经存在且不可用时标记重建；全新安装不算重建
      if diagnostics.corruptedMainDB { diagnostics.recreatedFresh = true }
    }
    writeBackup()
  }

  private func openValidBackupCheck() -> Bool {
    guard let h = openValid(backupURL) else { return false }
    sqlite3_close(h)
    return true
  }

  private func restoreFromBackup() -> Bool {
    var src: OpaquePointer?
    var dst: OpaquePointer?
    guard sqlite3_open_v2(backupURL.path, &src, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let src = src else { return false }
    defer { sqlite3_close(src) }
    guard sqlite3_open_v2(dbURL.path, &dst, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK, let dst = dst else { return false }
    guard let bk = sqlite3_backup_init(dst, "main", src, "main") else {
      sqlite3_close(dst)
      return false
    }
    let rc = sqlite3_backup_step(bk, -1)
    sqlite3_backup_finish(bk)
    sqlite3_close(dst)
    return rc == SQLITE_DONE
  }

  private func loadState() {
    guard let handle = db else { return }
    var total = scalarInt(handle, "SELECT total_xp FROM affection WHERE id=1;") ?? 0
    var clicks = scalarInt(handle, "SELECT clicks FROM affection WHERE id=1;") ?? 0
    var seconds = scalarInt(handle, "SELECT companion_seconds FROM affection WHERE id=1;") ?? 0
    if total < 0 { total = 0 }
    if clicks < 0 { clicks = 0 }
    if seconds < 0 { seconds = 0 }
    let p = AffectionRules.progress(forTotalXP: total)
    state = AffectionState(totalXP: total, clicks: clicks, companionSeconds: seconds, level: p.level, xpInLevel: p.xpInLevel, xpNeeded: p.needed)
  }

  private func writeBackup() {
    guard let handle = db else { return }
    let tmpURL = URL(fileURLWithPath: backupURL.path + ".tmp")
    try? FileManager.default.removeItem(at: tmpURL)
    removeSidecars(for: tmpURL)
    var dst: OpaquePointer?
    guard sqlite3_open_v2(tmpURL.path, &dst, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK, let dst = dst else { return }
    guard let bk = sqlite3_backup_init(dst, "main", handle, "main") else {
      sqlite3_close(dst)
      try? FileManager.default.removeItem(at: tmpURL)
      return
    }
    let rc = sqlite3_backup_step(bk, -1)
    sqlite3_backup_finish(bk)
    sqlite3_close(dst)
    guard rc == SQLITE_DONE else {
      try? FileManager.default.removeItem(at: tmpURL)
      return
    }
    chmod(tmpURL, 0o600)
    do {
      if FileManager.default.fileExists(atPath: backupURL.path) {
        _ = try FileManager.default.replaceItemAt(backupURL, withItemAt: tmpURL)
      } else {
        try FileManager.default.moveItem(at: tmpURL, to: backupURL)
      }
      chmod(backupURL, 0o600)
    } catch {
      try? FileManager.default.removeItem(at: tmpURL)
    }
  }

  private func updateRow(totalXP: Int, clicks: Int, companionSeconds: Int) -> Bool {
    guard let handle = db else { return false }
    let sql = "UPDATE affection SET total_xp = ?, clicks = ?, companion_seconds = ?, updated_at = ? WHERE id = 1;"
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt = stmt else { return false }
    defer { sqlite3_finalize(stmt) }
    sqlite3_bind_int64(stmt, 1, Int64(max(0, totalXP)))
    sqlite3_bind_int64(stmt, 2, Int64(max(0, clicks)))
    sqlite3_bind_int64(stmt, 3, Int64(max(0, companionSeconds)))
    sqlite3_bind_int64(stmt, 4, Int64(Date().timeIntervalSince1970))
    let ok = sqlite3_step(stmt) == SQLITE_DONE
    if ok { writeBackup() }
    return ok
  }

  private func makeGain(source: String, previous: AffectionState, newTotal: Int, newClicks: Int, newSeconds: Int) -> AffectionGain? {
    guard updateRow(totalXP: newTotal, clicks: newClicks, companionSeconds: newSeconds) else { return nil }
    let p = AffectionRules.progress(forTotalXP: newTotal)
    state = AffectionState(totalXP: newTotal, clicks: newClicks, companionSeconds: newSeconds, level: p.level, xpInLevel: p.xpInLevel, xpNeeded: p.needed)
    return AffectionGain(source: source, gained: newTotal - previous.totalXP, previousTotalXP: previous.totalXP, totalXP: newTotal,
                         previousLevel: previous.level, level: p.level, xpInLevel: p.xpInLevel, xpNeeded: p.needed, state: state)
  }

  /// 点击互动 +XP。
  @discardableResult
  func addClick() -> AffectionGain? {
    let prev = state
    return makeGain(source: "click", previous: prev, newTotal: prev.totalXP + rules.clickXP, newClicks: prev.clicks + 1, newSeconds: prev.companionSeconds)
  }

  /// Agent 任务完成：按规则增加经验（不计入点击/陪伴次数）。
  @discardableResult
  func addAgentDone() -> AffectionGain? {
    guard rules.agentDoneXP > 0 else { return nil }
    let prev = state
    return makeGain(source: "agent-done", previous: prev, newTotal: prev.totalXP + rules.agentDoneXP, newClicks: prev.clicks, newSeconds: prev.companionSeconds)
  }

  /// 陪伴时长：每跨过一个 companionIntervalSec 增加 companionXPPerInterval XP（不足一个间隔只累计秒数）。
  @discardableResult
  func addCompanionSeconds(_ seconds: Int) -> AffectionGain? {
    guard seconds > 0 else { return nil }
    let prev = state
    let newSeconds = prev.companionSeconds + seconds
    let interval = max(1, rules.companionIntervalSec)
    let before = prev.companionSeconds / interval
    let after = newSeconds / interval
    let crossed = max(0, after - before)
    let gained = crossed * max(0, rules.companionXPPerInterval)
    return makeGain(source: "companion", previous: prev, newTotal: prev.totalXP + gained, newClicks: prev.clicks, newSeconds: newSeconds)
  }

  /// 重置好感度（等级/经验/互动次数/陪伴时长清零）。
  @discardableResult
  func reset() -> Bool {
    state = AffectionState(totalXP: 0, clicks: 0, companionSeconds: 0, level: 1, xpInLevel: 0, xpNeeded: AffectionRules.xpNeeded(forLevel: 1))
    return updateRow(totalXP: 0, clicks: 0, companionSeconds: 0)
  }

  func close() {
    guard let handle = db else { return }
    writeBackup()
    sqlite3_close(handle)
    db = nil
  }
}
