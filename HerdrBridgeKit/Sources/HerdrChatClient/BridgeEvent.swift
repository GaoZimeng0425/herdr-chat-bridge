import Foundation

/// ChatStore 的输入事件（gRPC 视图）：Watch 流与 Open 流的 proto 事件经
/// ProtoMapping 映射后的形态。与 Android BridgeEvent 对齐——rid 簿记与
/// ack 对账不存在（unary 调用结果即回执），流事件按 terminal 归属。
public enum BridgeEvent: Equatable, Sendable {
  /// Watch 全量快照（首条与 hc 重建重推）：agents 与 spaces 一起整表替换。
  case agentsSnapshot(agents: [Agent], spaces: [Space])
  case agentUpdated(agent: Agent)
  case agentGone(terminal: String)
  /// bridge/hc 连接状态与版本（Watch 第二条，hc 连上/断开各一条）。
  case bridgeStatus(BridgeStatus)

  /// Open 流首条（及 reset 后同流新快照）：整表替换该终端的消息。
  /// before = 更早一页的不透明游标（原样带回 History；空 = 没有更早）。
  case chatSnapshot(terminal: String, messages: [ChatMessage], more: Bool, before: String = "")
  /// History 分页结果：往更早方向的前插页；before 同上。
  case historyPage(terminal: String, messages: [ChatMessage], more: Bool, before: String = "")
  case chatAppended(terminal: String, message: ChatMessage)
  case chatUpdated(terminal: String, message: ChatMessage)
  case chatReset(terminal: String)
  case promptShown(prompt: Prompt)
  /// 该确认已结束（任一端作答、电脑上答、超时、被打断）：按 requestId 撤卡。
  case promptResolved(terminal: String, requestId: String, outcome: PromptOutcome)
}
