import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// hc 终端 → Agent/Space 视图映射——移植 agentView.ts 语义与 spaceView.test.ts 用例（bun 版为规格）。
@Suite
struct AgentViewTests {

  @Test func toAgentMapsAllFields() {
    let t = HcTerminal(
      address: "t16y",
      status: HcStatus(app: "claude-code", state: .working),
      statusMs: 1_795_143_988_887,
      turn: 3,
      title: "herdr-app 通过 Tailscale 连接手机",
      labels: [
        "where": "MEETING / 2", "herdr.space": "sp45", "herdr.pinned": "1",
        "herdr.seen": "4",
      ],
      cwd: "/Users/aa00930/Documents/x",
      foreground: HcForeground(pid: 605),
      parent: "t3"
    )
    let agent = toAgent(
      t,
      hasTranscript: true,
      tail: TranscriptTail(
        stateSince: 1_795_143_900_000,
        model: "opus-5-5",
        effort: "high",
        contextUsedTokens: 120_000,
        contextWindowTokens: 1_000_000
      )
    )
    #expect(agent.terminal == "t16y")
    #expect(agent.title == "herdr-app 通过 Tailscale 连接手机")
    #expect(agent.parent == "t3")
    #expect(agent.model == "opus-5-5")
    #expect(agent.effort == "high")
    #expect(agent.contextUsedTokens == 120_000)
    #expect(agent.contextWindowTokens == 1_000_000)
    #expect(agent.isAgent)
    #expect(agent.where == "MEETING / 2")
    #expect(agent.space == "sp45")
    #expect(agent.cwd == "/Users/aa00930/Documents/x")
    #expect(agent.app == "claude-code")
    #expect(agent.state == .working)
    #expect(agent.stateSince == 1_795_143_900_000)  // 原样透传，不看 status_ms
    #expect(agent.turn == 3)
    #expect(agent.withTranscript)
    #expect(agent.pinned)
    #expect(agent.tools == 0)
    #expect(agent.seen == 4)
  }

  @Test func toAgentDefaultsWhenStatusless() {
    let t = HcTerminal(
      address: "t1",
      turn: 0,
      foreground: HcForeground(cwd: "/tmp", name: "claude", pid: 1)
    )
    let agent = toAgent(t, hasTranscript: false)
    // 非 agent 子会话名字：name → title → foreground.name（session-card-v2）
    #expect(!agent.isAgent)
    #expect(agent.title == "claude")
    #expect(agent.where == "")
    #expect(agent.cwd == "/tmp")
    // foreground.name == "claude" → app 推成 claude-code
    #expect(agent.app == "claude-code")
    #expect(agent.state == .unspecified)
    #expect(agent.stateSince == 0)
    // 没有父会话 / 模型取不到：原样透传空串（协议里是普通 string，不是 nil）
    #expect(agent.parent == "")
    #expect(agent.model == "")
    #expect(!agent.pinned)
    #expect(agent.seen == 0)

    let nameless = toAgent(HcTerminal(address: "t2"), hasTranscript: false)
    #expect(nameless.title == "")
  }

  // spaceView.test.ts 的两条用例

  @Test func spacesCountTerminalsAndAgentsSeparately() {
    let spaces = toSpaces([
      term("t1", whereLabel: "MEETING / 1", status: HcStatus(app: "claude-code", state: .working)),
      term("t2", whereLabel: "MEETING / 2"),
      term("t3", whereLabel: "MEETING / 3", status: HcStatus(app: "claude-code", state: .done)),
      term("t4", whereLabel: "pulse / 1"),
      term("t5", whereLabel: "UI / 1", status: HcStatus(app: "claude-code", state: .idle)),
    ])
    func line(_ s: Bridge_V1_Space) -> String {
      "\(s.name) \(s.terminals)/\(s.agents) \(s.hottest)"
    }
    #expect(spaces.map(line) == [
      "MEETING 3/2 working",
      "pulse 1/0 unspecified",
      "UI 1/1 idle",
    ])
  }

  @Test func finishedTerminalsExcludedAndBlockedIsHottest() {
    let spaces = toSpaces([
      term("t1", state: .finished, whereLabel: "OLD / 1", status: HcStatus(app: "x", state: .idle)),
      term("t2"),
      term("t3", whereLabel: "A / 1", status: HcStatus(app: "x", state: .blocked)),
      term("t4", whereLabel: "A / 2", status: HcStatus(app: "x", state: .working)),
    ])
    func line(_ s: Bridge_V1_Space) -> String {
      "\(s.name) \(s.terminals)/\(s.agents) \(s.hottest)"
    }
    #expect(spaces.map(line) == [
      "— 1/0 unspecified",
      "A 2/2 blocked",
    ])
  }

  private func term(
    _ address: String, state: HcTerminalState = .live, whereLabel: String? = nil,
    status: HcStatus? = nil
  ) -> HcTerminal {
    HcTerminal(
      address: address,
      state: state,
      status: status,
      turn: 0,
      title: "",
      labels: whereLabel.map { ["where": $0] } ?? [:]
    )
  }
}
