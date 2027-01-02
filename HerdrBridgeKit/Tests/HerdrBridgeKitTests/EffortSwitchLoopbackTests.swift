import Foundation
import GRPCCore
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// model-effort-picker 04：在会话里换 effort。确认的依据：空闲时看命令的输出行，回复中看默认设置里这个模型的档位。
extension ModsLiveChannelTests {

  func switchEffort(_ w: World, _ level: String) async throws -> Bridge_V1_SwitchSettingReply {
    var options = CallOptions.defaults
    options.timeout = .seconds(15)
    return try await w.chat.switchSetting(
      request: .init(message: .with {
        $0.terminal = "t1"
        $0.effort = level
      }), options: options)
  }

  func effortError(_ w: World, _ level: String) async -> (code: String, message: String) {
    do {
      _ = try await switchEffort(w, level)
      return ("ok", "")
    } catch let error as RPCError {
      return ("\(error.code) \(error.message.prefix { $0 != ":" })", error.message)
    } catch {
      return ("\(error)", "")
    }
  }

  /// command 门的一行（Mods 原样转发）。
  func commandRow(_ w: World, _ uuid: String, _ content: String) -> ModsReport {
    w.report([
      "v": 1, "ev": "row", "sid": .string(w.sessionId), "term": "t1", "t": 1_764_666_000_000, "agentId": .null,
      "door": "command", "origin": [:], "uuid": .string(uuid),
      "message": ["type": "user", "role": "user", "content": [w.text(content)]],
    ])
  }

  func effortRows(_ w: World, args: String, output: String) -> [ModsReport] {
    [
      commandRow(
        w, "c-\(args)",
        "<command-name>/effort</command-name>\n<command-message>effort</command-message>\n<command-args>\(args)</command-args>"),
      commandRow(w, "o-\(args)", "<local-command-stdout>\(output)</local-command-stdout>"),
    ]
  }

  /// 让 t1 处在回复中：返回的环境交给 withWorld，闸门打开后 hc 报 working。
  func replyingWorld() throws -> (env: [String: String], gate: FrameGate, ledger: Ledger) {
    let (path, gate) = try writeFrames([
      ["jsonrpc": "2.0", "method": "event", "params": [
        "seq": 101, "terminal": "t1", "type": "status",
        "data": ["status": ["app": "claude-code", "state": "working"]],
      ]]
    ])
    let ledger = Ledger()
    return (gate.env(frames: path).merging(ledger.env) { _, new in new }, gate, ledger)
  }

  func startReplying(_ w: World, _ gate: FrameGate) async {
    gate.open()
    expectTrue(await awaitUntil { await w.hc.get("t1")?.status?.state == .working }, "hc 应报回复中")
  }

  func opusAt(_ w: World, _ level: String) -> ModsReport {
    helloFacts(w, model: "claude-opus-5-6", at: 1000, effort: (level, "claude-opus-5-6", 1000))
  }

  /// 空闲：命令发进终端，等到命令的输出行才返回，卡片随即是新档位。
  @Test func idleEffortSwitchIsConfirmedByTheCommandOutput() async throws {
    let ledger = Ledger()
    try await withWorld(lines: [], hcEnv: ledger.env) { w in
      try await watching(w) { box in
        await w.ingest([opusAt(w, "medium")])
        async let reply = switchEffort(w, "high")
        expectTrue(await awaitUntil { ledger.sent == ["/effort high"] }, "命令应进终端")
        await w.ingest(effortRows(
          w, args: "high", output: "Set effort level to high (saved as your default for new sessions): …"))
        expectTrue(try await reply.confirmed)
        await expectShows(box, "opus-5-6/high")
      }
    }
  }

  /// 档位被锁住时命令说没改成：原话交给手机，卡片不动，终端放开。
  @Test func refusedEffortCarriesTheCommandsReason() async throws {
    let ledger = Ledger()
    let refusal = "Not applied: CLAUDE_CODE_EFFORT_LEVEL=low overrides effort this session, and high is session-only"
    try await withWorld(lines: [], hcEnv: ledger.env) { w in
      try await watching(w) { box in
        await w.ingest([opusAt(w, "low")])
        for attempt in 1...2 {
          async let result = effortError(w, "high")
          _ = await awaitUntil { ledger.sent.count == attempt }
          await w.ingest(effortRows(w, args: "high", output: refusal))
          let (code, message) = await result
          expectEqual(code, "failedPrecondition effort_refused")
          expectEqual(message, "effort_refused: " + refusal)
        }
        await expectShows(box, "opus-5-6/low")
      }
    }
  }

  /// 别的命令的输出、别的档位的 /effort 都不算这一次的结果。
  @Test func onlyTheOutputOfThisCommandCounts() async throws {
    let ledger = Ledger()
    try await withWorld(lines: [], hcEnv: ledger.env, switchLimit: .milliseconds(600)) { w in
      await w.ingest([opusAt(w, "medium")])
      async let result = effortError(w, "high")
      _ = await awaitUntil { !ledger.sent.isEmpty }
      await w.ingest([commandRow(w, "x", "<local-command-stdout>Set effort level to high</local-command-stdout>")])
      await w.ingest(effortRows(w, args: "low", output: "Set effort level to low"))
      expectEqual(await result.code, "deadlineExceeded switch_unconfirmed")
    }
  }

  /// 回复中没有输出行：以默认设置里这个模型的档位为准；还在生成的那条旧档位回复落盘更晚，不能盖回去。
  @Test func replyingEffortSwitchIsConfirmedByTheSavedSetting() async throws {
    let (env, gate, ledger) = try replyingWorld()
    let first = reply(model: "claude-opus-5-6", effort: "medium", at: "2026-11-20T13:00:01.000Z")
    try await withWorld(lines: [first], hcEnv: env) { w in
      try writeSettings(w, ["modelSettings": ["claude-opus-5-6": ["effortLevel": "medium"]]])
      await startReplying(w, gate)
      try await watching(w) { box in
        await w.ingest([opusAt(w, "medium")])
        async let result = switchEffort(w, "high")
        _ = await awaitUntil { !ledger.sent.isEmpty }
        try writeSettings(w, ["modelSettings": ["claude-opus-5-6": ["effortLevel": "high"]]])
        expectTrue(try await result.confirmed)
        await expectShows(box, "opus-5-6/high")
        try w.appendFile([reply(model: "claude-opus-5-6", effort: "medium", at: "2099-01-01T00:00:00.000Z")])
        await w.ingest([helloFacts(w, model: "claude-opus-5-6", at: 4_000_000_000_000)])
        await expectShows(box, "opus-5-6/high")
      }
    }
  }

  /// 回复中命令的输出行看不到，而默认设置照样被改写（2.1.358 实测）：Mods 报了档位被环境变量锁住时按没换成说。
  @Test func replyingUnderAnEnvironmentLockIsRefused() async throws {
    let (env, gate, ledger) = try replyingWorld()
    try await withWorld(lines: [], hcEnv: env) { w in
      await w.ingest([
        w.report([
          "v": 1, "ev": "hello", "sid": .string(w.sessionId), "term": "t1", "t": 1,
          "model": ["id": "claude-opus-5-6", "at": 1000], "effortLock": "low",
        ])
      ])
      await startReplying(w, gate)
      for level in ["high", "max"] {
        let error = await effortError(w, level)
        expectEqual(error.code, "failedPrecondition effort_refused")
        expectTrue(error.message.contains("CLAUDE_CODE_EFFORT_LEVEL=low"), error.message)
      }
      expectEqual(ledger.sent, ["/effort high", "/effort max"])
    }
  }

  @Test func replyingWithoutTheSettingChangeIsNotConfirmed() async throws {
    let (env, gate, ledger) = try replyingWorld()
    try await withWorld(lines: [], hcEnv: env, switchLimit: .milliseconds(600)) { w in
      await w.ingest([opusAt(w, "medium")])
      await startReplying(w, gate)
      expectEqual(await effortError(w, "high").code, "deadlineExceeded switch_unconfirmed")
      expectEqual(ledger.sent, ["/effort high"])
    }
  }

  /// 默认设置里本来就是要换的那一档（会话在别的档、存的是它）：设置没变化可看，不能当确认，等下一次请求。
  @Test func replyingWithTheSavedSettingAlreadyThereIsUnconfirmed() async throws {
    let (env, gate, ledger) = try replyingWorld()
    try await withWorld(lines: [], hcEnv: env) { w in
      try writeSettings(w, ["modelSettings": ["claude-opus-5-6": ["effortLevel": "high"]]])
      await startReplying(w, gate)
      try await watching(w) { box in
        await w.ingest([opusAt(w, "max")])
        await expectShows(box, "opus-5-6/max")
        let sent = try await switchEffort(w, "high")
        expectTrue(!sent.confirmed, "应当是未确认")
        expectTrue(sent.sentAtMs > 0, "要带发出时刻，手机靠它认出之后的请求")
        expectEqual(ledger.sent, ["/effort high"])
        await expectShows(box, "opus-5-6/max")
        await w.ingest([helloFacts(w, effort: ("max", "claude-opus-5-6", 4_000_000_000_000))])
        expectTrue(await awaitUntil { box.value?.effortReportedAt == 4_000_000_000_000 }, "请求实际用的档位带时刻推给手机")
      }
    }
  }

  /// 回复中切 max 两种信号都没有：如实报「已发送、未确认」，下一次请求带来实际档位后卡片才变。
  @Test func replyingMaxIsSentButUnconfirmed() async throws {
    let (env, gate, ledger) = try replyingWorld()
    try await withWorld(lines: [], hcEnv: env) { w in
      await startReplying(w, gate)
      try await watching(w) { box in
        await w.ingest([opusAt(w, "high")])
        await expectShows(box, "opus-5-6/high")
        let sent = try await switchEffort(w, "max")
        expectTrue(!sent.confirmed, "应当是未确认")
        expectEqual(ledger.sent, ["/effort max"])
        await expectShows(box, "opus-5-6/high")
        await w.ingest([helloFacts(w, effort: ("max", "claude-opus-5-6", 4_000_000_000_000))])
        await expectShows(box, "opus-5-6/max")
      }
    }
  }

  /// 换档时还在进行的那一轮，回复记录写的一直是那一轮开始时的档位（2.1.358 实测）：之后又换过几次也不能盖回去。
  @Test func recordsOfTheRunningTurnKeepTheTurnStartEffort() async throws {
    let first = reply(model: "claude-opus-5-6", effort: "low", at: "2026-11-20T13:00:01.000Z")
    try await withWorld(lines: [first]) { w in
      try await watching(w) { box in
        for (level, at) in [("low", 1_000), ("high", 2_000), ("max", 3_000)] {
          await w.ingest([helloFacts(w, model: "claude-opus-5-6", at: Int64(at), effort: (level, "claude-opus-5-6", Int64(at)))])
        }
        await expectShows(box, "opus-5-6/max")
        try w.appendFile([reply(model: "claude-opus-5-6", effort: "low", at: "2099-01-01T00:00:00.000Z")])
        await w.ingest([helloFacts(w, model: "claude-opus-5-6", at: 4_000)])
        await expectShows(box, "opus-5-6/max")
      }
    }
  }

  /// 不认识的档位不发；同一终端正在换模型时换 effort 被拒。
  @Test func unknownLevelAndBusyTerminalAreRejected() async throws {
    let ledger = Ledger()
    try await withWorld(lines: [], hcEnv: ledger.env) { w in
      await w.ingest([opusAt(w, "high")])
      for level in ["auto", "ultracode"] {
        expectEqual(await effortError(w, level).code, "invalidArgument bad_request")
      }
      expectEqual(ledger.sent, [])
      async let model = switchModel(w, "sonnet")
      _ = await awaitUntil { !ledger.sent.isEmpty }
      expectEqual(await effortError(w, "low").code, "aborted switch_in_progress")
      _ = await switchHook(w, .post, to: "claude-sonnet-5-6")
      expectTrue(try await model.confirmed)
    }
  }
}
