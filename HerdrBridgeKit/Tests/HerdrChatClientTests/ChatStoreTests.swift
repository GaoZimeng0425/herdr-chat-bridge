import Foundation
import Testing
@testable import HerdrChatClient

/// ChatStore 归约（Android ChatStoreTest 的 Swift 镜像：状态机/对账/terminal
/// 归属/history 前插去重——06 票保下的 UX 契约在 07 票原样成立）。
@MainActor
@Suite struct ChatStoreTests {

  func msg(_ id: String, role: Role = .assistant, text: String) -> ChatMessage {
    ChatMessage(id: id, terminal: "t1", role: role, ts: "", parts: [.text(text)])
  }

  @Test func openShowsLoadingUntilSnapshot() {
    let store = ChatStore()
    store.open(terminal: "t1")
    #expect(store.loading)
    #expect(store.openTerminal == "t1")
    store.onEvent(.chatSnapshot(terminal: "t1", messages: [msg("m1", text: "a")], more: false))
    #expect(!store.loading)
    #expect(!store.openFailed)
    #expect(store.messages.map(\.id) == ["m1"])
  }

  @Test func openFailureShowsErrorState() {
    let store = ChatStore()
    store.open(terminal: "t1")
    store.markOpenFailed()
    #expect(!store.loading)
    #expect(store.openFailed)
    // 快照迟到仍能解除错误态（重试成功路径）
    store.onEvent(.chatSnapshot(terminal: "t1", messages: [], more: false))
    #expect(!store.openFailed)
  }

  @Test func markOpenFailedOnlyWhileLoading() {
    let store = ChatStore()
    store.markOpenFailed()  // 未 open：不落错误态
    #expect(!store.openFailed)
  }

  @Test func sendPlaceholderLifecycleWithEchoReplacement() {
    let store = ChatStore()
    store.open(terminal: "t1")
    store.onEvent(.chatSnapshot(terminal: "t1", messages: [], more: false))

    store.send(text: "你好")
    #expect(store.messages.count == 1)
    #expect(store.messages[0].sendState == .sending)
    #expect(store.messages[0].role == .user)

    store.markSendResult(text: "你好", ok: true)
    #expect(store.messages[0].sendState == .sent)

    // canonical 回声到达：占位被真身替换（id/时间戳换成服务端的）
    store.onEvent(.chatAppended(terminal: "t1", message: msg("srv1", role: .user, text: "你好")))
    #expect(store.messages.count == 1)
    #expect(store.messages[0].id == "srv1")
    #expect(store.messages[0].sendState == nil)

    // 失败路径：Failed 占位 + retry 清掉重发
    store.send(text: "再来")
    store.markSendResult(text: "再来", ok: false)
    #expect(store.messages[1].sendState == .failed)
    store.retry(text: "再来")
    #expect(store.messages.filter { $0.sendState == .failed }.isEmpty)
    #expect(store.messages.last?.sendState == .sending)
  }

  @Test func sameTextDoubleSendOnlyFirstPlaceholderReconciled() {
    let store = ChatStore()
    store.open(terminal: "t1")
    store.onEvent(.chatSnapshot(terminal: "t1", messages: [], more: false))
    store.send(text: "同文")
    store.markSendResult(text: "同文", ok: true)
    store.send(text: "同文")
    store.markSendResult(text: "同文", ok: true)
    // 两条回声先后到达：各替换最早一条待替换占位，不连坐
    store.onEvent(.chatAppended(terminal: "t1", message: msg("e1", role: .user, text: "同文")))
    store.onEvent(.chatAppended(terminal: "t1", message: msg("e2", role: .user, text: "同文")))
    #expect(store.messages.map(\.id) == ["e1", "e2"])
    #expect(store.messages.allSatisfy { $0.sendState == nil })
  }

  @Test func eventsForOtherTerminalsIgnored() {
    let store = ChatStore()
    store.open(terminal: "t1")
    store.onEvent(.chatSnapshot(terminal: "t2", messages: [msg("x", text: "别家的")], more: false))
    #expect(store.loading)
    #expect(store.messages.isEmpty)
  }

  @Test func appendAndUpdate() {
    let store = ChatStore()
    store.open(terminal: "t1")
    store.onEvent(.chatSnapshot(terminal: "t1", messages: [], more: false))
    store.onEvent(.chatAppended(terminal: "t1", message: msg("m1", text: "开头")))
    let grown = ChatMessage(
      id: "m1", terminal: "t1", role: .assistant, ts: "",
      parts: [.text("开头"), .text("变长了")])
    store.onEvent(.chatUpdated(terminal: "t1", message: grown))
    #expect(store.messages.count == 1)
    #expect(store.messages[0].parts == [.text("开头"), .text("变长了")])
  }

  func permission(_ id: String, _ summary: String, terminal: String = "t1") -> Prompt {
    Prompt(terminal: terminal, requestId: id, content: .permission(toolName: "Bash", summary: summary, description: ""))
  }

  @Test func resetClearsMessagesButKeepsPendingPrompt() {
    let store = ChatStore()
    store.open(terminal: "t1")
    store.onEvent(.chatSnapshot(terminal: "t1", messages: [msg("m1", text: "旧会话")], more: true))
    #expect(store.moreHistory)
    store.onEvent(.promptShown(prompt: permission("r1", "ls")))
    store.onEvent(.chatReset(terminal: "t1"))
    #expect(store.messages.isEmpty)
    #expect(!store.moreHistory)
    #expect(store.prompt?.requestId == "r1")  // 只有 resolved 撤卡
  }

  @Test func promptsAreKeyedByRequestIdAndResolvedIndividually() {
    let store = ChatStore()
    store.open(terminal: "t1")
    store.onEvent(.promptShown(prompt: permission("r1", "ls")))
    store.onEvent(.promptShown(prompt: permission("r2", "rm x")))
    store.onEvent(.promptShown(prompt: permission("r1", "ls")))  // 重推不重复
    store.onEvent(.promptShown(prompt: permission("r9", "别的终端", terminal: "t2")))
    #expect(store.prompts.map(\.requestId) == ["r2", "r1"])
    store.onEvent(.promptResolved(terminal: "t1", requestId: "r2", outcome: .answeredElsewhere))
    #expect(store.prompt?.requestId == "r1")
    store.onEvent(.promptResolved(terminal: "t1", requestId: "r1", outcome: .answered))
    #expect(store.prompt == nil)
  }

  @Test func answerFailureHints() {
    let store = ChatStore()
    store.open(terminal: "t1")
    store.onEvent(.promptShown(prompt: permission("r1", "ls")))
    store.markAnswerFailed(requestId: "r1", alreadyHandled: false)
    #expect(store.prompt?.requestId == "r1")
    #expect(store.promptError != nil)
    store.markAnswering()
    #expect(store.promptError == nil)
    store.markAnswerFailed(requestId: "r1", alreadyHandled: true)
    #expect(store.prompt == nil)
    #expect(store.promptError == "这个确认已在别处处理")
    store.open(terminal: "t1")
    #expect(store.promptError == nil)
  }

  @Test func historyPrependsWithDedup() {
    let store = ChatStore()
    store.open(terminal: "t1")
    store.onEvent(.chatSnapshot(terminal: "t1", messages: [msg("new1", text: "新")], more: true, before: "c-snap"))
    #expect(store.historyCursor() == "c-snap")
    store.onEvent(.historyPage(terminal: "t1", messages: [msg("old1", text: "旧1"), msg("new1", text: "重复")], more: false))
    #expect(store.messages.map(\.id) == ["old1", "new1"])
    #expect(!store.moreHistory)
    #expect(store.historyCursor() == nil)
  }

  /// 翻页用服务端给的不透明游标；reset / 重新打开清掉旧会话的游标。
  @Test func historyCursorFollowsServerAndClearsOnReset() {
    let store = ChatStore()
    store.open(terminal: "t1")
    store.onEvent(.chatSnapshot(terminal: "t1", messages: [msg("m3", text: "3")], more: true, before: "c1"))
    store.onEvent(.historyPage(terminal: "t1", messages: [msg("m2", text: "2")], more: true, before: "c2"))
    #expect(store.historyCursor() == "c2")
    store.onEvent(.historyPage(terminal: "t2", messages: [msg("x", text: "别家")], more: false, before: ""))
    #expect(store.historyCursor() == "c2")
    store.onEvent(.chatReset(terminal: "t1"))
    #expect(store.historyCursor() == nil)
    store.onEvent(.chatSnapshot(terminal: "t1", messages: [msg("n1", text: "新")], more: true, before: "c-new"))
    store.open(terminal: "t1")
    #expect(store.historyCursor() == nil)
  }

  @Test func agentsSnapshotReplacesAndUpdates() {
    let store = ChatStore()
    let a1 = Agent(terminal: "t1", state: .idle)
    let a2 = Agent(terminal: "t2", state: .working)
    store.onEvent(.agentsSnapshot(agents: [a1, a2], spaces: [Space(name: "S")]))
    #expect(store.agents.map(\.terminal) == ["t1", "t2"])
    #expect(store.spaces.map(\.name) == ["S"])

    store.onEvent(.agentUpdated(agent: Agent(terminal: "t1", state: .blocked)))
    #expect(store.agents[0].state == .blocked)

    store.onEvent(.agentGone(terminal: "t2"))
    #expect(store.agents.map(\.terminal) == ["t1"])

    // 快照重推（hc 重建）：整表替换
    store.onEvent(.agentsSnapshot(agents: [Agent(terminal: "t9")], spaces: []))
    #expect(store.agents.map(\.terminal) == ["t9"])
    #expect(store.spaces.isEmpty)
  }

  @Test func bridgeStatusTracksHcConnectivity() {
    let store = ChatStore()
    #expect(store.bridgeStatus == nil)  // Watch 还没回：未知，不提示 hc 未连接
    store.onEvent(.bridgeStatus(BridgeStatus(hcConnected: false, bridgeVersion: "1.4.0", hcVersion: "")))
    #expect(store.bridgeStatus?.hcConnected == false)
    store.onEvent(.bridgeStatus(BridgeStatus(hcConnected: true, bridgeVersion: "1.4.0", hcVersion: "0.1.21")))
    #expect(store.bridgeStatus?.hcVersion == "0.1.21")
  }

  @Test func backoffScalesAndCaps() {
    #expect(backoffMs(0) == 1_000)
    #expect(backoffMs(2) == 4_000)
    #expect(backoffMs(10) == 30_000)
    #expect(backoffMs(-1) == 1_000)
  }
}

extension ChatStoreTests {
  /// Open 租约幂等重发（07 票）：健康链路上快照重到不丢未对账占位；
  /// canonical 已到的占位被快照吃掉（同文本对账）。
  @Test func snapshotMergeKeepsUnresolvedPlaceholders() {
    let store = ChatStore()
    store.open(terminal: "t1")
    store.onEvent(.chatSnapshot(terminal: "t1", messages: [msg("m1", role: .user, text: "已对账")], more: false))

    store.send(text: "等回声")
    store.markSendResult(text: "等回声", ok: true)
    store.send(text: "还在发")

    // 租约重发：快照里已有「已对账」的 canonical，但没有「等回声/还在发」
    store.onEvent(.chatSnapshot(terminal: "t1", messages: [msg("m1", role: .user, text: "已对账"), msg("m2", text: "答")], more: false))
    #expect(store.messages.map(\.id) == ["m1", "m2", "local:1", "local:2"])
    #expect(store.messages[2].sendState == .sent)
    #expect(store.messages[3].sendState == .sending)

    // canonical 回声随后到达：占位照常被替换
    store.onEvent(.chatAppended(terminal: "t1", message: msg("m3", role: .user, text: "等回声")))
    #expect(store.messages.map(\.id) == ["m1", "m2", "m3", "local:2"])
  }
}
