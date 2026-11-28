import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// stateless-bridge 05：翻历史改用不透明游标。
/// 走 spec 唯一 seam（fake hc + 临时 claude 目录 + loopback gRPC），断言只落在响应上。
@Suite
struct HistoryCursorTests {

  let base = HcChatSourceTests()

  typealias Chat = Bridge_V1_ChatService.Client<HTTP2ClientTransport.Posix>

  /// 起 bridge + gRPC 客户端，body 拿到 ChatService 客户端与会话文件路径。
  func withChat(
    lines: [String],
    _ body: @Sendable (Chat, URL, URL) async throws -> Void
  ) async throws {
    try await base.withServer(lines: lines) { server, claudeDir, sessionId in
      try await withGRPCClient(
        transport: .http2NIOPosix(
          target: .ipv4(host: server.host, port: server.port), transportSecurity: .plaintext
        )
      ) { grpc in
        let jsonl = claudeDir.appendingPathComponent("projects/-Users-demo/\(sessionId).jsonl")
        try await body(Bridge_V1_ChatService.Client(wrapping: grpc), claudeDir, jsonl)
      }
    }
  }

  func history(_ chat: Chat, before: String, limit: Int32) async throws -> Bridge_V1_HistoryReply {
    try await chat.history(
      .with { $0.terminal = "t1"; $0.before = before; $0.limit = limit }, options: base.options
    )
  }

  static func texts(_ messages: [Bridge_V1_ChatMessage]) -> [String] {
    messages.map { $0.parts.first?.text ?? "" }
  }

  func users(_ count: Int) -> [String] {
    (1...count).map { base.userMsg("第\($0)句", String(format: "%04d", $0)) }
  }

  /// 回归 5（前半）：空游标 = 最新一页（旧实现返回空页）。
  @Test func emptyCursorReturnsLatestPage() async throws {
    try await withChat(lines: users(5)) { chat, _, _ in
      let page = try await history(chat, before: "", limit: 2)
      #expect(Self.texts(page.messages) == ["第4句", "第5句"])
      #expect(page.more)
      #expect(!page.before.isEmpty)
    }
  }

  /// 开流取首个快照就关流。
  func openSnapshot(_ chat: Chat, limit: Int32) async throws -> Bridge_V1_ChatSnapshot {
    try await chat.open(
      request: .init(message: .with { $0.terminal = "t1"; $0.limit = limit }), options: base.options
    ) { stream in
      for try await event in stream.messages {
        if case .snapshot(let snap) = event.kind { return snap }
      }
      throw RPCError(code: .internalError, message: "流上没有快照")
    }
  }

  /// 首次打开就知道还有没有更早；沿服务端给的游标一路翻到文件头，每条恰好一次。
  @Test func snapshotCursorPagesBackToFileHead() async throws {
    try await withChat(lines: users(5)) { chat, _, _ in
      let snap = try await openSnapshot(chat, limit: 2)
      #expect(Self.texts(snap.messages) == ["第4句", "第5句"])
      #expect(snap.more)
      #expect(!snap.before.isEmpty)

      let page1 = try await history(chat, before: snap.before, limit: 2)
      #expect(Self.texts(page1.messages) == ["第2句", "第3句"])
      #expect(page1.more)

      let page2 = try await history(chat, before: page1.before, limit: 2)
      #expect(Self.texts(page2.messages) == ["第1句"])
      #expect(!page2.more)
      #expect(page2.before.isEmpty)
    }
  }

  /// 整个会话装得下一页：快照 more=false、游标为空。
  @Test func shortSessionSnapshotHasNoCursor() async throws {
    try await withChat(lines: users(2)) { chat, _, _ in
      let snap = try await openSnapshot(chat, limit: 5)
      #expect(Self.texts(snap.messages) == ["第1句", "第2句"])
      #expect(!snap.more)
      #expect(snap.before.isEmpty)
    }
  }

  func expectCursorExpired(_ chat: Chat, before: String) async throws {
    do {
      let page = try await history(chat, before: before, limit: 2)
      Issue.record("过期游标应返回 FAILED_PRECONDITION，实际返回 \(Self.texts(page.messages))")
    } catch let error as RPCError {
      #expect(error.code == .failedPrecondition)
      #expect(error.message.hasPrefix("cursor_expired"))
    }
  }

  /// 回归 5（后半）：会话被切换（/clear、/resume、Claude 重启）后用旧游标 → 失效错误码。
  @Test func cursorFromSwitchedSessionIsExpired() async throws {
    try await withChat(lines: users(5)) { chat, claudeDir, _ in
      let snap = try await openSnapshot(chat, limit: 2)
      // pid 文件改指新会话（/clear）
      let newSession = "sess-new-\(UUID().uuidString.prefix(6))"
      try (users(5).joined(separator: "\n") + "\n").write(
        to: claudeDir.appendingPathComponent("projects/-Users-demo/\(newSession).jsonl"),
        atomically: true, encoding: .utf8
      )
      let pidJson: HcJSON = ["pid": .number(Double(base.pid)), "sessionId": .string(newSession)]
      try String(decoding: pidJson.encoded(), as: UTF8.self).write(
        to: claudeDir.appendingPathComponent("sessions/\(base.pid).json"), atomically: true, encoding: .utf8
      )
      try await expectCursorExpired(chat, before: snap.before)
    }
  }

  /// 同一会话文件被截断重写（偏移越界）→ 失效；客户端传来解不开的东西（旧版的消息 id）→ 失效。
  @Test func cursorBeyondRewrittenFileOrGarbageIsExpired() async throws {
    try await withChat(lines: users(5)) { chat, _, jsonl in
      let snap = try await openSnapshot(chat, limit: 2)
      try await expectCursorExpired(chat, before: "u0004")
      for malformed in ["v1|5", "v1||5", "v1|s|0", "v1|s|-3", "v2|s|5", "v1|"] {
        try await expectCursorExpired(chat, before: Data(malformed.utf8).base64EncodedString())
      }
      try (users(1).joined(separator: "\n") + "\n").write(to: jsonl, atomically: true, encoding: .utf8)
      try await expectCursorExpired(chat, before: snap.before)
    }
  }

  /// 并行工具调用：同一 message.id 的记录被 tool_result、isMeta user、attachment 隔开。
  func parallelToolSession() -> [String] {
    func assistant(_ uuid: String, _ msgId: String, _ block: String) -> String {
      #"{"type":"assistant","uuid":"\#(uuid)","timestamp":"2026-11-20T13:00:00.000Z","message":{"id":"\#(msgId)","role":"assistant","content":[\#(block)]}}"#
    }
    func toolResult(_ uuid: String, _ toolId: String) -> String {
      #"{"type":"user","uuid":"\#(uuid)","timestamp":"2026-11-20T13:00:00.000Z","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"\#(toolId)","content":"ok \#(toolId)"}]}}"#
    }
    return [
      base.userMsg("第1句", "0001"),
      assistant("a1", "msgA", #"{"type":"tool_use","id":"tool1","name":"Read","input":{"file_path":"/x/a.txt"}}"#),
      toolResult("r1", "tool1"),
      #"{"type":"user","uuid":"meta1","isMeta":true,"timestamp":"2026-11-20T13:00:00.000Z","message":{"role":"user","content":"[Image: original 3024x1896]"}}"#,
      #"{"type":"attachment","uuid":"att1","timestamp":"2026-11-20T13:00:00.000Z"}"#,
      assistant("a2", "msgA", #"{"type":"tool_use","id":"tool2","name":"Read","input":{"file_path":"/x/b.txt"}}"#),
      toolResult("r2", "tool2"),
      assistant("a3", "msgA", #"{"type":"text","text":"两个都读完了"}"#),
      base.userMsg("第2句", "0002"),
      assistant("b1", "msgB", #"{"type":"text","text":"收到"}"#),
    ]
  }

  /// 分页切点只落在消息组首条记录上：limit=1 逐页翻到头，拼起来与一次性全量快照逐条相同。
  @Test func pagesNeverSplitAMessageGroup() async throws {
    try await withChat(lines: parallelToolSession()) { chat, _, _ in
      let full = try await openSnapshot(chat, limit: 100)
      #expect(full.messages.map(\.id) == ["u0001", "a1", "u0002", "b1"])
      var pages: [[Bridge_V1_ChatMessage]] = []
      var cursor = ""
      repeat {
        let page = try await history(chat, before: cursor, limit: 1)
        pages.insert(page.messages, at: 0)
        cursor = page.before
        #expect(page.more == !cursor.isEmpty)
      } while !cursor.isEmpty && pages.count < 10
    #expect(pages.map(\.count) == [1, 1, 1, 1])
    #expect(pages.flatMap { $0 } == full.messages)
    }
  }

  /// parity-1-discover 00：分页切点落在 TaskCreate 调用与它的结果之间——结果行夹在两条消息之间，
  /// 不开消息，随更早一页连同调用一起重读：加载更早后创建的编号补上（06 的任务清单靠这条）。
  @Test func taskNumberSurvivesPageCutBetweenCallAndResult() async throws {
    let create: HcJSON = [
      "type": .string("assistant"), "uuid": .string("a-task"),
      "timestamp": .string("2026-11-20T13:00:02.000Z"), "isSidechain": false,
      "message": [
        "id": .string("m-task"), "role": .string("assistant"),
        "content": [[
          "type": .string("tool_use"), "id": .string("toolu_t1"), "name": .string("TaskCreate"),
          "input": ["subject": .string("加深色变量"), "description": .string("在 theme 里补一套深色 token")],
        ]],
      ],
    ]
    let result: HcJSON = [
      "type": .string("user"), "uuid": .string("r-task"),
      "timestamp": .string("2026-11-20T13:00:03.000Z"), "isSidechain": false,
      "message": [
        "role": .string("user"),
        "content": [[
          "type": .string("tool_result"), "tool_use_id": .string("toolu_t1"),
          "content": .string("Task #1 created successfully: 加深色变量"),
        ]],
      ],
    ]
    let lines = [
      base.userMsg("开工", "0001"),
      String(decoding: create.encoded(), as: UTF8.self),
      String(decoding: result.encoded(), as: UTF8.self),
      base.userMsg("第2句", "0002"),
      base.userMsg("第3句", "0003"),
    ]
    try await withChat(lines: lines) { chat, _, _ in
      // 最新一页 2 条：切点落在 TaskCreate 调用之后、它的结果之前
      let snap = try await openSnapshot(chat, limit: 2)
      #expect(Self.texts(snap.messages) == ["第2句", "第3句"])
      let older = try await history(chat, before: snap.before, limit: 10)
      #expect(!older.more)
      let tools = older.messages.flatMap(\.parts).compactMap {
        if case .tool(let call)? = $0.kind { return call }
        return nil
      }
      #expect(tools.map(\.task) == [
        .taskCreated(.with { $0.id = 1; $0.title = "加深色变量"; $0.description_p = "在 theme 里补一套深色 token" })
      ])
    }
  }

  /// 超大单行（base64 图片 / 长工具结果，远超 64KB 读块）跨块拼接：分页照常、内容完整。
  @Test func hugeSingleLineSpanningManyChunksPagesIntact() async throws {
    let big = String(repeating: "图", count: 400_000)  // ~1.2MB UTF-8
    let bigLine = #"{"type":"assistant","uuid":"big","timestamp":"2026-11-20T13:00:00.000Z","message":{"id":"msgBig","role":"assistant","content":[{"type":"text","text":"\#(big)"}]}}"#
    try await withChat(lines: [base.userMsg("第1句", "0001"), bigLine, base.userMsg("第2句", "0002")]) { chat, _, _ in
      let newest = try await history(chat, before: "", limit: 1)
      #expect(Self.texts(newest.messages) == ["第2句"])
      let middle = try await history(chat, before: newest.before, limit: 1)
      #expect(middle.messages.map(\.id) == ["big"])
      #expect(middle.messages.first?.parts.first?.text.count == big.count)
      let oldest = try await history(chat, before: middle.before, limit: 1)
      #expect(Self.texts(oldest.messages) == ["第1句"])
      #expect(!oldest.more)
    }
  }

  /// 会话切换（/clear）后同一条流上的新快照带新会话的游标：拿它翻历史有效，翻的是新会话。
  @Test func resetSnapshotCarriesCursorOfNewSession() async throws {
    try await withChat(lines: users(3)) { chat, claudeDir, _ in
      let newSession = "sess-new-\(UUID().uuidString.prefix(6))"
      let fresh = (1...4).map { base.userMsg("新\($0)", String(format: "%04d", 10 + $0)) }
      let resetSnap: Bridge_V1_ChatSnapshot? = try await chat.open(
        request: .init(message: .with { $0.terminal = "t1"; $0.limit = 2 }), options: base.options
      ) { stream in
        var snapshots = 0
        for try await event in stream.messages {
          guard case .snapshot(let snap) = event.kind else { continue }
          snapshots += 1
          if snapshots == 2 { return snap }
          try (fresh.joined(separator: "\n") + "\n").write(
            to: claudeDir.appendingPathComponent("projects/-Users-demo/\(newSession).jsonl"),
            atomically: true, encoding: .utf8
          )
          let pidJson: HcJSON = ["pid": .number(Double(base.pid)), "sessionId": .string(newSession)]
          try String(decoding: pidJson.encoded(), as: UTF8.self).write(
            to: claudeDir.appendingPathComponent("sessions/\(base.pid).json"), atomically: true, encoding: .utf8
          )
        }
        return nil
      }
      guard let resetSnap else {
        Issue.record("切换后应在同一条流上收到新快照")
        return
      }
      #expect(Self.texts(resetSnap.messages) == ["新3", "新4"])
      #expect(resetSnap.more)
      let page = try await history(chat, before: resetSnap.before, limit: 5)
      #expect(Self.texts(page.messages) == ["新1", "新2"])
      #expect(!page.more)
    }
  }
}
