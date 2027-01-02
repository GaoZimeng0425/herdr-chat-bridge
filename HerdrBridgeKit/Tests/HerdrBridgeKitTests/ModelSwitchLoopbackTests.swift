import Foundation
import GRPCCore
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// model-effort-picker 03：在会话里换模型。真实 gRPC 客户端发请求，fake hc 记下发进终端的命令，
/// Claude 那一侧的 PreModelSwitch / PostModelSwitch 钩子从实时会话台的入口打进去。
extension ModsLiveChannelTests {

  /// fake hc 的请求账本。
  struct Ledger: Sendable {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent("req-\(UUID().uuidString).ndjson").path
    var env: [String: String] { ["FAKE_REQ_LOG": path] }
    var sent: [String] {
      (try? String(contentsOfFile: path, encoding: .utf8))?
        .split(separator: "\n")
        .compactMap { HcJSON.parse(Data($0.utf8)) }
        .filter { $0["method"]?.string == "terminal.send" }
        .compactMap { $0["params"]?["text"]?.string } ?? []
    }
  }

  func switchHook(
    _ w: World, _ event: ModelSwitchHook.Event, to model: String, from: String = "claude-opus-5-6",
    terminal: String = "t1", sid: String? = nil
  ) async -> String {
    let body = await w.live.modelSwitchHook(ModelSwitchHook(
      terminal: terminal, sessionId: sid ?? w.sessionId, event: event, fromModel: from, toModel: model))
    return String(decoding: body, as: UTF8.self)
  }

  func switchModel(_ w: World, _ alias: String, terminal: String = "t1") async throws -> Bridge_V1_SwitchSettingReply {
    var options = CallOptions.defaults
    options.timeout = .seconds(15)
    return try await w.chat.switchSetting(
      request: .init(message: .with {
        $0.terminal = terminal
        $0.model = alias
      }), options: options)
  }

  /// 等命令进了终端，照 Claude 的样子先问确认框、再报换成。返回 PreModelSwitch 的回话。
  func claudeSwitches(_ w: World, _ ledger: Ledger, command: String, to model: String) async -> String {
    _ = await awaitUntil { ledger.sent.contains(command) }
    let answer = await switchHook(w, .pre, to: model)
    _ = await switchHook(w, .post, to: model)
    return answer
  }

  static let allow = #"{"hookSpecificOutput":{"hookEventName":"PreModelSwitch","permissionDecision":"allow"}}"#

  /// 主路径：命令发进终端，确认框被放行，Claude 报换成后请求才返回，卡片随即显示新模型；不出「发送中」占位。
  @Test func switchingSendsTheCommandAllowsTheDialogAndReturnsOnceConfirmed() async throws {
    let ledger = Ledger()
    try await withWorld(lines: [], hcEnv: ledger.env) { w in
      try await watching(w) { box in
        await w.ingest([helloFacts(w, model: "claude-opus-5-6", at: 1000)])
        async let claude = claudeSwitches(w, ledger, command: "/model sonnet", to: "claude-sonnet-5-6")
        let reply = try await switchModel(w, "sonnet")
        expectTrue(reply.confirmed, "应当确认换成")
        let answer = await claude
        expectEqual(answer, Self.allow)
        expectEqual(ledger.sent, ["/model sonnet"])
        await expectShows(box, "sonnet-5-6/medium")
      }
    }
  }

  /// 等请求报错并交出状态码与前缀。
  func switchError(_ w: World, _ alias: String = "sonnet", terminal: String = "t1") async -> String {
    do {
      _ = try await switchModel(w, alias, terminal: terminal)
      return "ok"
    } catch let error as RPCError {
      return "\(error.code) \(error.message.prefix { $0 != ":" })"
    } catch {
      return "\(error)"
    }
  }

  /// Mac 上自己换（没有手机发起的记号）不放行；手机在换别的系列时也不放行。记号只够这一次切换：回复进行中
  /// Claude 连问两次都放行，之后再来的不放行。
  @Test func onlyTheRequestedSwitchIsAllowedAndOnlyOnce() async throws {
    let ledger = Ledger()
    try await withWorld(lines: [], hcEnv: ledger.env) { w in
      await w.ingest([helloFacts(w, model: "claude-opus-5-6", at: 1000)])
      expectEqual(await switchHook(w, .pre, to: "claude-sonnet-5-6"), "")
      async let reply = switchModel(w, "sonnet")
      _ = await awaitUntil { !ledger.sent.isEmpty }
      expectEqual(await switchHook(w, .pre, to: "claude-haiku-5-5"), "")
      expectEqual(await switchHook(w, .pre, to: "claude-sonnet-5-6", sid: "nested-session"), "")
      expectEqual(await switchHook(w, .pre, to: "claude-sonnet-5-6[1m]"), Self.allow)
      expectEqual(await switchHook(w, .pre, to: "claude-sonnet-5-6"), Self.allow)
      try await Task.sleep(for: ModelSwitches.burst + .milliseconds(100))
      expectEqual(await switchHook(w, .pre, to: "claude-sonnet-5-6"), "")
      _ = await switchHook(w, .post, to: "claude-sonnet-5-6[1m]")
      expectTrue(try await reply.confirmed)
      expectEqual(await switchHook(w, .pre, to: "claude-sonnet-5-6"), "")
    }
  }

  /// 到点没等到 Claude 报换成：如实报错，记号随之作废，终端放开可以再试。
  @Test func unconfirmedSwitchFailsAtTheLimit() async throws {
    let ledger = Ledger()
    try await withWorld(lines: [], hcEnv: ledger.env, switchLimit: .milliseconds(400)) { w in
      await w.ingest([helloFacts(w, model: "claude-opus-5-6", at: 1000)])
      expectEqual(await switchError(w), "deadlineExceeded switch_unconfirmed")
      expectEqual(await switchHook(w, .pre, to: "claude-sonnet-5-6"), "")
      expectEqual(await switchError(w), "deadlineExceeded switch_unconfirmed")
      expectEqual(ledger.sent, ["/model sonnet", "/model sonnet"])
    }
  }

  /// hc 没发出去：UNAVAILABLE，终端放开。
  @Test func failedSendReleasesTheTerminal() async throws {
    var env = Ledger().env
    env["FAKE_FAIL_METHODS"] = "terminal.send"
    try await withWorld(lines: [], hcEnv: env) { w in
      await w.ingest([helloFacts(w, model: "claude-opus-5-6", at: 1000)])
      expectEqual(await switchError(w), "unavailable hc send")
      expectEqual(await switchError(w), "unavailable hc send")
    }
  }

  /// 两台设备一起点：后到的被拒，命令只发一次。
  @Test func secondSwitchOnTheSameTerminalIsRejected() async throws {
    let ledger = Ledger()
    try await withWorld(lines: [], hcEnv: ledger.env) { w in
      await w.ingest([helloFacts(w, model: "claude-opus-5-6", at: 1000)])
      async let first = switchModel(w, "sonnet")
      _ = await awaitUntil { !ledger.sent.isEmpty }
      expectEqual(await switchError(w, "haiku"), "aborted switch_in_progress")
      _ = await switchHook(w, .post, to: "claude-sonnet-5-6")
      expectTrue(try await first.confirmed)
      expectEqual(ledger.sent, ["/model sonnet"])
    }
  }

  @Test func choosingTheCurrentModelSendsNothing() async throws {
    let ledger = Ledger()
    try await withWorld(lines: [], hcEnv: ledger.env) { w in
      await w.ingest([helloFacts(w, model: "claude-opus-5-6[1m]", at: 1000)])
      expectTrue(try await switchModel(w, "opus").confirmed)
      expectEqual(ledger.sent, [])
    }
  }

  /// 「现在就是它」只从回复记录看出来（没有 Mods 实时报到）：可能过期，照常发命令；Claude 没有动静时不超时、
  /// 也不说换成了。
  @Test func currentModelKnownOnlyFromRecordsStillSendsTheCommand() async throws {
    let ledger = Ledger()
    let first = reply(model: "claude-opus-5-6", effort: "high", at: "2026-11-20T13:00:01.000Z")
    try await withWorld(lines: [first], hcEnv: ledger.env, switchLimit: .milliseconds(600)) { w in
      let reply = try await switchModel(w, "opus")
      expectTrue(!reply.confirmed, "没有确认就不能说换成了")
      expectEqual(ledger.sent, ["/model opus"])
      async let claude = claudeSwitches(w, ledger, command: "/model opus", to: "claude-opus-5-6")
      expectTrue(try await switchModel(w, "opus").confirmed)
      _ = await claude
    }
  }

  /// 手机离开会话页 / 断开：请求取消了，命令已经在终端里，放行记号要留到时限，不能留下一个看不见的确认框。
  @Test func cancelledRequestKeepsTheAllowance() async throws {
    let ledger = Ledger()
    try await withWorld(lines: [], hcEnv: ledger.env) { w in
      await w.ingest([helloFacts(w, model: "claude-opus-5-6", at: 1000)])
      let request = Task { try await switchModel(w, "sonnet") }
      _ = await awaitUntil { !ledger.sent.isEmpty }
      request.cancel()
      _ = await request.result
      try await Task.sleep(for: .milliseconds(500))
      expectEqual(await switchHook(w, .pre, to: "claude-sonnet-5-6"), Self.allow)
      _ = await switchHook(w, .post, to: "claude-sonnet-5-6")
    }
  }

  @Test func pendingCardBlocksSwitching() async throws {
    let ledger = Ledger()
    try await withWorld(lines: [], hcEnv: ledger.env) { w in
      await w.ingest([helloFacts(w, model: "claude-opus-5-6", at: 1000)])
      let approvals = await w.source.approvals
      let held = Task { await approvals.hold(.with { $0.requestID = "r1" }, terminal: "t1") }
      defer { held.cancel() }
      _ = await awaitUntil { await approvals.pendingSince(terminal: "t1") != nil }
      expectEqual(await switchError(w), "failedPrecondition prompt_pending")
      expectEqual(ledger.sent, [])
      await approvals.cancelAll()
    }
  }

  /// 终端里不是 Claude、会话已结束、还在启动、终端不在、不认识的别名：各有各的错。
  @Test func terminalsThatCannotSwitchSayWhy() async throws {
    func term(_ address: String, app: String?, state: String = "live", process: String = "zsh") -> HcJSON {
      .object([
        "address": .string(address), "state": .string(state),
        "status": app.map { ["app": .string($0), "state": "idle"] } ?? .null, "labels": .object([:]),
        "foreground": .object(["pid": 4242, "name": .string(process), "cwd": "/tmp"]),
      ])
    }
    let ledger = Ledger()
    let others = [
      term("t2", app: "omp"), term("t3", app: nil), term("t4", app: "claude-code", state: "finished"),
      term("t5", app: nil, process: "claude"), term("t6", app: "claude-code", process: "claude"),
    ]
    try await withWorld(lines: [], extraTerminals: others, hcEnv: ledger.env) { w in
      expectEqual(await switchError(w, terminal: "t2"), "failedPrecondition not_claude")
      expectEqual(await switchError(w, terminal: "t3"), "failedPrecondition not_claude")
      expectEqual(await switchError(w, terminal: "t4"), "failedPrecondition session_ended")
      expectEqual(await switchError(w, terminal: "t5"), "failedPrecondition session_not_ready")
      expectEqual(await switchError(w, terminal: "t6"), "failedPrecondition session_not_ready")
      expectEqual(await switchError(w, terminal: "nope"), "notFound no_such_terminal")
      expectEqual(await switchError(w, "opusplan"), "invalidArgument bad_request")
      expectEqual(ledger.sent, [])
    }
  }

  /// 回复途中换：换的时候还在生成的那条旧模型回复落盘更晚，不能把卡片盖回去；两台设备都看到新值。
  @Test func replyStillOnTheOldModelDoesNotRevertTheCard() async throws {
    let first = reply(model: "claude-opus-5-6", effort: "high", at: "2026-11-20T13:00:01.000Z")
    try await withWorld(lines: [first]) { w in
      try await watching(w) { phone in
        try await watching(w) { pad in
          _ = await switchHook(w, .post, to: "claude-sonnet-5-6")
          await expectShows(phone, "sonnet-5-6/medium")
          await expectShows(pad, "sonnet-5-6/medium")
          try w.appendFile([reply(model: "claude-opus-5-6", effort: "high", at: "2099-01-01T00:00:00.000Z")])
          await w.ingest([helloFacts(w, model: "claude-sonnet-5-6", at: 4_000_000_000_000)])
          await expectShows(phone, "sonnet-5-6/medium")
        }
      }
    }
  }

  /// 可选模型：四个系列带档位与存过的档位；当前模型不在其中时单列在最前、没有别名。
  @Test func optionsListTheLatestModelsAndTheCurrentOutsider() async throws {
    try await withWorld(lines: []) { w in
      try writeSettings(w, ["modelSettings": ["claude-opus-5-6": ["effortLevel": "high"]]])
      await w.ingest([helloFacts(w, model: "claude-opus-4-8", at: 1000)])
      let reply = try await w.chat.switchOptions(request: .init(message: .with { $0.terminal = "t1" }))
      expectEqual(reply.models.map(\.alias), ["", "opus", "sonnet", "haiku", "fable"])
      expectEqual(reply.models.map(\.name), ["Opus 4.8", "Opus 5.6", "Sonnet 5.6", "Haiku 5.5", "Fable 5.2"])
      expectEqual(reply.models[1].model, "opus-5-6")
      expectEqual(reply.models[1].savedEffort, "high")
      expectEqual(reply.models[2].savedEffort, "")
      expectEqual(reply.models[2].defaultEffort, "medium")
      expectEqual(reply.models[1].efforts, ["low", "medium", "high", "xhigh", "max"])
    }
  }

  /// 随 Mods 发出去的钩子脚本对着真的上报入口跑：问到了放行就原样打出来；bridge 不在、不在 hc 终端里都不表态、退出码 0。
  @Test func hookScriptAsksTheBridgeAndStaysQuietWhenItCannot() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("hook-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let endpoint = try await ModsIngestEndpoint.start(
      token: { "secret" }, sink: { _ in },
      modelSwitch: { hook in
        hook.terminal == "t1" && hook.toModel == "claude-sonnet-5-6" && hook.event == .pre
          ? ModelSwitchHook.allow : Data()
      })
    try ModsEndpointConfig(port: endpoint.port, token: "secret")
      .write(to: root.appendingPathComponent("endpoint.json"))
    let input = #"{"hook_event_name":"PreModelSwitch","session_id":"s","to_model":"claude-sonnet-5-6"}"#
    expectEqual(try await runHook(root, input: input, terminal: "t1"), "0 " + Self.allow)
    expectEqual(try await runHook(root, input: input, terminal: "t9"), "0 ")
    expectEqual(try await runHook(root, input: input, terminal: nil), "0 ")
    await endpoint.stop()
    expectEqual(try await runHook(root, input: input, terminal: "t1"), "0 ")
  }

  /// 「退出码 输出」。HOME 指到空目录，免得脚本摸到本机装着的那份配置。
  private func runHook(_ root: URL, input: String, terminal: String?) async throws -> String {
    let script = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("mods/herdr-chat-bridge/hooks/model-switch.sh")
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = [script.path]
    var env = ["PATH": "/usr/bin:/bin", "HOME": root.path, "CLAUDE_PLUGIN_ROOT": root.path]
    env["HC_TERMINAL_ID"] = terminal
    process.environment = env
    let stdin = Pipe()
    let stdout = Pipe()
    process.standardInput = stdin
    process.standardOutput = stdout
    return try await withCheckedThrowingContinuation { continuation in
      process.terminationHandler = { done in
        let out = String(decoding: stdout.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        continuation.resume(returning: "\(done.terminationStatus) \(out)")
      }
      do {
        try process.run()
        stdin.fileHandleForWriting.write(Data(input.utf8))
        try stdin.fileHandleForWriting.close()
      } catch {
        continuation.resume(throwing: error)
      }
    }
  }
}
