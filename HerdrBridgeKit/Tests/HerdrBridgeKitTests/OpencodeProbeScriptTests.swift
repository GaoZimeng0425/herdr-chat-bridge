import Foundation
import HerdrBridgeKitProto
import Testing
@testable import HerdrBridgeKit

/// agent-adapters 10：仓里这份 opencode 插件的真脚本——走真安装器装进沙箱、按 opencode 界面的方式加载（实验台
/// `opencode_probe_harness.mjs` 用假的宿主上下文驱动），它发出的报到打到真的上报入口、落到 opencode 适配器。
/// 输入 = 宿主给的当前路由与「定时器什么时候响」；输出 = 它发出的每一条请求（送到哪、带了什么）、重新加载与卸载时它收摊收得
/// 干不干净，以及 bridge 那头对上的会话。需要本机的 bun（opencode 自己的运行时）。
/// 「真的 opencode 加不加载它、换会话时路由怎么变」不在这里：那是 10 的实验结论（票面），实验在真的 opencode 界面上做过。
@Suite(.enabled(if: JSRuntime.bun != nil, "本机没有 bun（opencode 的运行时）"))
struct OpencodeProbeScriptTests {

  static let fakeHcPath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures/fake_hc.py").path
  static let harness = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures/opencode_probe_harness.mjs")

  let token = "0123456789abcdef0123456789abcdef"
  let loop = OpencodeProbeLoopbackTests()

  // MARK: - 夹具

  /// 一条会话的路由（宿主给的当前路由：`{type: "session", sessionID}`）。
  func session(_ sid: String) -> HcJSON {
    ["type": .string("session"), "sessionID": .string(sid)]
  }

  /// 让宿主换当前路由（插件要到下一眼看路由才发现）。
  func route(_ harness: Harness, _ route: HcJSON) {
    harness.send(["cmd": .string("route"), "route": route])
  }

  /// 加载插件（= opencode 启动、装上、升级之后的那一下）。`term` nil = 环境里没有终端号。
  func start(
    _ harness: Harness, term: String? = "t2", route: HcJSON = ["type": .string("home")], version: String = "2.4.5"
  ) {
    var command: [String: HcJSON] = [
      "cmd": .string("start"), "route": route, "version": .string(version),
    ]
    command["term"] = term.map { .string($0) } ?? .null
    harness.send(command)
  }

  /// 一套「bridge」加装好的插件加实验台：fake hc（t2 是 opencode 终端，hc 没给前台进程号）+ opencode 适配器 + 真上报入口，
  /// 入口配置写在装好的插件目录里。
  final class World: @unchecked Sendable {
    let sandbox: ProbeSandbox
    let harness: Harness
    let opencode: OpencodeAdapter
    let token = "0123456789abcdef0123456789abcdef"
    let agents: HcAgentSource
    var endpoint: ModsIngestEndpoint?

    init(sandbox: ProbeSandbox, harness: Harness, opencode: OpencodeAdapter, agents: HcAgentSource) {
      self.sandbox = sandbox
      self.harness = harness
      self.opencode = opencode
      self.agents = agents
    }

    /// bridge 重启：入口停了、换个端口重起，重写插件目录里的入口配置。交出新端口。
    func restartEndpoint() async throws -> Int {
      if let endpoint { await endpoint.stop() }
      self.endpoint = try await Self.startEndpoint(opencode: opencode, sandbox: sandbox, token: token)
      try sandbox.writeEndpoint(port: self.endpoint!.port, token: token)
      return self.endpoint!.port
    }

    static func startEndpoint(
      opencode: OpencodeAdapter, sandbox: ProbeSandbox, token: String
    ) async throws -> ModsIngestEndpoint {
      try await ModsIngestEndpoint.start(
        token: { token }, log: { [log = sandbox.log] in log.record($0) }, sink: { _ in },
        probes: ["opencode": { await opencode.ingest($0) }])
    }

    func shutdown() async {
      await harness.quit()
      if let endpoint { await endpoint.stop() }
      await agents.stop()
    }
  }

  func withPlugin(_ body: (World) async throws -> Void) async throws {
    let sandbox = try ProbeSandbox(agent: .opencode)
    let outcome = try await sandbox.installer.ensureInstalled()
    #expect(outcome == .installed)
    var env = ProcessInfo.processInfo.environment
    env["FAKE_SNAPSHOT"] = String(
      decoding: HcJSON.object([
        "seq": .number(100),
        "terminals": .array([loop.opencodeTerm("t2", pid: nil)]),
      ]).encoded(), as: UTF8.self)
    let hc = HcClient(options: .init(
      command: ["/usr/bin/python3", Self.fakeHcPath], env: env,
      heartbeatTimeout: .seconds(10), requestTimeout: .seconds(2)))
    let agents = HcAgentSource(hc: hc, adapters: AdapterRegistry([]))
    await agents.start()
    #expect(await awaitUntil { (try? await hc.request("hello", params: ["generation": 1])) != nil })
    let opencode = OpencodeAdapter(hc: hc, log: { [log = sandbox.log] in log.record($0) })
    let token = self.token
    let endpoint = try await World.startEndpoint(
      opencode: opencode, sandbox: sandbox, token: token)
    try sandbox.writeEndpoint(port: endpoint.port, token: token)
    let world = World(
      sandbox: sandbox, harness: try sandbox.makeHarness(script: Self.harness), opencode: opencode, agents: agents)
    world.endpoint = endpoint
    #expect(await world.harness.nth("ready", 1) != nil, "实验台该起得来")
    do {
      try await body(world)
    } catch {
      await world.shutdown()
      throw error
    }
    await world.shutdown()
  }

  // MARK: - 宿主坏了

  /// 宿主取当前路由的函数抛错：setup 不抛（抛了 opencode 会在界面上报插件失败）、照样交回收摊函数，当「还没有会话号」报到；
  /// 之后宿主好了，下一眼看到会话号照常报。
  @Test func aBrokenRouterDoesNotBreakThePlugin() async throws {
    try await withPlugin { world in
      let harness = world.harness
      harness.send(["cmd": .string("start"), "route": session("ses_a"), "routeThrows": .bool(true)])

      let posted = await harness.nth("posted", 1)
      #expect(await harness.nth("setup", 1)?["returnsCleanup"]?.bool == true, "setup 交回了收摊函数")
      #expect(posted?["sid"]?.string == "", "取不到路由当还没有会话号")
      #expect(await harness.all("harnessError").isEmpty, "实验台没接到 setup 抛的错")

      harness.send(["cmd": .string("route"), "routeThrows": .bool(false)])
      harness.send(["cmd": .string("tick")])
      let switched = await harness.nth("posted", 2)
      #expect(switched?["why"]?.string == "switch")
      #expect(switched?["sid"]?.string == "ses_a")
    }
  }

  // MARK: - 报到

  /// 插件一加载就报一次到，带齐 bridge 要的几样：agent 种类、事件、会话号、终端号、进程号、插件与 opencode 的版本、口令；
  /// 两半都是 opencode 认得的插件形状，界面那一半交回收摊函数。bridge 那头对上这条会话。
  @Test func loadingThePluginChecksInWithEverythingTheBridgeNeeds() async throws {
    try await withPlugin { world in
      let harness = world.harness
      start(harness, route: session("ses_a"))

      let posted = await harness.nth("posted", 1)
      #expect(posted?["status"]?.intValue == 200)
      #expect(posted?["agent"]?.string == "opencode")
      #expect(posted?["ev"]?.string == "hello")
      #expect(posted?["v"]?.intValue == 1)
      #expect(posted?["why"]?.string == "start", "加载时立刻报一次")
      #expect(posted?["sid"]?.string == "ses_a")
      #expect(posted?["term"]?.string == "t2")
      #expect(posted?["pid"]?.intValue.map(Int32.init) == harness.pid, "报的是 opencode 进程自己的进程号（插件在它进程里）")
      #expect(posted?["probe"]?["name"]?.string == "herdr-chat-bridge")
      #expect(posted?["probe"]?["version"]?.string == "0.1.0")
      #expect(posted?["agentVersion"]?.string == "2.4.5", "opencode 自己的版本取自宿主给的 context.app.version")
      #expect(posted?["hasToken"]?.bool == true)
      #expect(posted?["url"]?.string == "http://127.0.0.1:\(world.endpoint?.port ?? 0)/report")

      let setup = await harness.nth("setup", 1)
      #expect(setup?["id"]?.string == "herdr-chat-bridge")
      #expect(setup?["returnsCleanup"]?.bool == true, "界面插件交回收摊函数（重新加载、卸载时 opencode 调它）")
      let server = await harness.nth("server", 1)
      #expect(server?["valid"]?.bool == true, "给服务端看的空壳是 opencode 服务端认得的插件形状")

      let bound = await awaitUntil { await world.opencode.sessionId(for: "t2") == "ses_a" }
      #expect(bound, "bridge 那头对上了")
      let logged = world.sandbox.log.lines.contains {
        $0.contains("opencode: 终端 t2 对上了会话 ses_a，插件 herdr-chat-bridge@0.1.0，opencode 2.4.5")
      }
      #expect(logged, "\(world.sandbox.log.lines)")
    }
  }

  /// 启动那一声之后不再跟着一声「换会话」：第一眼看路由看到的要是加载时看到的那条。
  @Test func loadingDoesNotReportASwitchRightAfterTheStart() async throws {
    try await withPlugin { world in
      let harness = world.harness
      start(harness, route: session("ses_a"))
      _ = await harness.nth("posted", 1)
      harness.send(["cmd": .string("tick")])
      harness.send(["cmd": .string("tick")])
      try await Task.sleep(for: .milliseconds(300))
      let posts = await harness.all("posted")
      #expect(posts.count == 1, "路由没变，不多报：\(posts)")
      #expect(await harness.nth("poll", 1)?["delay"]?.intValue == 300, "隔 300 毫秒看一眼当前路由")
    }
  }

  /// 换会话（宿主的当前路由换了）：插件下一眼看到就报，bridge 那头换过去。
  @Test func switchingTheSessionIsReportedOnTheNextLook() async throws {
    try await withPlugin { world in
      let harness = world.harness
      start(harness, route: session("ses_a"))
      _ = await harness.nth("posted", 1)

      route(harness, session("ses_b"))
      harness.send(["cmd": .string("tick")])

      let posted = await harness.nth("posted", 2)
      #expect(posted?["why"]?.string == "switch")
      #expect(posted?["sid"]?.string == "ses_b")
      let bound = await awaitUntil { await world.opencode.sessionId(for: "t2") == "ses_b" }
      #expect(bound)
    }
  }

  /// opencode 的 `/new` 是切回首页，会话号要到第一句发出才有：首页、别的页面、`--continue` 启动时那条占位的会话，都报空会话号；
  /// bridge 那头把它当「接上了、还没有内容」，手机上开着的流照样结束。
  @Test func aNamelessRouteReportsAnEmptySessionId() async throws {
    try await withPlugin { world in
      let harness = world.harness
      start(harness, route: session("ses_a"))
      _ = await harness.nth("posted", 1)

      route(harness, ["type": .string("home")])
      harness.send(["cmd": .string("tick")])
      let home = await harness.nth("posted", 2)
      #expect(home?["why"]?.string == "switch")
      #expect(home?["sid"]?.string == "", "首页：没有会话号")
      let nameless = await awaitUntil { await world.opencode.sessionId(for: "t2") == "" }
      #expect(nameless, "bridge 那头：接上了、还没有内容")

      // 占位的 dummy 与别的页面：都还是没有会话号，与首页是同一件事，不重复报
      route(harness, ["type": .string("session"), "sessionID": .string("dummy")])
      harness.send(["cmd": .string("tick")])
      route(harness, ["type": .string("plugin"), "id": .string("x"), "name": .string("x")])
      harness.send(["cmd": .string("tick")])
      try await Task.sleep(for: .milliseconds(300))
      let posts = await harness.all("posted")
      #expect(posts.count == 2, "\(posts)")
    }
  }

  // MARK: - 心跳与重试

  /// 心跳 = 同一份报到重发：bridge 重启后它那边是空的，开着的 opencode 靠这个自己重新对上。
  @Test func heartbeatsRepeatTheSameCheckIn() async throws {
    try await withPlugin { world in
      let harness = world.harness
      start(harness, route: session("ses_a"))
      _ = await harness.nth("posted", 1)
      #expect(await harness.nth("timer", 1)?["delay"]?.intValue == 15_000, "送到之后 15 秒再报一次")

      harness.send(["cmd": .string("fire")])

      let beat = await harness.nth("posted", 2)
      #expect(beat?["why"]?.string == "heartbeat")
      #expect(beat?["sid"]?.string == "ses_a")
      #expect(await harness.nth("timer", 2)?["delay"]?.intValue == 15_000)
    }
  }

  /// 没送到（连不上、bridge 没认下）就早点再试，间隔逐次加倍、封顶一个心跳；送到之后回到心跳的节奏，重试的那声补上一声道。
  @Test func aFailedSendIsRetriedSoonerUntilItGoesThrough() async throws {
    try await withPlugin { world in
      let harness = world.harness
      start(harness, route: session("ses_a"))
      _ = await harness.nth("posted", 1)

      harness.send(["cmd": .string("answer"), "status": .number(0)])
      harness.send(["cmd": .string("fire")])
      #expect(await harness.nth("posted", 2)?["status"]?.intValue == 0)
      #expect(await harness.nth("timer", 2)?["delay"]?.intValue == 2_000, "没送到：2 秒后早点再试")

      harness.send(["cmd": .string("fire")])
      _ = await harness.nth("posted", 3)
      #expect(await harness.nth("timer", 3)?["delay"]?.intValue == 4_000, "逐次加倍")

      // bridge 那头说「这一声先不认」（它刚重启、终端表还没跟上）：同样算没送到
      harness.send(["cmd": .string("answer"), "status": .number(409)])
      harness.send(["cmd": .string("fire")])
      #expect(await harness.nth("posted", 4)?["status"]?.intValue == 409)
      #expect(await harness.nth("timer", 4)?["delay"]?.intValue == 8_000)
      #expect(await harness.all("posted").count == 4, "没送到的重试不堆积：队列里始终只有一声")

      harness.send(["cmd": .string("answer"), "status": .null])
      harness.send(["cmd": .string("fire")])
      let through = await harness.nth("posted", 5)
      #expect(through?["status"]?.intValue == 200)
      #expect(through?["why"]?.string == "retry")
      #expect(await harness.nth("timer", 5)?["delay"]?.intValue == 15_000, "送到之后回到心跳的节奏")
    }
  }

  /// 报到发出去后等回包等得太久（bridge 收下了却迟迟不回）当没送到：不卡死队列，早些再试。时限到点由实验台让它发生。
  @Test func aReportThatWaitsTooLongCountsAsNotDelivered() async throws {
    try await withPlugin { world in
      let harness = world.harness
      start(harness, route: session("ses_a"))
      _ = await harness.nth("posted", 1)

      harness.send(["cmd": .string("hold")])
      harness.send(["cmd": .string("fire")])
      #expect(await harness.nth("held", 1)?["why"]?.string == "heartbeat")
      harness.send(["cmd": .string("expire")])

      let expired = await harness.nth("posted", 2)
      #expect(expired?["status"]?.intValue == 0, "等太久当没送到")
      #expect(await harness.nth("timer", 2)?["delay"]?.intValue == 2_000, "没送到：2 秒后再试")

      harness.send(["cmd": .string("fire")])
      let again = await harness.nth("posted", 3)
      #expect(again?["status"]?.intValue == 200)
      #expect(again?["why"]?.string == "retry")
    }
  }

  /// 一声报到的回包迟迟不来（在路上）的那一阵换了几次会话：等着的那一声只留一条——回包来了之后补一声，带着的是「现在」的会话，
  /// 不连着发一串内容相同的报到。
  @Test func switchesWhileAReportIsInFlightLeaveOneQueued() async throws {
    try await withPlugin { world in
      let harness = world.harness
      start(harness, route: session("ses_a"))
      _ = await harness.nth("posted", 1)

      harness.send(["cmd": .string("hold")])
      harness.send(["cmd": .string("fire")])  // 心跳：攥在路上
      _ = await harness.nth("held", 1)
      for sid in ["ses_b", "ses_c", "ses_d"] {
        route(harness, session(sid))
        harness.send(["cmd": .string("tick")])
      }
      harness.send(["cmd": .string("release")])

      _ = await harness.nth("posted", 3)
      try await Task.sleep(for: .milliseconds(300))
      let posts = await harness.all("posted")
      let whys = posts.map { $0["why"]?.string ?? "?" }
      #expect(whys == ["start", "heartbeat", "switch"], "路上那条之后只补一声：\(whys)")
      #expect(posts.last?["sid"]?.string == "ses_d")
    }
  }

  /// 一声报到还在路上时换了会话：新的这一声另排一条，跟着发出去（不被路上那条带没了）。
  @Test func aSwitchThatArrivesWhileAReportIsInFlightIsStillSent() async throws {
    try await withPlugin { world in
      let harness = world.harness
      harness.send(["cmd": .string("hold")])
      start(harness, route: session("ses_a"))
      #expect(await harness.nth("held", 1)?["why"]?.string == "start")

      route(harness, session("ses_b"))
      harness.send(["cmd": .string("tick")])
      harness.send(["cmd": .string("release")])

      let first = await harness.nth("posted", 1)
      let second = await harness.nth("posted", 2)
      #expect(first?["why"]?.string == "start")
      #expect(second?["why"]?.string == "switch")
      #expect(second?["sid"]?.string == "ses_b")
    }
  }

  /// 不在 hc 终端里（环境里没有终端号）：什么都不发，按重试的节奏再看。
  @Test func withoutATerminalIdNothingIsSent() async throws {
    try await withPlugin { world in
      let harness = world.harness
      start(harness, term: nil, route: session("ses_a"))
      #expect(await harness.nth("timer", 1)?["delay"]?.intValue == 2_000)
      try await Task.sleep(for: .milliseconds(200))
      let posts = await harness.all("posted")
      #expect(posts.isEmpty, "\(posts)")
    }
  }

  /// bridge 重启换了端口并重写了入口配置：插件下一次报到读的是新配置，重新对上。
  @Test func aRestartedBridgeIsFoundThroughTheRewrittenConfig() async throws {
    try await withPlugin { world in
      let harness = world.harness
      start(harness, route: session("ses_a"))
      _ = await harness.nth("posted", 1)
      let oldPort = world.endpoint?.port ?? 0

      let port = try await world.restartEndpoint()
      #expect(port != oldPort, "bridge 重启换了端口")

      harness.send(["cmd": .string("fire")])
      let posted = await harness.nth("posted", 2)
      #expect(posted?["status"]?.intValue == 200)
      #expect(posted?["url"]?.string == "http://127.0.0.1:\(port)/report", "报到前重读了入口配置")
    }
  }

  // MARK: - 重新加载与卸载

  /// opencode 重新加载插件（装上、升级、目录里有文件被写）：旧实例先收摊，新实例立刻报一次到；之后只有新实例在跑——
  /// 定时器只响一回，报到的也只有一份。
  @Test func reloadingCleansUpTheOldInstanceAndTheNewOneChecksIn() async throws {
    try await withPlugin { world in
      let harness = world.harness
      start(harness, route: session("ses_a"))
      _ = await harness.nth("posted", 1)
      let timers = await harness.all("timer").count

      harness.send(["cmd": .string("reload")])

      #expect(await harness.nth("cleaned", 1) != nil, "旧实例的收摊函数被调")
      #expect(await harness.nth("setup", 2) != nil, "新实例被加载")
      let again = await harness.nth("posted", 2)
      #expect(again?["why"]?.string == "start")
      #expect(again?["sid"]?.string == "ses_a")
      try await Task.sleep(for: .milliseconds(200))
      // 旧实例的心跳定时器随收摊清掉了：现在排着的只有新实例的那一个
      let timersNow = await harness.all("timer")
      let live = timersNow.count - timers
      #expect(live == 1, "重新加载后只有新实例的一个定时器：\(timersNow)")

      harness.send(["cmd": .string("fire")])
      let beat = await harness.nth("posted", 3)
      #expect(beat?["why"]?.string == "heartbeat")
      try await Task.sleep(for: .milliseconds(200))
      let posts = await harness.all("posted")
      #expect(posts.count == 3, "只有新实例在报：\(posts)")
    }
  }

  /// 一条报到的回包还在路上时被重新加载：旧实例等到回包后不再续排下一次（否则它带着自己的定时器一直活着，报到的永远两份）。
  @Test func anOldInstanceWhoseRequestWasInFlightStopsAfterReloading() async throws {
    try await withPlugin { world in
      let harness = world.harness
      start(harness, route: session("ses_a"))
      _ = await harness.nth("posted", 1)

      harness.send(["cmd": .string("hold")])
      harness.send(["cmd": .string("fire")])  // 旧实例的心跳：攥在路上
      #expect(await harness.nth("held", 1)?["why"]?.string == "heartbeat")
      harness.send(["cmd": .string("reload")])
      #expect(await harness.nth("posted", 2)?["why"]?.string == "start", "重新加载后新实例照常报到")
      let timers = await harness.all("timer").count

      harness.send(["cmd": .string("release")])
      #expect(await harness.nth("posted", 3)?["why"]?.string == "heartbeat", "旧实例那条攥着的请求回来了")
      try await Task.sleep(for: .milliseconds(300))

      let timersNow = await harness.all("timer")
      #expect(timersNow.count == timers, "旧实例的手上那条回来了也不续排：\(timersNow)")
    }
  }

  /// 卸载：收摊之后它不再有任何动作（没有定时器、不再看路由、不再报）。
  @Test func unloadingStopsEverything() async throws {
    try await withPlugin { world in
      let harness = world.harness
      start(harness, route: session("ses_a"))
      _ = await harness.nth("posted", 1)

      harness.send(["cmd": .string("unload")])

      #expect(await harness.nth("cleaned", 1) != nil)
      harness.send(["cmd": .string("fire")])
      harness.send(["cmd": .string("tick")])
      #expect(await harness.nth("noTimer", 1) != nil, "定时器清掉了")
      #expect(await harness.nth("noPoll", 1) != nil, "看路由的间隔定时器清掉了")
      try await Task.sleep(for: .milliseconds(200))
      let posts = await harness.all("posted")
      #expect(posts.count == 1, "\(posts)")
    }
  }
}
