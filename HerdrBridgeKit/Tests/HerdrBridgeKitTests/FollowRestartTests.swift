import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// stateless-bridge 04：Claude 重启（foreground.pid 变化）与会话文件未落盘的跟随。
/// 走 spec 唯一 seam（fake hc + 临时 claude 目录 + loopback gRPC），断言只落在流上。
@Suite
struct FollowRestartTests {

  let base = HcChatSourceTests()
  let cursor = PrivateCursorTests()
  let newPid: Int32 = 70_001

  func client<R: Sendable>(
    _ server: BridgeServer,
    _ body: (Bridge_V1_ChatService.Client<HTTP2ClientTransport.Posix>) async throws -> R
  ) async throws -> R {
    try await withGRPCClient(
      transport: .http2NIOPosix(
        target: .ipv4(host: server.host, port: server.port), transportSecurity: .plaintext
      )
    ) { grpc in try await body(Bridge_V1_ChatService.Client(wrapping: grpc)) }
  }

  /// 回归 2：一条流开着 → 终端 foreground.pid 变了（新 pid 文件指向新会话）→ 另一台设备 Open
  /// → 第一条流收到 reset + 新快照（旧实现只盯旧 pid 文件，流悄悄失效）。
  @Test func pidChangePushesResetAndFreshSnapshotToOpenStream() async throws {
    let trigger = FileManager.default.temporaryDirectory
      .appendingPathComponent("fg-trigger-\(UUID().uuidString)")
    let frames = FileManager.default.temporaryDirectory
      .appendingPathComponent("fg-frames-\(UUID().uuidString).ndjson")
    let frame: HcJSON = [
      "jsonrpc": "2.0", "method": "event", "params": [
        "seq": 101, "terminal": "t1", "type": "foreground",
        "data": ["pid": .number(Double(newPid)), "name": "claude", "cwd": "/tmp"],
      ],
    ]
    try (String(decoding: frame.encoded(), as: UTF8.self) + "\n").write(
      to: frames, atomically: true, encoding: .utf8
    )
    let env = ["FAKE_FRAMES": frames.path, "FAKE_FRAMES_WAIT_FILE": trigger.path]
    try await base.withServer(lines: [base.userMsg("旧会话", "0001")], hcEnv: env) { server, claudeDir, _ in
      try await client(server) { chat in
        let (readyStream, ready) = AsyncStream.makeStream(of: Void.self)
        try await withThrowingTaskGroup(of: [Bridge_V1_ChatEvent].self) { group in
          group.addTask {
            try await cursor.collect(chat, timeout: 10, ready: ready, until: { $0.count >= 3 })
          }
          for await _ in readyStream { break }
          // Claude 重启：新 pid 文件 + 新会话 jsonl，然后 hc 推 foreground.pid 变化
          let newSession = "sess-new-\(UUID().uuidString.prefix(6))"
          try (base.userMsg("新会话", "0002") + "\n").write(
            to: claudeDir.appendingPathComponent("projects/-Users-demo/\(newSession).jsonl"),
            atomically: true, encoding: .utf8
          )
          let pidJson: HcJSON = ["pid": .number(Double(newPid)), "sessionId": .string(newSession)]
          try String(decoding: pidJson.encoded(), as: UTF8.self).write(
            to: claudeDir.appendingPathComponent("sessions/\(newPid).json"), atomically: true, encoding: .utf8
          )
          FileManager.default.createFile(atPath: trigger.path, contents: nil)
          // 另一台设备 Open：拿到新会话快照（也证明 hc 表已更新）
          let (_, otherSink) = AsyncStream.makeStream(of: Void.self)
          var otherFirst: [Bridge_V1_ChatEvent] = []
          for _ in 0..<50 {
            otherFirst = try await cursor.collect(chat, timeout: 5, ready: otherSink, until: { _ in true })
            if otherFirst.map(PrivateCursorTests.describe) == ["snapshot[新会话]"] { break }
            try await Task.sleep(for: .milliseconds(50))
          }
          #expect(otherFirst.map(PrivateCursorTests.describe) == ["snapshot[新会话]"])
          var results: [[Bridge_V1_ChatEvent]] = []
          for try await events in group { results.append(events) }
          #expect(
            results.first?.map(PrivateCursorTests.describe)
              == ["snapshot[旧会话]", "reset", "snapshot[新会话]"]
          )
        }
      }
    }
  }

  /// 回归 4：会话文件不存在时 Open（空快照、流不关）→ 创建文件并写一行 → 流上收到 append。
  @Test func unwrittenSessionStartsPushingOnceFileAppears() async throws {
    try await base.withServer(lines: []) { server, claudeDir, sessionId in
      let jsonl = claudeDir.appendingPathComponent("projects/-Users-demo/\(sessionId).jsonl")
      try FileManager.default.removeItem(at: jsonl)
      try await client(server) { chat in
        let (readyStream, ready) = AsyncStream.makeStream(of: Void.self)
        try await withThrowingTaskGroup(of: [Bridge_V1_ChatEvent].self) { group in
          group.addTask {
            try await cursor.collect(chat, timeout: 8, ready: ready, until: { $0.count >= 2 })
          }
          for await _ in readyStream { break }
          try await Task.sleep(for: .milliseconds(150))
          try (base.userMsg("第一句", "0001") + "\n").write(to: jsonl, atomically: true, encoding: .utf8)
          var results: [[Bridge_V1_ChatEvent]] = []
          for try await events in group { results.append(events) }
          #expect(results.first?.map(PrivateCursorTests.describe) == ["snapshot[]", "append:第一句"])
        }
      }
    }
  }
}
