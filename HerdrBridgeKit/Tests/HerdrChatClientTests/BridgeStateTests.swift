import Testing
@testable import HerdrChatClient

@Suite struct BridgeStateTests {

  @Test func parsesBareHostPort() throws {
    #expect(parseTarget("100.119.43.15:7790")! == ("100.119.43.15", 7790))
    #expect(parseTarget("localhost:1234")! == ("localhost", 1234))
  }

  @Test func toleratesLegacyWsShape() throws {
    // 引导页粘贴 Mac 文档里的 WS 格式也不炸（与 Android parseTarget 同款兼容）
    #expect(parseTarget("ws://100.119.43.15:7790/v1")! == ("100.119.43.15", 7790))
    #expect(parseTarget("http://100.119.43.15:7790")! == ("100.119.43.15", 7790))
    #expect(parseTarget("  ws://10.0.0.1:7790/v1  ")! == ("10.0.0.1", 7790))
  }

  @Test func rejectsGarbage() {
    #expect(parseTarget("") == nil)
    #expect(parseTarget("100.119.43.15") == nil)  // 无端口
    #expect(parseTarget("host:abc") == nil)  // 端口非数字
    #expect(parseTarget("host:0") == nil)  // 端口越界
    #expect(parseTarget("host:70000") == nil)
    #expect(parseTarget("https://host:7790") == nil)  // 不认识的 scheme
  }
}

@Suite struct InboxGroupingTests {

  @Test func groupOrderAndMembership() {
    let blocked = Agent(terminal: "b", state: .blocked)
    let pinned = Agent(terminal: "p", state: .idle, pinned: true)
    let pinnedBlocked = Agent(terminal: "pb", state: .blocked, pinned: true)
    let working = Agent(terminal: "w", state: .working)
    let idle = Agent(terminal: "i", state: .idle)
    let noState = Agent(terminal: "n")
    let errored = Agent(terminal: "e", state: .error)
    let done = Agent(terminal: "d", state: .done)

    let groups = InboxGrouping.groups(
      agents: [done, idle, working, pinned, blocked, noState, errored, pinnedBlocked])
    #expect(groups.map(\.group) == [.needsYou, .pinned, .working, .idle, .done])
    // blocked 压过 pinned（「需要你」是更强的信号）
    #expect(groups[0].agents.map(\.terminal) == ["b", "pb"])
    #expect(groups[1].agents.map(\.terminal) == ["p"])
    #expect(groups[3].agents.map(\.terminal).sorted() == ["e", "i", "n"])
  }

  @Test func emptyGroupsOmitted() {
    let groups = InboxGrouping.groups(agents: [Agent(terminal: "d", state: .done)])
    #expect(groups.map(\.group) == [.done])
  }

  @Test func sortedByRecentActivityWithinGroup() {
    let older = Agent(terminal: "older", state: .idle, stateSince: 100)
    let newer = Agent(terminal: "newer", state: .idle, stateSince: 200)
    let groups = InboxGrouping.groups(agents: [older, newer])
    #expect(groups[0].agents.map(\.terminal) == ["newer", "older"])
  }

  @Test func zcodeAndClaudeMixIntoSameGroups() {
    // 07 票：两源混排同一套分组规则（zcode 的 where/space 已由服务端派生，
    // 客户端分组零 source 分支）——zcode blocked 进「需要你」、working 进
    // 「回复中」，与 claude 同组同序
    let groups = InboxGrouping.groups(agents: [
      Agent(terminal: "zc_blocked", source: .zcode, state: .blocked),
      Agent(terminal: "cl_blocked", source: .claude, state: .blocked),
      Agent(terminal: "zc_working", source: .zcode, state: .working),
      Agent(terminal: "cl_idle", source: .claude, state: .idle),
    ])
    #expect(groups.map(\.group) == [.needsYou, .working, .idle])
    #expect(groups[0].agents.map(\.terminal).sorted() == ["cl_blocked", "zc_blocked"])
    #expect(groups[1].agents.map(\.terminal) == ["zc_working"])
  }
}
