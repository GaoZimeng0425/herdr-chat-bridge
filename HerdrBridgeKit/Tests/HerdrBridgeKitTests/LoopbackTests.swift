import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
import HerdrBridgeKit
import HerdrBridgeKitProto
import SwiftProtobuf
import Testing

/// loopback 契约测试——整个迁移的最高测试 seam（对齐 WS 时代 bridge/test/ws/server.test.ts
/// 的先例地位）：真 GRPCServer 起随机端口 + 真客户端进程内直连，内存假数据源驱动。
/// 钉住 Watch/Open「首条 = 快照」契约、增量事件 oneof 形状、reset 语义与占位错误码。
@Suite
struct LoopbackContractTests {

  // MARK: - Watch 流

  @Test func watchFirstEventIsFullSnapshotThenUpdatedGone() async throws {
    let fake = InMemoryAgentSource(
      agents: [agent("t1"), agent("t2")],
      spaces: [space("MEETING", terminals: 3, agents: 2, hottest: .idle)]
    )
    try await withServer(agents: fake) { server, _, _ in
      try await withClient(server) { client in
        let agents = Bridge_V1_AgentsService.Client(wrapping: client)
        let events = try await agents.watch(.init(), options: options) { stream in
          var collected: [Bridge_V1_AgentEvent] = []
          for try await event in stream.messages {
            collected.append(event)
            if collected.count == 2 {
              // 快照 + status 已到，驱动假源变更
              var t1 = agent("t1")
              t1.title = "改题"
              await fake.update(t1)
              await fake.remove("t2")
            }
            if collected.count == 4 { break }
          }
          return collected
        }
        #expect(describe(events) == [
          "snapshot:[t1, t2] spaces=[MEETING 3/2 idle]",
          "status:hc=up bridge=dev hcVersion=''",
          "updated:t1 title=改题 seen=0",
          "gone:t2",
        ])
      }
    }
  }

  @Test func watchSnapshotCarriesAllSpacesAndResnapshotRefreshes() async throws {
    let fake = InMemoryAgentSource(
      agents: [agent("t1")],
      spaces: [
        space("MEETING", terminals: 3, agents: 1, hottest: .idle),
        space("EMPTY", terminals: 1, agents: 0),  // 无 agent 的空间也要列出（WS v1.2）
      ]
    )
    try await withServer(agents: fake) { server, _, _ in
      try await withClient(server) { client in
        let agents = Bridge_V1_AgentsService.Client(wrapping: client)
        let events = try await agents.watch(.init(), options: options) { stream in
          var collected: [Bridge_V1_AgentEvent] = []
          for try await event in stream.messages {
            collected.append(event)
            if collected.count == 2 {
              // hc 快照重建：agents 与 spaces 整表刷新，同一条流上再推 snapshot
              await fake.resnapshot(
                agents: [agent("t2")],
                spaces: [space("MEETING", terminals: 2, agents: 1, hottest: .working)]
              )
            }
            if collected.count == 3 { break }
          }
          return collected
        }
        #expect(describe(events) == [
          "snapshot:[t1] spaces=[MEETING 3/1 idle, EMPTY 1/0 unspecified]",
          "status:hc=up bridge=dev hcVersion=''",
          "snapshot:[t2] spaces=[MEETING 2/1 working]",
        ])
      }
    }
  }

  @Test func watchSecondEventIsStatusAndStatusChangesArePushed() async throws {
    let fake = InMemoryAgentSource(agents: [agent("t1")])
    try await withServer(agents: fake) { server, _, _ in
      try await withClient(server) { client in
        let agents = Bridge_V1_AgentsService.Client(wrapping: client)
        let events = try await agents.watch(.init(), options: options) { stream in
          var collected: [Bridge_V1_AgentEvent] = []
          for try await event in stream.messages {
            collected.append(event)
            if collected.count == 2 {
              await fake.setStatus(.with { $0.hcConnected = false; $0.bridgeVersion = "1.4.0" })
            }
            if collected.count == 3 { break }
          }
          return collected
        }
        #expect(describe(events) == [
          "snapshot:[t1] spaces=[]",
          "status:hc=up bridge=dev hcVersion=''",
          "status:hc=down bridge=1.4.0 hcVersion=''",
        ])
      }
    }
  }

  @Test func labelSetsAndDeletesSeenNotifyingWatchers() async throws {
    let fake = InMemoryAgentSource(agents: [agent("t1")])
    try await withServer(agents: fake) { server, _, _ in
      try await withClient(server) { client in
        let agents = Bridge_V1_AgentsService.Client(wrapping: client)
        let events = try await agents.watch(.init(), options: options) { stream in
          var collected: [Bridge_V1_AgentEvent] = []
          for try await event in stream.messages {
            collected.append(event)
            if collected.count == 2 {
              _ = try await agents.label(
                .with { $0.terminal = "t1"; $0.labels["herdr.seen"] = "3" },
                options: options
              )
            }
            if collected.count == 3 {
              // 空串 = 删除该键 → 已读游标归零
              _ = try await agents.label(
                .with { $0.terminal = "t1"; $0.labels["herdr.seen"] = "" },
                options: options
              )
            }
            if collected.count == 4 { break }
          }
          return collected
        }
        #expect(describe(events) == [
          "snapshot:[t1] spaces=[]",
          "status:hc=up bridge=dev hcVersion=''",
          "updated:t1 title=标题 seen=3",
          "updated:t1 title=标题 seen=0",
        ])
      }
    }
  }

  // MARK: - OpenProjected 流

  @Test func openFirstEventIsListThenAppendedUpdated() async throws {
    let fake = InMemoryChatSource()
    await fake.seed(terminal: "t1", entries: [userEntry("m1", "跑一下"), aiEntry("m2", ["好"])])
    try await withServer(chat: fake) { server, _, _ in
      try await withClient(server) { client in
        let chat = Bridge_V1_ChatService.Client(wrapping: client)
        let events = try await chat.openProjected(.with { $0.terminal = "t1"; $0.limit = 1 }, options: options) { stream in
          var collected: [Bridge_V1_ProjectedEvent] = []
          for try await event in stream.messages {
            collected.append(event)
            if collected.count == 1 {
              // 整串已到，驱动假源的变化
              await fake.append(terminal: "t1", entry: aiEntry("m3", ["做完了"]))
              await fake.update(terminal: "t1", entry: aiEntry("m2", ["好", "结果：0 处失败"]))
            }
            if collected.count == 3 { break }
          }
          return collected
        }
        // 首条=整串（limit=1 只带最新一条，more 说明前面还有）
        // appended=末尾加一条；updated=按编号整条换掉（含追加了块的新版本）
        #expect(describe(events) == [
          "list:[m2] more=true",
          "appended:m3",
          "updated:m2 parts=2",
        ])
        if case .updated(let entry) = events[2].kind, case .assistant(let ai)? = entry.kind,
          case .text(let last)? = ai.parts.last?.kind
        {
          #expect(last == "结果：0 处失败")
        } else {
          Issue.record("updated 事件应携带整条换掉的新版本，实际：\(events[2])")
        }
      }
    }
  }

  @Test func sessionSwitchEndsTheStreamAndReopeningGetsTheNewList() async throws {
    let fake = InMemoryChatSource()
    await fake.seed(terminal: "t1", entries: [userEntry("m1", "旧"), userEntry("m2", "会话"), userEntry("m3", "三条")])
    try await withServer(chat: fake) { server, _, _ in
      try await withClient(server) { client in
        let chat = Bridge_V1_ChatService.Client(wrapping: client)
        let log = EventLog()
        var ended: RPCError?
        do {
          try await chat.openProjected(.with { $0.terminal = "t1"; $0.limit = 2 }, options: options) { stream in
            for try await event in stream.messages {
              await log.add(event)
              if await log.events.count == 1 {
                // 会话切换（/clear、/resume）：这条流以给定错误结束，手机重开拿新会话的整串
                await fake.end(
                  terminal: "t1", with: RPCError(code: .unavailable, message: "session_switched: t1"),
                  entries: [userEntry("n1", "新"), userEntry("n2", "会话"), userEntry("n3", "三条")])
              }
            }
          }
        } catch let error as RPCError {
          ended = error
        }
        #expect(describe(await log.events) == ["list:[m2, m3] more=true"])
        #expect(ended?.code == .unavailable)
        #expect(ended?.message.hasPrefix("session_switched") == true, "实际：\(String(describing: ended))")
        // 重开 = 新会话的整串，按同一个 limit 截断
        let reopened = try await chat.openProjected(.with { $0.terminal = "t1"; $0.limit = 2 }, options: options) {
          stream -> Bridge_V1_ProjectedEvent? in
          for try await event in stream.messages { return event }
          return nil
        }
        #expect(describe(reopened.map { [$0] } ?? []) == ["list:[n2, n3] more=true"])
      }
    }
  }

  @Test func openPromptLifecycleEventsReachStream() async throws {
    let fake = InMemoryChatSource()
    await fake.seed(terminal: "t1", entries: [userEntry("m1", "装依赖")])
    try await withServer(chat: fake) { server, _, _ in
      try await withClient(server) { client in
        let chat = Bridge_V1_ChatService.Client(wrapping: client)
        let events = try await chat.openProjected(.with { $0.terminal = "t1" }, options: options) { stream in
          var collected: [Bridge_V1_ProjectedEvent] = []
          for try await event in stream.messages {
            collected.append(event)
            if collected.count == 1 {
              await fake.prompt(terminal: "t1", .with {
                $0.requestID = "r1"
                $0.createdAt = 1_700_000_000_000
                $0.permission = .with { $0.toolName = "Bash"; $0.summary = "rm -rf build" }
              })
              await fake.resolve(terminal: "t1", requestId: "r1", outcome: .answeredElsewhere)
            }
            if collected.count == 3 { break }
          }
          return collected
        }
        #expect(describe(events) == [
          "list:[m1] more=false",
          "prompt:r1 Bash rm -rf build",
          "resolved:r1 answeredElsewhere",
        ])
      }
    }
  }

  @Test func openCarriesLiveEventsUnchangedAndInOrder() async throws {
    // 进行中区域这一类事件（接字 / 整段重设）原样过线：顺序、字段都不变；只推给开着这个终端的流
    let fake = InMemoryChatSource()
    await fake.seed(terminal: "t1", entries: [userEntry("m1", "问")])
    await fake.seed(terminal: "t2", entries: [userEntry("n1", "另一条")])
    let reset: Bridge_V1_ProjectedLiveState = .with {
      $0.blocks = [.with { $0.id = "b1"; $0.text = "你" }]
      $0.cursor = .with { $0.replying = true; $0.liveBlockID = "b1" }
    }
    let delta: Bridge_V1_ProjectedLiveDelta = .with { $0.id = "b1"; $0.text = "好" }
    let idle: Bridge_V1_ProjectedLiveState = .with { $0.cursor = .with { $0.replying = false } }
    let expected: [Bridge_V1_ProjectedEvent.OneOf_Kind] = [.liveReset(reset), .liveDelta(delta), .liveReset(idle)]
    try await withServer(chat: fake) { server, _, _ in
      try await withClient(server) { client in
        let chat = Bridge_V1_ChatService.Client(wrapping: client)
        let otherLog = EventLog()
        let other = Task {
          try await chat.openProjected(.with { $0.terminal = "t2" }, options: options) { stream in
            for try await event in stream.messages { await otherLog.add(event) }
          }
        }
        let events = try await chat.openProjected(.with { $0.terminal = "t1" }, options: options) { stream in
          var collected: [Bridge_V1_ProjectedEvent] = []
          for try await event in stream.messages {
            collected.append(event)
            if collected.count == 1 {
              await fake.liveReset(terminal: "t1", reset)
              await fake.liveDelta(terminal: "t1", delta)
              await fake.liveReset(terminal: "t1", idle)
            }
            if collected.count == 1 + expected.count { break }
          }
          return collected
        }
        #expect(describe(Array(events.prefix(1))) == ["list:[m1] more=false"])
        #expect(events.dropFirst().map(\.kind) == expected)
        // t2 的流只有它自己的整串
        _ = await awaitUntil { await otherLog.events.count >= 1 }
        try? await Task.sleep(for: .milliseconds(200))
        #expect(describe(await otherLog.events) == ["list:[n1] more=false"])
        await fake.end(terminal: "t2", with: RPCError(code: .unavailable, message: "done"))
        let otherResult = await other.result
        #expect((try? otherResult.get()) == nil, "t2 的流应以给定错误结束")
      }
    }
  }

  @Test func openUnknownTerminalReturnsNotFound() async throws {
    try await withServer { server, _, _ in
      try await withClient(server) { client in
        let chat = Bridge_V1_ChatService.Client(wrapping: client)
        do {
          _ = try await chat.openProjected(.with { $0.terminal = "nope" }, options: options) { stream in
            for try await _ in stream.messages {}
          }
          Issue.record("未知终端应返回 NOT_FOUND")
        } catch let error as RPCError {
          #expect(error.code == .notFound)
        }
      }
    }
  }

  // MARK: - HistoryProjected

  @Test func historyPagesBackwardBeforeAnEntryId() async throws {
    let fake = InMemoryChatSource()
    await fake.seed(terminal: "t1", entries: (1...5).map { userEntry("m\($0)", "第\($0)条") })
    try await withServer(chat: fake) { server, _, _ in
      try await withClient(server) { client in
        let chat = Bridge_V1_ChatService.Client(wrapping: client)
        // 整串 limit 2 → [m4, m5]，more
        let opened = try await chat.openProjected(.with { $0.terminal = "t1"; $0.limit = 2 }, options: options) {
          stream -> Bridge_V1_ProjectedEvent? in
          for try await event in stream.messages { return event }
          return nil
        }
        guard case .list(let list)? = opened?.kind else {
          Issue.record("首条应为整串，实际：\(String(describing: opened))")
          return
        }
        #expect(list.entries.map(\.id) == ["m4", "m5"])
        #expect(list.more)

        let page1 = try await chat.historyProjected(
          .with { $0.terminal = "t1"; $0.beforeID = "m4"; $0.limit = 2 }, options: options)
        #expect(page1.entries.map(\.id) == ["m2", "m3"])
        #expect(page1.more)

        let page2 = try await chat.historyProjected(
          .with { $0.terminal = "t1"; $0.beforeID = "m2"; $0.limit = 2 }, options: options)
        #expect(page2.entries.map(\.id) == ["m1"])
        #expect(!page2.more)

        // 编号不在整串里：FAILED_PRECONDITION（cursor_expired），客户端重开
        do {
          _ = try await chat.historyProjected(
            .with { $0.terminal = "t1"; $0.beforeID = "gone"; $0.limit = 2 }, options: options)
          Issue.record("对不上的编号应返回 FAILED_PRECONDITION")
        } catch let error as RPCError {
          #expect(error.code == .failedPrecondition)
          #expect(error.message.hasPrefix("cursor_expired"), "实际：\(error.message)")
        }
      }
    }
  }

  // MARK: - 写路径与占位

  @Test func sendInterruptAnswerPromptAreAcceptedAndRecorded() async throws {
    let fake = InMemoryChatSource()
    await fake.seed(terminal: "t1", entries: [userEntry("m1", "在")])
    try await withServer(chat: fake) { server, _, _ in
      try await withClient(server) { client in
        let chat = Bridge_V1_ChatService.Client(wrapping: client)
        _ = try await chat.send(.with { $0.terminal = "t1"; $0.text = "hi" }, options: options)
        _ = try await chat.interrupt(.with { $0.terminal = "t1" }, options: options)
        _ = try await chat.answerPrompt(
          .with { $0.terminal = "t1"; $0.requestID = "r1"; $0.permission = .with { $0.allow = false } },
          options: options
        )
        // 假源只记账（02/04 换真 hc 由那边对账）
        #expect(await fake.sentTexts["t1"] == ["hi"])
        #expect(await fake.interrupted == ["t1"])
        let answered = await fake.answeredPrompts["t1"]
        #expect(answered?.map(\.requestId) == ["r1"])
        #expect(answered?.first?.answer == .permission(.with { $0.allow = false }))
      }
    }
  }

  @Test func readScreenReturnsSourceScreenAndMapsMissingTerminal() async throws {
    try await withServer { server, _, chatSource in
      await chatSource.seed(terminal: "t1", entries: [])
      await chatSource.setScreen(terminal: "t1", " ❯ No, exit\n   Yes\n")
      try await withClient(server) { client in
        let chat = Bridge_V1_ChatService.Client(wrapping: client)
        let reply = try await chat.readScreen(.with { $0.terminal = "t1" }, options: options)
        #expect(reply.screen == " ❯ No, exit\n   Yes\n")
        do {
          _ = try await chat.readScreen(.with { $0.terminal = "nope" }, options: options)
          Issue.record("无此终端应返回 NOT_FOUND")
        } catch let error as RPCError {
          #expect(error.code == .notFound)
        }
      }
    }
  }

  // MARK: - Commands List（由 Mods 上报经 CommandSource 按终端提供，保留 Claude 原生顺序）

  /// 内存清单源：按终端返回预设清单并记录查询。
  actor StubCommandSource: CommandSource {
    private var byTerminal: [String: [CatalogCommand]]
    private var calls: [String] = []

    init(_ byTerminal: [String: [CatalogCommand]] = [:]) {
      self.byTerminal = byTerminal
    }

    func commands(for terminal: String) async throws -> [CatalogCommand] {
      calls.append(terminal)
      return byTerminal[terminal] ?? []
    }

    func recordedCalls() -> [String] { calls }
  }

  func agent(_ terminal: String, cwd: String) -> Bridge_V1_Agent {
    .with { $0.terminal = terminal; $0.cwd = cwd }
  }

  @Test func commandsListPreservesNativeOrderAndScopesPerTerminal() async throws {
    let source = StubCommandSource([
      "t1": [
        CatalogCommand(name: "zebra", description: "用户技能", scope: "user"),
        CatalogCommand(name: "compact", description: "压缩上下文", scope: "builtin"),
        CatalogCommand(name: "slack:standup", description: "站会总结", scope: "plugin"),
        CatalogCommand(name: "docs:query", description: "查文档", scope: "mcp"),
      ]
    ])
    let agents = InMemoryAgentSource(agents: [agent("t1", cwd: "/tmp/ws"), agent("t2", cwd: "/tmp/ws")])
    try await withServer(agents: agents, commands: source) { server, _, _ in
      try await withClient(server) { client in
        let commands = Bridge_V1_CommandsService.Client(wrapping: client)
        let reply = try await commands.list(.with { $0.terminal = "t1" }, options: options)
        // 严格保留原生顺序（zebra 在 compact 前），不按字母重排
        #expect(reply.commands.map(\.name) == ["zebra", "compact", "slack:standup", "docs:query"])
        #expect(reply.commands.map(\.scope) == ["user", "builtin", "plugin", "mcp"])
        // 另一终端 Mods 未报到 → 空清单
        let empty = try await commands.list(.with { $0.terminal = "t2" }, options: options)
        #expect(empty.commands.isEmpty)
        #expect(await source.recordedCalls() == ["t1", "t2"])
      }
    }
  }

  @Test func commandsListUnknownTerminalIsNotFound() async throws {
    let source = StubCommandSource(["t1": [CatalogCommand(name: "compact", description: "", scope: "builtin")]])
    try await withServer(commands: source) { server, _, _ in
      try await withClient(server) { client in
        let commands = Bridge_V1_CommandsService.Client(wrapping: client)
        do {
          _ = try await commands.list(.with { $0.terminal = "ghost" }, options: options)
          Issue.record("未知终端应 NOT_FOUND")
        } catch let error as RPCError {
          #expect(error.code == .notFound)
        }
        #expect(await source.recordedCalls().isEmpty, "未知终端不查清单源")
      }
    }
  }

  @Test func commandsListFailurePropagatesAsUnavailableForRetry() async throws {
    // 失败如实透传（不吞空清单），UI 显示「清单拉取失败可重试」
    struct FailingCommands: CommandSource {
      func commands(for terminal: String) async throws -> [CatalogCommand] {
        throw RPCError(code: .unavailable, message: "清单拉取失败")
      }
    }
    let agents = InMemoryAgentSource(agents: [agent("t1", cwd: "/tmp/ws")])
    try await withServer(agents: agents, commands: FailingCommands()) { server, _, _ in
      try await withClient(server) { client in
        let commands = Bridge_V1_CommandsService.Client(wrapping: client)
        do {
          _ = try await commands.list(.with { $0.terminal = "t1" }, options: options)
          Issue.record("后端失败应透传")
        } catch let error as RPCError {
          #expect(error.code == .unavailable)
        }
      }
    }
  }
}

// MARK: - 测试脚手架

extension LoopbackContractTests {

  /// 每个调用 15s deadline：服务端黑洞时测试以超时失败而不是挂死。
  var options: CallOptions {
    var options = CallOptions.defaults
    options.timeout = .seconds(15)
    return options
  }

  func withServer(
    agents: InMemoryAgentSource = .init(),
    chat: InMemoryChatSource = .init(),
    commands: (any CommandSource)? = nil,
    _ body: (BridgeServer, InMemoryAgentSource, InMemoryChatSource) async throws -> Void
  ) async throws {
    let server = try await BridgeServer.start(agents: agents, chat: chat, commands: commands)
    do {
      try await body(server, agents, chat)
    } catch {
      server.stop()
      throw error
    }
    server.stop()
  }

  func withClient<R: Sendable>(
    _ server: BridgeServer,
    _ body: (GRPCClient<HTTP2ClientTransport.Posix>) async throws -> R
  ) async throws -> R {
    try await withGRPCClient(
      transport: .http2NIOPosix(
        target: .ipv4(host: server.host, port: server.port),
        transportSecurity: .plaintext
      )
    ) { client in
      try await body(client)
    }
  }

  func agent(_ terminal: String, title: String = "标题") -> Bridge_V1_Agent {
    .with {
      $0.terminal = terminal
      $0.title = title
      $0.where = "MEETING / 2"
      $0.space = "sp1"
      $0.cwd = "/tmp"
      $0.app = "claude-code"
      $0.state = .idle
      $0.stateSince = 100
      $0.turn = 3
      $0.withTranscript = true
      $0.pinned = false
      $0.tools = 1
      $0.seen = 0
    }
  }

  func space(
    _ name: String, terminals: Int32, agents: Int32,
    hottest: Bridge_V1_AgentState = .unspecified
  ) -> Bridge_V1_Space {
    .with {
      $0.name = name
      $0.terminals = terminals
      $0.agents = agents
      $0.hottest = hottest
    }
  }

  func textPart(_ text: String) -> Bridge_V1_Part {
    .with { $0.text = text }
  }

  /// 流上收到的事件（跨并发闭包记账）。
  actor EventLog {
    private(set) var events: [Bridge_V1_ProjectedEvent] = []
    func add(_ event: Bridge_V1_ProjectedEvent) { events.append(event) }
  }

  /// 整串里的一条用户气泡。
  func userEntry(_ id: String, _ text: String) -> Bridge_V1_ProjectedEntry {
    .with {
      $0.id = id
      $0.ts = "2026-11-20T12:00:00Z"
      $0.user = .with { $0.text = text }
    }
  }

  /// 整串里的一条 AI 条目（几段正文）。
  func aiEntry(_ id: String, _ texts: [String]) -> Bridge_V1_ProjectedEntry {
    .with {
      $0.id = id
      $0.ts = "2026-11-20T12:00:00Z"
      $0.assistant = .with { $0.parts = texts.map(textPart) }
    }
  }

  /// 事件流的人读转写：断言读起来像规格说明，而不是逐字段比对实现细节。
  func describe(_ events: [Bridge_V1_AgentEvent]) -> [String] {
    events.map { event in
      switch event.kind {
      case .snapshot(let snapshot):
        let agents = snapshot.agents.map(\.terminal).joined(separator: ", ")
        let spaces = snapshot.spaces
          .map { "\($0.name) \($0.terminals)/\($0.agents) \(String(describing: $0.hottest))" }
          .joined(separator: ", ")
        return "snapshot:[\(agents)] spaces=[\(spaces)]"
      case .updated(let agent):
        return "updated:\(agent.terminal) title=\(agent.title) seen=\(agent.seen)"
      case .gone(let terminal):
        return "gone:\(terminal)"
      case .status(let status):
        return "status:hc=\(status.hcConnected ? "up" : "down") bridge=\(status.bridgeVersion) hcVersion='\(status.hcVersion)'"
      case .usage(let usage):
        return "usage:\(usage.windows.map(\.kind))"
      case nil:
        return "nil"
      }
    }
  }

  func describe(_ events: [Bridge_V1_ProjectedEvent]) -> [String] {
    events.map { event in
      switch event.kind {
      case .list(let list):
        return "list:[\(list.entries.map(\.id).joined(separator: ", "))] more=\(list.more)"
      case .appended(let entry):
        return "appended:\(entry.id)"
      case .updated(let entry):
        guard case .assistant(let ai)? = entry.kind else { return "updated:\(entry.id) parts=0" }
        return "updated:\(entry.id) parts=\(ai.parts.count)"
      case .liveDelta(let delta):
        return "live_delta:\(delta.id) \(delta.text)"
      case .liveReset(let state):
        return "live_reset:\(state.blocks.map(\.id))"
      case .prompt(let prompt):
        return "prompt:\(prompt.requestID) \(prompt.permission.toolName) \(prompt.permission.summary)"
      case .resolved(let resolved):
        return "resolved:\(resolved.requestID) \(resolved.outcome)"
      case nil:
        return "nil"
      }
    }
  }
}
