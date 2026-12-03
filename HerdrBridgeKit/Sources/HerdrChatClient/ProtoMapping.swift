import Foundation
import HerdrBridgeKitProto

/// proto 生成类型 → 渲染模型的唯一换算点（07 票「协议类型零手写」的边界）。
/// 未知形态（UNRECOGNIZED 枚举、未知 oneof 分支）跳过不报错——对齐易碎逻辑
/// 纪律：服务端比客户端新时退化为丢事件，不崩。
public enum ProtoMapping {

  // MARK: Watch

  public static func watchEvent(_ event: Bridge_V1_AgentEvent) -> BridgeEvent? {
    switch event.kind {
    case .snapshot(let snap):
      return .agentsSnapshot(
        agents: snap.agents.compactMap(agent),
        spaces: snap.spaces.compactMap(space)
      )
    case .updated(let a):
      return agent(a).map(BridgeEvent.agentUpdated)
    case .gone(let terminal):
      return .agentGone(terminal: terminal)
    case .status(let s):
      return .bridgeStatus(BridgeStatus(
        hcConnected: s.hcConnected, bridgeVersion: s.bridgeVersion, hcVersion: s.hcVersion
      ))
    case .usage:
      // 账户用量只做 Android（AGENTS.md「当前范围」）：iOS 跳过
      return nil
    case nil:
      return nil
    }
  }

  public static func agent(_ a: Bridge_V1_Agent) -> Agent? {
    Agent(
      terminal: a.terminal,
      title: a.title,
      where_: a.`where`,
      space: a.space,
      cwd: a.cwd,
      app: a.app,
      state: agentState(a.state),
      stateSince: a.stateSince,
      turn: a.turn,
      hasTranscript: a.withTranscript,
      pinned: a.pinned,
      tools: a.tools,
      seen: a.seen,
      parent: a.parent,
      model: a.model,
      effort: a.effort,
      branch: a.branch,
      contextUsedTokens: a.contextUsedTokens,
      contextWindowTokens: a.contextWindowTokens,
      isAgent: a.isAgent
    )
  }

  public static func space(_ s: Bridge_V1_Space) -> Space {
    Space(
      name: s.name,
      terminals: s.terminals,
      agents: s.agents,
      hottest: agentState(s.hottest)
    )
  }

  static func agentState(_ s: Bridge_V1_AgentState) -> AgentState? {
    switch s {
    case .idle: .idle
    case .working: .working
    case .done: .done
    case .blocked: .blocked
    case .error: .error
    case .unspecified, .UNRECOGNIZED: nil
    }
  }

  // MARK: OpenProjected 流

  /// 进行中区域（live_delta / live_reset）iOS 不显示：跳过，历史与确认卡照旧。
  public static func projectedEvent(
    _ event: Bridge_V1_ProjectedEvent, terminal: String
  ) -> BridgeEvent? {
    switch event.kind {
    case .list(let list):
      return .projectedList(terminal: terminal, entries: list.entries.compactMap { entry($0, terminal: terminal) }, more: list.more)
    case .appended(let e):
      return entry(e, terminal: terminal).map { .projectedAppended(terminal: terminal, entry: $0) }
    case .updated(let e):
      return entry(e, terminal: terminal).map { .projectedUpdated(terminal: terminal, entry: $0) }
    case .prompt(let p):
      return .promptShown(prompt: prompt(p, terminal: terminal))
    case .resolved(let r):
      return .promptResolved(terminal: terminal, requestId: r.requestID)
    case .liveDelta, .liveReset, nil:
      return nil
    }
  }

  /// 一条整串条目 → 渲染消息：用户气泡一块正文，AI 条目照块画；提示行（已压缩、打断、API 出错）iOS 不显示。
  public static func entry(_ e: Bridge_V1_ProjectedEntry, terminal: String) -> ChatMessage? {
    switch e.kind {
    case .user(let user):
      return ChatMessage(id: e.id, terminal: terminal, role: .user, ts: e.ts, parts: [.text(user.text)])
    case .assistant(let assistant):
      return ChatMessage(id: e.id, terminal: terminal, role: .assistant, ts: e.ts, parts: assistant.parts.compactMap(part))
    case .notice, nil:
      return nil
    }
  }

  public static func prompt(_ p: Bridge_V1_ChatPrompt, terminal: String) -> Prompt {
    let content: PromptContent =
      switch p.content {
      case .permission(let perm):
        .permission(toolName: perm.toolName, summary: perm.summary, description: perm.description_p)
      case .question(let q):
        .question(q.questions.map { item in
          Question(
            question: item.question, header: item.header,
            options: item.options.map { QuestionOption(label: $0.label, description: $0.description_p) },
            multiSelect: item.multiSelect
          )
        })
      case nil:
        .unsupported
      }
    return Prompt(terminal: terminal, requestId: p.requestID, createdAt: p.createdAt, content: content)
  }

  static func part(_ p: Bridge_V1_Part) -> Part? {
    switch p.kind {
    case .text(let text):
      return .text(text)
    case .tool(let call):
      return .tool(
        ToolCall(
          toolUseID: call.toolUseID,
          name: call.name,
          summary: call.summary,
          result: call.hasResult
            ? ToolResult(ok: call.result.ok, preview: call.result.preview)
            : nil,
          task: taskChange(call.task)
        )
      )
    case .reasoning(let reasoning):
      return .reasoning(Thinking(text: reasoning.text))
    case .image, nil:
      // 图片（message-model 08）iOS 不跟新功能：跳过
      return nil
    }
  }

  /// 任务变更：对端以后新增的分支（落进 unknown fields，task == nil）→ nil，丢字段不丢工具调用。
  static func taskChange(_ task: Bridge_V1_ToolCall.OneOf_Task?) -> TaskChange? {
    switch task {
    case .taskCreated(let created):
      .created(id: created.id, title: created.title, description: created.description_p)
    case .taskStatus(let status):
      .status(id: status.id, status: status.status)
    case nil:
      nil
    }
  }
}
