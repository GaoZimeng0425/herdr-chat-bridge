import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// agent-adapters 05 主缝：fake hc + omp 适配器 + 真上报入口（回环 HTTP）+ 真实 gRPC 客户端。
/// 输入 = 探头的报到（与真探头同一条路：POST 进上报入口）；输出 = OpenProjected 流上的首条整串、这条流什么时候以什么
/// 结束、日志。主要不看适配器内部怎么记；有几条用例另外拿 `session(for:)` 核对「现在对上的是哪条会话 / 丢掉的报到没被记下」，
/// 每条都有流上的外部断言兜着。
@Suite
struct OmpProbeLoopbackTests {

  static let fakeHcPath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures/fake_hc.py").path

  let token = "0123456789abcdef0123456789abcdef"
  /// fake hc 快照里 omp 终端 t2 的前台进程号（探头报的 pid 与它对得上）。
  let ompPid: Int32 = 2002

  var options: CallOptions {
    var options = CallOptions.defaults
    options.timeout = .seconds(15)
    return options
  }

  // MARK: - 夹具

  /// omp 终端（上报过状态）。`pid` nil = hc 没给前台进程号。
  func ompTerm(_ address: String, pid: Int32?) -> HcJSON {
    var term: [String: HcJSON] = [
      "address": .string(address), "state": .string("live"),
      "status": .object(["app": .string("omp"), "state": .string("idle")]),
      "status_ms": .number(1_793_880_646_891), "turn": .number(0), "title": .string("omp-\(address)"),
      "labels": .object([:]),
    ]
    term["foreground"] = pid.map { .object(["pid": .number(Double($0)), "name": .string("omp"), "cwd": .string("/tmp")]) }
    return .object(term)
  }

  /// 通知帧：`type` 与 `data` 照 hc 的形状。
  func frame(_ seq: Int, _ address: String, _ type: String, _ data: HcJSON) -> HcJSON {
    ["jsonrpc": "2.0", "method": .string("event"), "params": .object([
      "seq": .number(Double(seq)), "terminal": .string(address), "type": .string(type), "data": data,
    ])]
  }

  /// 探头的一报道到（线上格式见 `ProbeHello` 的头注释）。`term` nil = 探头没读到终端号。
  func hello(sid: String, term: String? = "t2", pid: Int32? = 2002, agent: String = "omp", why: String = "start") -> HcJSON {
    var json: [String: HcJSON] = [
      "v": .number(1), "agent": .string(agent), "ev": .string("hello"),
      "probe": .object(["name": .string("herdr-chat-bridge"), "version": .string("0.1.0")]),
      "agentVersion": .string("19.4.3"), "sid": .string(sid), "why": .string(why), "t": .number(1_764_498_300_000),
    ]
    json["term"] = term.map { .string($0) } ?? .null
    json["pid"] = pid.map { .number(Double($0)) } ?? .null
    json["file"] = .string("/Users/demo/.omp/agent/sessions/-Users-demo/\(sid).jsonl")
    return .object(json)
  }

  /// 上报入口交给实时会话台那一路的收件箱（Mods 的上报该照旧走它）。
  final class ModsBox: @unchecked Sendable {
    private let lock = NSLock()
    private var reports: [ModsReport] = []

    var all: [ModsReport] {
      lock.lock()
      defer { lock.unlock() }
      return reports
    }

    func add(_ report: ModsReport) {
      lock.lock()
      reports.append(report)
      lock.unlock()
    }
  }

  struct World: Sendable {
    let server: BridgeServer
    let endpoint: ModsIngestEndpoint
    let log: LogBox
    let omp: OmpAdapter
    let mods: ModsBox
    let hc: HcClient
    let streams: StreamBag
    /// fake hc 收到的 terminal.* 请求账本（每行 `{method, params}`）。
    let reqLog: URL

    /// fake hc 收到的发键（一次 `terminal.keys` 一批），照先后。
    func keyBatches() -> [[String]] {
      let lines = (try? String(contentsOf: reqLog, encoding: .utf8))?.split(separator: "\n") ?? []
      return lines.compactMap { line -> [String]? in
        guard let entry = HcJSON.parse(Data(line.utf8))?.object, entry["method"]?.string == "terminal.keys",
          let keys = entry["params"]?["keys"]?.array
        else { return nil }
        return keys.compactMap(\.string)
      }
    }
  }

  /// 开着的流的后台任务：用例收尾时先把它们停掉（不然关客户端要等这些流的调用超时，每条 15 秒）。
  final class StreamBag: @unchecked Sendable {
    private let lock = NSLock()
    private var tasks: [Task<Void, Never>] = []

    func add(_ task: Task<Void, Never>) {
      lock.lock()
      tasks.append(task)
      lock.unlock()
    }

    func stopAll() {
      lock.lock()
      let all = tasks
      tasks = []
      lock.unlock()
      for task in all { task.cancel() }
    }
  }

  /// 一条开着的 OpenProjected 流看到的东西。
  actor Seen {
    private(set) var list: Bridge_V1_ProjectedList?
    private(set) var events = 0
    /// 这条流怎么结束的：nil = 还开着。
    private(set) var end: String?

    func note(_ event: Bridge_V1_ProjectedEvent) {
      events += 1
      if case .list(let list) = event.kind { self.list = list }
    }

    func finish(_ how: String) { end = how }

    func finish(_ error: Error) {
      if let rpc = error as? RPCError { end = "error \(rpc.code) \(rpc.message)" } else { end = "error \(error)" }
    }

    var isOpen: Bool { end == nil }
    var adapterState: Bridge_V1_AdapterState? { list?.adapterState }
    var entryCount: Int { list?.entries.count ?? -1 }
    var more: Bool { list?.more ?? true }
  }

  typealias Chat = Bridge_V1_ChatService.Client<HTTP2ClientTransport.Posix>

  /// 起全套：fake hc（快照里 t2、t3 是 omp 终端）+ 登记了 Claude 与 omp 的适配器 + BridgeServer + 上报入口。
  /// `makeOmp` 缺省建一个读真实会话文件的 omp 适配器（06 的用例另有注入读法的）。
  /// `env` 并进 fake hc 的环境（09 的用例编排「扣住发键」「第 N 次发键失败」）。
  func withWorld(
    terminals: [HcJSON]? = nil,
    frames: [HcJSON] = [],
    env extra: [String: String] = [:],
    makeOmp: ((HcClient, @escaping @Sendable (String) -> Void) -> OmpAdapter)? = nil,
    _ body: (World, FrameGate) async throws -> Void
  ) async throws {
    let gate = FrameGate()
    let claudeDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("omp-loopback-claude-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: claudeDir, withIntermediateDirectories: true)
    let reqLog = FileManager.default.temporaryDirectory.appendingPathComponent("omp-loopback-req-\(UUID().uuidString)")
    // 这条用例建出来的临时目录与闸门文件，走的时候删掉（原先每跑一遍漏一个空目录、一个闸门文件）
    defer {
      try? FileManager.default.removeItem(at: claudeDir)
      try? FileManager.default.removeItem(atPath: gate.path)
      try? FileManager.default.removeItem(at: reqLog)
    }
    var env = ProcessInfo.processInfo.environment.merging([
      "FAKE_SNAPSHOT": String(
        decoding: HcJSON.object([
          "seq": .number(100),
          "terminals": .array(terminals ?? [ompTerm("t2", pid: ompPid), ompTerm("t3", pid: 2003)]),
        ]).encoded(), as: UTF8.self),
      "FAKE_REQ_LOG": reqLog.path,
    ]) { _, new in new }.merging(extra) { _, new in new }
    var framesFile: URL?
    if !frames.isEmpty {
      let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("omp-loopback-frames-\(UUID().uuidString).ndjson")
      try (frames.map { String(decoding: $0.encoded(), as: UTF8.self) }.joined(separator: "\n") + "\n")
        .write(to: url, atomically: true, encoding: .utf8)
      framesFile = url
      env = env.merging(gate.env(frames: url.path)) { _, new in new }
    }
    let hc = HcClient(options: .init(
      command: ["/usr/bin/python3", Self.fakeHcPath], env: env,
      heartbeatTimeout: .seconds(10), requestTimeout: .seconds(2)))
    let log = LogBox()
    let omp = makeOmp?(hc, { log.record($0) }) ?? OmpAdapter(hc: hc, log: { log.record($0) })
    let adapters = AdapterRegistry([ClaudeAdapter(hc: hc, options: .init(claudeDir: claudeDir)), omp])
    let agents = HcAgentSource(hc: hc, adapters: adapters)
    // 与宿主一样：omp 的角标数变了重推卡片（工具开始跑、跑完不改变 hc 的终端表）
    await omp.setOnToolsChange { [agents] in await agents.refresh(terminal: $0) }
    let chat = HcChatSource(hc: hc, adapters: adapters)
    // 与宿主一样：omp 的审批挂到会话流用的那张挂起审批表上（agent-adapters 08）
    await omp.setApprovals(chat.approvals)
    let dropApprovalsFollow = await chat.approvals.follow(hc)
    await agents.start()
    #expect(await awaitUntil { (try? await hc.request("hello", params: ["generation": 1])) != nil })
    let server = try await BridgeServer.start(agents: agents, chat: chat)
    let mods = ModsBox()
    let streams = StreamBag()
    let token = self.token
    let endpoint = try await ModsIngestEndpoint.start(
      token: { token }, log: { log.record($0) },
      sink: { mods.add($0) }, probes: ["omp": { await omp.ingest($0) }])
    // 与宿主一样挂上 hc 的变化（终端结束时清掉对上的会话）
    let dropFollow = await omp.follow()
    do {
      try await body(
        World(
          server: server, endpoint: endpoint, log: log, omp: omp, mods: mods, hc: hc, streams: streams, reqLog: reqLog),
        gate)
    } catch {
      await endpoint.stop()
      await dropFollow()
      await dropApprovalsFollow()
      server.stop()
      await agents.stop()
      throw error
    }
    await endpoint.stop()
    await dropFollow()
    await dropApprovalsFollow()
    server.stop()
    await agents.stop()
    if let framesFile { try? FileManager.default.removeItem(at: framesFile) }
  }

  func client<R: Sendable>(
    _ world: World,
    _ body: (Chat, Bridge_V1_AgentsService.Client<HTTP2ClientTransport.Posix>) async throws -> R
  ) async throws -> R {
    try await withGRPCClient(
      transport: .http2NIOPosix(
        target: .ipv4(host: world.server.host, port: world.server.port), transportSecurity: .plaintext)
    ) { grpc in
      do {
        let result = try await body(
          Bridge_V1_ChatService.Client(wrapping: grpc), Bridge_V1_AgentsService.Client(wrapping: grpc))
        world.streams.stopAll()
        return result
      } catch {
        world.streams.stopAll()
        throw error
      }
    }
  }

  /// 探头往上报入口 POST 一条；交出状态码。`token` 缺省带对的口令。
  func post(_ world: World, _ json: HcJSON, token: String? = "0123456789abcdef0123456789abcdef") async throws -> Int {
    var request = URLRequest(
      url: URL(string: "http://\(world.endpoint.host):\(world.endpoint.port)\(ModsIngestEndpoint.reportPath)")!)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    if let token { request.setValue(token, forHTTPHeaderField: ModsIngestEndpoint.tokenHeader) }
    let (_, response) = try await URLSession.shared.upload(for: request, from: json.encoded())
    return (response as? HTTPURLResponse)?.statusCode ?? -1
  }

  /// 同 `post`，发不出去算 -1（给 `#expect` 里用：宏展开里放不下 `try await`）。
  func posted(
    _ world: World, _ json: HcJSON, token: String? = "0123456789abcdef0123456789abcdef"
  ) async -> Int {
    (try? await post(world, json, token: token)) ?? -1
  }

  /// 开一条流一直读到底（后台任务里），`seen` 收它看到的首条整串、事件数与结束方式。
  func open(_ world: World, _ chat: Chat, _ terminal: String, limit: Int32 = 0, into seen: Seen) {
    let options = self.options
    world.streams.add(Task {
      do {
        _ = try await chat.openProjected(
          request: .init(message: .with {
            $0.terminal = terminal
            $0.limit = limit
          }), options: options
        ) { stream -> Int in
          var count = 0
          for try await event in stream.messages {
            count += 1
            await seen.note(event)
          }
          return count
        }
        await seen.finish("closed")
      } catch {
        await seen.finish(error)
      }
    })
  }

  /// 开一条流并等它拿到首条整串（流留在后台开着）。
  func openAndGet(_ world: World, _ chat: Chat, _ terminal: String, limit: Int32 = 0) async -> Seen {
    let seen = Seen()
    open(world, chat, terminal, limit: limit, into: seen)
    _ = await gotList(seen)
    return seen
  }

  /// 等这条流拿到首条整串。
  func gotList(_ seen: Seen) async -> Bool {
    await awaitUntil { await seen.list != nil }
  }

  /// 等这条流结束，交出它怎么结束的（一直没结束 = nil）。
  func ended(_ seen: Seen) async -> String? {
    _ = await awaitUntil { await seen.end != nil }
    return await seen.end
  }

  func count(_ lines: [String], _ needle: String) -> Int {
    lines.filter { $0.contains(needle) }.count
  }

  // MARK: - 没报到 → 提示

  /// 装了探头、这几条 omp 会话还没重启：首条整串为空、适配器状态「没报到」——手机据此显示重启提示。流开着等。
  @Test func beforeTheProbeReportsTheListSaysNotReported() async throws {
    try await withWorld() { world, _ in
      try await client(world) { chat, _ in
        for terminal in ["t2", "t3"] {
          let seen = await openAndGet(world, chat, terminal)
          #expect(await seen.entryCount == 0, "\(terminal) 整串为空")
          #expect(await seen.more == false)
          #expect(await seen.adapterState == .notReported, "\(terminal) 没报到")
          #expect(await seen.isOpen, "流开着等")
        }
      }
    }
  }

  // MARK: - 报到

  /// 探头一报到：打开时还挂着等的那条流以「会话换了」结束（手机重开），重开拿到的整串说「正常」；
  /// 别的终端不受影响。历史在 06 票：这一票对上之后内容仍为空。
  @Test func checkInEndsTheWaitingStreamAndTheReopenIsOk() async throws {
    try await withWorld() { world, _ in
      try await client(world) { chat, _ in
        let waiting = await openAndGet(world, chat, "t2")
        #expect(await waiting.adapterState == .notReported)

        #expect(await posted(world, hello(sid: "s-a")) == 200)

        #expect(await ended(waiting) == "error unavailable session_switched: t2", "报到：挂着的流以会话换了结束")
        let reopened = await openAndGet(world, chat, "t2")
        #expect(await reopened.adapterState == .ok)
        #expect(await reopened.entryCount == 0, "历史在 06 票，这一票内容仍为空")
        let other = await openAndGet(world, chat, "t3")
        #expect(await other.adapterState == .notReported, "别的终端不受影响")
      }
      let logged = world.log.lines.contains {
        $0.contains("终端 t2 对上了会话 s-a") && $0.contains("探头 herdr-chat-bridge@0.1.0") && $0.contains("omp 19.4.3")
      }
      #expect(logged, "第一次对上记一笔（探头与 omp 的版本）：\(world.log.lines)")
    }
  }

  /// 心跳 = 同一条会话的重复报到：不结束开着的流、不出任何事件、不重复记日志。
  @Test func heartbeatKeepsTheStreamOpen() async throws {
    try await withWorld() { world, _ in
      try await client(world) { chat, _ in
        #expect(await posted(world, hello(sid: "s-a")) == 200)
        let stream = await openAndGet(world, chat, "t2")
        #expect(await stream.adapterState == .ok)
        for _ in 0..<3 {
          #expect(await posted(world, hello(sid: "s-a", why: "heartbeat")) == 200)
        }
        try await Task.sleep(for: .milliseconds(300))
        #expect(await stream.isOpen, "心跳不结束流")
        #expect(await stream.events == 1, "只有首条整串，没有别的事件")
      }
      #expect(count(world.log.lines, "对上了会话") == 1, "心跳不重复记日志：\(world.log.lines)")
    }
  }

  /// 换会话（/new、/resume、fork）：探头带着新的会话号报到，开着的流以「会话换了」结束，重开是新的会话。
  @Test func sessionSwitchEndsTheStream() async throws {
    try await withWorld() { world, _ in
      try await client(world) { chat, _ in
        #expect(await posted(world, hello(sid: "s-a")) == 200)
        let stream = await openAndGet(world, chat, "t2")

        #expect(await posted(world, hello(sid: "s-b", why: "switch")) == 200)

        #expect(await ended(stream) == "error unavailable session_switched: t2", "换会话：流以会话换了结束")
        #expect(await world.omp.session(for: "t2")?.sessionId == "s-b")
        let reopened = await openAndGet(world, chat, "t2")
        #expect(await reopened.adapterState == .ok)
      }
      #expect(world.log.lines.contains { $0.contains("会话从 s-a 换成了 s-b") }, "\(world.log.lines)")
    }
  }

  /// 同一条终端上两个人在报（前一个 omp 被挂起没退、又起了一个）：hc 说谁是前台进程谁说了算。
  /// hc 表里前台还是旧进程时，新进程的报到先不认（回 409，它早点再报）；hc 跟上了就认它、换会话；
  /// 之后旧进程的心跳一律丢弃，只记一次日志，不换会话、不结束流。
  @Test func theForegroundProcessWinsWhenTwoReportOnOneTerminal() async throws {
    let frames = [
      frame(101, "t2", "foreground", ["argv": ["omp"], "cwd": "/tmp", "name": "omp", "pid": 2102])
    ]
    try await withWorld(frames: frames) { world, gate in
      try await client(world) { chat, _ in
        // 前一个 omp 先在
        #expect(await posted(world, hello(sid: "s-old", pid: ompPid)) == 200)
        let old = await openAndGet(world, chat, "t2")

        // hc 表里前台还是旧进程：新进程报的先不认
        #expect(await posted(world, hello(sid: "s-new", pid: 2102, why: "retry")) == 409)
        #expect(await old.isOpen)
        #expect(await world.omp.session(for: "t2")?.sessionId == "s-old")
        #expect(count(world.log.lines, "不是前台进程") == 1, "新进程被丢的那一次记一笔：\(world.log.lines)")

        // hc 跟上了：新进程的对上，旧会话的流结束
        gate.open()
        let caughtUp = await awaitUntil { await world.hc.get("t2")?.foreground?.pid == 2102 }
        #expect(caughtUp, "hc 表该跟上前台进程")
        #expect(await posted(world, hello(sid: "s-new", pid: 2102, why: "retry")) == 200)
        #expect(await ended(old) == "error unavailable session_switched: t2")
        let current = await openAndGet(world, chat, "t2")

        // 旧进程还在心跳：丢弃，只记一次
        #expect(await posted(world, hello(sid: "s-old", pid: ompPid, why: "heartbeat")) == 409)
        #expect(await posted(world, hello(sid: "s-old", pid: ompPid, why: "heartbeat")) == 409)
        #expect(await world.omp.session(for: "t2")?.sessionId == "s-new", "旧进程的心跳换不回去")
        try await Task.sleep(for: .milliseconds(200))
        #expect(await current.isOpen, "丢弃的报到不结束现在的流")
      }
      // 新进程被丢过一次、旧进程被丢过一次；同一个人第二次起不再记
      #expect(count(world.log.lines, "不是前台进程") == 2, "\(world.log.lines)")
    }
  }

  /// hc 没给这条终端的前台进程号时分不出谁是谁：以最近报到的为准。
  @Test func withoutAForegroundPidTheLatestCheckInWins() async throws {
    try await withWorld(terminals: [ompTerm("t4", pid: nil)]) { world, _ in
      #expect(await posted(world, hello(sid: "s-1", term: "t4", pid: 1)) == 200)
      #expect(await posted(world, hello(sid: "s-2", term: "t4", pid: 2)) == 200)
      #expect(await world.omp.session(for: "t4")?.sessionId == "s-2")
    }
  }

  /// 认不出终端的报到丢弃（回 409，探头会早点再报）并记日志，同一件事只记一次；别的会话不受影响。
  @Test func unmatchedCheckInsAreDroppedAndLoggedOnce() async throws {
    try await withWorld() { world, _ in
      try await client(world) { chat, _ in
        // 探头没读到终端号
        #expect(await posted(world, hello(sid: "s-x", term: nil)) == 409)
        #expect(await posted(world, hello(sid: "s-x", term: nil, why: "heartbeat")) == 409)
        // 终端不在 hc 表里
        #expect(await posted(world, hello(sid: "s-y", term: "t9")) == 409)
        #expect(await posted(world, hello(sid: "s-y", term: "t9", why: "heartbeat")) == 409)
        let seen = await openAndGet(world, chat, "t2")
        #expect(await seen.adapterState == .notReported, "丢掉的不算报到")
      }
      #expect(count(world.log.lines, "没带终端号") == 1, "同一件事只记一次：\(world.log.lines)")
      #expect(count(world.log.lines, "认不出终端 t9") == 1, "同一件事只记一次：\(world.log.lines)")
      #expect(await world.omp.session(for: "t2") == nil)
    }
  }

  /// 核对过的 omp 版本之外的不拦，只提一句（同一个版本不重复提）。
  @Test func anUncheckedOmpVersionIsStillAcceptedWithANote() async throws {
    try await withWorld() { world, _ in
      #expect(await posted(world, hello(sid: "s-a")) == 200)
      #expect(count(world.log.lines, "不在核对过的版本") == 0, "19.4.3 核对过：\(world.log.lines)")
      var next = hello(sid: "s-b", why: "switch").object ?? [:]
      next["agentVersion"] = .string("20.0.1")
      #expect(await posted(world, .object(next)) == 200)
      #expect(await posted(world, .object(next)) == 200)
      #expect(await world.omp.session(for: "t2")?.sessionId == "s-b", "不拦")
      #expect(count(world.log.lines, "不在核对过的版本") == 1, "别的大版本提一句、不重复：\(world.log.lines)")
    }
  }

  /// 终端结束了：它对上的会话清掉（hc 表变了的时候顺手做，没有定时器）。
  @Test func finishedTerminalForgetsItsCheckIn() async throws {
    let frames = [frame(101, "t2", "finished", ["exit_code": 0])]
    try await withWorld(frames: frames) { world, gate in
      #expect(await posted(world, hello(sid: "s-a")) == 200)
      gate.open()
      let forgotten = await awaitUntil { await world.omp.session(for: "t2") == nil }
      #expect(forgotten, "终端结束后它对上的会话该清掉")
    }
  }

  // MARK: - 口令与分流

  /// 探头的报到与 Mods 走同一个入口：口令缺失一律 401，到不了适配器。
  @Test func probeCheckInsNeedTheToken() async throws {
    try await withWorld() { world, _ in
      try await client(world) { chat, _ in
        #expect(await posted(world, hello(sid: "s-a"), token: nil) == 401)
        let before = await openAndGet(world, chat, "t2")
        #expect(await before.adapterState == .notReported)
        #expect(await posted(world, hello(sid: "s-a")) == 200)
        #expect(await ended(before) == "error unavailable session_switched: t2")
      }
    }
  }

  /// 上报入口按信封里的 agent 种类分流：不带的是 Mods 的上报（照旧进实时会话台）；探头的报到只认 hello，
  /// 没接的种类与别的事件 422。
  @Test func entryRoutesByAgentKind() async throws {
    try await withWorld() { world, _ in
      let mods: HcJSON = ["v": 1, "ev": "turn_done", "sid": "sess-1", "term": "t2", "t": 1]
      #expect(await posted(world, mods) == 200)
      #expect(world.mods.all.count == 1, "不带 agent 的是 Mods 的上报")

      #expect(await posted(world, hello(sid: "s-a", agent: "codex")) == 422)
      #expect(world.log.lines.contains { $0.contains("agent codex 没有接") }, "没接的种类记形状：\(world.log.lines)")

      let delta: HcJSON = ["v": 1, "agent": "omp", "ev": "delta", "sid": "s-a", "term": "t2", "text": "x"]
      #expect(await posted(world, delta) == 422)
      #expect(await world.omp.session(for: "t2") == nil, "认不出的不落到适配器")
    }
  }
}
