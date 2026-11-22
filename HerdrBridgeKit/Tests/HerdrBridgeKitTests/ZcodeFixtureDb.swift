import Foundation
import SQLite3

/// 测试用 ZCode 会话库 fixture：真 schema（2026-11-21 对 3.19.1 真库采样）
/// + 虚构内容，建在临时目录（照 transcript fixtures「真实形状+虚构内容」先例，
/// 但 sqlite 是二进制所以运行时建库，不入仓）。
struct ZcodeFixtureDb {
  let path: String
  private let db: OpaquePointer?

  static func create() -> ZcodeFixtureDb {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("zcode-fixture-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let path = dir.appendingPathComponent("db.sqlite").path
    var db: OpaquePointer?
    sqlite3_open(path, &db)
    precondition(db != nil)
    let fixture = ZcodeFixtureDb(path: path, db: db)
    fixture.exec("""
      CREATE TABLE session (
        id text primary key,
        project_id text not null,
        workspace_id text,
        parent_id text,
        slug text not null,
        directory text not null,
        path text,
        title text not null,
        version text not null,
        share_url text,
        summary_additions integer,
        summary_deletions integer,
        summary_files integer,
        summary_diffs text,
        revert text,
        permission text,
        time_created integer not null,
        time_updated integer not null,
        time_compacting integer,
        time_archived integer
      , task_type text not null default 'interactive', title_source text not null default 'first_input'
        check(title_source in ('default', 'first_input', 'generated', 'custom')), title_message_id text, time_title_updated integer, trace_id text, time_deleted integer, last_outcome text)
      """)
    fixture.exec("""
      CREATE TABLE message (
        id text primary key,
        session_id text not null references session(id) on delete cascade,
        time_created integer not null,
        time_updated integer not null,
        data text not null
      , sequence integer)
      """)
    fixture.exec("""
      CREATE TABLE part (
        id text primary key,
        message_id text not null references message(id) on delete cascade,
        session_id text not null,
        time_created integer not null,
        time_updated integer not null,
        data text not null
      , sequence integer)
      """)
    fixture.exec("""
      CREATE TABLE session_runtime_presence (
        session_id text not null,
        owner_id text not null,
        process_id integer not null,
        primary key(session_id, owner_id)
      )
      """)
    fixture.exec("""
      CREATE TABLE permission (
        project_id text primary key,
        time_created integer not null,
        time_updated integer not null,
        data text not null
      )
      """)
    fixture.exec("""
      CREATE TABLE tool_usage (
        id text primary key,
        session_id text not null,
        turn_id text,
        trace_id text,
        tool_call_id text not null,
        tool_name text not null,
        side_effect_scope text,
        read_only integer,
        destructive integer,
        approval_status text,
        status text not null,
        started_at integer not null,
        first_output_at integer,
        completed_at integer,
        duration_ms integer,
        time_to_first_output_ms integer,
        exit_code integer,
        output_bytes integer not null default 0,
        stdout_bytes integer not null default 0,
        stderr_bytes integer not null default 0,
        truncated integer not null default 0,
        retry_count integer not null default 0,
        retryable integer not null default 0,
        cancelled_by_user integer not null default 0,
        error_type text,
        error_code text,
        error_message text
      )
      """)
    return fixture
  }

  /// 「未来 schema」：守卫测试用——message 表没有 sequence 列。
  static func createFutureSchema() -> ZcodeFixtureDb {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("zcode-fixture-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let path = dir.appendingPathComponent("db.sqlite").path
    var db: OpaquePointer?
    sqlite3_open(path, &db)
    precondition(db != nil)
    let fixture = ZcodeFixtureDb(path: path, db: db)
    fixture.exec("CREATE TABLE session (id text primary key, directory text, title text)")
    fixture.exec("CREATE TABLE message (id text primary key, session_id text, data text)")
    return fixture
  }

  func insertSession(
    id: String,
    directory: String,
    title: String,
    taskType: String = "interactive",
    timeCreated: Int64,
    timeUpdated: Int64,
    lastOutcome: String? = nil,
    timeDeleted: Int64? = nil,
    timeArchived: Int64? = nil
  ) {
    exec("""
      INSERT INTO session (id, project_id, slug, directory, title, version, time_created,
        time_updated, task_type, last_outcome, time_deleted, time_archived)
      VALUES ('\(id)', 'proj', '\(id)', '\(directory)', '\(title)', '0.18.0', \(timeCreated),
        \(timeUpdated), '\(taskType)', \(lastOutcome.map { "'\($0)'" } ?? "NULL"),
        \(timeDeleted.map { "\($0)" } ?? "NULL"), \(timeArchived.map { "\($0)" } ?? "NULL"))
      """)
  }

  /// presence 的 process_id 默认用测试进程自身 pid（04 票起 presence 按 pid
  /// 探活，死 pid 的行不算在场；要编排「死进程残留」就显式传大 pid）。
  func insertPresence(
    sessionId: String, processId: Int64 = Int64(ProcessInfo.processInfo.processIdentifier)
  ) {
    exec("""
      INSERT INTO session_runtime_presence (session_id, owner_id, process_id)
      VALUES ('\(sessionId)', '999:abc', \(processId))
      """)
  }

  /// 插一条消息（role = user/assistant；finish 非空写入 data.finish——
  /// assistant 流式中为 NULL，收尾后 stop/completed/interrupted/…）。
  @discardableResult
  func insertMessage(
    id: String, sessionId: String, role: String, timeCreated: Int64, sequence: Int64,
    finish: String? = nil
  ) -> Int64 {
    let finishJson = finish.map { ",\"finish\":\"\($0)\"" } ?? ""
    exec("""
      INSERT INTO message (id, session_id, time_created, time_updated, data, sequence)
      VALUES ('\(id)', '\(sessionId)', \(timeCreated), \(timeCreated),
        '{"role":"\(role)"\(finishJson)}', \(sequence))
      """)
    return sequence
  }

  func insertPart(
    id: String, messageId: String, sessionId: String, sequence: Int64, data: String
  ) {
    exec("""
      INSERT INTO part (id, message_id, session_id, time_created, time_updated, data, sequence)
      VALUES ('\(id)', '\(messageId)', '\(sessionId)', 0, 0, '\(data.escaped)', \(sequence))
      """)
  }

  /// UPDATE 语义的驱动口（finish 落笔/工具回填都是 UPDATE——rowid 不变，
  /// 03 票盯梢机制的测试依据）。
  func updateMessageData(id: String, role: String, finish: String?) {
    let finishValue = finish.map { "\"\($0)\"" } ?? "null"
    exec("UPDATE message SET data = '{\"role\":\"\(role)\",\"finish\":\(finishValue)}' WHERE id = '\(id)'")
  }

  func updatePartData(id: String, data: String) {
    exec("UPDATE part SET data = '\(data.escaped)' WHERE id = '\(id)'")
  }

  func markSessionDeleted(id: String) {
    exec("UPDATE session SET time_deleted = 999 WHERE id = '\(id)'")
  }

  func removePresence(sessionId: String) {
    exec("DELETE FROM session_runtime_presence WHERE session_id = '\(sessionId)'")
  }

  /// 05 票：待确认观测镜像行。approval_status 缺省 'requested' = 等桌面确认；
  /// resolveAsk 把它翻成 allowed/denied（UPDATE 语义，驱动集合差分测试）。
  @discardableResult
  func insertToolUsage(
    sessionId: String, callId: String, tool: String, startedAt: Int64,
    approvalStatus: String? = "requested", status: String = "running"
  ) {
    exec("""
      INSERT INTO tool_usage (id, session_id, tool_call_id, tool_name,
        approval_status, status, started_at)
      VALUES ('\(callId)', '\(sessionId)', '\(callId)', '\(tool)',
        \(approvalStatus.map { "'\($0)'" } ?? "NULL"), '\(status)', \(startedAt))
      """)
  }

  func resolveAsk(sessionId: String, callId: String, approval: String) {
    exec("""
      UPDATE tool_usage SET approval_status = '\(approval)', status = 'completed'
      WHERE session_id = '\(sessionId)' AND tool_call_id = '\(callId)'
      """)
  }

  /// 镜像不可用场景（升级后表没了）：05 票降级测试。
  func dropToolUsage() {
    exec("DROP TABLE tool_usage")
  }

  /// 诊断口：message 表 data 列原样。
  func dumpMessages() -> [String] {
    var out: [String] = []
    var stmt: OpaquePointer?
    sqlite3_prepare_v2(db, "SELECT id, data FROM message", -1, &stmt, nil)
    while sqlite3_step(stmt) == SQLITE_ROW {
      out.append("\(String(cString: sqlite3_column_text(stmt, 0))): \(String(cString: sqlite3_column_text(stmt, 1)))")
    }
    sqlite3_finalize(stmt)
    return out
  }

  func remove() {
    try? FileManager.default.removeItem(atPath: (path as NSString).deletingLastPathComponent)
  }

  private func exec(_ sql: String) {
    var error: UnsafeMutablePointer<CChar>?
    sqlite3_exec(db, sql, nil, nil, &error)
    if let error {
      fatalError("fixture SQL 失败: \(String(cString: error)) — \(sql)")
    }
  }
}

private extension String {
  /// SQL 单引号字面量转义：只需翻倍单引号——反斜杠在 SQL 里是字面量，
  /// JSON 的双引号原样保留（先前误转义成 \" 导致存库 JSON 全坏、解析全跳过）。
  var escaped: String {
    replacingOccurrences(of: "'", with: "''")
  }
}

/// @Sendable log 闭包的收集盒（Swift 6 严格并发下可变捕获要显式隔离）。
final class LogBox: @unchecked Sendable {
  private let lock = NSLock()
  private var lines: [String] = []

  func append(_ line: String) {
    lock.lock()
    lines.append(line)
    lock.unlock()
  }

  var all: [String] {
    lock.lock()
    defer { lock.unlock() }
    return lines
  }
}

/// 轻量 JSON 字面量（fixture part.data 用；值只进简单字符串）。
func jobj(_ fields: (String, String)...) -> String {
  "{" + fields.map { "\"\($0.0)\":\"\($0.1)\"" }.joined(separator: ",") + "}"
}
