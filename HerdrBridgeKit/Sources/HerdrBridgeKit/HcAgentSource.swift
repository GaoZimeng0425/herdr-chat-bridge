import Foundation
import HerdrBridgeKitProto

/// AgentSource 的真 hc 实现（01 票内存假源的生产替代）：
/// hc 终端表 → Agent/Space 视图映射 + 事件扇出，逻辑对齐 WS server.ts 的 onHcChange。
///
/// 推送语义（与 bun 版逐条对齐）：
/// - hc 快照（首订阅 / missed 重建）→ Watch 推 snapshot（agents + spaces 整表）。
/// - 增量事件：空间聚合变了（计数或 hottest）先推 snapshot（客户端整表替换），
///   随后仍逐 addr 推 updated/gone（幂等，忠实移植 bun 的 agent.update/agent.gone）。
/// - setLabel 透传 hc `terminal.label`；更新后的 agent 由随后的 labels 事件推来。
public actor HcAgentSource: AgentSource {

  private let hc: HcClient
  private let hasTranscript: @Sendable (Int32) -> Bool
  private var subscribers: [UUID: AsyncStream<Herdr_Chat_V1_AgentEvent.OneOf_Kind>.Continuation] = [:]
  private var lastSpacesKey: String?
  private var dropHcChange: (@Sendable () async -> Void)?
  private var initialPushed = false
  private var initialContinuation: CheckedContinuation<Void, Never>?

  public init(
    hc: HcClient,
    hasTranscript: @escaping @Sendable (Int32) -> Bool = { _ in false }
  ) {
    self.hc = hc
    self.hasTranscript = hasTranscript
  }

  /// 起 hc 客户端并挂事件监听（先挂监听再 start，避免漏首快照后的增量）。
  /// 返回前等首快照经监听路径完整广播完——调用方随后 subscribe() 不会与
  /// 初始快照事件竞态（否则满负载下首个事件可能被初始广播挤掉或错位）。
  public func start() async {
    let drop = await hc.onChange { [weak self] addrs, kind in
      await self?.onHcChange(addrs, kind)
    }
    dropHcChange = drop
    await hc.start()
    if !initialPushed {
      await withCheckedContinuation { continuation in
        if initialPushed {
          continuation.resume()
        } else {
          initialContinuation = continuation
        }
      }
    }
  }

  public func stop() async {
    initialContinuation?.resume()
    initialContinuation = nil
    if let drop = dropHcChange {
      await drop()
      dropHcChange = nil
    }
    await hc.stop()
  }

  public func snapshot() async -> AgentView {
    let terminals = await hc.terminals()
    return AgentView(agents: agentsList(terminals), spaces: toSpaces(terminals))
  }

  public func subscribe() async -> CancellableEventStream<Herdr_Chat_V1_AgentEvent.OneOf_Kind> {
    let id = UUID()
    let (stream, continuation) = AsyncStream.makeStream(of: Herdr_Chat_V1_AgentEvent.OneOf_Kind.self)
    continuation.onTermination = { [weak self] _ in
      Task { await self?.dropSubscriber(id) }
    }
    subscribers[id] = continuation
    return CancellableEventStream(stream: stream) { continuation.finish() }
  }

  public func setLabel(terminal: String, labels: [String: String]) async throws -> Herdr_Chat_V1_Agent? {
    // 未知终端 → nil（服务层 NOT_FOUND）；非 agent（status 没上报过）→ notAnAgent
    // （FAILED_PRECONDITION；04 票对齐 bun requireAgent 的两档）
    guard let row = await hc.get(terminal) else { return nil }
    guard row.status != nil else { throw ChatSourceError.notAnAgent(terminal) }
    try await hc.passthrough(
      "terminal.label",
      params: [
        "terminal": .string(terminal),
        "labels": .object(labels.mapValues { .string($0) }),
      ],
      failPrefix: "hc label"
    )
    // 回执即成功；index 的新值由 hc 的 labels 事件异步推（updated）
    guard let after = await hc.get(terminal) else { return nil }
    return toAgent(after, hasTranscript: transcriptOf(after))
  }

  // MARK: - 内部

  /// 快照里的 agents：status 上报过且状态已知（WS 的 AGENT_STATES 过滤）。
  private func agentsList(_ terminals: [HcTerminal]) -> [Herdr_Chat_V1_Agent] {
    terminals
      .filter { t in
        guard let status = t.status else { return false }
        return agentStates.contains(status.state)
      }
      .map { toAgent($0, hasTranscript: transcriptOf($0)) }
  }

  private func transcriptOf(_ t: HcTerminal) -> Bool {
    t.foreground?.pid.map { hasTranscript($0) } ?? false
  }

  private func onHcChange(_ addrs: [String], _ kind: HcClient.ChangeKind) async {
    let terminals = await hc.terminals()
    switch kind {
    case .snapshot:
      lastSpacesKey = spacesKey(terminals)
      broadcast(makeSnapshotEvent(terminals))
      if !initialPushed {
        initialPushed = true
        initialContinuation?.resume()
        initialContinuation = nil
      }
    case .event:
      // 空间聚合变化才推整表（对齐 bun maybePushSpaces 的去重）
      let key = spacesKey(terminals)
      if key != lastSpacesKey {
        lastSpacesKey = key
        broadcast(makeSnapshotEvent(terminals))
      }
      for addr in addrs {
        if let row = await hc.get(addr), row.status != nil {
          broadcast(.updated(toAgent(row, hasTranscript: transcriptOf(row))))
        } else {
          // finished / removed / status 清空 → 手机端移出列表
          broadcast(.gone(addr))
        }
      }
    }
  }

  private func makeSnapshotEvent(_ terminals: [HcTerminal]) -> Herdr_Chat_V1_AgentEvent.OneOf_Kind {
    .snapshot(.with {
      $0.agents = agentsList(terminals)
      $0.spaces = toSpaces(terminals)
    })
  }

  /// 空间视图的去重键（名字/计数/hottest 全编码）。
  private func spacesKey(_ terminals: [HcTerminal]) -> String {
    toSpaces(terminals)
      .map { "\($0.name)|\($0.terminals)|\($0.agents)|\($0.hottest)" }
      .joined(separator: ";")
  }

  private func broadcast(_ event: Herdr_Chat_V1_AgentEvent.OneOf_Kind) {
    for continuation in subscribers.values {
      continuation.yield(event)
    }
  }

  private func dropSubscriber(_ id: UUID) {
    subscribers[id] = nil
  }
}
