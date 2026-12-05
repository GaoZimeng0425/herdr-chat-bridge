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

  // MARK: - 按 herdr.space 聚合（new-space-and-session 01）

  /// 重名的两个空间（herdr.space 不同）分开成两组，计数只算各自的。
  @Test func sameNameSpacesStaySeparate() {
    let spaces = toSpaces([
      term("t1", whereLabel: "DEV / 1", spaceLabel: "sp-a", status: HcStatus(app: "x", state: .working)),
      term("t2", whereLabel: "DEV / 1", spaceLabel: "sp-b", status: HcStatus(app: "x", state: .done)),
      term("t3", whereLabel: "DEV / 2", spaceLabel: "sp-a"),
    ])
    func line(_ s: Bridge_V1_Space) -> String {
      "\(s.name) \(s.id) \(s.terminals)/\(s.agents) \(s.hottest)"
    }
    #expect(spaces.map(line) == [
      "DEV sp-a 2/1 working",
      "DEV sp-b 1/1 done",
    ])
  }

  /// where 还没到（Herdr 建完约 0.3 秒才补）也归进自己的空间，id 取标签，名字为「—」。
  @Test func whereMissingStillGroupsIntoItsSpace() {
    let spaces = toSpaces([
      term("t1", spaceLabel: "sp-new", cwd: "/tmp/proj"),
      term("t2", whereLabel: "OLD / 1"),
    ])
    func line(_ s: Bridge_V1_Space) -> String {
      "\(s.name) \(s.id) \(s.folder) \(s.terminals)/\(s.agents) \(s.hottest)"
    }
    #expect(spaces.map(line) == [
      "— sp-new /tmp/proj 1/0 unspecified",
      "OLD   1/0 unspecified",  // 无标签的终端照旧按 where 前缀归组，id 为空
    ])
  }

  /// 组内第一个非空的 where 前缀当名字：第一条还没拿到 where、第二条拿到了也能补上。
  @Test func whereArrivingLaterFillsTheName() {
    let spaces = toSpaces([
      term("t1", spaceLabel: "sp-x", cwd: "/tmp"),
      term("t2", whereLabel: "UI / 3", spaceLabel: "sp-x", status: HcStatus(app: "x", state: .idle)),
    ])
    #expect(spaces.count == 1)
    #expect(spaces[0].name == "UI")
    #expect(spaces[0].id == "sp-x")
    #expect(spaces[0].terminals == 2)
  }

  /// 没有空间标签的终端沿用现状：按 where 前缀归组、id 为空串；目录取组内第一条终端的 cwd。
  @Test func unlabeledTerminalsGroupWithEmptyIdAndFirstCwd() {
    let spaces = toSpaces([
      term("t1", whereLabel: "MEETING / 1"),
      term("t2", whereLabel: "MEETING / 2", cwd: "/Users/x/proj"),
      term("t3", whereLabel: "MEETING / 3", cwd: "/Users/x/other"),
      term("t4", whereLabel: "MEETING / 4"),
    ])
    #expect(spaces.count == 1)
    #expect(spaces[0].id == "")
    #expect(spaces[0].name == "MEETING")
    #expect(spaces[0].folder == "")  // 第一条没有 cwd → 空串（不往后找）
  }

  /// 不重名时输出必须与旧算法（a79420d）逐字段相同：随机种子的标签组合里逐字段对照
  /// （新输出多的 id / folder 单独断言：where 组 id 空、空间组 id = 标签、目录 = 第一条 cwd）。
  @Test func outputMatchesLegacyAlgorithmWhenNamesAreUnique() {
    for seed in [1 as UInt64, 42, 2026] {
      let terminals = makeUniqueNamedTerminals(seed: seed)
      let fresh = toSpaces(terminals)
      let legacy = LegacySpace.ofAll(terminals)
      #expect(fresh.count == legacy.count, "seed \(seed)：组数不同 fresh=\(fresh.map(\.name)) legacy=\(legacy.map(\.name))")
      for (f, l) in zip(fresh, legacy) {
        #expect(f.name == l.name && f.terminals == l.terminals && f.agents == l.agents && f.hottest == l.hottest,
                "seed \(seed)：\(f.name) 与旧算法不一致")
        // 成员按新口径逆推（id 非空 = herdr.space 组；空 = where 组），首条的目录就是 folder
        let members = terminals.filter { t in
          guard t.state == .live else { return false }
          let space = t.labels["herdr.space"] ?? ""
          if !space.isEmpty { return space == f.id }
          let prefix = (t.labels["where"] ?? "").components(separatedBy: " /").first ?? ""
          return f.id.isEmpty && prefix == (f.name == "—" ? "" : f.name)
        }
        #expect(members.count == Int(f.terminals), "seed \(seed)：\(f.name) 组的成员对不上")
        if f.id.isEmpty {
          #expect(members.allSatisfy { ($0.labels["herdr.space"] ?? "").isEmpty }, "seed \(seed)：空 id 组应全由不带空间标签的终端组成")
        } else {
          #expect(members.allSatisfy { $0.labels["herdr.space"] == f.id }, "seed \(seed)：id 应来自组内终端的 herdr.space 标签")
        }
        #expect(f.folder == (members.first?.cwd ?? members.first?.foreground?.cwd ?? ""), "seed \(seed)：folder 应取组内第一条终端的目录")
      }
    }
  }

  /// 随机种子的标签组合（名字不重复）：SplitMix64 可复现。
  private func makeUniqueNamedTerminals(seed: UInt64) -> [HcTerminal] {
    var state = seed
    func next() -> UInt64 {
      state &+= 0x9E37_79B9_7F4A_7C15
      var z = state
      z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
      z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
      return z ^ (z >> 31)
    }
    func pick(_ options: [String]) -> String {
      options[Int(next() % UInt64(options.count))]
    }
    var terminals: [HcTerminal] = []
    for spaceIndex in 0..<(Int(next() % 4) + 2) {
      let name = "S\(spaceIndex)-\(next() % 1000)"  // 名字唯一
      let spaceId = next() % 2 == 0 ? "sp-\(spaceIndex)" : ""  // 一半空间不带 herdr.space
      for tabIndex in 0..<(Int(next() % 3) + 1) {
        let live = next() % 5 != 0
        let isAgent = live && next() % 2 == 0
        let hasCwd = next() % 3 != 0
        var labels: [String: String] = ["where": "\(name) / \(tabIndex + 1)"]
        if spaceId.isEmpty, next() % 3 == 0 { labels["herdr.space"] = "" }  // 空串标签当没有
        terminals.append(
          HcTerminal(
            address: "t\(spaceIndex)-\(tabIndex)",
            state: live ? .live : .finished,
            status: isAgent
              ? HcStatus(app: "x", state: HcAgentState(raw: pick(["working", "idle", "done", "blocked"]))) : nil,
            turn: 0,
            title: "",
            labels: labels,
            cwd: hasCwd ? "/tmp/w\(spaceIndex)" : nil
          ))
      }
    }
    return terminals
  }

  private func term(
    _ address: String, state: HcTerminalState = .live, whereLabel: String? = nil,
    spaceLabel: String? = nil, cwd: String? = nil, status: HcStatus? = nil
  ) -> HcTerminal {
    var labels: [String: String] = [:]
    if let whereLabel { labels["where"] = whereLabel }
    if let spaceLabel { labels["herdr.space"] = spaceLabel }
    return HcTerminal(
      address: address,
      state: state,
      status: status,
      turn: 0,
      title: "",
      labels: labels,
      cwd: cwd
    )
  }
}

/// 旧空间聚合算法的纯函数副本（`git show a79420d:HerdrBridgeKit/Sources/HerdrBridgeKit/AgentView.swift`）：
/// 新口径的对照基准——不重名时 name/terminals/agents/hottest 必须与它逐字段相同。
/// 只留对外字段（旧版不产 id / folder）。
struct LegacySpace: Equatable {
  var name: String
  var terminals: Int32
  var agents: Int32
  var hottest: Bridge_V1_AgentState

  static func ofAll(_ terminals: [HcTerminal]) -> [LegacySpace] {
    let hotOrder: [HcAgentState] = [.blocked, .working, .idle, .done, .error]
    func rank(_ state: HcAgentState) -> Int {
      hotOrder.firstIndex(of: state) ?? 99
    }
    func state(_ state: HcAgentState?) -> Bridge_V1_AgentState {
      switch state {
      case .idle: .idle
      case .working: .working
      case .done: .done
      case .blocked: .blocked
      case .error: .error
      case .unknown, nil: .unspecified
      }
    }
    var order: [String] = []
    var byName: [String: (terminals: Int32, agents: Int32, states: [HcAgentState])] = [:]
    for t in terminals where t.state == .live {
      let prefix = (t.labels["where"] ?? "").components(separatedBy: " /").first ?? ""
      let name = prefix.isEmpty ? "—" : prefix
      if byName[name] == nil { order.append(name) }
      var entry = byName[name] ?? (terminals: 0, agents: 0, states: [])
      entry.terminals += 1
      if t.isAgent, let status = t.status {
        entry.agents += 1
        entry.states.append(status.state)
      }
      byName[name] = entry
    }
    return order.map { name in
      let entry = byName[name]!
      let hottest = entry.states.reduce(nil as HcAgentState?) { acc, s in
        guard let acc else { return s }
        return rank(acc) <= rank(s) ? acc : s
      }
      return LegacySpace(name: name, terminals: entry.terminals, agents: entry.agents, hottest: state(hottest))
    }
  }
}
