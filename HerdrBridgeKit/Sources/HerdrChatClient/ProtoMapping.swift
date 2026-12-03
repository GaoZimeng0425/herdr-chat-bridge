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

  // MARK: Open 流

  public static func chatEvent(
    _ event: Bridge_V1_ChatEvent, terminal: String
  ) -> BridgeEvent? {
    switch event.kind {
    case .snapshot(let snap):
      return .chatSnapshot(
        terminal: terminal,
        messages: snap.messages.compactMap(chatMessage),
        more: snap.more,
        before: snap.before
      )
    case .append(let m):
      return chatMessage(m).map { .chatAppended(terminal: terminal, message: $0) }
    case .update(let m):
      return chatMessage(m).map { .chatUpdated(terminal: terminal, message: $0) }
    case .reset:
      return .chatReset(terminal: terminal)
    case .prompt(let p):
      return .promptShown(prompt: prompt(p, terminal: terminal))
    case .resolved(let r):
      return .promptResolved(terminal: terminal, requestId: r.requestID)
    case .live:
      // 实时内容（Mods 上报）本线不做 iOS 界面：跳过，历史与翻页照旧
      return nil
    case nil:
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

  public static func chatMessage(_ m: Bridge_V1_ChatMessage) -> ChatMessage? {
    guard let role = role(m.role) else { return nil }
    return ChatMessage(
      id: m.id,
      terminal: m.terminal,
      role: role,
      ts: m.ts,
      parts: m.parts.compactMap(part)
    )
  }

  static func role(_ r: Bridge_V1_Role) -> Role? {
    switch r {
    case .user: .user
    case .assistant: .assistant
    case .unspecified, .UNRECOGNIZED: nil
    }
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
      // 图片引用只在新消息模型的整串里出现（message-model 08）；iOS 不跟新功能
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

  // MARK: History

  public static func historyPage(
    _ reply: Bridge_V1_HistoryReply, terminal: String
  ) -> BridgeEvent {
    .historyPage(
      terminal: terminal,
      messages: reply.messages.compactMap(chatMessage),
      more: reply.more,
      before: reply.before
    )
  }
}
