import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// stateless-bridge 03：每条 Open 流私有推送游标、查询无副作用。
/// 走 spec 唯一 seam（fake hc + 临时 claude 目录 + loopback gRPC），断言只落在流与响应上。
@Suite
struct PrivateCursorTests {

  let base = HcChatSourceTests()

  func assistantLine(msgId: String, uuid: String, text: String) -> String {
    let json: HcJSON = [
      "type": .string("assistant"), "uuid": .string(uuid),
      "timestamp": .string("2026-11-20T13:00:09.000Z"), "isSidechain": false,
      "message": [
        "id": .string(msgId), "role": .string("assistant"),
        "content": [["type": .string("text"), "text": .string(text)]],
      ],
    ]
    return String(decoding: json.encoded(), as: UTF8.self)
  }

  func shortOptions(_ seconds: Int64) -> CallOptions {
    var options = CallOptions.defaults
    options.timeout = .seconds(seconds)
    return options
  }

  /// 开一条 Open 流：首个快照到达后 ready.yield()，之后收集事件直到 stop 判真或流因超时结束。
  func collect(
    _ chat: Bridge_V1_ChatService.Client<HTTP2ClientTransport.Posix>,
    limit: Int32 = 0,
    timeout: Int64,
    ready: AsyncStream<Void>.Continuation,
    until stop: @escaping @Sendable ([Bridge_V1_ChatEvent]) -> Bool
  ) async throws -> [Bridge_V1_ChatEvent] {
    do {
      return try await chat.open(
        request: .init(message: .with { $0.terminal = "t1"; $0.limit = limit }),
        options: shortOptions(timeout)
      ) { stream in
        var collected: [Bridge_V1_ChatEvent] = []
        for try await event in stream.messages {
          collected.append(event)
          if collected.count == 1 { ready.yield() }
          if stop(collected) { return collected }
        }
        return collected
      }
    } catch let error as RPCError where error.code == .deadlineExceeded {
      return []
    }
  }

  static func appendedTexts(_ events: [Bridge_V1_ChatEvent]) -> [String] {
    events.compactMap {
      if case .append(let m) = $0.kind { return m.parts.first?.text }
      return nil
    }
  }

  /// 回归 1：两条 Open 流开着，往 jsonl 追加一行，在文件变化被处理前对其中一台发 History
  /// → 两条流都要收到这条新消息（旧实现 History 的 readAll 重置共享推送进度，增量被吞）。
  @Test func historyBeforeChangeIsProcessedDoesNotSwallowLiveAppend() async throws {
    let lines = [base.userMsg("第1句", "0001"), base.userMsg("第2句", "0002"), base.userMsg("第3句", "0003")]
    // 轮询拉长到 3s：History 必然抢在轮询处理这次变化之前
    try await base.withServer(lines: lines, pollInterval: .seconds(3)) { server, claudeDir, sessionId in
      try await withGRPCClient(
        transport: .http2NIOPosix(
          target: .ipv4(host: server.host, port: server.port), transportSecurity: .plaintext
        )
      ) { grpc in
        let chat = Bridge_V1_ChatService.Client(wrapping: grpc)
        let jsonl = claudeDir.appendingPathComponent("projects/-Users-demo/\(sessionId).jsonl")
        let (readyStream, ready) = AsyncStream.makeStream(of: Void.self)
        let gotAppend: @Sendable ([Bridge_V1_ChatEvent]) -> Bool = {
          Self.appendedTexts($0).contains("第4句")
        }
        try await withThrowingTaskGroup(of: [Bridge_V1_ChatEvent].self) { group in
          for _ in 0..<2 {
            group.addTask { try await self.collect(chat, timeout: 10, ready: ready, until: gotAppend) }
          }
          var readyCount = 0
          for await _ in readyStream {
            readyCount += 1
            if readyCount == 2 { break }
          }
          // 原子替换写入（绕开 vnode 监听，变化只能等下一次轮询处理）
          try (lines + [base.userMsg("第4句", "0004")]).joined(separator: "\n")
            .appending("\n").write(to: jsonl, atomically: true, encoding: .utf8)
          let page = try await chat.history(
            .with { $0.terminal = "t1"; $0.before = ""; $0.limit = 1 },
            options: base.options
          )
          #expect(page.messages.map { $0.parts.first?.text } == ["第4句"])
          var results: [[Bridge_V1_ChatEvent]] = []
          for try await events in group { results.append(events) }
          #expect(results.count == 2)
          for events in results {
            #expect(Self.appendedTexts(events) == ["第4句"], "流事件：\(events.map(\.kind))")
          }
        }
      }
    }
  }

  /// 回归 3：快速连续追加同一条助手消息的多行（两条流同时开着）→ 每条流上该消息最终都是
  /// 最新完整内容，且每个 update 的 id 都已在快照或此前的 append 里出现过。
  /// 旧实现在共享 actor 上逐 listener await 推送，并发的下一次 poll 插队 → 乱序/停在旧内容。
  @Test func rapidSameMessageLinesEndWithLatestFullContent() async throws {
    let lines = [base.userMsg("问", "0001")]
    try await base.withServer(lines: lines) { server, claudeDir, sessionId in
      try await withGRPCClient(
        transport: .http2NIOPosix(
          target: .ipv4(host: server.host, port: server.port), transportSecurity: .plaintext
        )
      ) { grpc in
        let chat = Bridge_V1_ChatService.Client(wrapping: grpc)
        let jsonl = claudeDir.appendingPathComponent("projects/-Users-demo/\(sessionId).jsonl")
        let total = 120
        let streams = 3
        let (readyStream, ready) = AsyncStream.makeStream(of: Void.self)
        let sawSentinel: @Sendable ([Bridge_V1_ChatEvent]) -> Bool = {
          Self.appendedTexts($0).contains("完")
        }
        try await withThrowingTaskGroup(of: [Bridge_V1_ChatEvent].self) { group in
          for _ in 0..<streams {
            group.addTask { try await self.collect(chat, timeout: 15, ready: ready, until: sawSentinel) }
          }
          var readyCount = 0
          for await _ in readyStream {
            readyCount += 1
            if readyCount == streams { break }
          }
          for i in 1...total {
            try base.append(
              assistantLine(msgId: "msg-1", uuid: "a\(i)", text: "片段\(i)") + "\n", to: jsonl
            )
            if i % 4 == 0 { try await Task.sleep(for: .milliseconds(1)) }
          }
          try await Task.sleep(for: .milliseconds(300))
          try base.append(base.userMsg("完", "0009") + "\n", to: jsonl)
          var all: [[Bridge_V1_ChatEvent]] = []
          for try await events in group { all.append(events) }
          #expect(all.count == streams)
          for events in all {
            #expect(!events.isEmpty, "流超时未收到哨兵")
            var known = Set<String>()
            var latest: [String: Int] = [:]
            for event in events {
              switch event.kind {
              case .snapshot(let s): s.messages.forEach { known.insert($0.id); latest[$0.id] = $0.parts.count }
              case .append(let m): known.insert(m.id); latest[m.id] = m.parts.count
              case .update(let m):
                #expect(known.contains(m.id), "未知 id 的 update：\(m.id)")
                latest[m.id] = m.parts.count
              default: break
              }
            }
            #expect(latest["a1"] == total, "最终片段数：\(String(describing: latest["a1"]))")
          }
        }
      }
    }
  }

  // MARK: - 私有游标的增量语义（原 TranscriptReaderTests / ChatHubTests 迁到 seam）

  func toolUseLine(uuid: String, toolUseId: String) -> String {
    let json: HcJSON = [
      "type": .string("assistant"), "uuid": .string(uuid),
      "timestamp": .string("2026-11-20T13:00:05.000Z"), "isSidechain": false,
      "message": [
        "id": .string("msg-tool"), "role": .string("assistant"),
        "content": [[
          "type": .string("tool_use"), "id": .string(toolUseId), "name": .string("Bash"),
          "input": ["command": .string("ls")],
        ]],
      ],
    ]
    return String(decoding: json.encoded(), as: UTF8.self)
  }

  func toolResultLine(toolUseId: String, preview: String) -> String {
    let json: HcJSON = [
      "type": .string("user"), "uuid": .string("ur-\(toolUseId)"),
      "timestamp": .string("2026-11-20T13:00:06.000Z"), "isSidechain": false,
      "message": [
        "role": .string("user"),
        "content": [[
          "type": .string("tool_result"), "tool_use_id": .string(toolUseId), "content": .string(preview),
        ]],
      ],
    ]
    return String(decoding: json.encoded(), as: UTF8.self)
  }

  static func describe(_ e: Bridge_V1_ChatEvent) -> String {
    switch e.kind {
    case .snapshot(let s): "snapshot[\(s.messages.map { $0.parts.first?.text ?? "" }.joined(separator: ","))]"
    case .reset: "reset"
    case .append(let m): "append:\(m.parts.first?.text ?? "")"
    case .update(let m): "update:\(m.id)"
    case .prompt: "prompt"
    case .resolved: "resolved"
    case nil: "nil"
    }
  }

  /// 开一条流：快照到后执行 drive(jsonl)，收集到 stop 判真为止。
  func driveOne(
    lines: [String],
    limit: Int32 = 0,
    drive: @escaping @Sendable (URL) async throws -> Void,
    until stop: @escaping @Sendable ([Bridge_V1_ChatEvent]) -> Bool
  ) async throws -> [Bridge_V1_ChatEvent] {
    try await base.withServer(lines: lines) { server, claudeDir, sessionId in
      try await withGRPCClient(
        transport: .http2NIOPosix(
          target: .ipv4(host: server.host, port: server.port), transportSecurity: .plaintext
        )
      ) { grpc in
        let chat = Bridge_V1_ChatService.Client(wrapping: grpc)
        let jsonl = claudeDir.appendingPathComponent("projects/-Users-demo/\(sessionId).jsonl")
        let (readyStream, ready) = AsyncStream.makeStream(of: Void.self)
        return try await withThrowingTaskGroup(of: [Bridge_V1_ChatEvent]?.self) { group in
          group.addTask { try await self.collect(chat, limit: limit, timeout: 8, ready: ready, until: stop) }
          group.addTask {
            for await _ in readyStream { break }
            try await drive(jsonl)
            return nil
          }
          var events: [Bridge_V1_ChatEvent] = []
          for try await result in group {
            if let result { events = result }
          }
          return events
        }
      }
    }
  }

  @Test func halfLineIsHeldUntilNewlineArrives() async throws {
    let full = base.userMsg("完整的一句", "0002") + "\n"
    let half = full.utf8.count / 2
    let events = try await driveOne(
      lines: [base.userMsg("在", "0001")],
      drive: { jsonl in
        try base.append(String(decoding: Array(full.utf8)[..<half], as: UTF8.self), to: jsonl)
        try await Task.sleep(for: .milliseconds(200))  // 期间多次轮询：半行不得推出
        try base.append(String(decoding: Array(full.utf8)[half...], as: UTF8.self), to: jsonl)
      },
      until: { $0.count >= 2 }
    )
    #expect(events.map(Self.describe) == ["snapshot[在]", "append:完整的一句"])
  }

  @Test func lateToolResultPushesUpdateOfToolMessage() async throws {
    let events = try await driveOne(
      lines: [base.userMsg("跑一下", "0001"), toolUseLine(uuid: "a-tool", toolUseId: "toolu_1")],
      drive: { jsonl in
        try base.append(self.toolResultLine(toolUseId: "toolu_1", preview: "迟到的结果") + "\n", to: jsonl)
      },
      until: { $0.count >= 2 }
    )
    #expect(events.map(Self.describe) == ["snapshot[跑一下,]", "update:a-tool"])
    guard case .update(let m) = events.last?.kind else { return }
    #expect(m.parts.first?.tool.result.preview == "迟到的结果")
  }

  @Test func truncatedRewritePushesResetThenFreshSnapshot() async throws {
    let events = try await driveOne(
      lines: [base.userMsg("第1句", "0001"), base.userMsg("第2句", "0002"), base.userMsg("第3句", "0003")],
      drive: { jsonl in
        try (base.userMsg("重写", "0004") + "\n").write(to: jsonl, atomically: true, encoding: .utf8)
      },
      until: { $0.count >= 3 }
    )
    #expect(events.map(Self.describe) == ["snapshot[第1句,第2句,第3句]", "reset", "snapshot[重写]"])
  }

  /// 另一台设备打开再关掉同一个会话，不影响这一条流的实时推送。
  @Test func otherStreamClosingDoesNotAffectThisStream() async throws {
    try await base.withServer(lines: [base.userMsg("在", "0001")]) { server, claudeDir, sessionId in
      try await withGRPCClient(
        transport: .http2NIOPosix(
          target: .ipv4(host: server.host, port: server.port), transportSecurity: .plaintext
        )
      ) { grpc in
        let chat = Bridge_V1_ChatService.Client(wrapping: grpc)
        let jsonl = claudeDir.appendingPathComponent("projects/-Users-demo/\(sessionId).jsonl")
        let (readyStream, ready) = AsyncStream.makeStream(of: Void.self)
        try await withThrowingTaskGroup(of: [Bridge_V1_ChatEvent].self) { group in
          group.addTask {
            try await self.collect(chat, timeout: 8, ready: ready, until: { Self.appendedTexts($0) == ["新"] })
          }
          for await _ in readyStream { break }
          // 第二台：打开拿到快照就走
          let (otherReady, otherSink) = AsyncStream.makeStream(of: Void.self)
          _ = try await self.collect(chat, timeout: 8, ready: otherSink, until: { _ in true })
          otherSink.finish()
          for await _ in otherReady { break }
          try await Task.sleep(for: .milliseconds(100))
          try base.append(base.userMsg("新", "0002") + "\n", to: jsonl)
          var results: [[Bridge_V1_ChatEvent]] = []
          for try await events in group { results.append(events) }
          #expect(results.first.map { Self.appendedTexts($0) } == ["新"])
        }
      }
    }
  }
}

