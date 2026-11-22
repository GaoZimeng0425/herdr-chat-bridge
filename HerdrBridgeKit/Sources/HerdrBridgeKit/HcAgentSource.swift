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
  /// 状态迁移锚的本地时钟（测试注入用）。
  private let now: @Sendable () -> Int64
  /// 冷启/hc 重建首见即 working 的终端：jsonl 末行 timestamp 兜底锚（epoch ms）。
  private let workingSinceFallback: @Sendable (Int32) -> Int64?
  /// terminal → (状态, 迁移锚)。状态未变锚不动（status_ms 刷新、hc 重连重推都不归零）。
  private var anchors: [String: (state: String, sinceMs: Int64)] = [:]
  private var subscribers: [UUID: AsyncStream<Herdr_Chat_V1_AgentEvent.OneOf_Kind>.Continuation] = [:]
  private var lastSpacesKey: String?
  private var dropHcChange: (@Sendable () async -> Void)?
  private var initialPushed = false
  private var initialContinuation: CheckedContinuation<Void, Never>?

  public init(
    hc: HcClient,
    hasTranscript: @escaping @Sendable (Int32) -> Bool = { _ in false },
    now: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) },
    workingSinceFallback: @escaping @Sendable (Int32) -> Int64? = { _ in nil }
  ) {
    self.hc = hc
    self.hasTranscript = hasTranscript
    self.now = now
    self.workingSinceFallback = workingSinceFallback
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
    return toAgent(after, hasTranscript: transcriptOf(after), stateSince: anchor(after))
  }

  // MARK: - 内部

  /// 状态迁移锚（01 票「已工作」计时的服务端锚）：
  /// - 状态未变 → 沿用旧锚（status_ms 刷新、hc 重连重推快照都不归零）
  /// - 首见即 working → jsonl 末行兜底（bridge 冷启时 turn 早已开始，本地时钟会低估）
  /// - 其余迁移 → 本地时钟
  private func anchor(_ t: HcTerminal) -> Int64 {
    let state = t.status?.state ?? ""
    if let old = anchors[t.address], old.state == state {
      return old.sinceMs
    }
    let since: Int64
    if anchors[t.address] == nil, state == "working",
      let pid = t.foreground?.pid, let fallback = workingSinceFallback(pid)
    {
      since = fallback
    } else {
      since = now()
    }
    anchors[t.address] = (state, since)
    return since
  }

  /// 快照里的 agents：status 上报过且状态已知（WS 的 AGENT_STATES 过滤）。
  private func agentsList(_ terminals: [HcTerminal]) -> [Herdr_Chat_V1_Agent] {
    terminals
      .filter { t in
        guard let status = t.status else { return false }
        return agentStates.contains(status.state)
      }
      .map { toAgent($0, hasTranscript: transcriptOf($0), stateSince: anchor($0)) }
  }

  private func transcriptOf(_ t: HcTerminal) -> Bool {
    t.foreground?.pid.map { hasTranscript($0) } ?? false
  }

  private func onHcChange(_ addrs: [String], _ kind: HcClient.ChangeKind) async {
    let terminals = await hc.terminals()
    switch kind {
    case .snapshot:
      // hc 表重建：不在表里的终端锚作废（防泄漏；在表且状态未变的锚照旧=不归零）
      let present = Set(terminals.map(\.address))
      for addr in anchors.keys where !present.contains(addr) {
        anchors[addr] = nil
      }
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
          broadcast(.updated(toAgent(row, hasTranscript: transcriptOf(row), stateSince: anchor(row))))
        } else {
          // finished / removed / status 清空 → 手机端移出列表；锚表同步清
          anchors[addr] = nil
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
