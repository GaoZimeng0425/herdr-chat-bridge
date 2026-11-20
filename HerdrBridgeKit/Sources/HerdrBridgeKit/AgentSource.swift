import Foundation
import HerdrBridgeKitProto

/// Agent 视图的数据后端 seam。
/// 01 为内存假实现（``InMemoryAgentSource``，loopback 契约测试用）；
/// 02 票换成真 HcClient（hc 事件 → Agent 映射）。
public protocol AgentSource: Sendable {
  /// 当前全量（Watch 流首条快照）。
  func snapshot() async -> [Herdr_Chat_V1_Agent]

  /// 订阅增量（updated/gone）。消费方释放或取消流 = 退订。
  /// AsyncStream 无限缓冲：订阅早于快照写入也不会丢事件。
  func subscribe() async -> AsyncStream<Herdr_Chat_V1_AgentEvent.OneOf_Kind>

  /// 设置/删除自定义 label（值空串 = 删除该键；Agent 视图只物化 index 键）。
  /// 返回更新后的 agent；未知终端返回 nil。
  func setLabel(terminal: String, labels: [String: String]) async -> Herdr_Chat_V1_Agent?
}

/// 内存假 agent 源：loopback 测试与本地起服务端的演示数据。
/// update/remove 是测试驱动口（真实现里增量来自 hc 事件）。
public actor InMemoryAgentSource: AgentSource {
  private var agents: [String: Herdr_Chat_V1_Agent] = [:]
  private var order: [String] = []
  private var subscribers: [UUID: AsyncStream<Herdr_Chat_V1_AgentEvent.OneOf_Kind>.Continuation] = [:]

  public init(agents: [Herdr_Chat_V1_Agent] = []) {
    for agent in agents {
      self.agents[agent.terminal] = agent
      self.order.append(agent.terminal)
    }
  }

  public func snapshot() async -> [Herdr_Chat_V1_Agent] {
    order.compactMap { agents[$0] }
  }

  public func subscribe() async -> AsyncStream<Herdr_Chat_V1_AgentEvent.OneOf_Kind> {
    let id = UUID()
    let (stream, continuation) = AsyncStream.makeStream(
      of: Herdr_Chat_V1_AgentEvent.OneOf_Kind.self
    )
    continuation.onTermination = { [weak self] _ in
      Task { await self?.drop(id) }
    }
    subscribers[id] = continuation
    return stream
  }

  public func setLabel(terminal: String, labels: [String: String]) async -> Herdr_Chat_V1_Agent? {
    guard var agent = agents[terminal] else { return nil }
    if let index = labels["index"] {
      if index.isEmpty {
        agent.clearIndex()  // 空串 = 删除该键 → 未分类
      } else {
        agent.index = index
      }
    }
    await update(agent)
    return agent
  }

  /// upsert 单条并广播 updated。
  public func update(_ agent: Herdr_Chat_V1_Agent) async {
    insert(agent)
    broadcast(.updated(agent))
  }

  /// 移除终端并广播 gone。
  public func remove(_ terminal: String) async {
    agents[terminal] = nil
    order.removeAll { $0 == terminal }
    broadcast(.gone(terminal))
  }

  private func insert(_ agent: Herdr_Chat_V1_Agent) {
    if agents[agent.terminal] == nil {
      order.append(agent.terminal)
    }
    agents[agent.terminal] = agent
  }

  private func broadcast(_ event: Herdr_Chat_V1_AgentEvent.OneOf_Kind) {
    for continuation in subscribers.values {
      continuation.yield(event)
    }
  }

  private func drop(_ id: UUID) {
    subscribers[id] = nil
  }
}
