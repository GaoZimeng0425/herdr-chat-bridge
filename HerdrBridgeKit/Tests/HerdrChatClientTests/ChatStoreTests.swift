import Foundation
import Testing
@testable import HerdrChatClient

/// ChatStore 归约（Android ChatStoreTest 的 Swift 镜像：整串照画、历史追加 / 按编号改、本地发送占位、
/// terminal 归属、确认卡——06 票保下的 loading/failed/reopen UX 契约在新消息模型下原样成立）。
@MainActor
@Suite struct ChatStoreTests {

  func msg(_ id: String, role: Role = .assistant, text: String) -> ChatMessage {
    ChatMessage(id: id, terminal: "t1", role: role, ts: "", parts: [.text(text)])
  }

  func list(_ entries: [ChatMessage], terminal: String = "t1", more: Bool = false) -> BridgeEvent {
    .projectedList(terminal: terminal, entries: entries, more: more)
  }

  @Test func openShowsLoadingUntilList() {
    let store = ChatStore()
    store.open(terminal: "t1")
    #expect(store.loading)
    #expect(store.openTerminal == "t1")
    store.onEvent(list([msg("m1", text: "a")]))
    #expect(!store.loading)
    #expect(!store.openFailed)
    #expect(store.messages.map(\.id) == ["m1"])
    #expect(store.messages[0].sendState == nil)
  }

  @Test func openFailureShowsErrorState() {
    let store = ChatStore()
    store.open(terminal: "t1")
    store.markOpenFailed()
    #expect(!store.loading)
    #expect(store.openFailed)
    // 整串迟到仍能解除错误态（重试成功路径）
    store.onEvent(list([]))
    #expect(!store.openFailed)
    #expect(!store.loading)
  }

  @Test func markOpenFailedOnlyWhileLoading() {
    let store = ChatStore()
    store.markOpenFailed()  // 未 open：不落错误态
    #expect(!store.openFailed)
    store.open(terminal: "t1")
    store.onEvent(list([]))
    store.markOpenFailed()  // 整串已到：不再落错误态
    #expect(!store.openFailed)
  }

  @Test func reopenClearsPreviousSession() {
    let store = ChatStore()
    store.open(terminal: "t1")
    store.onEvent(list([msg("m1", text: "旧")]))
    store.onEvent(.promptShown(prompt: permission("r1", "ls")))
    store.open(terminal: "t2")
    #expect(store.messages.isEmpty)
    #expect(store.prompts.isEmpty)
    #expect(store.loading)
    store.close()
    #expect(store.openTerminal == nil)
    #expect(!store.loading)
    // 关了之后旧终端的事件不再落地
    store.onEvent(list([msg("x", text: "迟到")]))
    #expect(store.messages.isEmpty)
  }

  /// 发送占位：请求返回前「发送中」；成功即撤（正式那条之后经整串 / 历史追加到达，不按文字替换）；
  /// 失败留着出重试，retry 清掉失败占位重发。
  @Test func sendPlaceholderLifecycle() {
    let store = ChatStore()
    store.open(terminal: "t1")
    store.onEvent(list([]))

    store.send(text: "你好")
    #expect(store.messages.count == 1)
    #expect(store.messages[0].sendState == .sending)
    #expect(store.messages[0].role == .user)
    #expect(store.messages[0].parts == [.text("你好")])

    store.markSendResult(text: "你好", ok: true)
    #expect(store.messages.isEmpty)

    // 正式那条经历史追加到达
    store.onEvent(.projectedAppended(terminal: "t1", entry: msg("srv1", role: .user, text: "你好")))
    #expect(store.messages.map(\.id) == ["srv1"])
    #expect(store.messages[0].sendState == nil)

    // 失败路径：failed 占位 + retry 清掉重发
    store.send(text: "再来")
    store.markSendResult(text: "再来", ok: false)
    #expect(store.messages.map(\.sendState) == [nil, .failed])
    store.retry(text: "再来")
    #expect(store.messages.filter { $0.sendState == .failed }.isEmpty)
    #expect(store.messages.last?.sendState == .sending)
    #expect(store.messages.count == 2)
  }

  @Test func sendWithoutOpenSessionIsIgnored() {
    let store = ChatStore()
    store.send(text: "没开会话")
    #expect(store.messages.isEmpty)
  }

  @Test func sameTextDoubleSendOnlyEarliestPlaceholderResolved() {
    let store = ChatStore()
    store.open(terminal: "t1")
    store.onEvent(list([]))
    store.send(text: "同文")
    store.send(text: "同文")
    #expect(store.messages.map(\.id) == ["local:1", "local:2"])
    // 一条失败：只动最早一条，不连坐
    store.markSendResult(text: "同文", ok: false)
    #expect(store.messages.map(\.sendState) == [.failed, .sending])
    // 另一条成功：撤掉仍在发送中的那条，failed 的留着
    store.markSendResult(text: "同文", ok: true)
    #expect(store.messages.map(\.id) == ["local:1"])
    #expect(store.messages[0].sendState == .failed)
    // 再来一个回执已经没有发送中的同文占位：不动
    store.markSendResult(text: "同文", ok: true)
    #expect(store.messages.map(\.id) == ["local:1"])
  }

  @Test func eventsForOtherTerminalsIgnored() {
    let store = ChatStore()
    store.open(terminal: "t1")
    store.onEvent(list([msg("x", text: "别家的")], terminal: "t2"))
    #expect(store.loading)
    #expect(store.messages.isEmpty)
    store.onEvent(list([msg("m1", text: "自己的")]))
    store.onEvent(.projectedAppended(terminal: "t2", entry: msg("y", text: "别家")))
    store.onEvent(.projectedUpdated(terminal: "t2", entry: msg("m1", text: "别家改")))
    #expect(store.messages.map(\.id) == ["m1"])
    #expect(store.messages[0].parts == [.text("自己的")])
  }

  @Test func appendAndUpdate() {
    let store = ChatStore()
    store.open(terminal: "t1")
    store.onEvent(list([]))
    store.onEvent(.projectedAppended(terminal: "t1", entry: msg("m1", text: "开头")))
    let grown = ChatMessage(
      id: "m1", terminal: "t1", role: .assistant, ts: "",
      parts: [.text("开头"), .text("变长了")])
    store.onEvent(.projectedUpdated(terminal: "t1", entry: grown))
    #expect(store.messages.count == 1)
    #expect(store.messages[0].parts == [.text("开头"), .text("变长了")])
  }

  /// 追加时已有同编号的一条：按改处理，不出两条。
  @Test func appendWithExistingIdReplacesInPlace() {
    let store = ChatStore()
    store.open(terminal: "t1")
    store.onEvent(list([msg("m1", text: "一"), msg("m2", text: "二")]))
    store.onEvent(.projectedAppended(terminal: "t1", entry: msg("m1", text: "一改")))
    #expect(store.messages.map(\.id) == ["m1", "m2"])
    #expect(store.messages[0].parts == [.text("一改")])
  }

  /// 改一条：没有这一条（在打开时的条数之外）就忽略。
  @Test func updateForUnknownIdIgnored() {
    let store = ChatStore()
    store.open(terminal: "t1")
    store.onEvent(list([msg("m2", text: "二")], more: true))
    store.onEvent(.projectedUpdated(terminal: "t1", entry: msg("m1", text: "整串之外")))
    #expect(store.messages.map(\.id) == ["m2"])
    #expect(store.messages[0].parts == [.text("二")])
  }

  func permission(_ id: String, _ summary: String, terminal: String = "t1") -> Prompt {
    Prompt(terminal: terminal, requestId: id, content: .permission(toolName: "Bash", summary: summary, description: ""))
  }

  /// 会话切换后重开 = 新整串整体替换；挂起的确认卡只由 resolved 撤。
  @Test func newListReplacesMessagesButKeepsPendingPrompt() {
    let store = ChatStore()
    store.open(terminal: "t1")
    store.onEvent(list([msg("m1", text: "旧会话")], more: true))
    store.onEvent(.promptShown(prompt: permission("r1", "ls")))
    store.onEvent(list([msg("n1", text: "新会话")]))
    #expect(store.messages.map(\.id) == ["n1"])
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
    store.onEvent(.promptResolved(terminal: "t2", requestId: "r2"))  // 别的终端的撤卡不算
    #expect(store.prompts.map(\.requestId) == ["r2", "r1"])
    store.onEvent(.promptResolved(terminal: "t1", requestId: "r2"))
    #expect(store.prompt?.requestId == "r1")
    store.onEvent(.promptResolved(terminal: "t1", requestId: "r1"))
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

  @Test func agentsSnapshotReplacesAndUpdates() {
    let store = ChatStore()
    let a1 = Agent(terminal: "t1", state: .idle)
    let a2 = Agent(terminal: "t2", state: .working)
    store.onEvent(.agentsSnapshot(agents: [a1, a2], spaces: [Space(name: "S")]))
    #expect(store.agents.map(\.terminal) == ["t1", "t2"])
    #expect(store.spaces.map(\.name) == ["S"])

    store.onEvent(.agentUpdated(agent: Agent(terminal: "t1", state: .blocked)))
    #expect(store.agents[0].state == .blocked)

    store.onEvent(.agentUpdated(agent: Agent(terminal: "t3", state: .idle)))  // 没见过的：追加
    #expect(store.agents.map(\.terminal) == ["t1", "t2", "t3"])

    store.onEvent(.agentGone(terminal: "t2"))
    #expect(store.agents.map(\.terminal) == ["t1", "t3"])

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
  /// Open 租约幂等重发（07 票）：健康链路上整串重到不丢还没回执的本地占位（发送中 / 失败），
  /// 占位留在最底下；之后追加的条目插在占位之前。
  @Test func listResendKeepsUnresolvedPlaceholdersAtBottom() {
    let store = ChatStore()
    store.open(terminal: "t1")
    store.onEvent(list([msg("m1", role: .user, text: "已落盘")]))

    store.send(text: "发失败")
    store.markSendResult(text: "发失败", ok: false)
    store.send(text: "还在发")

    // 租约重发：整串里多了一条答，没有两条本地占位
    store.onEvent(list([msg("m1", role: .user, text: "已落盘"), msg("m2", text: "答")]))
    #expect(store.messages.map(\.id) == ["m1", "m2", "local:1", "local:2"])
    #expect(store.messages[2].sendState == .failed)
    #expect(store.messages[3].sendState == .sending)

    // 历史追加：插在本地占位之前，占位仍在最底下
    store.onEvent(.projectedAppended(terminal: "t1", entry: msg("m3", text: "又一句")))
    #expect(store.messages.map(\.id) == ["m1", "m2", "m3", "local:1", "local:2"])
  }
}
