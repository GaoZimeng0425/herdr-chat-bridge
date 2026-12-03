import Foundation
import Observation

/// 本地占位气泡的发送状态：发送请求返回前是发送中；成功即撤（之后由整串里正式的那条出现），失败留着出重试。
public enum SendState: Equatable, Sendable {
  case sending
  case failed
}

/// 渲染用消息：服务端消息 sendState=nil；本地占位带发送状态。
public struct UiMessage: Equatable, Identifiable, Sendable {
  public let id: String
  public let role: Role
  public let ts: String
  public let parts: [Part]
  public let sendState: SendState?

  public init(
    id: String, role: Role, ts: String = "", parts: [Part], sendState: SendState? = nil
  ) {
    self.id = id
    self.role = role
    self.ts = ts
    self.parts = parts
    self.sendState = sendState
  }
}

/// 客户端状态归约：agent 列表 + 当前打开的会话 + 发送占位（Android ChatStore 的最小镜像：只画整串与
/// 「历史追加 / 按编号改」，进行中区域不显示——iOS 不跟新功能；06 票保下的 loading/failed/reopen UX 契约）。
/// 纯逻辑不碰网络：网络层（BridgeClientService）把事件切回 MainActor 喂进来，
/// 发送回执走 markSendResult。SwiftUI 直接观察本类。
@MainActor
@Observable
public final class ChatStore {
  public private(set) var agents: [Agent] = []
  public private(set) var spaces: [Space] = []
  /// bridge/hc 连接状态；nil = Watch 还没回（未知，不提示 hc 未连接）。
  public private(set) var bridgeStatus: BridgeStatus?
  public private(set) var openTerminal: String?
  public private(set) var messages: [UiMessage] = []
  /// 当前会话挂起的确认（按到达先后）；会话页 blocked 以此为准，而不是 agent.state。
  public private(set) var prompts: [Prompt] = []
  /// 卡片上显示的那一条：最新到达的（较早的多半是电脑上已答、tool_result 还没落盘的）。
  public var prompt: Prompt? { prompts.last }
  /// 上一次作答失败的提示（下一次作答或换会话时清掉）。
  public private(set) var promptError: String?
  /// 打开请求进行中（UI 转圈）；整串到达或失败清除。
  public private(set) var loading = false
  /// 整串没回来（超时/被拒/断流）——UI 给错误 + 重试入口。
  public private(set) var openFailed = false

  private var localSeq = 0

  public init() {}

  /// 打开会话：清屏转圈；整串（projectedList）落地即解除。
  public func open(terminal: String) {
    openTerminal = terminal
    messages = []
    prompts = []
    promptError = nil
    loading = true
    openFailed = false
  }

  /// 关闭会话（返回 Inbox）：解绑当前终端，事件不再落地。
  public func close() {
    openTerminal = nil
    messages = []
    prompts = []
    promptError = nil
    loading = false
    openFailed = false
  }

  /// 整串没回来（超时/流错误）：停转圈，UI 出错误 + 重试。
  public func markOpenFailed() {
    guard loading else { return }
    loading = false
    openFailed = true
  }

  /// 本地占位一条 sending 气泡；unary 回执经 [markSendResult] 落状态。
  public func send(text: String) {
    guard openTerminal != nil else { return }
    localSeq += 1
    messages.append(
      UiMessage(
        id: "local:\(localSeq)",
        role: .user,
        parts: [.text(text)],
        sendState: .sending
      ))
  }

  /// 失败重发：清掉 failed 占位重新走 send。
  public func retry(text: String) {
    messages.removeAll { $0.sendState == .failed }
    send(text: text)
  }

  /// unary 回执：成功即撤本地占位（之后由整串里正式的那条出现，手机不按文字替换）；失败标 failed（UI 出重试）。
  ///  同文本占位只动最早一条（连发两条相同文本不连坐）。
  public func markSendResult(text: String, ok: Bool) {
    guard
      let idx = messages.firstIndex(where: {
        $0.sendState == .sending && Self.textOf($0.parts) == text
      })
    else { return }
    if ok {
      messages.remove(at: idx)
      return
    }
    messages[idx] = UiMessage(
      id: messages[idx].id, role: messages[idx].role, ts: messages[idx].ts,
      parts: messages[idx].parts, sendState: .failed
    )
  }

  public func onEvent(_ event: BridgeEvent) {
    switch event {
    case .agentsSnapshot(let agents, let spaces):
      self.agents = agents
      self.spaces = spaces

    case .agentUpdated(let agent):
      if let idx = agents.firstIndex(where: { $0.terminal == agent.terminal }) {
        agents[idx] = agent
      } else {
        agents.append(agent)
      }

    case .agentGone(let terminal):
      agents.removeAll { $0.terminal == terminal }

    case .bridgeStatus(let status):
      bridgeStatus = status

    case .projectedList(let terminal, let entries, _):
      guard terminal == openTerminal else { return }
      // 整串整体替换、照画；还没回执的本地占位（发送中 / 失败）留在最底下
      let local = self.messages.filter { $0.sendState != nil }
      self.messages = entries.map(Self.uiMessage) + local
      loading = false
      openFailed = false

    case .projectedAppended(let terminal, let entry):
      guard terminal == openTerminal else { return }
      if let idx = messages.firstIndex(where: { $0.id == entry.id }) {
        messages[idx] = Self.uiMessage(entry)
      } else {
        // 接在末尾，自己刚发还没回执的那句仍留在最底下
        let local = messages.reversed().prefix { $0.sendState != nil }.count
        messages.insert(Self.uiMessage(entry), at: messages.count - local)
      }

    case .projectedUpdated(let terminal, let entry):
      guard terminal == openTerminal else { return }
      if let idx = messages.firstIndex(where: { $0.id == entry.id }) {
        messages[idx] = Self.uiMessage(entry)
      }

    case .promptShown(let prompt):
      guard prompt.terminal == openTerminal else { return }
      prompts.removeAll { $0.requestId == prompt.requestId }
      prompts.append(prompt)
      promptError = nil

    case .promptResolved(let terminal, let requestId):
      guard terminal == openTerminal else { return }
      prompts.removeAll { $0.requestId == requestId }
    }
  }

  /// 作答前清掉上一次的失败提示。
  public func markAnswering() {
    promptError = nil
  }

  /// 作答失败：已被别处处理（alreadyHandled）→ 撤卡并提示；其他失败 → 卡留着，提示可重试。
  public func markAnswerFailed(requestId: String, alreadyHandled: Bool) {
    if alreadyHandled {
      prompts.removeAll { $0.requestId == requestId }
      promptError = "这个确认已在别处处理"
    } else {
      promptError = "作答没送达，请重试"
    }
  }

  private static func uiMessage(_ m: ChatMessage) -> UiMessage {
    UiMessage(id: m.id, role: m.role, ts: m.ts, parts: m.parts)
  }

  private static func textOf(_ parts: [Part]) -> String {
    parts.compactMap { if case .text(let t) = $0 { return t } else { return nil } }
      .joined(separator: "\n")
  }
}

/// 重连退避：1s 起、翻倍、封顶 30s（客户端契约；gRPC 内建重连外的流级重开节奏）。
public func backoffMs(_ attempt: Int) -> Int64 {
  min(1_000 << min(max(attempt, 0), 5), 30_000)
}
