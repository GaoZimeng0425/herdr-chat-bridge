import Foundation
import GRPCCore
import HerdrBridgeKitProto
import Synchronization

/// 可取消的事件流包装：AsyncStream 的 for-await **不响应任务取消**，服务端 handler
/// 挂在没有后续事件的流上会永久泄漏。注意 gRPC **不取消** handler 的任务：客户端断开、
/// bridge 优雅停机只经 `ServerContext.cancellation` 报告取消，任务级的取消回调等不到它。
/// 消费端要在 `withRPCCancellationHandler(operation:onCancelRPC:)` 的取消回调里调
/// `cancel()`（即 `finish()`）让迭代自然结束；服务端转发流用 ``relay(to:context:as:)``。
public struct CancellableEventStream<Element: Sendable>: Sendable {
  public let stream: AsyncStream<Element>
  private let finish: @Sendable () -> Void
  private let failure: StreamFailure?

  /// `failure`：生产方中途出错时记下错误再结束流（`StreamFailure.fail`），转发端走完后以它收尾，
  /// 而不是当成「流正常结束」——Open 流的客户端把正常结束当终态，不会重开。
  public init(
    stream: AsyncStream<Element>, failure: StreamFailure? = nil, finish: @Sendable @escaping () -> Void
  ) {
    self.stream = stream
    self.failure = failure
    self.finish = finish
  }

  /// 结束流：挂着的 for-await 立即退出；流的 onTermination 随之触发退订清理。
  public func cancel() {
    finish()
  }
}

extension CancellableEventStream {
  /// 把事件流转发给流式 RPC 的响应，直到事件流走完或 RPC 被取消；两条出路都清理事件流
  /// （取消回调里结束它，`defer` 兜底写失败与流走完）。
  ///
  /// gRPC **不取消**处理任务的 Task，只经 `ServerContext.cancellation` 报告取消（客户端断开、
  /// bridge 优雅停机都走这里），所以靠取消回调结束事件流，for-await 才退得出。被取消收尾时以
  /// UNAVAILABLE 结束：Open 流的客户端把「流正常结束」当终态，按 OK 收尾会让 bridge 停机后
  /// 会话流不再重开；Watch 流的客户端出错与正常结束都会重开，这里保持同一契约。客户端主动
  /// 取消时这个状态没人收；事件流自己走完（RPC 未被取消）不受影响。
  func relay<Message: Sendable>(
    to response: RPCWriter<Message>, context: ServerContext, as wrap: (Element) -> Message
  ) async throws {
    try await withRPCCancellationHandler {
      defer { cancel() }
      for await event in stream {
        try await response.write(wrap(event))
      }
    } onCancelRPC: {
      cancel()
    }
    if context.cancellation.isCancelled {
      throw RPCError(code: .unavailable, message: "stream_cancelled: bridge 正在停机，请重连")
    }
    if let error = failure?.error { throw error }
  }

  /// 把这条流并进另一条会话流（OpenProjected = 适配器的内容流 + 确认卡事件）：元素原样排进 `continuation`。
  /// 这条流出错结束时，会话流以同一个错误结束（如 `session_switched`）；它自己走完而没人停它也算出错——
  /// 不留一条只剩确认卡的流。返回「停」：会话流先结束时调，这条流随之结束，下游据它的 onTermination 退订；
  /// 被停的不算出错。
  func relay(
    into continuation: AsyncStream<Element>.Continuation, failure: StreamFailure
  ) -> @Sendable () -> Void {
    let stopped = Atomic(false)
    Task {
      for await element in stream { continuation.yield(element) }
      if !stopped.load(ordering: .acquiring) {
        failure.fail(
          self.failure?.error
            ?? RPCError(code: .unavailable, message: "adapter_stream_ended: 会话内容流意外结束，请重新打开会话"))
      }
    }
    return {
      stopped.store(true, ordering: .releasing)
      cancel()
    }
  }
}

/// 事件流的生产方中途出错：记下错误（只认第一个）、结束流；转发端走完后以这个错误收尾。
public final class StreamFailure: @unchecked Sendable {
  private let lock = NSLock()
  private var stored: RPCError?
  private let finish: @Sendable () -> Void

  public init(finish: @Sendable @escaping () -> Void) {
    self.finish = finish
  }

  public var error: RPCError? {
    lock.lock()
    defer { lock.unlock() }
    return stored
  }

  public func fail(_ error: RPCError) {
    lock.lock()
    if stored == nil { stored = error }
    lock.unlock()
    finish()
  }
}

/// Agent 视图的全量快照（Watch 首条与 hc 重建重推的载荷）。
/// spaces 含无 agent 的空间（WS v1.2 语义，从 hc 全量终端聚合，Watch 增量推导不出来）。
public struct AgentView: Sendable {
  public let agents: [Bridge_V1_Agent]
  public let spaces: [Bridge_V1_Space]

  public init(agents: [Bridge_V1_Agent], spaces: [Bridge_V1_Space]) {
    self.agents = agents
    self.spaces = spaces
  }
}

/// Agent 视图的数据后端 seam。
/// 01 为内存假实现（``InMemoryAgentSource``，loopback 契约测试用）；
/// 02 票换成真 HcClient（hc 事件 → Agent 映射 + 空间聚合，逻辑移植 spaceView.ts）。
public protocol AgentSource: Sendable {
  /// 这个终端在表里吗（CommandsService 校验用）。真源直接查 hc 终端表，不必为一次存在性检查
  /// 物化整张 Agent 视图（那会为每条终端倒读会话文件）。假源走 ``snapshot`` 的默认实现。
  func hasTerminal(_ terminal: String) async -> Bool

  /// 当前全量（Watch 流首条快照）。
  func snapshot() async -> AgentView

  /// 订阅增量（updated/gone/snapshot）。消费方释放流或调用 cancel() = 退订。
  /// 流无限缓冲：订阅早于快照写入也不会丢事件。
  /// snapshot 事件 = hc 快照重建（02 票真实现触发；假源由测试驱动），
  /// 服务层原样转发，客户端整表替换 agents 与 spaces。
  func subscribe() async -> CancellableEventStream<Bridge_V1_AgentEvent.OneOf_Kind>

  /// bridge/hc 连接状态与版本（Watch 第二条；状态迁移另经 subscribe 推 status 事件）。
  func bridgeStatus() async -> Bridge_V1_BridgeStatus

  /// 设置/删除自定义 label（值空串 = 删除该键；手机端只写已读游标 herdr.seen）。
  /// 返回更新后的 agent；未知终端返回 nil（服务层映射 NOT_FOUND）。
  /// 数据后端不可用等错误直接抛（服务层映射状态码，如 hc 断线 → UNAVAILABLE）。
  func setLabel(terminal: String, labels: [String: String]) async throws -> Bridge_V1_Agent?
}

extension AgentSource {
  public func hasTerminal(_ terminal: String) async -> Bool {
    await snapshot().agents.contains { $0.terminal == terminal }
  }
}

/// 内存假 agent 源：loopback 测试与本地起服务端的演示数据。
/// update/remove/resnapshot 是测试驱动口（真实现里增量来自 hc 事件）。
public actor InMemoryAgentSource: AgentSource {
  private var agents: [String: Bridge_V1_Agent] = [:]
  private var order: [String] = []
  private var spacesList: [Bridge_V1_Space] = []
  private var status: Bridge_V1_BridgeStatus = .with {
    $0.hcConnected = true
    $0.bridgeVersion = "dev"
  }
  private var subscribers: [UUID: AsyncStream<Bridge_V1_AgentEvent.OneOf_Kind>.Continuation] = [:]

  public init(
    agents: [Bridge_V1_Agent] = [],
    spaces: [Bridge_V1_Space] = []
  ) {
    for agent in agents {
      self.agents[agent.terminal] = agent
      self.order.append(agent.terminal)
    }
    self.spacesList = spaces
  }

  public func snapshot() async -> AgentView {
    AgentView(agents: order.compactMap { agents[$0] }, spaces: spacesList)
  }

  public func subscribe() async -> CancellableEventStream<Bridge_V1_AgentEvent.OneOf_Kind> {
    let id = UUID()
    let (stream, continuation) = AsyncStream.makeStream(
      of: Bridge_V1_AgentEvent.OneOf_Kind.self
    )
    continuation.onTermination = { [weak self] _ in
      Task { await self?.drop(id) }
    }
    subscribers[id] = continuation
    return CancellableEventStream(stream: stream) { continuation.finish() }
  }

  public func setLabel(terminal: String, labels: [String: String]) async throws -> Bridge_V1_Agent? {
    guard var agent = agents[terminal] else { return nil }
    // 测试替身只物化手机端会写的 herdr.seen（空串 = 删除 → 0）
    if let seen = labels["herdr.seen"] {
      agent.seen = Int32(seen) ?? 0
    }
    await update(agent)
    return agent
  }

  public func bridgeStatus() async -> Bridge_V1_BridgeStatus {
    status
  }

  /// 换连接状态并广播 status（测试驱动口，真实现里来自 hc up/down）。
  public func setStatus(_ newStatus: Bridge_V1_BridgeStatus) async {
    status = newStatus
    broadcast(.status(newStatus))
  }

  /// upsert 单条并广播 updated。
  public func update(_ agent: Bridge_V1_Agent) async {
    insert(agent)
    broadcast(.updated(agent))
  }

  /// 移除终端并广播 gone。
  public func remove(_ terminal: String) async {
    agents[terminal] = nil
    order.removeAll { $0 == terminal }
    broadcast(.gone(terminal))
  }

  /// hc 快照重建：换掉全量并广播 snapshot 事件（Watch 流上客户端整表替换）。
  public func resnapshot(agents newAgents: [Bridge_V1_Agent], spaces: [Bridge_V1_Space]) async {
    agents = [:]
    order = []
    for agent in newAgents {
      insert(agent)
    }
    spacesList = spaces
    let view = AgentView(agents: order.compactMap { agents[$0] }, spaces: spacesList)
    broadcast(
      .snapshot(.with { $0.agents = view.agents; $0.spaces = view.spaces })
    )
  }

  private func insert(_ agent: Bridge_V1_Agent) {
    if agents[agent.terminal] == nil {
      order.append(agent.terminal)
    }
    agents[agent.terminal] = agent
  }

  private func broadcast(_ event: Bridge_V1_AgentEvent.OneOf_Kind) {
    for continuation in subscribers.values {
      continuation.yield(event)
    }
  }

  private func drop(_ id: UUID) {
    subscribers[id] = nil
  }
}
