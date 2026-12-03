import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// mods-live-channel 02 验收第 9 条（message-model 09 起走 OpenProjected）：对**已部署**的 bridge（/Applications
/// 里的菜单栏 app）用客户端探针看一遍完整的进行中事件序列（整段重设 / 接字）与落盘条目。默认跳过，`MODS_PROBE=1 swift test --filter LiveModsDeployedProbeTests` 才跑。
///
/// 做法：把仓里的 Mods 文件补进部署版 app 写上报配置的那个 Mods 目录（`ModsLocation.standard().pluginDir`；
/// `endpoint.json` 由 app 每次启动时写，这里不碰它），起一个真实的 Claude Code（`--plugin-dir` 指向它——
/// 只对这一个会话生效，不改用户的 Claude 配置），用生成的 gRPC 客户端带 token 开流、发提示、等到这一轮结束，
/// 把事件序列与数字打进日志和 run 目录。结束后 `/exit`、删终端；会话文件用 `scripts/mods-spike/spike.py cleanup` 清。
@Suite(.enabled(if: ProcessInfo.processInfo.environment["MODS_PROBE"] == "1"))
struct LiveModsDeployedProbeTests {

  static let hcBin = NSHomeDirectory() + "/.local/bin/hc"
  static let claudeBin = NSHomeDirectory() + "/.bun/bin/claude"
  static let repoRoot = URL(fileURLWithPath: #filePath).pathComponents
    .prefix(while: { $0 != "HerdrBridgeKit" })
    .joined(separator: "/")
  /// 测试会话的目录：得是 Claude Code 已经信任过的（否则要先过信任框）。
  static let workDir = "/private/tmp/slash-spike-proj"
  static let prompt =
    "这是一次通道测试：不要读写任何文件、不要用任何技能、不要派子代理。请用中文分 6 条要点介绍「终端复用器」是什么，每条 30 到 50 个字，直接输出要点。"

  /// 部署机的地址（与 LiveClientTests 同源）。
  static var target: String { ProcessInfo.processInfo.environment["APP_TARGET"] ?? "100.119.43.15:7790" }

  static var token: String {
    let path = NSString(string: "~/.config/herdr-chat-bridge/token").expandingTildeInPath
    return (try? String(contentsOfFile: path, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
  }

  /// 对已部署的 bridge：开流、发提示、等到这一轮结束（光标 replying 由真转假）、重开对账、出数字。
  func drive(
    _ client: Bridge_V1_ChatService.Client<HTTP2ClientTransport.Posix>,
    address: String, sid: String, runDir: URL
  ) async throws {
    let events = EventBox()
    let stream = Task {
      do {
        try await client.openProjected(
          request: GRPCCore.ClientRequest(
            message: Bridge_V1_OpenRequest.with { $0.terminal = address },
            metadata: Self.authMetadata()), options: CallOptions.defaults
        ) { s in
          for try await event in s.messages { await events.add(event) }
        }
      } catch is CancellationError {
        // 自己关的流
      } catch {
        Issue.record("已部署 bridge 的 OpenProjected 流出错：\(error)")
      }
    }
    _ = await awaitUntil { await events.count >= 1 }
    let first = await events.all.first?.event
    guard case .list = first?.kind else {
      Issue.record("首条应为整串，实际：\(String(describing: first))")
      stream.cancel()
      return
    }
    var sendOptions = CallOptions.defaults
    sendOptions.timeout = .seconds(30)
    _ = try await client.send(
      request: GRPCCore.ClientRequest(
        message: Bridge_V1_SendRequest.with { $0.terminal = address; $0.text = Self.prompt },
        metadata: Self.authMetadata()), options: sendOptions)
    let done = await awaitUntil(timeout: .seconds(180)) { await events.sawTurnEnd }
    let recorded = await events.all.map(\.event)
    try #require(done, "180 秒内没等到这一轮结束。事件：\(recorded.map(self.label))")
    stream.cancel()

    // 这一轮里落盘的条目（同编号以最后一次为准）
    let committed = self.committed(recorded)
    // 等文件写出最后那条再重开：对照流上的编号与文件里的编号
    if let pid = self.foregroundPid(address), let path = resolveSession(pid: pid)?.transcriptPath,
      let last = committed.last?.id
    {
      _ = await awaitUntil(timeout: .seconds(30)) {
        (try? String(contentsOf: path, encoding: .utf8))?.contains(last) == true
      }
    }
    let reopened = EventBox()
    let again = Task {
      do {
        try await client.openProjected(
          request: GRPCCore.ClientRequest(
            message: Bridge_V1_OpenRequest.with { $0.terminal = address },
            metadata: Self.authMetadata()), options: CallOptions.defaults
        ) { s in
          for try await event in s.messages { await reopened.add(event) }
        }
      } catch {}
    }
    _ = await awaitUntil { await reopened.count >= 1 }
    again.cancel()

    // 对账：接字只落在当前进行中区域里有的块上；块被整段重设撤掉时，它冒出来的全文应出现在落盘的条目里
    let deltas = recorded.compactMap { event -> Bridge_V1_ProjectedLiveDelta? in
      if case .liveDelta(let d) = event.kind { return d }
      return nil
    }
    #expect(!deltas.isEmpty, "这一轮一条接字都没有：Mods 没把实时内容经已部署 bridge 送到这条流")
    var open: [String: String] = [:]  // 进行中正文块 id → 到目前为止的全文
    var streamed: [String] = []  // 被整段重设撤掉的正文块冒出来的全文
    var orderOk = true
    for event in recorded {
      switch event.kind {
      case .list(let list): open = self.textBlocks(list.live)
      case .liveReset(let state):
        let next = self.textBlocks(state)
        for (id, body) in open where next[id] == nil && !body.isEmpty { streamed.append(body) }
        open = next
      case .liveDelta(let d):
        if open[d.id] != nil { open[d.id]! += d.text } else { orderOk = false }
      default: break
      }
    }
    #expect(orderOk, "有接字落在进行中区域里没有的块上")
    let landedTexts = Set(committed.flatMap { self.texts($0) })
    for body in streamed {
      #expect(landedTexts.contains(body), "流出来的正文没出现在落盘的条目里：\(body.prefix(40))…")
    }
    let lastLive = recorded.last { self.isLive($0) }.map(self.label) ?? ""
    #expect(lastLive.hasPrefix("live_reset(replying=false"), "这一轮最后一条进行中事件应是一轮结束的整段重设，实际 \(lastLive)")
    if case .list(let list) = await reopened.all.first?.event.kind {
      for entry in committed {
        #expect(list.entries.first { $0.id == entry.id } == entry, "重开的整串里 \(entry.id) 与流上落盘的不同")
      }
    } else {
      Issue.record("重开后首条应为整串")
    }

    // 数字
    let rows = await events.all
    var deltaTimes: [Int] = []
    var doneMs = 0
    for row in rows {
      if case .liveDelta = row.event.kind { deltaTimes.append(row.ms) }
      if self.isTurnEnd(row.event) { doneMs = row.ms }
    }
    var gaps: [Int] = []
    for (earlier, later) in zip(deltaTimes, deltaTimes.dropFirst()) where later >= earlier {
      gaps.append(later - earlier)
    }
    let sizes = deltas.map { $0.text.count }
    let firstDelta = deltaTimes.first ?? 0
    let summary = """
    - 已部署 bridge \(Self.target)，终端 \(address)，会话 \(sid)，run 目录 \(runDir.path)
    - 事件序列（\(recorded.count) 条）：\(recorded.map(self.label).joined(separator: " → "))
    - 接字 \(deltas.count) 条、落盘条目 \(committed.count) 条、撤掉的正文块 \(streamed.count) 块
    - 每段中位 \(self.percentile(sizes, 0.5)) 字、p90 \(self.percentile(sizes, 0.9)) 字；间隔中位 \(self.percentile(gaps, 0.5)) 毫秒、p90 \(self.percentile(gaps, 0.9)) 毫秒
    - 从第一段到一轮结束：\(max(0, doneMs - firstDelta)) 毫秒
    """
    print(summary)
    try summary.write(to: runDir.appendingPathComponent("summary.md"), atomically: true, encoding: .utf8)
  }

  func isLive(_ event: Bridge_V1_ProjectedEvent) -> Bool {
    switch event.kind {
    case .liveDelta, .liveReset: true
    default: false
    }
  }

  /// 一轮结束：整段重设里光标不在回复。
  func isTurnEnd(_ event: Bridge_V1_ProjectedEvent) -> Bool {
    if case .liveReset(let state) = event.kind { return !state.cursor.replying }
    return false
  }

  /// 进行中区域里的正文块：id → 到目前为止的全文。
  func textBlocks(_ state: Bridge_V1_ProjectedLiveState) -> [String: String] {
    var blocks: [String: String] = [:]
    for block in state.blocks {
      if case .text(let body) = block.kind { blocks[block.id] = body }
    }
    return blocks
  }

  /// 流上落盘的条目（追加与改一条），同编号以最后一次为准，按首次出现的先后。
  func committed(_ events: [Bridge_V1_ProjectedEvent]) -> [Bridge_V1_ProjectedEntry] {
    var order: [String] = []
    var latest: [String: Bridge_V1_ProjectedEntry] = [:]
    for event in events {
      let entry: Bridge_V1_ProjectedEntry
      switch event.kind {
      case .appended(let e): entry = e
      case .updated(let e): entry = e
      default: continue
      }
      if latest[entry.id] == nil { order.append(entry.id) }
      latest[entry.id] = entry
    }
    return order.compactMap { latest[$0] }
  }

  static func authMetadata() -> Metadata {
    var metadata = Metadata()
    metadata.addString(token, forKey: "authorization")
    return metadata
  }

  actor EventBox {
    private(set) var events: [(ms: Int, event: Bridge_V1_ProjectedEvent)] = []
    private let started = Date()

    func add(_ event: Bridge_V1_ProjectedEvent) {
      events.append((Int(Date().timeIntervalSince(started) * 1000), event))
    }

    var count: Int { events.count }
    var all: [(ms: Int, event: Bridge_V1_ProjectedEvent)] { events }
    /// 见过「在回复」之后又见到「不在回复」的整段重设 = 这一轮结束。
    var sawTurnEnd: Bool {
      var replying = false
      for pair in events {
        guard case .liveReset(let state) = pair.event.kind else { continue }
        if state.cursor.replying {
          replying = true
        } else if replying {
          return true
        }
      }
      return false
    }
  }

  /// 字符串收集盒：见过的会话号（清实验会话用）、就绪时查到的会话号。
  final class Box: @unchecked Sendable {
    private let lock = NSLock()
    private var strings: Set<String> = []
    var all: [String] {
      lock.lock()
      defer { lock.unlock() }
      return strings.sorted()
    }

    func insert(_ s: String) {
      lock.lock()
      strings.insert(s)
      lock.unlock()
    }
  }

  /// 跑一个命令、等它退出、交出 stdout 与 stderr。stderr 落临时文件：两路都用管道的话，
  /// 一路没读、另一路写满就会互相卡住。（与 LiveModsEndToEndTests 里那份各有一份——测试辅助代码的既有惯例。）
  func run(_ binary: String, _ arguments: [String]) throws -> (code: Int32, out: String, err: String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: binary)
    process.arguments = arguments
    let out = Pipe()
    process.standardOutput = out
    let errURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("mods-probe-stderr-\(UUID().uuidString).txt")
    FileManager.default.createFile(atPath: errURL.path, contents: nil)
    guard let errHandle = FileHandle(forWritingAtPath: errURL.path) else {
      throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: errURL.path])
    }
    process.standardError = errHandle
    defer {
      try? errHandle.close()
      try? FileManager.default.removeItem(at: errURL)
    }
    try process.run()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    try errHandle.synchronize()
    return (
      process.terminationStatus, String(decoding: data, as: UTF8.self),
      (try? String(contentsOf: errURL, encoding: .utf8)) ?? ""
    )
  }

  /// `hc run --json` 的输出里找终端地址：键是 address 或 terminal，值是以 t 开头的短串。
  func findAddress(_ json: Any?) -> String? {
    if let dict = json as? [String: Any] {
      for key in ["address", "terminal"] {
        if let value = dict[key] as? String, value.hasPrefix("t") { return value }
      }
      for value in dict.values {
        if let found = findAddress(value) { return found }
      }
    } else if let array = json as? [Any] {
      for value in array {
        if let found = findAddress(value) { return found }
      }
    }
    return nil
  }

  /// `hc get --json` 的快照：这个终端的前台进程对应的会话号（pid 文件还没写出来时为 nil）。
  func sessionOf(_ address: String) -> String? {
    guard
      let out = try? run(Self.hcBin, ["get", "--json", address]),
      let json = try? JSONSerialization.jsonObject(with: Data(out.out.utf8)),
      let foreground = (json as? [String: Any])?["foreground"] as? [String: Any],
      let pid = (foreground["pid"] as? NSNumber)?.int32Value
    else { return nil }
    return sessionId(pid: pid)
  }

  func foregroundPid(_ address: String) -> Int32? {
    guard
      let out = try? run(Self.hcBin, ["get", "--json", address]),
      let json = try? JSONSerialization.jsonObject(with: Data(out.out.utf8))
    else { return nil }
    return ((json as? [String: Any])?["foreground"] as? [String: Any])?["pid"].flatMap { ($0 as? NSNumber)?.int32Value }
  }

  /// 一条落盘条目里的正文：AI 条目的各个正文块、用户气泡的原文。
  func texts(_ entry: Bridge_V1_ProjectedEntry) -> [String] {
    switch entry.kind {
    case .assistant(let a):
      a.parts.compactMap { part in
        if case .text(let t) = part.kind { return t }
        return nil
      }
    case .user(let u): [u.text]
    case .notice, nil: []
    }
  }

  func label(_ event: Bridge_V1_ProjectedEvent) -> String {
    switch event.kind {
    case .list(let l): return "list(\(l.entries.count) 条, live=\(l.live.blocks.map(\.id)))"
    case .appended(let e): return "appended(\(e.id))"
    case .updated(let e): return "updated(\(e.id))"
    case .liveDelta(let d): return "delta(\(d.id),\(d.text.count)字)"
    case .liveReset(let s): return "live_reset(replying=\(s.cursor.replying), blocks=\(s.blocks.map(\.id)))"
    case .prompt: return "prompt"
    case .resolved: return "resolved"
    case .none: return "none"
    }
  }

  /// 等条件成立（最多 timeout），到点返回 false。（HerdrBridgeKitTests 的 TestSupport 里有一份同形的；
  /// 两个测试 target 不共享辅助代码。）
  func awaitUntil(timeout: Duration = .seconds(5), _ cond: @Sendable () async -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
      if await cond() { return true }
      try? await Task.sleep(for: .milliseconds(100))
    }
    return await cond()
  }

  func percentile(_ values: [Int], _ p: Double) -> Int {
    let ordered = values.sorted()
    guard !ordered.isEmpty else { return 0 }
    return ordered[min(ordered.count - 1, Int(Double(ordered.count - 1) * p))]
  }

  @Test func deployedBridgeStreamsAModsSession() async throws {
    let fm = FileManager.default
    let stamp = Int(Date().timeIntervalSince1970)
    let runDir = fm.temporaryDirectory.appendingPathComponent("herdr-mods-probe-\(stamp)")
    try fm.createDirectory(at: runDir, withIntermediateDirectories: true)
    let startedMs = Int(Date().timeIntervalSince1970 * 1000)

    // ① 部署版 app 写给 Mods 的上报配置在、指向回环地址；Mods 文件补进那个目录（只补缺的，不碰 endpoint.json）
    let location = ModsLocation.standard()
    let config = try ModsEndpointConfig.read(from: location.endpointConfigURL)
    #expect(config.url.hasPrefix("http://127.0.0.1:"), "部署版写的上报配置应指向回环地址：\(config.url)")
    let source = URL(fileURLWithPath: Self.repoRoot + "/mods/herdr-chat-bridge")
    // 只补缺的。跑完把目录还原成跑之前的样子：自己补的文件撤掉，Claude Code 加载 Mods 时写进来的东西
    // （.claude-plugin/types/、tsconfig.json）也撤掉——那个目录归部署版 app 与（以后的）安装器管
    let before = Set((try? fm.contentsOfDirectory(atPath: location.pluginDir.path)) ?? [])
    for part in [".claude-plugin", "hooks"] {
      let destination = location.pluginDir.appendingPathComponent(part)
      if !fm.fileExists(atPath: destination.path) {
        try fm.copyItem(at: source.appendingPathComponent(part), to: destination)
      }
    }

    // ② 起一个真实的 Claude Code，装上这份 Mods（只对这一个会话生效）
    try fm.createDirectory(atPath: Self.workDir, withIntermediateDirectories: true)
    // hc 的终端名只许小写字母、数字和 - _ .
    let name = "mods02-probe-\(UUID().uuidString.prefix(6).lowercased())"
    let launched = try run(Self.hcBin, [
      "run", "--bg", "--json", "--no-parent", "--no-notify", "--name", name, "--cwd", Self.workDir, "--",
      Self.claudeBin, "--plugin-dir", location.pluginDir.path,
    ])
    let sids = Box()
    var launchedAddress: String?
    if let json = try? JSONSerialization.jsonObject(with: Data(launched.out.utf8)) {
      launchedAddress = findAddress(json)
    }

    /// 收尾无论成败都做：退出并删掉终端（会话文件留给 cleanup 按会话号清）。
    func finish() async {
      if let launchedAddress {
        _ = try? run(Self.hcBin, ["send", "--json", launchedAddress, "/exit"])
        // 等它退（最多 15 秒），退不了就 kill
        _ = await awaitUntil(timeout: .seconds(15)) {
          (try? self.run(Self.hcBin, ["get", "--json", launchedAddress]))?.out.contains("\"state\":\"finished\"")
            == true
        }
        _ = try? run(Self.hcBin, ["kill", "--json", launchedAddress])
        _ = try? run(Self.hcBin, ["rm", "--json", launchedAddress])
      }
      // Mods 目录还原成跑之前的样子（endpoint.json 是部署版 app 写的，留着）
      let pluginDir = ModsLocation.standard().pluginDir
      let after = Set((try? FileManager.default.contentsOfDirectory(atPath: pluginDir.path)) ?? [])
      for name in after.subtracting(before) where name != "endpoint.json" {
        try? FileManager.default.removeItem(at: pluginDir.appendingPathComponent(name))
      }
      if let data = try? JSONSerialization.data(
        withJSONObject: ["cwd": Self.workDir, "sids": sids.all, "started_ms": startedMs])
      {
        try? data.write(to: runDir.appendingPathComponent("sids.json"))
      }
      print("run 目录：\(runDir.path)")
    }

    /// 真跑一轮：等就绪、开流、发提示、等这一轮结束、重开对账、出数字。
    func exercise(_ address: String) async throws {
      // 就绪：hc 把它当 agent、pid 文件写出来；再给 Mods 报到留几秒（实测启动后约 2.5 秒）
      var ready = false
      let deadline = ContinuousClock.now + .seconds(120)
      while ContinuousClock.now < deadline {
        if let sid = sessionOf(address) {
          sids.insert(sid)
          ready = true
          break
        }
        try await Task.sleep(for: .milliseconds(500))
      }
      try #require(ready, "120 秒内没就绪：\(String(describing: try? run(Self.hcBin, ["get", "--json", address])))")
      try await Task.sleep(for: .seconds(4))
      let sid = sids.all.first ?? ""

      let parts = Self.target.split(separator: ":")
      let host = parts.count == 2 ? String(parts[0]) : "100.119.43.15"
      let port = parts.count == 2 ? Int(parts[1]) ?? 7790 : 7790
      try #require(!Self.token.isEmpty, "读不到 token（~/.config/herdr-chat-bridge/token）")

      try await withGRPCClient(
        transport: .http2NIOPosix(target: .ipv4(address: host, port: port), transportSecurity: .plaintext)
      ) { grpc in
        // 闭包体挪进方法：这么长的一段留在闭包里，类型检查器直接放弃（failed to produce diagnostic）
        try await self.drive(
          Bridge_V1_ChatService.Client(wrapping: grpc), address: address, sid: sid, runDir: runDir)
      }
    }

    do {
      // 起不来时把 hc 的回话带出来（诊断写在 stderr）
      let address = try #require(
        launchedAddress, "hc run（退出码 \(launched.code)）没给出终端地址：out=\(launched.out) err=\(launched.err)")
      try await exercise(address)
    } catch {
      await finish()
      throw error
    }
    await finish()
  }
}
