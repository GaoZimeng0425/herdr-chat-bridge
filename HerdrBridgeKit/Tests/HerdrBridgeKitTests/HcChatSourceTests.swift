import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// HcChatSource 读路径集成——fake hc 子进程 + 临时 claude 目录驱动真
/// resolver/reader/投影链路，经 loopback gRPC 验 OpenProjected / HistoryProjected 契约与写路径错误码。
@Suite
struct HcChatSourceTests {

  static let fakeHcPath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures/fake_hc.py")
    .path

  let pid: Int32 = 60_233

  var options: CallOptions {
    var options = CallOptions.defaults
    options.timeout = .seconds(15)
    return options
  }

  func userMsg(_ text: String, _ n: String) -> String {
    let json: HcJSON = [
      "type": .string("user"), "uuid": .string("u\(n)"),
      "timestamp": .string("2026-11-20T13:00:0\(n.suffix(1)).000Z"), "isSidechain": false,
      "message": ["role": .string("user"), "content": .string(text)],
    ]
    return String(decoding: json.encoded(), as: UTF8.self)
  }

  func makeWorld(lines: [String]) throws -> (claudeDir: URL, sessionId: String) {
    let claudeDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("chatsrc-\(UUID().uuidString)")
    let sessionId = "sess-\(UUID().uuidString.prefix(8))"
    try FileManager.default.createDirectory(
      at: claudeDir.appendingPathComponent("sessions"), withIntermediateDirectories: true
    )
    try FileManager.default.createDirectory(
      at: claudeDir.appendingPathComponent("projects/-Users-demo"), withIntermediateDirectories: true
    )
    let pidJson: HcJSON = ["pid": .number(Double(pid)), "sessionId": .string(sessionId)]
    try String(decoding: pidJson.encoded(), as: UTF8.self).write(
      to: claudeDir.appendingPathComponent("sessions/\(pid).json"), atomically: true, encoding: .utf8
    )
    try (lines.joined(separator: "\n") + "\n").write(
      to: claudeDir.appendingPathComponent("projects/-Users-demo/\(sessionId).jsonl"),
      atomically: true, encoding: .utf8
    )
    return (claudeDir, sessionId)
  }

  /// fake hc 快照里的 agent 终端（status 上报 + foreground.pid 指向测试 pid）。
  func agentTerm(_ address: String) -> HcJSON {
    .object([
      "address": .string(address), "state": .string("live"),
      "status": .object(["app": .string("claude-code"), "state": .string("idle")]),
      "status_ms": .number(1000), "turn": .number(1), "title": .string("题"),
      "labels": .object([:]),
      "foreground": .object(["pid": .number(Double(pid)), "name": .string("claude"), "cwd": .string("/tmp")]),
    ])
  }

  func plainTerm(_ address: String) -> HcJSON {
    .object([
      "address": .string(address), "state": .string("live"),
      "status": nil, "status_ms": nil, "turn": .number(0), "title": .string(""),
    ])
  }

  func append(_ text: String, to url: URL) throws {
    let handle = try FileHandle(forWritingTo: url)
    defer { try? handle.close() }
    _ = try handle.seekToEnd()
    try handle.write(contentsOf: Data(text.utf8))
  }

  /// 整串里各条的文字（用户气泡取原文；这里的会话只有用户行）。
  func texts(_ entries: [Bridge_V1_ProjectedEntry]) -> [String] {
    entries.map { entry in
      switch entry.kind {
      case .user(let user): user.text
      case .assistant(let ai): ai.parts.first?.text ?? ""
      default: ""
      }
    }
  }

  /// 开一条 OpenProjected 流，把事件收进序列直到流结束（这里由客户端超时收尾）；首条整串到达后执行 afterList。
  /// 流怎么结束不重要，所以超时不算错，已收到的事件照常交回。
  func openAndCollect(
    _ chat: Bridge_V1_ChatService.Client<HTTP2ClientTransport.Posix>,
    timeout: Duration,
    afterList: @escaping @Sendable () async throws -> Void
  ) async -> [Bridge_V1_ProjectedEvent] {
    let (events, sink) = AsyncStream.makeStream(of: Bridge_V1_ProjectedEvent.self)
    let reading = Task {
      var options = CallOptions.defaults
      options.timeout = timeout
      do {
        try await chat.openProjected(request: .init(message: .with { $0.terminal = "t1" }), options: options) { stream in
          for try await event in stream.messages {
            sink.yield(event)
            if case .list = event.kind { try await afterList() }
          }
        }
      } catch {
        // 超时、取消都走这里：流到此为止
      }
      sink.finish()
    }
    var collected: [Bridge_V1_ProjectedEvent] = []
    for await event in events { collected.append(event) }
    _ = await reading.result
    return collected
  }

  /// 票 08：定时看文件删掉之后，打开会话只出一次整串——之后会话文件再长（Mods 没报），这条流上也不再有内容事件。
  @Test func fileGrowthAfterOpenIsNotPushed() async throws {
    try await withServer(lines: [userMsg("第1句", "0001"), userMsg("第2句", "0002")]) { server, claudeDir, sessionId in
      try await withGRPCClient(
        transport: .http2NIOPosix(
          target: .ipv4(host: server.host, port: server.port), transportSecurity: .plaintext
        )
      ) { grpc in
        let chat = Bridge_V1_ChatService.Client(wrapping: grpc)
        let jsonl = claudeDir.appendingPathComponent("projects/-Users-demo/\(sessionId).jsonl")
        let events = await self.openAndCollect(chat, timeout: .seconds(2)) {
          try self.append(self.userMsg("第3句", "0003") + "\n", to: jsonl)
        }
        // 留足时间：原先每 40ms 看一次文件，2 秒内早该推上来了
        #expect(events.count == 1, "流上的事件：\(events.map(\.kind))")
        guard case .list(let list) = events.first?.kind else {
          Issue.record("首条应为整串，实际：\(String(describing: events.first))")
          return
        }
        #expect(self.texts(list.entries) == ["第1句", "第2句"])
        // 重新打开才看得到新的一句
        let reopened = await self.openAndCollect(chat, timeout: .seconds(2)) {}
        guard case .list(let fresh) = reopened.first?.kind else {
          Issue.record("重开的首条应为整串，实际：\(String(describing: reopened.first))")
          return
        }
        #expect(self.texts(fresh.entries) == ["第1句", "第2句", "第3句"])
      }
    }
  }

  /// 票 08 / 10：`/clear`、`/resume` 之后，开着的流靠 Mods 为新会话的上报（或 hc 表变化时读到的进程文件）
  /// 才以 `session_switched` 结束（ModsSessionSwitchTests）；两样都没有时不会自己发现——没有定时器，
  /// 重新打开才看到新会话。
  @Test func sessionSwitchIsOnlySeenOnReopen() async throws {
    try await withServer(
      lines: [userMsg("旧1", "0001"), userMsg("旧2", "0002")]
    ) { server, claudeDir, oldSessionId in
      try await withGRPCClient(
        transport: .http2NIOPosix(
          target: .ipv4(host: server.host, port: server.port), transportSecurity: .plaintext
        )
      ) { grpc in
        let chat = Bridge_V1_ChatService.Client(wrapping: grpc)
        let newSessionId = "sess-\(UUID().uuidString.prefix(8))"
        let events = await self.openAndCollect(chat, timeout: .seconds(2)) {
          // 新会话文件 + pid 文件指到它（/clear 语义）
          try (self.userMsg("新1", "0003") + "\n").write(
            to: claudeDir.appendingPathComponent("projects/-Users-demo/\(newSessionId).jsonl"),
            atomically: true, encoding: .utf8
          )
          let pidJson: HcJSON = ["pid": .number(Double(self.pid)), "sessionId": .string(newSessionId)]
          try String(decoding: pidJson.encoded(), as: UTF8.self).write(
            to: claudeDir.appendingPathComponent("sessions/\(self.pid).json"),
            atomically: true, encoding: .utf8
          )
        }
        // 留足时间：原先每 60ms 看一次会话位置，2 秒内早该 reset 了
        #expect(events.count == 1, "流上的事件：\(events.map(\.kind))")
        guard case .list(let list) = events.first?.kind else {
          Issue.record("首条应为整串，实际：\(String(describing: events.first))")
          return
        }
        #expect(self.texts(list.entries) == ["旧1", "旧2"])
        let reopened = await self.openAndCollect(chat, timeout: .seconds(2)) {}
        guard case .list(let fresh) = reopened.first?.kind else {
          Issue.record("重开的首条应为整串，实际：\(String(describing: reopened.first))")
          return
        }
        #expect(self.texts(fresh.entries) == ["新1"])
      }
    }
  }

  /// 起全套：fake hc + HcChatSource(临时 claudeDir) + BridgeServer。
  /// hcEnv 额外编排 fake hc 行为（FAKE_REQ_LOG / FAKE_FAIL_METHODS 等）。
  func withServer<R: Sendable>(
    extraTerminals: [HcJSON] = [],
    lines: [String],
    hcEnv: [String: String] = [:],
    _ body: (BridgeServer, URL, String) async throws -> R
  ) async throws -> R {
    try await withSources(extraTerminals: extraTerminals, lines: lines, hcEnv: hcEnv) { server, claudeDir, sessionId, _, _ in
      try await body(server, claudeDir, sessionId)
    }
  }

  /// 同 withServer，并把两个数据源也交给 body——要断言「客户端取消流后服务端资源被清理」的测试用。
  /// makeLive：实时会话台怎么造（mods-live-channel 02；nil = 默认的一台）；followLive = 把它挂上 hc 的变化
  /// （暂存的上报重试、终端没了的条目清理都靠它，生产里 BridgeRuntime 同样挂）。
  func withSources<R: Sendable>(
    extraTerminals: [HcJSON] = [],
    lines: [String],
    hcEnv: [String: String] = [:],
    makeLive: ((HcClient, URL) -> LiveSessions)? = nil,
    followLive: Bool = false,
    compactionTailWaits: [Duration] = CompactionTailReader.defaultWaits,
    switchLimit: Duration = HcChatSource.defaultSwitchLimit,
    _ body: (BridgeServer, URL, String, HcChatSource, HcAgentSource) async throws -> R
  ) async throws -> R {
    let (claudeDir, sessionId) = try makeWorld(lines: lines)
    let snapshot: HcJSON = ["seq": .number(100), "terminals": .array([agentTerm("t1")] + extraTerminals)]
    let hcClient = HcClient(options: .init(
      command: ["/usr/bin/python3", Self.fakeHcPath],
      env: ProcessInfo.processInfo.environment
        .merging(["FAKE_SNAPSHOT": String(decoding: snapshot.encoded(), as: UTF8.self)]) { _, new in new }
        .merging(hcEnv) { _, new in new },
      heartbeatTimeout: .seconds(10),
      requestTimeout: .seconds(2)
    ))
    let source = HcChatSource(
      hc: hcClient, options: .init(claudeDir: claudeDir, compactionTailWaits: compactionTailWaits),
      live: makeLive?(hcClient, claudeDir), switchLimit: switchLimit)
    // 卡片与会话流用同一台实时会话台（生产里 BridgeRuntime 就是这么接的）
    let live = await source.live
    let agents = HcAgentSource(
      hc: hcClient,
      adapters: .claudeOnly(hc: hcClient, options: .init(claudeDir: claudeDir), live: live))
    await live.setOnFactsChange { [agents] in await agents.refresh(terminal: $0) }
    await agents.start()
    var dropLiveFollow: (@Sendable () async -> Void)?
    if followLive { dropLiveFollow = await source.live.follow() }
    let server = try await BridgeServer.start(agents: agents, chat: source)
    do {
      let result = try await body(server, claudeDir, sessionId, source, agents)
      server.stop()
      if let drop = dropLiveFollow { await drop() }
      await agents.stop()
      return result
    } catch {
      server.stop()
      if let drop = dropLiveFollow { await drop() }
      await agents.stop()
      throw error
    }
  }

  @Test func agentWithoutTranscriptOpensEmptySession() async throws {
    // jsonl 未落盘（claude 刚起没说过话）：空会话页而非 NOT_FOUND（对齐 bun page=null → messages []）
    try await withServer(lines: []) { server, claudeDir, sessionId in
      // 删掉 jsonl 模拟未落盘（保留 pid 文件 → sessionId 在）
      try? FileManager.default.removeItem(
        at: claudeDir.appendingPathComponent("projects/-Users-demo/\(sessionId).jsonl")
      )
      try await withGRPCClient(
        transport: .http2NIOPosix(
          target: .ipv4(host: server.host, port: server.port),
          transportSecurity: .plaintext
        )
      ) { grpc in
        let chat = Bridge_V1_ChatService.Client(wrapping: grpc)
        let first: Bridge_V1_ProjectedEvent? = try await chat.openProjected(
          request: .init(message: .with { $0.terminal = "t1" }), options: options
        ) { stream in
          var found: Bridge_V1_ProjectedEvent?
          for try await event in stream.messages {
            found = event
            break
          }
          return found
        }
        guard case .list(let list) = first?.kind else {
          Issue.record("应为空整串，实际：\(String(describing: first))")
          return
        }
        #expect(list.entries.isEmpty)
        #expect(!list.more)
      }
    }
  }

  @Test func openErrorsDistinguishUnknownFromNonAgent() async throws {
    try await withServer(
      extraTerminals: [plainTerm("t9")],
      lines: [userMsg("在", "0001")]
    ) { server, _, _ in
      try await withGRPCClient(
        transport: .http2NIOPosix(
          target: .ipv4(host: server.host, port: server.port),
          transportSecurity: .plaintext
        )
      ) { grpc in
        let chat = Bridge_V1_ChatService.Client(wrapping: grpc)
        // 未知终端 → NOT_FOUND（bun no_such_terminal）
        do {
          _ = try await chat.openProjected(
            request: .init(message: .with { $0.terminal = "nope" }), options: options
          ) { stream in
            for try await _ in stream.messages {}  // 服务端拒 → 首次读消息时抛
          }
          Issue.record("nope 应返回 NOT_FOUND")
        } catch let error as RPCError {
          #expect(error.code == .notFound)
        }
        // 终端在但无 status（非 agent）→ FAILED_PRECONDITION（bun not_an_agent）
        do {
          _ = try await chat.openProjected(
            request: .init(message: .with { $0.terminal = "t9" }), options: options
          ) { stream in
            for try await _ in stream.messages {}
          }
          Issue.record("t9 应返回 FAILED_PRECONDITION")
        } catch let error as RPCError {
          #expect(error.code == .failedPrecondition)
          #expect(error.message.contains("not_an_agent"))
        }
      }
    }
  }

  // MARK: - 写路径（04 票：透传 hc + 错误码）

  /// fake hc 请求账本 → [{method, params}]（透传断言用）。
  func readReqLog(_ url: URL) throws -> [[String: Any]] {
    let content = try String(contentsOf: url, encoding: .utf8)
    return content.split(separator: "\n").compactMap {
      try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
    }
  }

  func expectCode(
    _ code: RPCError.Code, _ label: String,
    messagePrefix: String? = nil,
    _ call: () async throws -> Void
  ) async {
    do {
      try await call()
      Issue.record("\(label) 应返回 \(code)")
    } catch let error as RPCError {
      #expect(error.code == code, "\(label): \(error)")
      // 合并档（UNAVAILABLE）靠 message 前缀区分方法来源——钉住防止将来三个前缀被改成同一个
      if let prefix = messagePrefix {
        #expect(error.message.hasPrefix(prefix), "\(label) message 应以 \(prefix) 开头：\(error.message)")
      }
    } catch {
      Issue.record("\(label) 应抛 RPCError\(code)，实际：\(error)")
    }
  }

  @Test func sendInterruptPassthroughToHc() async throws {
    let reqLog = FileManager.default.temporaryDirectory
      .appendingPathComponent("reqlog-\(UUID().uuidString).jsonl")
    try await withServer(
      lines: [userMsg("在", "0001")],
      hcEnv: ["FAKE_REQ_LOG": reqLog.path]
    ) { server, _, _ in
      try await withGRPCClient(
        transport: .http2NIOPosix(
          target: .ipv4(host: server.host, port: server.port),
          transportSecurity: .plaintext
        )
      ) { grpc in
        let chat = Bridge_V1_ChatService.Client(wrapping: grpc)
        _ = try await chat.send(
          .with { $0.terminal = "t1"; $0.text = "写路径第一条" }, options: options
        )
        _ = try await chat.interrupt(.with { $0.terminal = "t1" }, options: options)
      }
      // 两个请求都原样落到 hc（method + 参数形状逐字段对拍）；确认卡作答不再发按键（10 票）
      let entries = try self.readReqLog(reqLog)
      #expect(entries.count == 2)
      #expect(entries.map { $0["method"] as? String } == ["terminal.send", "terminal.interrupt"])
      for entry in entries {
        let params = entry["params"] as? [String: Any]
        #expect(params?["terminal"] as? String == "t1")
      }
      let sendParams = entries.first?["params"] as? [String: Any]
      #expect(sendParams?["text"] as? String == "写路径第一条")
    }
  }

  @Test func writeErrorsMapToStatusCodes() async throws {
    // send/interrupt × 三种拒绝：未知终端 → NOT_FOUND；非 agent → FAILED_PRECONDITION；hc 报错 → UNAVAILABLE
    try await withServer(
      extraTerminals: [plainTerm("t9")],
      lines: [userMsg("在", "0001")],
      hcEnv: ["FAKE_FAIL_METHODS": "terminal.send,terminal.interrupt"]
    ) { server, _, _ in
      try await withGRPCClient(
        transport: .http2NIOPosix(
          target: .ipv4(host: server.host, port: server.port),
          transportSecurity: .plaintext
        )
      ) { grpc in
        let chat = Bridge_V1_ChatService.Client(wrapping: grpc)
        for terminal in ["nope", "t9"] {
          let expected: RPCError.Code = terminal == "nope" ? .notFound : .failedPrecondition
          await self.expectCode(expected, "send \(terminal)") {
            _ = try await chat.send(.with { $0.terminal = terminal; $0.text = "x" }, options: self.options)
          }
          await self.expectCode(expected, "interrupt \(terminal)") {
            _ = try await chat.interrupt(.with { $0.terminal = terminal }, options: self.options)
          }
          // 作答不查终端表：终端没了它的确认也已结束 → 「已被处理」（10 票）
          await self.expectCode(.aborted, "answerPrompt \(terminal)") {
            _ = try await chat.answerPrompt(
              .with { $0.terminal = terminal; $0.requestID = "r1"; $0.permission = .with { $0.allow = true } },
              options: self.options
            )
          }
        }
        // hc 报错档：UNAVAILABLE + message 前缀带方法来源（合并档的区分手段）
        await self.expectCode(.unavailable, "send t1", messagePrefix: "hc send") {
          _ = try await chat.send(.with { $0.terminal = "t1"; $0.text = "x" }, options: self.options)
        }
        await self.expectCode(.unavailable, "interrupt t1", messagePrefix: "hc interrupt") {
          _ = try await chat.interrupt(.with { $0.terminal = "t1" }, options: self.options)
        }
      }
    }
  }

  @Test func labelErrorsDistinguishUnknownFromNonAgent() async throws {
    try await withServer(
      extraTerminals: [plainTerm("t9")],
      lines: [userMsg("在", "0001")]
    ) { server, _, _ in
      try await withGRPCClient(
        transport: .http2NIOPosix(
          target: .ipv4(host: server.host, port: server.port),
          transportSecurity: .plaintext
        )
      ) { grpc in
        let agents = Bridge_V1_AgentsService.Client(wrapping: grpc)
        await self.expectCode(.notFound, "label nope") {
          _ = try await agents.label(
            .with { $0.terminal = "nope"; $0.labels = ["herdr.seen": "1"] }, options: self.options
          )
        }
        await self.expectCode(.failedPrecondition, "label t9") {
          _ = try await agents.label(
            .with { $0.terminal = "t9"; $0.labels = ["herdr.seen": "1"] }, options: self.options
          )
        }
      }
    }
  }

  @Test func pidFileWithTrailingResidueStillOpensRealSession() async throws {
    // 13 票：Claude 原地覆写 pid 文件、新内容比旧的短 → 合法 JSON 后残留一个 `}`（2026-11-23 实测）。
    // 严格解析会把它当无会话，手机显示「空会话」；应照常拿到真整串，往上翻页也照常。
    try await withServer(
      lines: [userMsg("第1句", "0001"), userMsg("第2句", "0002")]
    ) { server, claudeDir, sessionId in
      let pidJson: HcJSON = ["pid": .number(Double(pid)), "sessionId": .string(sessionId)]
      try (String(decoding: pidJson.encoded(), as: UTF8.self) + "}").write(
        to: claudeDir.appendingPathComponent("sessions/\(pid).json"), atomically: true, encoding: .utf8
      )
      try await withGRPCClient(
        transport: .http2NIOPosix(
          target: .ipv4(host: server.host, port: server.port),
          transportSecurity: .plaintext
        )
      ) { grpc in
        let chat = Bridge_V1_ChatService.Client(wrapping: grpc)
        let (list, page) = try await chat.openProjected(
          request: .init(message: .with { $0.terminal = "t1"; $0.limit = 1 }), options: options
        ) { stream -> (Bridge_V1_ProjectedList?, Bridge_V1_ProjectedHistoryReply?) in
          for try await event in stream.messages {
            guard case .list(let list) = event.kind, let oldest = list.entries.first else { return (nil, nil) }
            // 翻页取自开着的流常驻的整投影：在流开着时翻
            let page = try await chat.historyProjected(
              .with { $0.terminal = "t1"; $0.beforeID = oldest.id; $0.limit = 10 }, options: self.options)
            return (list, page)
          }
          return (nil, nil)
        }
        guard let list else {
          Issue.record("首条应为非空整串")
          return
        }
        #expect(self.texts(list.entries) == ["第2句"])
        #expect(list.more)
        #expect(page.map { self.texts($0.entries) } == ["第1句"])
        #expect(page?.more == false)
      }
    }
  }
}
