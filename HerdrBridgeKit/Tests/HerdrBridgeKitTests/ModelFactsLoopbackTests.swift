import Foundation
import GRPCCore
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// model-effort-picker 01：模型与 effort 的当前值。从上报入口打进去（Mods 的 hello 带着 `model` / `effort`），
/// 看真实客户端经 Watch 收到的 Agent。
extension ModsLiveChannelTests {

  /// 会话记录里的一条助手回复（时间戳决定它与 Mods 报的值谁新）。
  func reply(model: String, effort: String, at: String) -> String {
    let json: HcJSON = [
      "type": "assistant", "uuid": .string("a-\(at)"), "timestamp": .string(at), "isSidechain": false,
      "effort": .string(effort),
      "message": ["role": "assistant", "model": .string(model), "content": [["type": "text", "text": "好"]]],
    ]
    return String(decoding: json.encoded(), as: UTF8.self)
  }

  func ms(_ iso: String) -> Int64 { parseIsoMs(iso)! }

  /// 带当前值的报到：`effort` 连着它属于哪个模型。
  func helloFacts(
    _ w: World, model: String? = nil, at: Int64 = 0, effort: (String, String, Int64)? = nil, sid: String? = nil
  ) -> ModsReport {
    var fields: [String: HcJSON] = [
      "v": 1, "ev": "hello", "sid": .string(sid ?? w.sessionId), "term": "t1", "t": 1,
    ]
    if let model { fields["model"] = ["id": .string(model), "at": .number(Double(at))] }
    if let (level, of, when) = effort {
      fields["effort"] = ["level": .string(level), "model": .string(of), "at": .number(Double(when))]
    }
    return w.report(.object(fields))
  }

  func writeSettings(_ w: World, _ json: HcJSON) throws {
    try String(decoding: json.encoded(), as: UTF8.self).write(
      to: w.claudeDir.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
  }

  /// Watch 流上 t1 眼下的 Agent（快照与更新都算，后到的盖前面的）。
  final class AgentBox: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Bridge_V1_Agent?
    var value: Bridge_V1_Agent? {
      lock.lock()
      defer { lock.unlock() }
      return current
    }
    func set(_ agent: Bridge_V1_Agent) {
      lock.lock()
      current = agent
      lock.unlock()
    }
  }

  func watching(_ w: World, _ body: (AgentBox) async throws -> Void) async throws {
    let box = AgentBox()
    let task = Task {
      try await w.agents.watch(.init()) { stream in
        for try await event in stream.messages {
          switch event.kind {
          case .snapshot(let snapshot): if let a = snapshot.agents.first(where: { $0.terminal == "t1" }) { box.set(a) }
          case .updated(let a): if a.terminal == "t1" { box.set(a) }
          default: break
          }
        }
      }
    }
    defer { task.cancel() }
    expectTrue(await awaitUntil { box.value != nil }, "Watch 应先给快照")
    try await body(box)
  }

  /// 等到 Agent 的「模型/effort」变成期望值（最多 5 秒）。
  func expectShows(_ box: AgentBox, _ expected: String, sourceLine: Int = #line) async {
    let shown: @Sendable () -> String = { "\(box.value?.model ?? "")/\(box.value?.effort ?? "")" }
    _ = await awaitUntil { shown() == expected }
    expectEqual(shown(), expected, sourceLine: sourceLine)
  }

  /// 新会话一句没说：模型取 Mods 报的，effort 取默认设置里这个模型存过的档位。
  @Test func newSessionShowsTheReportedModelAndItsSavedEffort() async throws {
    try await withWorld(lines: []) { w in
      try writeSettings(w, ["modelSettings": ["claude-opus-5-6": ["effortLevel": "high"]]])
      try await watching(w) { box in
        await w.ingest([helloFacts(w, model: "claude-opus-5-6", at: 1000)])
        await expectShows(box, "opus-5-6/high")
      }
    }
  }

  /// 没存过档位：实测过默认档的模型是 medium（不跟随顶层 effortLevel）；没实测过的留空。
  @Test func modelWithoutSavedEffortUsesTheMeasuredDefaultOrNothing() async throws {
    try await withWorld(lines: []) { w in
      try writeSettings(w, ["effortLevel": "high"])
      try await watching(w) { box in
        await w.ingest([helloFacts(w, model: "claude-sonnet-5-6", at: 1000)])
        await expectShows(box, "sonnet-5-6/medium")
        await w.ingest([helloFacts(w, model: "claude-haiku-5-5[1m]", at: 2000)])
        await expectShows(box, "haiku-5-5/medium")
        await w.ingest([helloFacts(w, model: "claude-opus-9", at: 3000)])
        await expectShows(box, "opus-9/")
      }
    }
  }

  /// 换模型比回复记录新就以换的为准；之后更新的记录（Claude 自动换了模型）盖过它；旧的换模型不会盖回去。
  @Test func newerOfTheReplyRecordAndTheReportWins() async throws {
    let first = reply(model: "claude-opus-5-6", effort: "high", at: "2026-11-20T13:00:01.000Z")
    try await withWorld(lines: [first]) { w in
      try writeSettings(w, ["modelSettings": ["claude-sonnet-5-6": ["effortLevel": "low"]]])
      try await watching(w) { box in
        await expectShows(box, "opus-5-6/high")
        let switched = ms("2026-11-20T13:00:05.000Z")
        await w.ingest([helloFacts(w, model: "claude-sonnet-5-6", at: switched)])
        await expectShows(box, "sonnet-5-6/low")
        try w.appendFile([reply(model: "claude-haiku-5-5", effort: "xhigh", at: "2026-11-20T13:00:08.000Z")])
        await w.ingest([helloFacts(w, model: "claude-sonnet-5-6", at: switched + 1)])
        await expectShows(box, "haiku-5-5/xhigh")
      }
    }
  }

  /// Mods 报的 effort（换档命令的输出行、下一次请求）比记录新就用它；比记录旧的不盖回去。
  @Test func reportedEffortCountsWhenItIsNewer() async throws {
    let first = reply(model: "claude-opus-5-6", effort: "high", at: "2026-11-20T13:00:05.000Z")
    try await withWorld(lines: [first]) { w in
      try await watching(w) { box in
        let model = "claude-opus-5-6"
        await w.ingest([
          helloFacts(w, model: model, at: 1000, effort: ("low", model, ms("2026-11-20T13:00:01.000Z")))
        ])
        await expectShows(box, "opus-5-6/high")
        await w.ingest([
          helloFacts(w, model: model, at: 1000, effort: ("max", model, ms("2026-11-20T13:00:09.000Z")))
        ])
        await expectShows(box, "opus-5-6/max")
      }
    }
  }

  /// `/clear` 之后的报到没带模型：沿用这个终端上一次已知的值。
  @Test func aReportWithoutAModelKeepsTheTerminalsLastKnownOne() async throws {
    try await withWorld(lines: []) { w in
      try await watching(w) { box in
        await w.ingest([helloFacts(w, model: "claude-sonnet-5-6", at: 1000)])
        await expectShows(box, "sonnet-5-6/medium")
        let newSid = "sess-new-\(UUID().uuidString.prefix(6))"
        try w.makePidFile(pid: w.base.pid, sid: newSid)
        await w.ingest([helloFacts(w, sid: newSid)])
        await expectShows(box, "sonnet-5-6/medium")
      }
    }
  }

  /// 旧 Mods（报到不带这两项）：与从前一样，只看回复记录，不读默认设置。
  @Test func oldModsLeaveTheCardAsBefore() async throws {
    try await withWorld(lines: []) { w in
      try writeSettings(w, ["modelSettings": ["claude-opus-5-6": ["effortLevel": "high"]]])
      try await watching(w) { box in
        await w.ingest([w.hello()])
        await expectShows(box, "/")
      }
    }
  }
}
