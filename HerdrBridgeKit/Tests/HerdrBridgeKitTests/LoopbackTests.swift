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
          "updated:t1 title=改题 index=nil",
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

  @Test func labelSetsAndDeletesIndexNotifyingWatchers() async throws {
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
                .with { $0.terminal = "t1"; $0.labels["index"] = "看板A" },
                options: options
              )
            }
            if collected.count == 3 {
              // 空串 = 删除该键 → 回到未分类
              _ = try await agents.label(
                .with { $0.terminal = "t1"; $0.labels["index"] = "" },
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
          "updated:t1 title=标题 index='看板A'",
          "updated:t1 title=标题 index=nil",
        ])
      }
    }
  }

  // MARK: - Open 流

  @Test func openFirstEventIsSnapshotThenAppendUpdate() async throws {
    let fake = InMemoryChatSource()
    await fake.seed(terminal: "t1", messages: [message("m1", .user, ["跑一下"]), message("m2", .assistant, ["好"])])
    try await withServer(chat: fake) { server, _, _ in
      try await withClient(server) { client in
        let chat = Bridge_V1_ChatService.Client(wrapping: client)
        let events = try await chat.open(.with { $0.terminal = "t1"; $0.limit = 1 }, options: options) { stream in
          var collected: [Bridge_V1_ChatEvent] = []
          for try await event in stream.messages {
            collected.append(event)
            if collected.count == 1 {
              // 快照已到，驱动假源增量
              await fake.append(terminal: "t1", message: message("m3", .assistant, ["做完了"]))
              var m2 = message("m2", .assistant, ["好"])
              m2.parts.append(textPart("结果：0 处失败"))
              await fake.update(terminal: "t1", message: m2)
            }
            if collected.count == 3 { break }
          }
          return collected
        }
        // 首条=快照（limit=1 只带最新一条，more 指向更早）
        // append=新消息；update=按 id 整条覆盖（含追加了 part 的新版本）
        #expect(describe(events) == [
          "snapshot:[m2] more=true",
          "append:m3",
          "update:m2 parts=2",
        ])
        if case .update(let m) = events[2].kind, let lastPart = m.parts.last,
          case .text(let last) = lastPart.kind
        {
          #expect(last == "结果：0 处失败")
        } else {
          Issue.record("update 事件应携带整条覆盖的新消息，实际：\(events[2])")
        }
      }
    }
  }

  @Test func openResetIsFollowedByFreshSnapshotOnSameStream() async throws {
    let fake = InMemoryChatSource()
    await fake.seed(
      terminal: "t1",
      messages: [message("m1", .user, ["旧"]), message("m2", .user, ["会话"]), message("m3", .user, ["三条"])]
    )
    try await withServer(chat: fake) { server, _, _ in
      try await withClient(server) { client in
        let chat = Bridge_V1_ChatService.Client(wrapping: client)
        let events = try await chat.open(.with { $0.terminal = "t1"; $0.limit = 2 }, options: options) { stream in
          var collected: [Bridge_V1_ChatEvent] = []
          for try await event in stream.messages {
            collected.append(event)
            if collected.count == 1 {
              // 会话切换（/clear、/resume）：reset 后同流推新快照，客户端无需重开；
              // 新快照按原 OpenRequest.limit 同参截断（/resume 长会话不全量首推）
              await fake.reset(
                terminal: "t1",
                newMessages: [message("n1", .user, ["新"]), message("n2", .user, ["会话"]), message("n3", .user, ["三条"])]
              )
            }
            if collected.count == 3 { break }
          }
          return collected
        }
        #expect(describe(events) == [
          "snapshot:[m2, m3] more=true",
          "reset",
          "snapshot:[n2, n3] more=true",
        ])
      }
    }
  }

  @Test func openPromptLifecycleEventsReachStream() async throws {
    let fake = InMemoryChatSource()
    await fake.seed(terminal: "t1", messages: [message("m1", .user, ["装依赖"])])
    try await withServer(chat: fake) { server, _, _ in
      try await withClient(server) { client in
        let chat = Bridge_V1_ChatService.Client(wrapping: client)
        let events = try await chat.open(.with { $0.terminal = "t1" }, options: options) { stream in
          var collected: [Bridge_V1_ChatEvent] = []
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
          "snapshot:[m1] more=false",
          "prompt:r1 Bash rm -rf build",
          "resolved:r1 answeredElsewhere",
        ])
      }
    }
  }

  @Test func openCarriesLiveEventsUnchangedAndInOrder() async throws {
    // mods-live-channel 01：实时内容这一类事件原样过线（顺序、字段都不变），快照带 mods_connected
    let fake = InMemoryChatSource()
    await fake.seed(terminal: "t1", messages: [message("m1", .user, ["问"])], modsConnected: true)
    await fake.seed(terminal: "t2", messages: [message("n1", .user, ["另一条"])])
    let lives: [Bridge_V1_ChatLive] = [
      .with { $0.terminal = "t1"; $0.started = .with { $0.blockID = "b1"; $0.kind = .text } },
      .with { $0.terminal = "t1"; $0.delta = .with { $0.blockID = "b1"; $0.text = "你好" } },
      .with {
        $0.terminal = "t1"
        $0.commit = .with {
          $0.dropBlockIds = ["b1"]
          $0.append = message("m2", .assistant, ["你好"])
        }
      },
      .with { $0.terminal = "t1"; $0.drop = .with { $0.blockIds = ["b2"] } },
      .with { $0.terminal = "t1"; $0.turnDone = .init() },
      .with { $0.terminal = "t1"; $0.modsState = .with { $0.connected = true } },
    ]
    try await withServer(chat: fake) { server, _, _ in
      try await withClient(server) { client in
        let chat = Bridge_V1_ChatService.Client(wrapping: client)
        let events = try await chat.open(.with { $0.terminal = "t1" }, options: options) { stream in
          var collected: [Bridge_V1_ChatEvent] = []
          for try await event in stream.messages {
            collected.append(event)
            if collected.count == 1 {
              for live in lives { await fake.live(terminal: "t1", live) }
            }
            if collected.count == 1 + lives.count { break }
          }
          return collected
        }
        guard case .snapshot(let snapshot) = events[0].kind else {
          Issue.record("首条应是快照，实际：\(events[0])")
          return
        }
        #expect(snapshot.modsConnected)
        #expect(snapshot.messages.map(\.id) == ["m1"])
        #expect(events.dropFirst().map(\.kind) == lives.map { Bridge_V1_ChatEvent.OneOf_Kind.live($0) })

        // 没有标 Mods 报到的会话：快照里 mods_connected 为 false
        let plain = try await chat.open(.with { $0.terminal = "t2" }, options: options) { stream in
          var first: Bridge_V1_ChatEvent?
          for try await event in stream.messages {
            first = event
            break
          }
          return first
        }
        guard case .snapshot(let plainSnapshot)? = plain?.kind else {
          Issue.record("t2 首条应是快照，实际：\(String(describing: plain))")
          return
        }
        #expect(plainSnapshot.modsConnected == false)
      }
    }
  }

  @Test func openUnknownTerminalReturnsNotFound() async throws {
    try await withServer { server, _, _ in
      try await withClient(server) { client in
        let chat = Bridge_V1_ChatService.Client(wrapping: client)
        do {
          _ = try await chat.open(.with { $0.terminal = "nope" }, options: options) { stream in
            for try await _ in stream.messages {}
          }
          Issue.record("未知终端应返回 NOT_FOUND")
        } catch let error as RPCError {
          #expect(error.code == .notFound)
        }
      }
    }
  }

  @Test func openCarriesQueuedFlagFromPromptSource() async throws {
    // 00 票契约：jsonl 记录级 promptSource=="queued" 的 user 消息，Open 流里（快照与
    // append 事件）都带 queued=true；typed / 缺省 → 字段缺省（false），老客户端不受影响。
    let jsonl = [
      "{\"type\":\"user\",\"uuid\":\"k1-0000\",\"timestamp\":\"2026-11-22T09:00:01.000Z\",\"isSidechain\":false,\"promptSource\":\"typed\",\"message\":{\"role\":\"user\",\"content\":\"先跑测试\"}}",
      "{\"type\":\"user\",\"uuid\":\"k2-0000\",\"timestamp\":\"2026-11-22T09:00:05.000Z\",\"isSidechain\":false,\"promptSource\":\"queued\",\"message\":{\"role\":\"user\",\"content\":\"跑完再部署\"}}",
    ]
    let fake = InMemoryChatSource()
    await fake.seed(
      terminal: "t1", messages: normalizeRecords(jsonl, terminal: "t1").map(toProto)
    )
    try await withServer(chat: fake) { server, _, _ in
      try await withClient(server) { client in
        let chat = Bridge_V1_ChatService.Client(wrapping: client)
        let events = try await chat.open(.with { $0.terminal = "t1" }, options: options) { stream in
          var collected: [Bridge_V1_ChatEvent] = []
          for try await event in stream.messages {
            collected.append(event)
            if collected.count == 1 {
              // 运行中新到的排队输入（append 事件同样带标）
              await fake.append(
                terminal: "t1",
                message: toProto(ChatMsg(
                  id: "k3-0000", terminal: "t1", role: .user, ts: "2026-11-22T09:00:09.000Z",
                  parts: [.text("新排队")], queued: true
                ))
              )
            }
            if collected.count == 2 { break }
          }
          return collected
        }
        guard case .snapshot(let snap) = events.first?.kind else {
          Issue.record("首条应为快照，实际：\(events)")
          return
        }
        #expect(snap.messages.map(\.id) == ["k1-0000", "k2-0000"])
        #expect(snap.messages.map(\.hasQueued) == [false, true])
        #expect(snap.messages.map(\.queued) == [false, true])
        guard case .append(let m3) = events.last?.kind else {
          Issue.record("第二条应为 append，实际：\(events)")
          return
        }
        #expect(m3.hasQueued && m3.queued)
      }
    }
  }

  // MARK: - History

  @Test func historyPagesBackwardWithBeforeCursor() async throws {
    let fake = InMemoryChatSource()
    await fake.seed(
      terminal: "t1",
      messages: (1...5).map { message("m\($0)", .user, ["第\($0)条"]) }
    )
    try await withServer(chat: fake) { server, _, _ in
      try await withClient(server) { client in
        let chat = Bridge_V1_ChatService.Client(wrapping: client)
        // 快照 limit 2 → [m4, m5]，more
        let opened = try await chat.open(.with { $0.terminal = "t1"; $0.limit = 2 }, options: options) { stream in
          var first: Bridge_V1_ChatEvent?
          for try await event in stream.messages {
            first = event
            break
          }
          return first
        }
        guard let opened, case .snapshot(let snap) = opened.kind else {
          Issue.record("首条应为快照，实际：\(String(describing: opened))")
          return
        }
        #expect(snap.messages.map(\.id) == ["m4", "m5"])
        #expect(snap.more)

        let page1 = try await chat.history(
          .with { $0.terminal = "t1"; $0.before = snap.before; $0.limit = 2 }, options: options
        )
        #expect(page1.messages.map(\.id) == ["m2", "m3"])
        #expect(page1.more)

        let page2 = try await chat.history(
          .with { $0.terminal = "t1"; $0.before = page1.before; $0.limit = 2 }, options: options
        )
        #expect(page2.messages.map(\.id) == ["m1"])
        #expect(!page2.more)
        #expect(page2.before.isEmpty)
      }
    }
  }

  // MARK: - 写路径与占位

  @Test func sendInterruptAnswerPromptAreAcceptedAndRecorded() async throws {
    let fake = InMemoryChatSource()
    await fake.seed(terminal: "t1", messages: [message("m1", .user, ["在"])])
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
      await chatSource.seed(terminal: "t1", messages: [])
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

  // MARK: - Commands List（command-palette 01；stateless-bridge 08：workspace 按终端 cwd 推导）

  /// 计数假清单源：记录调用。
  actor CountingCommandLister: CommandLister {
    private var calls: [String] = []

    func list(workspace: String?) async throws -> [CatalogCommand] {
      calls.append("\(workspace ?? "")")
      return [
        CatalogCommand(name: "alpha", description: "claude-条目", scope: "project")
      ]
    }

    func recordedCalls() -> [String] { calls }
  }

  func agent(_ terminal: String, cwd: String) -> Bridge_V1_Agent {
    .with { $0.terminal = terminal; $0.cwd = cwd }
  }

  @Test func commandsListScansTerminalCwdAndCacheAbsorbsRepeat() async throws {
    let lister = CountingCommandLister()
    let agents = InMemoryAgentSource(agents: [agent("t1", cwd: "/tmp/ws")])
    try await withServer(agents: agents, commands: lister) { server, _, _ in
      try await withClient(server) { client in
        let commands = Bridge_V1_CommandsService.Client(wrapping: client)
        let reply = try await commands.list(.with { $0.terminal = "t1" }, options: options)
        #expect(reply.commands.map(\.name) == ["alpha"])
        #expect(reply.commands.first?.scope == "project")
        // TTL 内重复 List = 缓存命中，不重复扫描
        _ = try await commands.list(.with { $0.terminal = "t1" }, options: options)
        #expect(await lister.recordedCalls() == ["/tmp/ws"])
      }
    }
  }

  @Test func commandsListReturnsSkillsUnderTerminalCwd() async throws {
    let fixtures = ClaudeSkillScannerTests.fixtureRoot
    let proj = fixtures.appendingPathComponent("proj").path
    let emptyHome = FileManager.default.temporaryDirectory
      .appendingPathComponent("cmd-home-\(UUID().uuidString)")
    let agents = InMemoryAgentSource(agents: [agent("t1", cwd: proj), agent("t2", cwd: "")])
    try await withServer(agents: agents, commands: SystemCommandLister(home: emptyHome)) { server, _, _ in
      try await withClient(server) { client in
        let commands = Bridge_V1_CommandsService.Client(wrapping: client)
        let inProject = try await commands.list(.with { $0.terminal = "t1" }, options: options)
        #expect(inProject.commands.contains { $0.name == "alpha-full" })
        #expect(inProject.commands.allSatisfy { $0.scope == "project" })
        // cwd 未知的终端只扫用户级（假家目录为空）
        let noCwd = try await commands.list(.with { $0.terminal = "t2" }, options: options)
        #expect(noCwd.commands.isEmpty)
      }
    }
  }

  @Test func commandsListUnknownTerminalIsNotFound() async throws {
    let lister = CountingCommandLister()
    try await withServer(commands: lister) { server, _, _ in
      try await withClient(server) { client in
        let commands = Bridge_V1_CommandsService.Client(wrapping: client)
        do {
          _ = try await commands.list(.with { $0.terminal = "ghost" }, options: options)
          Issue.record("未知终端应 NOT_FOUND")
        } catch let error as RPCError {
          #expect(error.code == .notFound)
        }
        #expect(await lister.recordedCalls().isEmpty, "未知终端不扫描")
      }
    }
  }

  @Test func commandsListFailurePropagatesAsUnavailableForRetry() async throws {
    // 失败如实透传（不吞空清单），UI 显示「清单拉取失败可重试」
    struct FailingLister: CommandLister {
      func list(workspace: String?) async throws -> [CatalogCommand] {
        throw RPCError(code: .unavailable, message: "清单拉取失败 (exit 3)")
      }
    }
    let agents = InMemoryAgentSource(agents: [agent("t1", cwd: "/tmp/ws")])
    try await withServer(agents: agents, commands: FailingLister()) { server, _, _ in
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
    commands: (any CommandLister)? = nil,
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
      $0.helpers = 1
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

  func message(
    _ id: String, _ role: Bridge_V1_Role, _ texts: [String]
  ) -> Bridge_V1_ChatMessage {
    .with {
      $0.id = id
      $0.terminal = "t1"
      $0.role = role
      $0.ts = "2026-11-20T12:00:00Z"
      $0.parts = texts.map(textPart)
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
        let index = agent.hasIndex ? "'\(agent.index)'" : "nil"
        return "updated:\(agent.terminal) title=\(agent.title) index=\(index)"
      case .gone(let terminal):
        return "gone:\(terminal)"
      case .status(let status):
        return "status:hc=\(status.hcConnected ? "up" : "down") bridge=\(status.bridgeVersion) hcVersion='\(status.hcVersion)'"
      case nil:
        return "nil"
      }
    }
  }

  func describe(_ events: [Bridge_V1_ChatEvent]) -> [String] {
    events.map { event in
      switch event.kind {
      case .snapshot(let snapshot):
        return "snapshot:[\(snapshot.messages.map(\.id).joined(separator: ", "))] more=\(snapshot.more)"
      case .append(let message):
        return "append:\(message.id)"
      case .update(let message):
        return "update:\(message.id) parts=\(message.parts.count)"
      case .reset:
        return "reset"
      case .prompt(let prompt):
        return "prompt:\(prompt.requestID) \(prompt.permission.toolName) \(prompt.permission.summary)"
      case .resolved(let resolved):
        return "resolved:\(resolved.requestID) \(resolved.outcome)"
      case .live(let live):
        return "live:\(live)"
      case nil:
        return "nil"
      }
    }
  }
}
