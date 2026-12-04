import Foundation
import Testing
@testable import HerdrBridgeKit

/// agent-adapters 05：仓里这份 omp 探头的真脚本——走真安装器装进沙箱、按 omp 的方式加载（实验台 `omp_probe_harness.mjs`
/// 用假的 pi 驱动），它发出的上报打到真的上报入口、落到 omp 适配器。输入 = 会话事件与「定时器什么时候响」；输出 = 它发出
/// 的每一条请求（送到哪、带了什么）与 bridge 那头对上的会话。需要本机的 bun（omp 自己的运行时）。
@Suite(.enabled(if: JSRuntime.bun != nil, "本机没有 bun（omp 的运行时）"))
struct OmpProbeScriptTests {

  static let fakeHcPath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures/fake_hc.py").path

  let token = "0123456789abcdef0123456789abcdef"

  // MARK: - 夹具

  /// omp 终端（上报过状态）。
  func ompTerm(_ address: String) -> HcJSON {
    [
      "address": .string(address), "state": .string("live"),
      "status": .object(["app": .string("omp"), "state": .string("idle")]),
      "foreground": .object(["name": .string("omp"), "cwd": .string("/tmp")]),
    ]
  }

  /// 一套「bridge」：上报入口 + omp 适配器。
  struct Bridge {
    let endpoint: ModsIngestEndpoint
    let omp: OmpAdapter
  }

  /// fake hc（t2 是 omp 终端）。
  func withHc(_ body: (HcClient) async throws -> Void) async throws {
    let env = ProcessInfo.processInfo.environment.merging([
      "FAKE_SNAPSHOT": String(
        decoding: HcJSON.object(["seq": .number(100), "terminals": .array([ompTerm("t2")])]).encoded(), as: UTF8.self),
    ]) { _, new in new }
    let hc = HcClient(options: .init(
      command: ["/usr/bin/python3", Self.fakeHcPath], env: env,
      heartbeatTimeout: .seconds(10), requestTimeout: .seconds(2)))
    let agents = HcAgentSource(hc: hc, adapters: AdapterRegistry([]))
    await agents.start()
    #expect(await awaitUntil { (try? await hc.request("hello", params: ["generation": 1])) != nil })
    do {
      try await body(hc)
    } catch {
      await agents.stop()
      throw error
    }
    await agents.stop()
  }

  /// 起「bridge」的上报入口，并把入口配置写进装好的探头目录（宿主每次起入口都这么写）。
  func startBridge(hc: HcClient, sandbox: ProbeSandbox) async throws -> Bridge {
    let omp = OmpAdapter(hc: hc, log: { [log = sandbox.log] in log.record($0) })
    let token = self.token
    let endpoint = try await ModsIngestEndpoint.start(
      token: { token }, log: { [log = sandbox.log] in log.record($0) }, sink: { _ in },
      probes: ["omp": { await omp.ingest($0) }])
    try sandbox.writeEndpoint(port: endpoint.port, token: token)
    return Bridge(endpoint: endpoint, omp: omp)
  }

  /// 装好探头、起 bridge、起实验台。
  func withProbe(
    _ body: (ProbeSandbox, HcClient, Bridge, Harness) async throws -> Void
  ) async throws {
    let sandbox = try ProbeSandbox()
    let outcome = try await sandbox.installer.ensureInstalled()
    #expect(outcome == .installed)
    try await withHc { hc in
      let bridge = try await startBridge(hc: hc, sandbox: sandbox)
      let harness = try sandbox.makeHarness()
      let ready = await harness.nth("ready", 1)
      #expect(ready != nil, "实验台该起得来")
      do {
        try await body(sandbox, hc, bridge, harness)
      } catch {
        await harness.quit()
        await bridge.endpoint.stop()
        throw error
      }
      await harness.quit()
      await bridge.endpoint.stop()
    }
  }

  func start(_ harness: Harness, term: String? = "t2", sid: String = "s-a") {
    var command: [String: HcJSON] = [
      "cmd": .string("start"), "sid": .string(sid), "file": .string("/tmp/\(sid).jsonl"),
    ]
    command["term"] = term.map { .string($0) } ?? .null
    harness.send(command)
  }

  func event(_ harness: Harness, _ name: String, sid: String? = nil) {
    var command: [String: HcJSON] = ["cmd": .string("event"), "name": .string(name)]
    if let sid {
      command["sid"] = .string(sid)
      command["file"] = .string("/tmp/\(sid).jsonl")
    }
    harness.send(command)
  }

  func fire(_ harness: Harness) {
    harness.send(["cmd": .string("fire")])
  }

  func lines(_ sandbox: ProbeSandbox, _ needle: String) -> Int {
    sandbox.log.lines.filter { $0.contains(needle) }.count
  }

  // MARK: - 报到

  /// 会话启动报一声：终端、会话、会话文件、进程号、探头与 omp 的版本都在里面，带口令，bridge 那头对上；
  /// 事件回调不等网络；下一拍排在一个心跳之后。
  @Test func sessionStartChecksInWithEverythingTheBridgeNeeds() async throws {
    try await withProbe { sandbox, _, bridge, harness in
      start(harness)

      let posted = await harness.nth("posted", 1)
      #expect(posted?["status"]?.intValue == 200)
      #expect(posted?["agent"]?.string == "omp")
      #expect(posted?["ev"]?.string == "hello")
      #expect(posted?["why"]?.string == "start")
      #expect(posted?["sid"]?.string == "s-a")
      #expect(posted?["term"]?.string == "t2")
      #expect(posted?["file"]?.string == "/tmp/s-a.jsonl")
      #expect(posted?["hasToken"]?.bool == true)
      #expect(posted?["probe"]?["name"]?.string == "herdr-chat-bridge")
      #expect(posted?["probe"]?["version"]?.string == "0.1.0")
      #expect(posted?["probe"]?.object?.count == 2, "probe 只报名字与版本，不把整份 probe.json 带上")
      #expect(posted?["agentVersion"]?.string == "19.4.3")
      #expect(posted?["pid"]?.int64 == Int64(harness.pid), "报的是 omp 进程自己的进程号")

      let fired = await harness.nth("fired", 1)
      #expect(fired?["name"]?.string == "session_start")
      #expect(fired?["returned"]?.string == "sync", "事件回调不等网络")
      let timer = await harness.nth("timer", 1)
      #expect(timer?["delay"]?.intValue == 15_000, "下一拍是一个心跳之后")

      let matched = await awaitUntil { await bridge.omp.session(for: "t2")?.sessionId == "s-a" }
      #expect(matched, "bridge 那头对上会话")
      #expect(lines(sandbox, "终端 t2 对上了会话 s-a") == 1)
    }
  }

  /// 心跳 = 同一份报到重发：会话没变，bridge 那头什么都不动，下一拍还是一个心跳之后。
  @Test func aHeartbeatIsTheSameCheckInAgain() async throws {
    try await withProbe { sandbox, _, bridge, harness in
      start(harness)
      #expect(await harness.nth("posted", 1) != nil)
      let before = await bridge.omp.session(for: "t2")

      fire(harness)
      let posted = await harness.nth("posted", 2)
      #expect(posted?["status"]?.intValue == 200)
      #expect(posted?["why"]?.string == "heartbeat")
      #expect(posted?["sid"]?.string == "s-a")
      #expect(await harness.nth("timer", 2)?["delay"]?.intValue == 15_000)
      let after = await bridge.omp.session(for: "t2")
      #expect(after?.sessionId == before?.sessionId)
      #expect(lines(sandbox, "对上了会话") == 1, "心跳不重复记日志")
    }
  }

  /// 换会话（/new、/resume、fork）立刻报新的会话号；一轮开始顺手报一声「现在」的会话。回调都不等网络。
  @Test func sessionSwitchesReportTheNewSessionAtOnce() async throws {
    try await withProbe { sandbox, _, bridge, harness in
      start(harness)
      #expect(await harness.nth("posted", 1) != nil)

      event(harness, "agent_start")
      let agent = await harness.nth("posted", 2)
      #expect(agent?["why"]?.string == "agent")
      #expect(agent?["sid"]?.string == "s-a")

      event(harness, "session_switch", sid: "s-b")
      let switched = await harness.nth("posted", 3)
      #expect(switched?["why"]?.string == "switch")
      #expect(switched?["sid"]?.string == "s-b")
      #expect(switched?["file"]?.string == "/tmp/s-b.jsonl")
      let matched = await awaitUntil { await bridge.omp.session(for: "t2")?.sessionId == "s-b" }
      #expect(matched)
      #expect(lines(sandbox, "会话从 s-a 换成了 s-b") == 1)

      event(harness, "session_branch", sid: "s-c")
      let branched = await harness.nth("posted", 4)
      #expect(branched?["why"]?.string == "branch")
      #expect(branched?["sid"]?.string == "s-c")

      let fired = harness.all("fired")
      #expect(fired.count == 4)
      #expect(fired.allSatisfy { $0["returned"]?.string == "sync" }, "事件回调不等网络：\(fired)")
    }
  }

  /// 不在 hc 终端里（环境里没有终端号）：什么都不发，按「没送到」的节奏再看（间隔逐次加倍）。
  @Test func withoutATerminalIdNothingIsSent() async throws {
    try await withProbe { _, _, bridge, harness in
      start(harness, term: nil)
      #expect(await harness.nth("timer", 1)?["delay"]?.intValue == 2_000)

      fire(harness)
      #expect(await harness.nth("timer", 2)?["delay"]?.intValue == 4_000)
      #expect(harness.all("posted").isEmpty, "没有终端号就不报")
      #expect(await bridge.omp.session(for: "t2") == nil)
    }
  }

  /// 这一声没被 bridge 认下（409：认不出终端）：探头当它没送到，早点再报。
  @Test func aDroppedCheckInIsRetriedSoon() async throws {
    try await withProbe { _, _, _, harness in
      start(harness, term: "t9")
      let posted = await harness.nth("posted", 1)
      #expect(posted?["status"]?.intValue == 409)
      #expect(await harness.nth("timer", 1)?["delay"]?.intValue == 2_000, "没被认下：早点再报")
    }
  }

  /// bridge 不在：连不上就早点再试（间隔逐次加倍、封顶一个心跳）；bridge 重启后换了端口、重写了配置，
  /// 下一声靠重读配置找到它，开着的会话靠这一声重新对上——不用人管。
  @Test func aFailedSendIsRetriedSoonAndFindsTheRestartedBridge() async throws {
    try await withProbe { sandbox, hc, first, harness in
      start(harness)
      #expect(await harness.nth("posted", 1)?["status"]?.intValue == 200)

      // bridge 停了
      await first.endpoint.stop()
      fire(harness)
      #expect(await harness.nth("posted", 2)?["status"]?.intValue == 0)
      #expect(await harness.nth("timer", 2)?["delay"]?.intValue == 2_000)
      fire(harness)
      #expect(await harness.nth("posted", 3)?["status"]?.intValue == 0)
      #expect(await harness.nth("timer", 3)?["delay"]?.intValue == 4_000)

      // bridge 起来了（新端口，配置被重写；它那边是空的）
      let second = try await startBridge(hc: hc, sandbox: sandbox)
      fire(harness)
      let posted = await harness.nth("posted", 4)
      #expect(posted?["status"]?.intValue == 200)
      #expect(posted?["why"]?.string == "retry")
      #expect(posted?["sid"]?.string == "s-a")
      #expect(await harness.nth("timer", 4)?["delay"]?.intValue == 15_000, "送到之后回到心跳的节奏")
      let matched = await awaitUntil { await second.omp.session(for: "t2")?.sessionId == "s-a" }
      #expect(matched, "bridge 重启后靠这一声重新对上")
      await second.endpoint.stop()
    }
  }
}
