import Foundation
import SQLite3

/// ZCode 会话库只读访问（zcode-agent 票 02）。每次查询开新连接（mode=ro URI）：
/// WAL 库并发读安全；Desktop 不在跑时 -shm 缺失会开失败——按 schema 错误走
/// 禁用通知路径，下次查询自然重试（ZCode 起来即恢复）。
/// sequence 列（2026-11-21 实测无 NULL）做排序锚；增量游标轮询是 03 票的事。
public struct ZcodeDb: Sendable {
  public let path: String

  public init(path: String) {
    self.path = path
  }

  /// 打不开（文件不存在等）或结构不认识 → ``ZcodeSchemaError``。
  public static func defaultPath() -> String {
    FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent(".zcode/cli/db/db.sqlite").path
  }

  private func open() throws -> OpaquePointer {
    guard FileManager.default.fileExists(atPath: path) else {
      throw ZcodeSchemaError("db 文件不存在: \(path)")
    }
    var db: OpaquePointer?
    let rc = sqlite3_open_v2(
      "file:\(path)?mode=ro", &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil
    )
    guard rc == SQLITE_OK, let db else {
      let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "rc=\(rc)"
      sqlite3_close(db)
      throw ZcodeSchemaError("打开失败: \(msg)（WAL 库需 Desktop 在跑提供 -shm）")
    }
    do {
      try sniff(db)
      return db
    } catch {
      sqlite3_close(db)
      throw error
    }
  }

  /// schema 嗅探守卫（US12）：必需表/列缺一个即拒绝。
  private func sniff(_ db: OpaquePointer) throws {
    let tables = try query(db, "SELECT name FROM sqlite_master WHERE type='table'") { $0.text(0) }
    let present = Set(tables)
    var problems: [String] = []
    for (table, columns) in zcodeRequiredSchema.sorted(by: { $0.key < $1.key }) {
      guard present.contains(table) else {
        problems.append("缺表 \(table)")
        continue
      }
      let actual = Set(
        try query(db, "PRAGMA table_info(\(table))") { $0.text(1) }
      )
      let missing = columns.filter { !actual.contains($0) }
      if !missing.isEmpty {
        problems.append("\(table) 缺列 \(missing.joined(separator: ","))")
      }
    }
    if !problems.isEmpty {
      throw ZcodeSchemaError("结构不认识: \(problems.joined(separator: "; "))")
    }
  }

  /// 活跃会话列表（spec US9）：interactive 且未删未归档，presence 存在或 7 天内更新。
  /// subagent_child / workflow_child 不进列表（919 条子会话会淹掉 Inbox）。
  public func activeSessions(nowMs: Int64, windowMs: Int64 = 7 * 24 * 3600 * 1000) throws -> [ZcSessionRow] {
    try withOpen { db in
      try query(
        db,
        """
        SELECT id, directory, title, task_type, time_created, time_updated, last_outcome
        FROM session
        WHERE task_type = 'interactive'
          AND time_deleted IS NULL AND time_archived IS NULL
          AND (time_updated > ? OR id IN (SELECT session_id FROM session_runtime_presence))
        ORDER BY time_updated DESC
        """,
        bind: [.int64(nowMs - windowMs)]
      ) { row in
        ZcSessionRow(
          id: row.text(0),
          directory: row.text(1),
          title: row.text(2),
          taskType: row.text(3),
          timeCreated: row.int64(4),
          timeUpdated: row.int64(5),
          lastOutcome: row.textOrNull(6)
        )
      }
    }
  }

  public func presenceSessionIds() throws -> Set<String> {
    try withOpen { db in
      Set(
        try query(db, "SELECT session_id FROM session_runtime_presence") { $0.text(0) }
      )
    }
  }

  /// 每会话最后一条消息的 (role, finish)——回合在途判定的数据源。首见即最新：
  /// rowid 倒序 ≈ 自增 sequence 倒序（隐式 rowid 索引可早停，3.4GB 真库实测
  /// 0.3s；`ORDER BY sequence` 无索引要全表扫 2.9s，不可用）。rowCap 之外的
  /// 老会话按不在途处理——深过两万条消息没动，必然不在途。
  public func lastMessageSignals(rowCap: Int = 20_000) throws -> [String: (role: String, finish: String?)] {
    try withOpen { db in
      let rows: [(sessionId: String, role: String, finish: String?)] = try query(
        db,
        """
        SELECT session_id, json_extract(data, '$.role'), json_extract(data, '$.finish')
        FROM message ORDER BY rowid DESC LIMIT \(rowCap)
        """,
        map: { ($0.text(0), $0.text(1), $0.textOrNull(2)) }
      )
      var first: [String: (role: String, finish: String?)] = [:]
      for row in rows where first[row.sessionId] == nil {
        first[row.sessionId] = (role: row.role, finish: row.finish)
      }
      return first
    }
  }

  /// agent.turn 的替身：user 消息条数（一次分组查询喂全部活跃会话）。
  func userMessageCounts(sessionIds: [String]) throws -> [String: Int] {
    guard !sessionIds.isEmpty else { return [:] }
    return try withOpen { db in
      var counts: [String: Int] = [:]
      for chunk in sessionIds.chunked(into: 100) {
        let placeholders = chunk.map { _ in "?" }.joined(separator: ",")
        let rows: [(String, Int)] = try query(
          db,
          """
          SELECT session_id, count(*)
          FROM message
          WHERE session_id IN (\(placeholders)) AND json_extract(data, '$.role') = 'user'
          GROUP BY session_id
          """,
          bind: chunk.map { .text($0) }
        ) { ($0.text(0), Int($0.int64(1))) }
        for (id, count) in rows { counts[id] = count }
      }
      return counts
    }
  }

  func session(id: String) throws -> ZcSessionRow? {
    try withOpen { db in
      try query(
        db,
        """
        SELECT id, directory, title, task_type, time_created, time_updated, last_outcome
        FROM session
        WHERE id = ? AND time_deleted IS NULL AND time_archived IS NULL
        """,
        bind: [.text(id)]
      ) { row in
        ZcSessionRow(
          id: row.text(0),
          directory: row.text(1),
          title: row.text(2),
          taskType: row.text(3),
          timeCreated: row.int64(4),
          timeUpdated: row.int64(5),
          lastOutcome: row.textOrNull(6)
        )
      }.first
    }
  }

  /// 消息页（旧 → 新）：before 为空 = 最新一页；游标 id 不在本会话 = 空页
  /// （对齐 InMemoryChatSource 的过期游标语义，客户端以快照重建）。
  /// 多取一条探底，hasMore 由调用方按 limit 截断后比较。
  func messagePage(
    sessionId: String, beforeMessageId: String?, limit: Int
  ) throws -> (messages: [ZcMessageRow], hasMore: Bool) {
    try withOpen { db in
      if let before = beforeMessageId {
        let cursor: Int64? = try query(
          db, "SELECT sequence FROM message WHERE id = ?", bind: [.text(before)]
        ) { $0.int64(0) }.first
        guard let cursor else { return ([], false) }
        return try pageQuery(db, sessionId: sessionId, cursor: cursor, limit: limit)
      }
      return try pageQuery(db, sessionId: sessionId, cursor: nil, limit: limit)
    }
  }

  private func pageQuery(
    _ db: OpaquePointer, sessionId: String, cursor: Int64?, limit: Int
  ) throws -> (messages: [ZcMessageRow], hasMore: Bool) {
    let fetch = limit > 0 ? limit + 1 : -1
    let sql = """
      SELECT id, session_id, time_created, sequence, json_extract(data, '$.role')
      FROM message
      WHERE session_id = ?\(cursor != nil ? " AND sequence < ?" : "")
      ORDER BY sequence DESC LIMIT \(fetch)
      """
    let rows: [ZcMessageRow] = try query(
      db, sql, bind: cursor.map { [.text(sessionId), .int64($0)] } ?? [.text(sessionId)]
    ) { row in
      ZcMessageRow(
        id: row.text(0), sessionId: row.text(1), timeCreated: row.int64(2),
        sequence: row.int64(3), role: row.text(4)
      )
    }
    let hasMore = limit > 0 && rows.count > limit
    return (Array(rows.prefix(limit > 0 ? limit : rows.count).reversed()), hasMore)
  }

  /// 一批消息的 parts（messageId → 按 sequence 升序）。
  func parts(messageIds: [String]) throws -> [String: [ZcPartRow]] {
    guard !messageIds.isEmpty else { return [:] }
    return try withOpen { db in
      var byMessage: [String: [ZcPartRow]] = [:]
      for chunk in messageIds.chunked(into: 100) {
        let placeholders = chunk.map { _ in "?" }.joined(separator: ",")
        let rows: [ZcPartRow] = try query(
          db,
          """
          SELECT id, message_id, sequence, data
          FROM part WHERE message_id IN (\(placeholders))
          ORDER BY sequence
          """,
          bind: chunk.map { .text($0) }
        ) { row in
          ZcPartRow(id: row.text(0), messageId: row.text(1), sequence: row.int64(2), data: row.text(3))
        }
        for part in rows {
          byMessage[part.messageId, default: []].append(part)
        }
      }
      return byMessage
    }
  }

  // MARK: - SQLite 薄封装

  private func withOpen<T>(_ body: (OpaquePointer) throws -> T) throws -> T {
    let db = try open()
    defer { sqlite3_close(db) }
    return try body(db)
  }

  private enum Bind {
    case text(String)
    case int64(Int64)
  }

  private struct Row {
    let stmt: OpaquePointer

    func text(_ i: Int32) -> String {
      guard let cString = sqlite3_column_text(stmt, i) else { return "" }
      return String(cString: cString)
    }

    func textOrNull(_ i: Int32) -> String? {
      sqlite3_column_type(stmt, i) == SQLITE_NULL ? nil : text(i)
    }

    func int64(_ i: Int32) -> Int64 {
      sqlite3_column_int64(stmt, i)
    }
  }

  private func query<T>(
    _ db: OpaquePointer, _ sql: String, bind: [Bind] = [], map: (Row) -> T
  ) throws -> [T] {
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
      throw ZcodeSchemaError("SQL 准备失败: \(String(cString: sqlite3_errmsg(db)))")
    }
    defer { sqlite3_finalize(stmt) }
    for (index, value) in bind.enumerated() {
      let i = Int32(index + 1)
      let rc: Int32
      switch value {
      case .text(let s): rc = sqlite3_bind_text(stmt, i, s, -1, SQLITE_TRANSIENT)
      case .int64(let n): rc = sqlite3_bind_int64(stmt, i, n)
      }
      guard rc == SQLITE_OK else {
        throw ZcodeSchemaError("SQL 绑定失败: \(String(cString: sqlite3_errmsg(db)))")
      }
    }
    var out: [T] = []
    while true {
      let rc = sqlite3_step(stmt)
      if rc == SQLITE_ROW {
        out.append(map(Row(stmt: stmt)))
        continue
      }
      // DONE = 正常收尾；其它（BUSY/CORRUPT/IOERR…）必须抛——静默退出会把
      // 截断的结果集当完整结果返回（评审 P2：吞错假绿路径）
      guard rc == SQLITE_DONE else {
        throw ZcodeSchemaError("读取失败: \(String(cString: sqlite3_errmsg(db))) rc=\(rc)")
      }
      break
    }
    return out
  }
}

/// SQLite3 模块没导出 SQLITE_TRANSIENT（-1 的函数指针位型），标准补法。
private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

private extension Array {
  func chunked(into size: Int) -> [[Element]] {
    guard size > 0 else { return [self] }
    return stride(from: 0, to: count, by: size).map {
      Array(self[$0 ..< Swift.min($0 + size, count)])
    }
  }
}
