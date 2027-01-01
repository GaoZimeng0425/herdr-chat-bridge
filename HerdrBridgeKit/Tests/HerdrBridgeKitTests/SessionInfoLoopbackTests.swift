import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// session-info 02 主缝：fake hc + 临时 claude 目录里的会话文件 → 真实 gRPC 客户端收到的 SessionInfo。
/// 口径见 proto SessionInfoReply：起点 = 第一条带 timestamp 的记录；缓存命中两数 = 主线助手回复 usage
/// 按 message.id 去重后的累计；权限模式 = 最近一条 permission-mode 记录；技能 = Skill 调用去重按首次出现。
@Suite
struct SessionInfoLoopbackTests {

  let base = HcChatSourceTests()

  typealias Chat = Bridge_V1_ChatService.Client<HTTP2ClientTransport.Posix>

  func line(_ json: HcJSON) -> String {
    String(decoding: json.encoded(), as: UTF8.self)
  }

  func permissionMode(_ mode: String) -> String {
    line(["type": "permission-mode", "permissionMode": .string(mode), "sessionId": "s"])
  }

  func usage(input: Int, creation: Int, read: Int) -> HcJSON {
    [
      "input_tokens": .number(Double(input)), "output_tokens": 7,
      "cache_creation_input_tokens": .number(Double(creation)),
      "cache_read_input_tokens": .number(Double(read)),
    ]
  }

  /// 一行助手记录：content 里可带 Skill 调用；sidechain 可选。
  func assistant(
    id: String, uuid: String, usage: HcJSON, skill: String? = nil, sidechain: Bool = false
  ) -> String {
    var content: [HcJSON] = [["type": "text", "text": "好"]]
    if let skill {
      content = [[
        "type": "tool_use", "id": .string("tu-\(uuid)"), "name": "Skill",
        "input": ["skill": .string(skill)],
      ]]
    }
    return line([
      "type": "assistant", "uuid": .string(uuid), "isSidechain": .bool(sidechain),
      "timestamp": "2026-11-20T13:05:00.000Z",
      "message": [
        "id": .string(id), "role": "assistant", "model": "claude-opus-5-5",
        "content": .array(content), "usage": usage,
      ],
    ])
  }

  func withChat(lines: [String], _ body: @Sendable (Chat) async throws -> Void) async throws {
    try await base.withServer(lines: lines) { server, _, _ in
      try await withGRPCClient(
        transport: .http2NIOPosix(
          target: .ipv4(host: server.host, port: server.port), transportSecurity: .plaintext
        )
      ) { grpc in
        try await body(Bridge_V1_ChatService.Client(wrapping: grpc))
      }
    }
  }

  func info(_ chat: Chat, terminal: String = "t1") async throws -> Bridge_V1_SessionInfoReply {
    try await chat.sessionInfo(.with { $0.terminal = terminal }, options: base.options)
  }

  @Test func replyCarriesStartCacheTotalsPermissionModeAndSkills() async throws {
    let lines = [
      // 真实会话文件开头几行没有 timestamp：起点取第一条带 timestamp 的
      line(["type": "mode", "mode": "normal", "sessionId": "s"]),
      permissionMode("default"),
      base.userMsg("开工", "0001"),
      // 同一回复写成两行（文本块 + 工具块），usage 只算一次
      assistant(id: "msg-1", uuid: "a1", usage: usage(input: 10, creation: 100, read: 0)),
      assistant(id: "msg-1", uuid: "a2", usage: usage(input: 10, creation: 100, read: 0), skill: "tdd"),
      assistant(id: "msg-2", uuid: "a3", usage: usage(input: 5, creation: 20, read: 900), skill: "grilling"),
      assistant(id: "msg-3", uuid: "a4", usage: usage(input: 1, creation: 0, read: 0), skill: "tdd"),
      // sidechain 不算进主线
      assistant(id: "msg-side", uuid: "a5", usage: usage(input: 50_000, creation: 0, read: 50_000),
                skill: "sidechain-only", sidechain: true),
      permissionMode("bypassPermissions"),
      "{坏行",
    ]
    try await withChat(lines: lines) { chat in
      let reply = try await info(chat)
      #expect(reply.startedAtMs == 1_795_179_601_000)  // 2026-11-20T13:00:01Z
      #expect(reply.inputTokens == 110 + 925 + 1)
      #expect(reply.cacheReadTokens == 900)
      #expect(reply.permissionMode == "bypassPermissions")
      #expect(reply.skills == ["tdd", "grilling"])
    }
  }

  /// 第二次取只续读新追加的部分（增量）：追加的回复、技能、权限模式都算进去，之前的不重复计；
  /// 文件被截短重写（偏移越界）则从头重算。
  @Test func laterRequestSeesAppendedLinesAndRewrittenFile() async throws {
    try await base.withServer(lines: [
      base.userMsg("开工", "0001"),
      assistant(id: "msg-1", uuid: "a1", usage: usage(input: 10, creation: 100, read: 0), skill: "tdd"),
    ]) { server, claudeDir, sessionId in
      let jsonl = claudeDir.appendingPathComponent("projects/-Users-demo/\(sessionId).jsonl")
      try await withGRPCClient(
        transport: .http2NIOPosix(
          target: .ipv4(host: server.host, port: server.port), transportSecurity: .plaintext
        )
      ) { grpc in
        let chat = Bridge_V1_ChatService.Client(wrapping: grpc)
        let first = try await info(chat)
        #expect(first.inputTokens == 110)
        #expect(first.skills == ["tdd"])

        let handle = try FileHandle(forWritingTo: jsonl)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(([
          assistant(id: "msg-1", uuid: "a1b", usage: usage(input: 10, creation: 100, read: 0)),
          assistant(id: "msg-2", uuid: "a2", usage: usage(input: 2, creation: 0, read: 40), skill: "grilling"),
          permissionMode("plan"),
        ].joined(separator: "\n") + "\n").utf8))
        try handle.close()
        let second = try await info(chat)
        #expect(second.inputTokens == 110 + 42)
        #expect(second.cacheReadTokens == 40)
        #expect(second.skills == ["tdd", "grilling"])
        #expect(second.permissionMode == "plan")
        #expect(second.startedAtMs == first.startedAtMs)

        try (base.userMsg("重来", "0002") + "\n").write(to: jsonl, atomically: true, encoding: .utf8)
        let rewritten = try await info(chat)
        #expect(rewritten.inputTokens == 0)
        #expect(rewritten.skills.isEmpty)
        #expect(rewritten.permissionMode.isEmpty)
        #expect(rewritten.startedAtMs == 1_795_179_602_000)
      }
    }
  }

  @Test func unknownTerminalIsNotFound() async throws {
    try await withChat(lines: [base.userMsg("开工", "0001")]) { chat in
      do {
        _ = try await info(chat, terminal: "nope")
        Issue.record("未知终端应 NOT_FOUND")
      } catch let error as RPCError {
        #expect(error.code == .notFound)
      }
    }
  }

  @Test func sessionWithoutRecordsReplysEmpty() async throws {
    try await withChat(lines: [line(["type": "mode", "mode": "normal"])]) { chat in
      let reply = try await info(chat)
      #expect(reply == Bridge_V1_SessionInfoReply())
    }
  }

  /// 一行主线助手回复，带缓存写入的时长档。
  func cached(id: String, at ts: String, output: Int, read: Int, hour: Int = 0, fiveMinutes: Int = 0) -> String {
    line([
      "type": "assistant", "uuid": .string("u-\(id)-\(output)"), "isSidechain": false, "timestamp": .string(ts),
      "message": [
        "id": .string(id), "role": "assistant", "model": "claude-opus-5-5", "content": [],
        "usage": [
          "input_tokens": 1, "output_tokens": .number(Double(output)),
          "cache_creation_input_tokens": .number(Double(hour + fiveMinutes)),
          "cache_read_input_tokens": .number(Double(read)),
          "cache_creation": [
            "ephemeral_1h_input_tokens": .number(Double(hour)),
            "ephemeral_5m_input_tokens": .number(Double(fiveMinutes)),
          ],
        ],
      ],
    ])
  }

  /// 输出累计（同一回复的多行取最大）、压缩次数、缓存到期 = 最近一条用到缓存的回复 + 最近一次写缓存的时长档
  /// （只读不写的回复也会续期，时长档沿用上一次的）。
  @Test func replyCarriesOutputCompactionsAndCacheExpiry() async throws {
    let compact = line([
      "type": "system", "subtype": "compact_boundary", "uuid": "c1", "timestamp": "2026-11-20T13:04:00.000Z",
    ])
    let other = line(["type": "system", "subtype": "turn_duration", "timestamp": "2026-11-20T13:04:01.000Z"])
    let synthetic = line([
      "type": "assistant", "uuid": "syn", "timestamp": "2026-11-20T14:00:00.000Z",
      "message": ["id": "syn", "role": "assistant", "model": "<synthetic>", "content": [],
                  "usage": ["input_tokens": 0, "output_tokens": 0, "cache_read_input_tokens": 0]],
    ])
    try await withChat(lines: [
      base.userMsg("开工", "0001"),
      cached(id: "m0", at: "2026-11-20T13:01:00.000Z", output: 5, read: 0, fiveMinutes: 10),
      cached(id: "m1", at: "2026-11-20T13:02:00.000Z", output: 3, read: 0, hour: 10),
      cached(id: "m1", at: "2026-11-20T13:02:01.000Z", output: 40, read: 0, hour: 10),
      compact, other,
      cached(id: "m2", at: "2026-11-20T13:05:00.000Z", output: 7, read: 90),
      compact, synthetic,
    ]) { chat in
      let reply = try await info(chat)
      #expect(reply.outputTokens == 52)
      #expect(reply.compactions == 2)
      #expect(reply.cacheExpiresAtMs == 1_795_179_900_000 + 3_600_000)  // 13:05 + 1 小时
    }
  }

  @Test func cacheExpiryIsUnknownWithoutCacheWrites() async throws {
    try await withChat(lines: [
      base.userMsg("开工", "0001"),
      cached(id: "m1", at: "2026-11-20T13:02:00.000Z", output: 3, read: 0),
    ]) { chat in
      let reply = try await info(chat)
      #expect(reply.cacheExpiresAtMs == 0)
    }
  }
}
