import Foundation
import HerdrBridgeKitProto

/// proto 生成类型 → 渲染模型的唯一换算点（07 票「协议类型零手写」的边界）。
/// 未知形态（UNRECOGNIZED 枚举、未知 oneof 分支）跳过不报错——对齐易碎逻辑
/// 纪律：服务端比客户端新时退化为丢事件，不崩。
public enum ProtoMapping {

  // MARK: Watch

  public static func watchEvent(_ event: Herdr_Chat_V1_AgentEvent) -> BridgeEvent? {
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
    case nil:
      return nil
    }
  }

  public static func agent(_ a: Herdr_Chat_V1_Agent) -> Agent? {
    Agent(
      terminal: a.terminal,
      title: a.title,
      where_: a.`where`,
      space: a.space,
      cwd: a.cwd,
      app: a.app,
      source: a.source == .zcode ? .zcode : .claude,
      state: agentState(a.state),
      stateSince: a.stateSince,
      turn: a.turn,
      hasTranscript: a.withTranscript,
      pinned: a.pinned,
      helpers: a.helpers,
      seen: a.seen,
      index: a.hasIndex ? a.index : nil
    )
  }

  public static func space(_ s: Herdr_Chat_V1_Space) -> Space {
    Space(
      name: s.name,
      terminals: s.terminals,
      agents: s.agents,
      hottest: agentState(s.hottest)
    )
  }

  static func agentState(_ s: Herdr_Chat_V1_AgentState) -> AgentState? {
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
    _ event: Herdr_Chat_V1_ChatEvent, terminal: String
  ) -> BridgeEvent? {
    switch event.kind {
    case .snapshot(let snap):
      return .chatSnapshot(
        terminal: terminal,
        messages: snap.messages.compactMap(chatMessage),
        more: snap.more
      )
    case .append(let m):
      return chatMessage(m).map { .chatAppended(terminal: terminal, message: $0) }
    case .update(let m):
      return chatMessage(m).map { .chatUpdated(terminal: terminal, message: $0) }
    case .reset:
      return .chatReset(terminal: terminal)
    case .prompt(let p):
      return .promptShown(
        prompt: Prompt(
          terminal: terminal,
          screen: p.screen,
          options: p.options.map { PromptOption(label: $0.label, keys: Array($0.keys)) }
        )
      )
    case nil:
      return nil
    }
  }

  public static func chatMessage(_ m: Herdr_Chat_V1_ChatMessage) -> ChatMessage? {
    guard let role = role(m.role) else { return nil }
    return ChatMessage(
      id: m.id,
      terminal: m.terminal,
      role: role,
      ts: m.ts,
      parts: m.parts.compactMap(part)
    )
  }

  static func role(_ r: Herdr_Chat_V1_Role) -> Role? {
    switch r {
    case .user: .user
    case .assistant: .assistant
    case .unspecified, .UNRECOGNIZED: nil
    }
  }

  static func part(_ p: Herdr_Chat_V1_Part) -> Part? {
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
          providerExecuted: call.hasProviderExecuted && call.providerExecuted
        )
      )
    case .reasoning(let reasoning):
      return .reasoning(
        Thinking(
          text: reasoning.text,
          durationMs: reasoning.hasDurationMs ? reasoning.durationMs : nil
        )
      )
    case nil:
      return nil
    }
  }

  // MARK: History

  public static func historyPage(
    _ reply: Herdr_Chat_V1_HistoryReply, terminal: String
  ) -> BridgeEvent {
    .historyPage(
      terminal: terminal,
      messages: reply.messages.compactMap(chatMessage),
      more: reply.more
    )
  }
}
