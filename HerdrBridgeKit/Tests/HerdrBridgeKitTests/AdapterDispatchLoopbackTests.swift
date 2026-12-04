import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// agent-adapters 01 主缝：fake hc + 适配器登记处 → 真实 gRPC 客户端。
/// 覆盖：按 agent 种类分派、角标口径、状态起点、首条整串的适配器状态。
@Suite
struct AdapterDispatchLoopbackTests {

  static let fakeHcPath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures/fake_hc.py")
    .path

  /// Claude 会话的 pid（fake hc 快照里 t1 的前台进程）。
  let claudePid: Int32 = 50_301

  var options: CallOptions {
    var options = CallOptions.defaults
    options.timeout = .seconds(15)
    return options
  }

  // MARK: - 夹具

  func epochMs(_ iso: String) -> Int64 {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return Int64(f.date(from: iso)!.timeIntervalSince1970 * 1000)
  }

  func userLine(_ text: String, _ ts: String) -> String {
    #"{"type":"user","uuid":"u-\#(ts)","timestamp":"\#(ts)","message":{"role":"user","content":"\#(text)"}}"#
  }

  func assistantLine(_ text: String, _ ts: String) -> String {
    #"{"type":"assistant","uuid":"a-\#(ts)","timestamp":"\#(ts)","message":{"id":"m-\#(ts)","role":"assistant","model":"claude-opus-5-5","content":[{"type":"text","text":"\#(text)"}]}}"#
  }

  /// 临时 claude 目录：`claudePid` 的会话文件（lines 空 = 只有 pid 文件）。
  func makeClaudeSession(lines: [String]) throws -> (dir: URL, sessionId: String) {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("adapter-world-\(UUID().uuidString)")
    let sessionId = "sess-\(UUID().uuidString.prefix(8))"
    let fm = FileManager.default
    try fm.createDirectory(at: dir.appendingPathComponent("sessions"), withIntermediateDirectories: true)
    try fm.createDirectory(at: dir.appendingPathComponent("projects/-Users-demo"), withIntermediateDirectories: true)
    try #"{"pid":\#(claudePid),"sessionId":"\#(sessionId)"}"#.write(
      to: dir.appendingPathComponent("sessions/\(claudePid).json"), atomically: true, encoding: .utf8)
    if !lines.isEmpty {
      try (lines.joined(separator: "\n") + "\n").write(
        to: dir.appendingPathComponent("projects/-Users-demo/\(sessionId).jsonl"), atomically: true, encoding: .utf8)
    }
    return (dir, sessionId)
  }

  /// agent 终端（上报过状态）。`statusMs` nil = hc 没给状态时刻。
  func agentTerm(
    _ address: String, app: String, state: String, pid: Int32? = nil, statusMs: Int64? = 1_793_880_646_891
  ) -> HcJSON {
    var term: [String: HcJSON] = [
      "address": .string(address), "state": .string("live"),
      "status": .object(["app": .string(app), "state": .string(state)]),
      "status_ms": statusMs.map { .number(Double($0)) } ?? .null,
      "turn": .number(1), "title": .string("题-\(address)"),
      "labels": .object(["where": .string("BRIDGE / 1")]),
      "foreground": .object(["name": .string(app), "cwd": .string("/tmp")]),
    ]
    if let pid {
      term["foreground"] = .object(["pid": .number(Double(pid)), "name": .string("claude"), "cwd": .string("/tmp")])
    }
    return .object(term)
  }

  func statusFrame(_ seq: Int, _ address: String, app: String, state: String, records: Int = 0) -> HcJSON {
    var data: [String: HcJSON] = ["status": .object(["app": .string(app), "state": .string(state)])]
    if records > 0 {
      data["records"] = .object(
        (1...records).reduce(into: [:]) { $0["r\($1)"] = .object(["state": .string(state)]) })
    }
    return ["jsonrpc": "2.0", "method": "event", "params": [
      "seq": .number(Double(seq)), "terminal": .string(address), "type": .string("status"), "data": .object(data),
    ]]
  }

  struct World: Sendable {
    let server: BridgeServer
    let claudeDir: URL
    /// fake hc 的请求账本（terminal.* 透传断言用）。
    let reqLog: URL
  }

  /// 起全套：fake hc + 临时 claude 目录 + BridgeServer。登记处 = Claude 的真适配器 + `stubs`。
  func withWorld<R: Sendable>(
    lines: [String] = [],
    terminals: [HcJSON],
    frames: [HcJSON] = [],
    stubs: [any AgentAdapter] = [],
    hcEnv: [String: String] = [:],
    _ body: (World, FrameGate) async throws -> R
  ) async throws -> R {
    let (claudeDir, _) = try makeClaudeSession(lines: lines)
    let gate = FrameGate()
    let reqLog = FileManager.default.temporaryDirectory
      .appendingPathComponent("adapter-reqlog-\(UUID().uuidString).jsonl")
    var env = ProcessInfo.processInfo.environment.merging([
      "FAKE_SNAPSHOT": String(
        decoding: HcJSON.object(["seq": .number(100), "terminals": .array(terminals)]).encoded(), as: UTF8.self),
      "FAKE_REQ_LOG": reqLog.path,
    ]) { _, new in new }.merging(hcEnv) { _, new in new }
    if !frames.isEmpty {
      let path = FileManager.default.temporaryDirectory
        .appendingPathComponent("adapter-frames-\(UUID().uuidString).ndjson").path
      try (frames.map { String(decoding: $0.encoded(), as: UTF8.self) }.joined(separator: "\n") + "\n")
        .write(toFile: path, atomically: true, encoding: .utf8)
      env = env.merging(gate.env(frames: path)) { _, new in new }
    }
    let hc = HcClient(options: .init(
      command: ["/usr/bin/python3", Self.fakeHcPath], env: env,
      heartbeatTimeout: .seconds(10), requestTimeout: .seconds(2)))
    let adapters = AdapterRegistry(
      [ClaudeAdapter(hc: hc, options: .init(claudeDir: claudeDir))] + stubs)
    let agents = HcAgentSource(hc: hc, adapters: adapters)
    let chat = HcChatSource(hc: hc, adapters: adapters)
    await agents.start()
    // 请求连接独立起：先等它 hello 通再进用例（写路径撞「hc connection closed」）
    #expect(await awaitUntil { (try? await hc.request("hello", params: ["generation": 1])) != nil })
    let server = try await BridgeServer.start(agents: agents, chat: chat)
    do {
      let result = try await body(World(server: server, claudeDir: claudeDir, reqLog: reqLog), gate)
      server.stop()
      await agents.stop()
      return result
    } catch {
      server.stop()
      await agents.stop()
      throw error
    }
  }

  func client<R: Sendable>(
    _ world: World,
    _ body: (
      Bridge_V1_ChatService.Client<HTTP2ClientTransport.Posix>,
      Bridge_V1_AgentsService.Client<HTTP2ClientTransport.Posix>
    ) async throws -> R
  ) async throws -> R {
    try await withGRPCClient(
      transport: .http2NIOPosix(
        target: .ipv4(host: world.server.host, port: world.server.port), transportSecurity: .plaintext)
    ) { grpc in
      try await body(
        Bridge_V1_ChatService.Client(wrapping: grpc), Bridge_V1_AgentsService.Client(wrapping: grpc))
    }
  }

  /// Watch 流的首条快照。
  func firstSnapshot(
    _ watch: Bridge_V1_AgentsService.Client<HTTP2ClientTransport.Posix>
  ) async throws -> Bridge_V1_AgentSnapshot {
    let first = try await watch.watch(.init(), options: options) { stream -> Bridge_V1_AgentEvent? in
      for try await event in stream.messages { return event }
      return nil
    }
    guard case .snapshot(let snap) = first?.kind else {
      throw RPCError(code: .internalError, message: "Watch 首条应为快照，实际：\(String(describing: first))")
    }
    return snap
  }

  /// 订阅 Watch，收到首条快照后放帧（订阅就绪才放，帧早于订阅会被漏掉），收集之后各终端最近一条 updated。
  /// `until` 说够了就停。
  func updatedAgents(
    _ watch: Bridge_V1_AgentsService.Client<HTTP2ClientTransport.Posix>, gate: FrameGate,
    until: @escaping @Sendable ([String: Bridge_V1_Agent]) -> Bool
  ) async throws -> [String: Bridge_V1_Agent] {
    try await watch.watch(.init(), options: options) { stream -> [String: Bridge_V1_Agent] in
      var agents: [String: Bridge_V1_Agent] = [:]
      var opened = false
      for try await event in stream.messages {
        switch event.kind {
        case .snapshot:
          if !opened {
            opened = true
            gate.open()
          }
        case .updated(let agent): agents[agent.terminal] = agent
        default: break
        }
        if opened, until(agents) { break }
      }
      return agents
    }
  }

  /// OpenProjected 的首条整串。
  func openList(
    _ chat: Bridge_V1_ChatService.Client<HTTP2ClientTransport.Posix>, _ terminal: String
  ) async throws -> Bridge_V1_ProjectedList {
    let first = try await chat.openProjected(
      request: .init(message: .with { $0.terminal = terminal }), options: options
    ) { stream -> Bridge_V1_ProjectedEvent? in
      for try await event in stream.messages { return event }
      return nil
    }
    guard case .list(let list) = first?.kind else {
      throw RPCError(code: .internalError, message: "首条应为整串，实际：\(String(describing: first))")
    }
    return list
  }

  func texts(_ entries: [Bridge_V1_ProjectedEntry]) -> [String] {
    entries.map { entry in
      switch entry.kind {
      case .user(let user): user.text
      case .assistant(let ai): ai.parts.first?.text ?? ""
      default: ""
      }
    }
  }

  func agent(_ snap: Bridge_V1_AgentSnapshot, _ terminal: String) -> Bridge_V1_Agent? {
    snap.agents.first { $0.terminal == terminal }
  }

  /// fake hc 请求账本 → `["terminal.send t3", …]`（透传断言用）。
  func reqLog(_ url: URL) throws -> [String] {
    try String(contentsOf: url, encoding: .utf8).split(separator: "\n").compactMap {
      (try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]).map { entry in
        "\(entry["method"] as? String ?? "") \((entry["params"] as? [String: Any])?["terminal"] as? String ?? "")"
      }
    }
  }

  func expectCode(
    _ code: RPCError.Code, _ label: String, messagePrefix: String? = nil,
    _ call: () async throws -> Void
  ) async {
    do {
      try await call()
      Issue.record("\(label) 应返回 \(code)")
    } catch let error as RPCError {
      #expect(error.code == code, "\(label): \(error)")
      if let prefix = messagePrefix {
        #expect(error.message.hasPrefix(prefix), "\(label) message 应以 \(prefix) 开头：\(error.message)")
      }
    } catch {
      Issue.record("\(label) 应抛 RPCError\(code)，实际：\(error)")
    }
  }

  // MARK: - 分派

  /// 终端的 agent 种类登记了适配器，会话内容与卡片几项都由它给：整串、翻页、发话时记「待落盘的发送」。
  /// Claude 的终端仍由 Claude 的适配器从会话文件算。
  @Test func registeredKindIsServedByItsAdapter() async throws {
    let stub = StubAdapter(kind: "omp", texts: ["来自 omp 适配器"], stateSince: 7_000, model: "stub-model", tools: 3)
    try await withWorld(
      lines: [userLine("你好", "2026-11-20T13:00:01.000Z"), assistantLine("在", "2026-11-20T13:00:05.000Z")],
      terminals: [
        agentTerm("t1", app: "claude-code", state: "idle", pid: claudePid),
        agentTerm("t2", app: "omp", state: "working"),
      ],
      stubs: [stub]
    ) { world, _ in
      try await client(world) { chat, watch in
        let snap = try await firstSnapshot(watch)
        #expect(agent(snap, "t2")?.model == "stub-model")
        #expect(agent(snap, "t2")?.stateSince == 7_000)
        #expect(agent(snap, "t2")?.tools == 3)
        #expect(agent(snap, "t1")?.model == "opus-5-5")
        #expect(agent(snap, "t1")?.stateSince == epochMs("2026-11-20T13:00:05.000Z"))

        #expect(texts(try await openList(chat, "t2").entries) == ["来自 omp 适配器"])
        #expect(texts(try await openList(chat, "t1").entries) == ["你好", "在"])

        let page = try await chat.historyProjected(
          .with { $0.terminal = "t2"; $0.beforeID = "stub-last"; $0.limit = 10 }, options: options)
        #expect(texts(page.entries) == ["更早的一条"])

        _ = try await chat.send(.with { $0.terminal = "t2"; $0.text = "在吗" }, options: options)
        #expect(stub.sends == ["t2:在吗:true"], "发话要经适配器记下：\(stub.sends)")
        #expect(stub.opened == ["t2"], "只打开 omp 那个终端：\(stub.opened)")
      }
      #expect(try reqLog(world.reqLog) == ["terminal.send t2"])
    }
  }

  /// 没送到终端的那句要撤回：适配器收到 delivered = false。
  @Test func sendThatHcRefusesIsWithdrawnFromTheAdapter() async throws {
    let stub = StubAdapter(kind: "omp", texts: [])
    try await withWorld(
      terminals: [agentTerm("t2", app: "omp", state: "working")],
      stubs: [stub], hcEnv: ["FAKE_FAIL_METHODS": "terminal.send"]
    ) { world, _ in
      try await client(world) { chat, _ in
        await expectCode(.unavailable, "send t2", messagePrefix: "hc send") {
          _ = try await chat.send(.with { $0.terminal = "t2"; $0.text = "在吗" }, options: options)
        }
      }
      #expect(stub.sends == ["t2:在吗:true", "t2:在吗:false"])
    }
  }

  /// 没有适配器的终端（omp、opencode 还没接上；认不出的种类）与改动前一致：空白页，可发话可打断；
  /// 翻页 / 取图 / 取详情按「没有开着的会话」回，会话信息全空。
  @Test func unregisteredKindsKeepTheBlankPageAndStillSend() async throws {
    try await withWorld(
      terminals: [
        agentTerm("t2", app: "omp", state: "working"),
        agentTerm("t3", app: "opencode", state: "blocked"),
        agentTerm("t4", app: "someagent", state: "idle"),
      ]
    ) { world, _ in
      try await client(world) { chat, _ in
        for terminal in ["t2", "t3", "t4"] {
          let list = try await openList(chat, terminal)
          #expect(list.entries.isEmpty, "\(terminal) 应是空白页")
          #expect(!list.more)
          #expect(list.adapterState == .unspecified, "\(terminal) 没有适配器 = 缺省")
        }
        _ = try await chat.send(.with { $0.terminal = "t3"; $0.text = "在吗" }, options: options)
        _ = try await chat.interrupt(.with { $0.terminal = "t3" }, options: options)
        await expectCode(.failedPrecondition, "history t3", messagePrefix: "cursor_expired") {
          _ = try await chat.historyProjected(
            .with { $0.terminal = "t3"; $0.beforeID = "x"; $0.limit = 10 }, options: self.options)
        }
        await expectCode(.failedPrecondition, "image t3", messagePrefix: "image_unavailable") {
          _ = try await chat.imageProjected(.with { $0.terminal = "t3"; $0.ref = .init() }, options: self.options)
        }
        await expectCode(.failedPrecondition, "toolDetail t3", messagePrefix: "tool_unavailable") {
          _ = try await chat.toolDetailProjected(.with { $0.terminal = "t3"; $0.toolUseID = "x" }, options: self.options)
        }
        #expect(try await chat.sessionInfo(.with { $0.terminal = "t3" }, options: options) == Bridge_V1_SessionInfoReply())
      }
      #expect(try reqLog(world.reqLog) == ["terminal.send t3", "terminal.interrupt t3"])
    }
  }

  /// 不是 agent 的终端照旧拒绝打开（适配器只分派给 agent 终端）。
  @Test func nonAgentTerminalIsStillRefused() async throws {
    let plain: HcJSON = [
      "address": .string("t9"), "state": .string("live"), "status": .null, "status_ms": .null, "turn": 0,
    ]
    let stub = StubAdapter(kind: "", texts: ["不该出现"])
    try await withWorld(terminals: [plain], stubs: [stub]) { world, _ in
      try await client(world) { chat, _ in
        await expectCode(.failedPrecondition, "open t9", messagePrefix: "not_an_agent") {
          _ = try await chat.openProjected(
            request: .init(message: .with { $0.terminal = "t9" }), options: self.options
          ) { stream in for try await _ in stream.messages {} }
        }
      }
      #expect(stub.opened.isEmpty)
    }
  }

  // MARK: - 适配器状态

  /// 首条整串带适配器状态：Claude 的适配器在提供内容 = 正常；登记了的适配器报它自己的状态（探头没报到、
  /// 本机服务不可用时整串为空）；没有适配器 = 缺省。手机据此决定要不要提示、怎么提示（02 票）。
  @Test func firstListCarriesTheAdapterState() async throws {
    let waiting = StubAdapter(kind: "omp", texts: [], adapterState: .notReported)
    let broken = StubAdapter(kind: "opencode", texts: [], adapterState: .unavailable)
    try await withWorld(
      lines: [userLine("你好", "2026-11-20T13:00:01.000Z")],
      terminals: [
        agentTerm("t1", app: "claude-code", state: "idle", pid: claudePid),
        agentTerm("t2", app: "omp", state: "working"),
        agentTerm("t3", app: "opencode", state: "idle"),
        agentTerm("t4", app: "someagent", state: "idle"),
      ],
      stubs: [waiting, broken]
    ) { world, _ in
      try await client(world) { chat, _ in
        let claude = try await openList(chat, "t1")
        #expect(texts(claude.entries) == ["你好"])
        #expect(claude.adapterState == .ok)
        #expect(try await openList(chat, "t2").adapterState == .notReported)
        #expect(try await openList(chat, "t3").adapterState == .unavailable)
        #expect(try await openList(chat, "t4").adapterState == .unspecified)
      }
    }
  }

  // MARK: - 角标口径

  /// 角标 = 正在跑的命令与子代理，三种 agent 同一个意思。Claude 的数取它自己上报给 hc 的记录条数；
  /// 别的 agent 在有适配器之前为 0——opencode 上报的那条记录是「这个会话在等你」，不是工具调用。
  @Test func badgeCountsHcRecordsForClaudeAndNothingForOtherAgents() async throws {
    let frames = [
      statusFrame(101, "t3", app: "opencode", state: "blocked", records: 1),
      statusFrame(102, "t1", app: "claude-code", state: "working", records: 2),
    ]
    try await withWorld(
      terminals: [
        agentTerm("t1", app: "claude-code", state: "working", pid: claudePid),
        agentTerm("t3", app: "opencode", state: "idle"),
      ],
      frames: frames
    ) { world, gate in
      try await client(world) { _, watch in
        let seen = try await updatedAgents(watch, gate: gate) { $0["t1"] != nil && $0["t3"] != nil }
        #expect(seen["t1"]?.tools == 2, "Claude 的角标取 hc 记录条数：\(String(describing: seen["t1"]?.tools))")
        #expect(seen["t3"]?.tools == 0, "没有适配器的 agent 不挂角标：\(String(describing: seen["t3"]?.tools))")
      }
    }
  }

  // MARK: - 状态起点

  /// 计时：没有适配器的 agent 取 hc 终端记录的状态时刻（`status_ms`），取不到为 0；Claude 的算法不动（从会话文件推导）。
  @Test func stateSinceComesFromHcStatusMsWithoutAnAdapter() async throws {
    let lines = [userLine("第一句", "2026-11-20T13:00:01.000Z"), assistantLine("在", "2026-11-20T13:00:05.000Z")]
    try await withWorld(
      lines: lines,
      terminals: [
        agentTerm("t1", app: "claude-code", state: "idle", pid: claudePid),
        agentTerm("t3", app: "opencode", state: "blocked", statusMs: 1_793_880_646_891),
        agentTerm("t4", app: "someagent", state: "working", statusMs: nil),
      ]
    ) { world, _ in
      try await client(world) { _, watch in
        let snap = try await firstSnapshot(watch)
        // Claude：最后一条记录的时间（StateSince 的口径），不看 status_ms
        #expect(agent(snap, "t1")?.stateSince == epochMs("2026-11-20T13:00:05.000Z"))
        // opencode：hc 给的状态时刻
        #expect(agent(snap, "t3")?.stateSince == 1_793_880_646_891)
        // hc 没给 → 0（客户端不显示计时）
        #expect(agent(snap, "t4")?.stateSince == 0)
      }
    }
  }

  /// hc 只在快照里给状态时刻，status 事件不带：状态词换了就按事件到达的时刻记（hc 与 bridge 同机同时钟），
  /// 不然计时一直锚在 bridge 起来那一刻的快照上。只是记录数变了（词没换）不动它。
  @Test func statusWordChangeRestampsStateSince() async throws {
    let frames = [
      statusFrame(101, "t3", app: "opencode", state: "working"),
      statusFrame(102, "t3", app: "opencode", state: "working", records: 1),
    ]
    try await withWorld(
      terminals: [agentTerm("t3", app: "opencode", state: "idle", statusMs: 1_793_880_646_891)],
      frames: frames
    ) { world, gate in
      try await client(world) { _, watch in
        let beforeMs = Int64((Date().timeIntervalSince1970 * 1000).rounded())
        let stamps = try await watch.watch(.init(), options: options) { stream -> [Int64] in
          var stamps: [Int64] = []
          var opened = false
          for try await event in stream.messages {
            switch event.kind {
            case .snapshot:
              if !opened {
                opened = true
                gate.open()
              }
            case .updated(let agent) where agent.terminal == "t3":
              stamps.append(agent.stateSince)
            default: break
            }
            if stamps.count == 2 { break }
          }
          return stamps
        }
        let afterMs = Int64((Date().timeIntervalSince1970 * 1000).rounded())
        #expect(stamps.count == 2, "应收到 t3 的两条 updated：\(stamps)")
        if stamps.count == 2 {
          // 离开快照那一刻的值，落在「放帧前 … 收到之后」之间
          #expect((beforeMs...afterMs).contains(stamps[0]), "状态词换了要按到达时刻记：\(stamps[0]) 不在 \(beforeMs)...\(afterMs)")
          // 词没换（只多了记录）：不动
          #expect(stamps[1] == stamps[0])
        }
      }
    }
  }
}

/// 测试替身：登记在某个种类上的适配器。交出预设的整串、翻页结果与卡片几项，记下它被问到什么（分派的证据）。
final class StubAdapter: AgentAdapter, @unchecked Sendable {
  let kind: String
  let list: Bridge_V1_ProjectedList
  let facts: CardFacts
  let page: Bridge_V1_ProjectedHistoryReply?
  private let lock = NSLock()
  private var openedTerminals: [String] = []
  private var notedSends: [String] = []

  init(
    kind: String, texts: [String], stateSince: Int64 = 0, model: String = "", tools: Int32 = 0,
    adapterState: Bridge_V1_AdapterState = .ok
  ) {
    self.kind = kind
    list = .with {
      $0.adapterState = adapterState
      $0.entries = texts.enumerated().map { index, text in
        .with { entry in
          entry.id = "stub-\(index)"
          entry.ts = "2026-11-20T13:00:00.000Z"
          entry.user = .with { $0.text = text }
        }
      }
    }
    facts = CardFacts(hasTranscript: !texts.isEmpty, tail: TranscriptTail(stateSince: stateSince, model: model), tools: tools)
    page = .with {
      $0.entries = [.with { entry in
        entry.id = "stub-0"
        entry.ts = "2026-11-20T13:00:00.000Z"
        entry.user = .with { $0.text = "更早的一条" }
      }]
    }
  }

  /// 被打开过的终端，按先后。
  var opened: [String] {
    lock.lock()
    defer { lock.unlock() }
    return openedTerminals
  }

  /// 记下的发送：`终端:那句话:送到了吗`，按先后。
  var sends: [String] {
    lock.lock()
    defer { lock.unlock() }
    return notedSends
  }

  /// lock() 在 async 上下文里不可用：async 方法里的记账走这两个同步方法。
  private func noteOpened(_ terminal: String) {
    lock.lock()
    openedTerminals.append(terminal)
    lock.unlock()
  }

  private func noteSend(_ line: String) {
    lock.lock()
    notedSends.append(line)
    lock.unlock()
  }

  func open(_ terminal: HcTerminal, limit: Int) async throws -> SessionContent? {
    noteOpened(terminal.address)
    let (stream, continuation) = AsyncStream.makeStream(of: Bridge_V1_ProjectedEvent.OneOf_Kind.self)
    return SessionContent(list: list, events: CancellableEventStream(stream: stream) { continuation.finish() })
  }

  func cardFacts(for terminal: HcTerminal) async -> CardFacts { facts }

  func page(_ terminal: HcTerminal, before: String, limit: Int) async -> Bridge_V1_ProjectedHistoryReply? { page }

  func noteSend(_ terminal: HcTerminal, text: String, delivered: Bool) async {
    noteSend("\(terminal.address):\(text):\(delivered)")
  }
}
