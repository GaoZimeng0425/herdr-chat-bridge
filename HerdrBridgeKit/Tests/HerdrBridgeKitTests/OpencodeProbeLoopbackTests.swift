import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// agent-adapters 10 主缝：fake hc + opencode 适配器 + 真上报入口（回环 HTTP）+ 真实 gRPC 客户端。
/// 输入 = opencode 插件的报到（与真插件同一条路：POST 进上报入口）与 hc 的状态事件；输出 = OpenProjected 流上的首条整串、
/// 这条流什么时候以什么结束、日志。不看适配器内部怎么记。
@Suite
struct OpencodeProbeLoopbackTests {

  static let fakeHcPath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures/fake_hc.py").path

  let token = "0123456789abcdef0123456789abcdef"
  /// fake hc 快照里 opencode 终端 t2 的前台进程号（插件报的 pid 与它对得上：插件就在 TUI 进程里）。
  let opencodePid: Int32 = 3002

  var options: CallOptions {
    var options = CallOptions.defaults
    options.timeout = .seconds(15)
    return options
  }

  typealias Chat = Bridge_V1_ChatService.Client<HTTP2ClientTransport.Posix>

  // MARK: - 夹具

  /// opencode 终端（上报过状态）。`pid` nil = hc 没给前台进程号。
  func opencodeTerm(_ address: String, pid: Int32?) -> HcJSON {
    var term: [String: HcJSON] = [
      "address": .string(address), "state": .string("live"),
      "status": .object(["app": .string("opencode"), "state": .string("idle")]),
      "status_ms": .number(1_793_880_646_891), "turn": .number(0), "title": .string("opencode-\(address)"),
      "labels": .object([:]),
    ]
    term["foreground"] = pid.map {
      .object(["pid": .number(Double($0)), "name": .string("opencode.exe"), "cwd": .string("/tmp")])
    }
    return .object(term)
  }

  /// 通知帧：`type` 与 `data` 照 hc 的形状。
  func frame(_ seq: Int, _ address: String, _ type: String, _ data: HcJSON) -> HcJSON {
    ["jsonrpc": "2.0", "method": .string("event"), "params": .object([
      "seq": .number(Double(seq)), "terminal": .string(address), "type": .string(type), "data": data,
    ])]
  }

  /// hc 的状态事件：opencode 在忙 / 等人时把在忙的会话号列成子记录（hc schema：`records`，键即会话号）；空闲时没有。
  func statusFrame(_ seq: Int, _ address: String, _ state: String, sessions: [String] = []) -> HcJSON {
    var data: [String: HcJSON] = ["status": ["app": "opencode", "state": .string(state)], "reported": true]
    if !sessions.isEmpty {
      data["records"] = .object(Dictionary(uniqueKeysWithValues: sessions.map { ($0, ["app": "opencode", "state": .string(state)]) }))
    }
    return frame(seq, address, "status", .object(data))
  }

  /// 插件的一报道到（线上格式见 `ProbeHello` 的头注释）。`term` nil = 插件没读到终端号；`sid` 空串 = 这个终端现在不在任何一条
  /// 有编号的会话上（刚 `/new`，还没发过第一句）。opencode 的会话在它自己的服务里，没有会话文件，所以不带 `file`。
  func hello(
    sid: String, term: String? = "t2", pid: Int32? = 3002, agent: String = "opencode", why: String = "start"
  ) -> HcJSON {
    var json: [String: HcJSON] = [
      "v": .number(1), "agent": .string(agent), "ev": .string("hello"),
      "probe": .object(["name": .string("herdr-chat-bridge"), "version": .string("0.1.0")]),
      "agentVersion": .string("2.4.5"), "sid": .string(sid), "why": .string(why), "t": .number(1_764_498_300_000),
    ]
    json["term"] = term.map { .string($0) } ?? .null
    json["pid"] = pid.map { .number(Double($0)) } ?? .null
    return .object(json)
  }

  struct World: Sendable {
    let server: BridgeServer
    let endpoint: ModsIngestEndpoint
    let log: LogBox
    let opencode: OpencodeAdapter
    let hc: HcClient
    let streams: StreamBag
    /// opencode 本机服务的桩与写给适配器的登记文件（agent-adapters 11）：用例绝不碰这台机器上真的服务。
    let stub: OpencodeStub
    let registration: String
  }

  /// 桩的口令。
  let stubPassword = "stub-password-7f3a9c"

  /// 按真服务的样子写登记文件（id / version / url / pid / password）。`password` nil = 登记里不带口令。
  func writeRegistration(_ world: World, password: String? = "stub-password-7f3a9c", url: String? = nil) throws {
    var fields: [String: HcJSON] = [
      "id": "ac757413-79b9-429d-be27-2d4aadb5b198", "version": "2.4.5",
      "url": .string(url ?? world.stub.url), "pid": 66_870,
    ]
    if let password { fields["password"] = .string(password) }
    try HcJSON.object(fields).encoded().write(to: URL(fileURLWithPath: world.registration))
  }

  /// 起全套：fake hc（快照里 t2、t3 是 opencode 终端）+ 登记了 Claude 与 opencode 的适配器 + BridgeServer + 上报入口
  /// + opencode 本机服务的桩（登记文件在临时目录里，适配器照产品的样子从登记找服务）。
  func withWorld(
    terminals: [HcJSON]? = nil,
    frames: [HcJSON] = [],
    _ body: (World, FrameGate) async throws -> Void
  ) async throws {
    let gate = FrameGate()
    let claudeDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("opencode-loopback-claude-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: claudeDir, withIntermediateDirectories: true)
    let registration = claudeDir.appendingPathComponent("service.json").path
    // 这条用例建出来的临时目录与闸门文件，走的时候删掉
    defer {
      try? FileManager.default.removeItem(at: claudeDir)
      try? FileManager.default.removeItem(atPath: gate.path)
    }
    let stub = try await OpencodeStub.start(password: stubPassword)
    defer { Task { await stub.stop() } }
    try HcJSON.object([
      "id": "ac757413-79b9-429d-be27-2d4aadb5b198", "version": "2.4.5", "url": .string(stub.url),
      "pid": 66_870, "password": .string(stubPassword),
    ]).encoded().write(to: URL(fileURLWithPath: registration))
    var env = ProcessInfo.processInfo.environment
    env["FAKE_SNAPSHOT"] = String(
      decoding: HcJSON.object([
        "seq": .number(100),
        "terminals": .array(terminals ?? [opencodeTerm("t2", pid: opencodePid), opencodeTerm("t3", pid: 3003)]),
      ]).encoded(), as: UTF8.self)
    var framesFile: URL?
    if !frames.isEmpty {
      let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("opencode-loopback-frames-\(UUID().uuidString).ndjson")
      try (frames.map { String(decoding: $0.encoded(), as: UTF8.self) }.joined(separator: "\n") + "\n")
        .write(to: url, atomically: true, encoding: .utf8)
      framesFile = url
      env = env.merging(gate.env(frames: url.path)) { _, new in new }
    }
    let hc = HcClient(options: .init(
      command: ["/usr/bin/python3", Self.fakeHcPath], env: env,
      heartbeatTimeout: .seconds(10), requestTimeout: .seconds(2)))
    let log = LogBox()
    let opencode = OpencodeAdapter(
      hc: hc, log: { log.record($0) }, service: OpencodeService(registrationFile: registration))
    let adapters = AdapterRegistry([ClaudeAdapter(hc: hc, options: .init(claudeDir: claudeDir)), opencode])
    let agents = HcAgentSource(hc: hc, adapters: adapters)
    let chat = HcChatSource(hc: hc, adapters: adapters)
    await agents.start()
    #expect(await awaitUntil { (try? await hc.request("hello", params: ["generation": 1])) != nil })
    let server = try await BridgeServer.start(agents: agents, chat: chat)
    let streams = StreamBag()
    let token = self.token
    let endpoint = try await ModsIngestEndpoint.start(
      token: { token }, log: { log.record($0) },
      sink: { _ in }, probes: ["opencode": { await opencode.ingest($0) }])
    // 与宿主一样挂上 hc 的变化（终端结束时清掉对上的会话；状态里带的会话号拿来核对）
    let dropFollow = await opencode.follow()
    do {
      try await body(
        World(
          server: server, endpoint: endpoint, log: log, opencode: opencode, hc: hc, streams: streams,
          stub: stub, registration: registration), gate)
    } catch {
      await endpoint.stop()
      await dropFollow()
      server.stop()
      await agents.stop()
      throw error
    }
    await endpoint.stop()
    await dropFollow()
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

  /// 插件往上报入口 POST 一条；交出状态码。`token` 缺省带对的口令。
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
  func posted(_ world: World, _ json: HcJSON, token: String? = "0123456789abcdef0123456789abcdef") async -> Int {
    (try? await post(world, json, token: token)) ?? -1
  }

  /// 开一条流一直读到底（后台任务里），`seen` 收它看到的首条整串、事件数与结束方式。
  func open(_ world: World, _ chat: Chat, _ terminal: String, into seen: Seen, limit: Int32 = 0) {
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
    open(world, chat, terminal, into: seen, limit: limit)
    _ = await gotList(seen)
    return seen
  }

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

  /// 装了插件、这个终端上的 opencode 还没报过到：首条整串为空、适配器状态「没报到」——手机据此显示 opencode 的提示。流开着等。
  @Test func beforeThePluginChecksInTheListSaysNotReported() async throws {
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

  /// 插件一报到：打开时还挂着等的那条流以「会话换了」结束（手机重开），重开拿到的整串说「正常」；别的终端不受影响。
  /// 桩上没有 `ses_a` 这条会话：重开是「正常」的空会话（服务里没有的会话按空的算，11）。
  @Test func checkInEndsTheWaitingStreamAndTheReopenIsOk() async throws {
    try await withWorld() { world, _ in
      try await client(world) { chat, _ in
        let waiting = await openAndGet(world, chat, "t2")
        #expect(await waiting.adapterState == .notReported)

        #expect(await posted(world, hello(sid: "ses_a")) == 200)

        #expect(await ended(waiting) == "error unavailable session_switched: t2", "报到：挂着的流以会话换了结束")
        let reopened = await openAndGet(world, chat, "t2")
        #expect(await reopened.adapterState == .ok)
        #expect(await reopened.entryCount == 0, "服务里没有这条会话：空会话")
        let other = await openAndGet(world, chat, "t3")
        #expect(await other.adapterState == .notReported, "别的终端不受影响")
      }
      let logged = world.log.lines.contains {
        $0.contains("opencode: 终端 t2 对上了会话 ses_a") && $0.contains("插件 herdr-chat-bridge@0.1.0")
          && $0.contains("opencode 2.4.5")
      }
      #expect(logged, "第一次对上记一笔（插件与 opencode 的版本）：\(world.log.lines)")
    }
  }

  /// 心跳 = 同一条会话的重复报到：不结束开着的流、不出任何事件、不重复记日志。
  @Test func heartbeatKeepsTheStreamOpen() async throws {
    try await withWorld() { world, _ in
      try await client(world) { chat, _ in
        #expect(await posted(world, hello(sid: "ses_a")) == 200)
        let stream = await openAndGet(world, chat, "t2")
        #expect(await stream.adapterState == .ok)
        for _ in 0..<3 {
          #expect(await posted(world, hello(sid: "ses_a", why: "heartbeat")) == 200)
        }
        try await Task.sleep(for: .milliseconds(300))
        #expect(await stream.isOpen, "心跳不结束流")
        #expect(await stream.events == 1, "只有首条整串，没有别的事件")
      }
      #expect(count(world.log.lines, "对上了会话") == 1, "心跳不重复记日志：\(world.log.lines)")
    }
  }

  /// 换会话（`/sessions` 里选了另一条、切了标签页、发出了第一句）：插件带着新的会话号报到，开着的流以「会话换了」结束，
  /// 重开是新的会话。
  @Test func switchingTheSessionEndsTheStream() async throws {
    try await withWorld() { world, _ in
      try await client(world) { chat, _ in
        #expect(await posted(world, hello(sid: "ses_a")) == 200)
        let stream = await openAndGet(world, chat, "t2")

        #expect(await posted(world, hello(sid: "ses_b", why: "switch")) == 200)

        #expect(await ended(stream) == "error unavailable session_switched: t2", "换会话：流以会话换了结束")
        #expect(await world.opencode.sessionId(for: "t2") == "ses_b")
        let reopened = await openAndGet(world, chat, "t2")
        #expect(await reopened.adapterState == .ok)
      }
      #expect(world.log.lines.contains { $0.contains("会话从 ses_a 换成了 ses_b") }, "\(world.log.lines)")
    }
  }

  /// opencode 的 `/new` 只是切回首页，会话号要到第一句发出时才有：插件这时报空会话号。算对上了——开着的流照样结束
  /// （不然手机一直挂着上一条会话），重开是「正常」的空会话；第一句一发、会话号有了，再结束一次。
  @Test func aNewSessionWithoutAnIdYetReplacesTheOldOne() async throws {
    try await withWorld() { world, _ in
      try await client(world) { chat, _ in
        #expect(await posted(world, hello(sid: "ses_a")) == 200)
        let old = await openAndGet(world, chat, "t2")

        #expect(await posted(world, hello(sid: "", why: "switch")) == 200, "空会话号也是一声报到")

        #expect(await ended(old) == "error unavailable session_switched: t2")
        #expect(await world.opencode.sessionId(for: "t2") == "")
        let fresh = await openAndGet(world, chat, "t2")
        #expect(await fresh.adapterState == .ok, "还没有会话号的新会话是接上了的")
        #expect(await fresh.entryCount == 0)
        // 心跳：还是没有会话号
        #expect(await posted(world, hello(sid: "", why: "heartbeat")) == 200)
        try await Task.sleep(for: .milliseconds(200))
        #expect(await fresh.isOpen, "同一条（没有编号的）会话的重复报到不结束流")

        // 第一句发出去了：会话号有了
        #expect(await posted(world, hello(sid: "ses_new", why: "switch")) == 200)
        #expect(await ended(fresh) == "error unavailable session_switched: t2")
        #expect(await world.opencode.sessionId(for: "t2") == "ses_new")
      }
      let logged = world.log.lines.contains { $0.contains("会话从 ses_a 换成了（还没有编号的新会话）") }
      #expect(logged, "换成还没有编号的新会话记一笔：\(world.log.lines)")
    }
  }

  /// 一启动就在还没有会话号的新会话上（opencode 不带参数启动停在首页）：同样是第一次对上，记一笔。
  @Test func checkingInOnANamelessSessionCountsAsBound() async throws {
    try await withWorld() { world, _ in
      try await client(world) { chat, _ in
        let waiting = await openAndGet(world, chat, "t2")
        #expect(await posted(world, hello(sid: "")) == 200)
        #expect(await ended(waiting) == "error unavailable session_switched: t2")
        let opened = await openAndGet(world, chat, "t2")
        #expect(await opened.adapterState == .ok)
      }
      #expect(count(world.log.lines, "终端 t2 对上了，现在不在任何一条有编号的会话上") == 1, "\(world.log.lines)")
    }
  }

  // MARK: - hc 状态里的会话号只作核对

  /// opencode 在忙 / 等人时，hc 的状态里带着会话号。它只用来核对：与插件报的当前会话不一致就记一笔日志，以插件为准——
  /// 对上的会话不动、开着的流不结束、不出事件。同一件事不反复记；对得上时不记。
  @Test func hcStatusSessionIdsAreOnlyACrossCheck() async throws {
    let frames = [
      statusFrame(101, "t2", "working", sessions: ["ses_other"]),
      statusFrame(102, "t2", "working", sessions: ["ses_other"]),
      statusFrame(103, "t2", "working", sessions: ["ses_a"]),
    ]
    try await withWorld(frames: frames) { world, gate in
      #expect(await posted(world, hello(sid: "ses_a")) == 200)
      try await client(world) { chat, _ in
        let stream = await openAndGet(world, chat, "t2")
        gate.open()
        let caughtUp = await awaitUntil { await world.hc.get("t2")?.recordIds == ["ses_a"] }
        #expect(caughtUp, "fake hc 的三条状态都到了")
        try await Task.sleep(for: .milliseconds(300))
        #expect(await stream.isOpen, "核对不动开着的流")
        #expect(await stream.events == 1, "也不出事件")
      }
      #expect(count(world.log.lines, "对不上；以插件为准") == 1, "只记一笔：\(world.log.lines)")
      let logged = world.log.lines.contains {
        $0.contains("opencode: hc 报终端 t2 在忙 / 等人的会话是 ses_other") && $0.contains("当前会话是 ses_a")
      }
      #expect(logged, "\(world.log.lines)")
      #expect(await world.opencode.sessionId(for: "t2") == "ses_a", "以插件为准")
    }
  }

  /// 换成还没有会话号的新会话后，hc 还报着上一条在忙：同样记一笔，说清插件报的是「还没有编号的新会话」。
  @Test func aNamelessSessionIsCrossCheckedToo() async throws {
    let frames = [statusFrame(101, "t2", "working", sessions: ["ses_a"])]
    try await withWorld(frames: frames) { world, gate in
      #expect(await posted(world, hello(sid: "")) == 200)
      gate.open()
      let caughtUp = await awaitUntil { await world.hc.get("t2")?.recordIds == ["ses_a"] }
      #expect(caughtUp)
      try await Task.sleep(for: .milliseconds(300))
      #expect(count(world.log.lines, "对不上；以插件为准") == 1, "\(world.log.lines)")
      #expect(
        world.log.lines.contains { $0.contains("当前会话是（还没有编号的新会话）") }, "\(world.log.lines)")
    }
  }

  /// opencode 的界面共用一个后台服务：别的终端里一条会话在忙，这个终端的 hc 记录里也会列它（2026-12-08 真机日志）。
  /// 列的恰好是别的终端对上的会话时不算对不上、不记日志；列的是谁都没对上的会话才记。
  @Test func aBusySessionFromAnotherTerminalIsNotAMismatch() async throws {
    let frames = [
      statusFrame(101, "t2", "working", sessions: ["ses_b"]),
      statusFrame(102, "t2", "working", sessions: ["ses_b", "ses_other"]),
    ]
    try await withWorld(frames: frames) { world, gate in
      #expect(await posted(world, hello(sid: "ses_a")) == 200)
      #expect(await posted(world, hello(sid: "ses_b", term: "t3", pid: 3003)) == 200)
      gate.open()
      let caughtUp = await awaitUntil { await world.hc.get("t2")?.recordIds == ["ses_b", "ses_other"] }
      #expect(caughtUp)
      try await Task.sleep(for: .milliseconds(300))
      let mismatches = world.log.lines.filter { $0.contains("对不上；以插件为准") }
      #expect(mismatches.count == 1, "只有谁都没对上的那一条算对不上：\(world.log.lines)")
      #expect(mismatches.first?.contains("在忙 / 等人的会话是 ses_other，") == true, "\(mismatches)")
    }
  }

  // MARK: - 卡片

  /// 卡片上「有可打开的会话记录」：对上了有编号的会话才有；还没对上、或者还没有会话号的新会话没有。
  @Test func theCardOffersATranscriptOnceANumberedSessionIsBound() async throws {
    let dispatch = AdapterDispatchLoopbackTests()
    try await withWorld { world, _ in
      try await client(world) { chat, watch in
        let before = dispatch.agent(try await dispatch.firstSnapshot(watch), "t2")?.withTranscript
        #expect(before == false, "没对上")

        #expect(await posted(world, hello(sid: "ses_a")) == 200)
        let bound = dispatch.agent(try await dispatch.firstSnapshot(watch), "t2")?.withTranscript
        #expect(bound == true, "对上了有编号的会话")

        #expect(await posted(world, hello(sid: "", why: "switch")) == 200)
        let nameless = dispatch.agent(try await dispatch.firstSnapshot(watch), "t2")?.withTranscript
        #expect(nameless == false, "还没有会话号的新会话没有记录可打开")
      }
    }
  }

  // MARK: - 终端结束

  /// 终端结束了：它上面开着的流以「会话换了」结束（手机重开时 bridge 说这条终端不在了）——不至于对着一条再也不会有事件的流干等。
  @Test func finishedTerminalEndsTheStreamsOpenedOnIt() async throws {
    let frames = [frame(101, "t2", "finished", ["exit_code": 0])]
    try await withWorld(frames: frames) { world, gate in
      #expect(await posted(world, hello(sid: "ses_a")) == 200)
      try await client(world) { chat, _ in
        let opened = await openAndGet(world, chat, "t2")
        #expect(await opened.adapterState == .ok)
        gate.open()
        #expect(await ended(opened) == "error unavailable session_switched: t2")
      }
    }
  }

  /// 终端结束了：它对上的会话清掉（hc 表变了的时候顺手做，没有定时器）。
  @Test func finishedTerminalForgetsItsCheckIn() async throws {
    let frames = [frame(101, "t2", "finished", ["exit_code": 0])]
    try await withWorld(frames: frames) { world, gate in
      #expect(await posted(world, hello(sid: "ses_a")) == 200)
      gate.open()
      let forgotten = await awaitUntil { await world.opencode.sessionId(for: "t2") == nil }
      #expect(forgotten, "终端结束后它对上的会话该清掉")
    }
  }

  // MARK: - 口令与分流

  /// 插件的报到与 Mods 走同一个入口：口令缺失一律 401，到不了适配器。
  @Test func probeCheckInsNeedTheToken() async throws {
    try await withWorld { world, _ in
      try await client(world) { chat, _ in
        #expect(await posted(world, hello(sid: "ses_a"), token: nil) == 401)
        let before = await openAndGet(world, chat, "t2")
        #expect(await before.adapterState == .notReported)
        #expect(await posted(world, hello(sid: "ses_a")) == 200)
        #expect(await ended(before) == "error unavailable session_switched: t2")
      }
    }
  }

  /// 上报入口按信封里的 agent 种类分流：opencode 的报到进 opencode 的适配器；别的事件、没接的种类 422，不落到适配器。
  @Test func entryRoutesByAgentKind() async throws {
    try await withWorld { world, _ in
      let delta: HcJSON = ["v": 1, "agent": "opencode", "ev": "live", "sid": "ses_a", "term": "t2", "items": []]
      #expect(await posted(world, delta) == 422)
      #expect(await world.opencode.sessionId(for: "t2") == nil, "认不出的不落到适配器")

      #expect(await posted(world, hello(sid: "ses_a", agent: "codex")) == 422)
      #expect(world.log.lines.contains { $0.contains("agent codex 没有接") }, "没接的种类记形状：\(world.log.lines)")
    }
  }

  /// 认不出终端的报到丢弃（回 409，插件会早点再报）并记日志，同一件事只记一次；别的会话不受影响。
  @Test func unmatchedCheckInsAreDroppedAndLoggedOnce() async throws {
    try await withWorld { world, _ in
      try await client(world) { chat, _ in
        // 插件没读到终端号
        #expect(await posted(world, hello(sid: "ses_x", term: nil)) == 409)
        #expect(await posted(world, hello(sid: "ses_x", term: nil, why: "heartbeat")) == 409)
        // 终端不在 hc 表里
        #expect(await posted(world, hello(sid: "ses_y", term: "t9")) == 409)
        #expect(await posted(world, hello(sid: "ses_y", term: "t9", why: "heartbeat")) == 409)
        let seen = await openAndGet(world, chat, "t2")
        #expect(await seen.adapterState == .notReported, "丢掉的不算报到")
      }
      #expect(count(world.log.lines, "opencode: 探头的报到没带终端号") == 1, "同一件事只记一次：\(world.log.lines)")
      #expect(count(world.log.lines, "opencode: 认不出终端 t9") == 1, "同一件事只记一次：\(world.log.lines)")
      #expect(await world.opencode.sessionId(for: "t2") == nil)
    }
  }

  /// 同一条终端上两个 opencode 在报（前一个被挂起没退、又起了一个）：hc 说谁是前台进程谁说了算。前台进程报到了就换它；
  /// 旧进程之后的心跳丢弃，只记一次日志，不换会话、不结束流。
  @Test func theForegroundProcessWinsWhenTwoReportOnOneTerminal() async throws {
    try await withWorld() { world, _ in
      try await client(world) { chat, _ in
        // bridge 刚重启：被挂起的旧进程先报，先对上
        #expect(await posted(world, hello(sid: "ses_old", pid: 3999)) == 200)
        let old = await openAndGet(world, chat, "t2")

        // 前台进程报到了：换它，旧会话的流结束
        #expect(await posted(world, hello(sid: "ses_new", pid: opencodePid)) == 200)
        #expect(await ended(old) == "error unavailable session_switched: t2")
        let current = await openAndGet(world, chat, "t2")

        // 旧进程还在心跳：丢弃，只记一次
        #expect(await posted(world, hello(sid: "ses_old", pid: 3999, why: "heartbeat")) == 409)
        #expect(await posted(world, hello(sid: "ses_old", pid: 3999, why: "heartbeat")) == 409)
        #expect(await world.opencode.sessionId(for: "t2") == "ses_new", "旧进程的心跳换不回去")
        try await Task.sleep(for: .milliseconds(200))
        #expect(await current.isOpen, "丢弃的报到不结束现在的流")
      }
      #expect(count(world.log.lines, "opencode: 终端 t2 的前台进程是 3002") == 1, "\(world.log.lines)")
    }
  }

  /// 核对过的 opencode 版本之外的不拦，只提一句（同一个版本不重复提）。
  @Test func anUncheckedOpencodeVersionIsStillAcceptedWithANote() async throws {
    try await withWorld { world, _ in
      #expect(await posted(world, hello(sid: "ses_a")) == 200)
      #expect(count(world.log.lines, "不在核对过的版本") == 0, "2.4.5 核对过：\(world.log.lines)")
      var next = hello(sid: "ses_b", why: "switch").object ?? [:]
      next["agentVersion"] = .string("3.0.0")
      #expect(await posted(world, .object(next)) == 200)
      #expect(await posted(world, .object(next)) == 200)
      #expect(await world.opencode.sessionId(for: "t2") == "ses_b", "不拦")
      #expect(count(world.log.lines, "不在核对过的版本") == 1, "别的大版本提一句、不重复：\(world.log.lines)")
    }
  }
}
