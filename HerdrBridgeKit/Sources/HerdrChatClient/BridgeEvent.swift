import Foundation

/// ChatStore 的输入事件（gRPC 视图）：Watch 流与 OpenProjected 流的 proto 事件经
/// ProtoMapping 映射后的形态。与 Android BridgeEvent 对齐——rid 簿记与
/// ack 对账不存在（unary 调用结果即回执），流事件按 terminal 归属。
/// iOS 不跟新功能（AGENTS.md「当前范围」）：进行中区域（接字 / 整段重设）、提示行、翻页不映射。
public enum BridgeEvent: Equatable, Sendable {
  /// Watch 全量快照（首条与 hc 重建重推）：agents 与 spaces 一起整表替换。
  case agentsSnapshot(agents: [Agent], spaces: [Space])
  case agentUpdated(agent: Agent)
  case agentGone(terminal: String)
  /// bridge/hc 连接状态与版本（Watch 第二条，hc 连上/断开各一条）。
  case bridgeStatus(BridgeStatus)

  /// OpenProjected 流首条：整串，整表替换该终端的消息（投影层算好的条目，照画）。
  case projectedList(terminal: String, entries: [ChatMessage], more: Bool)
  /// 历史追加一条：接在末尾（已有同编号的按改处理）。
  case projectedAppended(terminal: String, entry: ChatMessage)
  /// 历史按编号改一条：没有这一条（在打开时的条数之外）就忽略。
  case projectedUpdated(terminal: String, entry: ChatMessage)
  case promptShown(prompt: Prompt)
  /// 该确认已结束（任一端作答、电脑上答、超时、被打断）：按 requestId 撤卡。
  case promptResolved(terminal: String, requestId: String)
}
