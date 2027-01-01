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
  /// 回传给客户端的 bridge 版本（mac app 注入 bundle 版本；kit 自己不知道）。
  private let bridgeVersion: String
  /// 适配器登记处：卡片上随 agent 种类变的几项（状态起点、模型、effort、上下文、角标）由它分派（agent-adapters 01）。
  private let adapters: AdapterRegistry
  /// 该终端最早一条挂起审批的产生时刻（blocked 的 state_since；stateless-bridge 10）。
  private let pendingSince: @Sendable (String) async -> Int64?
  private var subscribers: [UUID: AsyncStream<Bridge_V1_AgentEvent.OneOf_Kind>.Continuation] = [:]
  /// 还挂着的 Watch 订阅数。internal，只为让测试断言「客户端取消流后确实退订了」；业务逻辑不读。
  var subscriberCount: Int { subscribers.count }
  private var lastSpacesKey: String?
  private var dropHcChange: (@Sendable () async -> Void)?
  private var dropHcState: (@Sendable () async -> Void)?
  private var launched = false
  private var initialPushed = false
  private var initialContinuation: CheckedContinuation<Void, Never>?

  /// `adapters` 缺省 = 只登记了 Claude：`hasTranscript`（这个 pid 有没有会话文件，缺省恒 false）与 `claudeDir`
  /// （nil = ~/.claude）都是给它的。
  public init(
    hc: HcClient,
    bridgeVersion: String = "dev",
    hasTranscript: @escaping @Sendable (Int32) -> Bool = { _ in false },
    claudeDir: URL? = nil,
    pendingSince: @escaping @Sendable (String) async -> Int64? = { _ in nil },
    adapters: AdapterRegistry? = nil
  ) {
    self.hc = hc
    self.bridgeVersion = bridgeVersion
    self.pendingSince = pendingSince
    self.adapters = adapters ?? .claudeOnly(
      hc: hc, options: .init(claudeDir: claudeDir), hasTranscript: hasTranscript)
  }

  /// 起 hc 客户端并挂事件监听（先挂监听再 start，避免漏首快照后的增量）。
  /// 返回前等首快照经监听路径完整广播完——调用方随后 subscribe() 不会与
  /// 初始快照事件竞态（否则满负载下首个事件可能被初始广播挤掉或错位）。
  public func start() async {
    await launch()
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

  /// 先监听再连 hc（stateless-bridge 07）：挂好监听、在后台起 hc 连接后**立即返回**，
  /// 不等首个快照——hc 起不来时 gRPC 服务端照样能接连接，Watch 首条是空快照 +
  /// hc_connected=false；hc 连上后经监听路径推 snapshot 与 status。重复调用幂等。
  public func launch() async {
    guard !launched else { return }
    launched = true
    dropHcChange = await hc.onChange { [weak self] addrs, kind in
      await self?.onHcChange(addrs, kind)
    }
    dropHcState = await hc.onHcState { [weak self] _ in
      await self?.onHcStateChange()
    }
    await hc.launch()
  }

  public func stop() async {
    initialContinuation?.resume()
    initialContinuation = nil
    for drop in [dropHcChange, dropHcState].compactMap({ $0 }) {
      await drop()
    }
    dropHcChange = nil
    dropHcState = nil
    await hc.stop()
  }

  public func bridgeStatus() async -> Bridge_V1_BridgeStatus {
    let connected = await hc.state() == .up
    let hcVersion = await hc.hcVersion()
    return .with {
      $0.hcConnected = connected
      $0.bridgeVersion = bridgeVersion
      $0.hcVersion = hcVersion
    }
  }

  public func snapshot() async -> AgentView {
    let terminals = await hc.terminals()
    return AgentView(agents: await agentsList(terminals), spaces: toSpaces(terminals))
  }

  public func subscribe() async -> CancellableEventStream<Bridge_V1_AgentEvent.OneOf_Kind> {
    let id = UUID()
    let (stream, continuation) = AsyncStream.makeStream(of: Bridge_V1_AgentEvent.OneOf_Kind.self)
    continuation.onTermination = { [weak self] _ in
      Task { await self?.dropSubscriber(id) }
    }
    subscribers[id] = continuation
    return CancellableEventStream(stream: stream) { continuation.finish() }
  }

  public func setLabel(terminal: String, labels: [String: String]) async throws -> Bridge_V1_Agent? {
    // 未知终端 → nil（服务层 NOT_FOUND）；非 agent（HcTerminal.isAgent）→ notAnAgent
    // （FAILED_PRECONDITION；04 票对齐 bun requireAgent 的两档）
    guard let row = await hc.get(terminal) else { return nil }
    guard row.isAgent else { throw ChatSourceError.notAnAgent(terminal) }
    try await hc.passthrough(
      "terminal.label",
      params: [
        "terminal": .string(terminal),
        "labels": .object(labels.mapValues { .string($0) }),
      ],
      failPrefix: "hc label"
    )
    // 回执即成功；label 的新值由 hc 的 labels 事件异步推（updated）
    guard let after = await hc.get(terminal) else { return nil }
    return await agentView(after)
  }

  /// 重推单个终端（挂起审批增删后 blocked 的 state_since 变了；10 票）。非 agent 不推。
  public func refresh(terminal: String) async {
    guard let row = await hc.get(terminal), row.isAgent else { return }
    broadcast(.updated(await agentView(row)))
  }

  // MARK: - 内部

  /// 终端 → 协议 Agent。agent 终端卡片上随 agent 种类变的几项取自它的适配器（``AgentAdapter/cardFacts(for:)``：
  /// Claude 一次倒读会话 jsonl 末尾取齐状态起点、模型、effort 与上下文用量，角标取它上报给 hc 的记录条数；
  /// 没有适配器的 agent 计时取 hc 的状态时刻、不挂角标）。
  /// blocked 有挂起审批时状态起点改取最早那条的产生时刻（10 票；挂起审批表各 agent 共用）。
  /// 会话目录取适配器给的（Claude 的进程文件），没有才用终端登记的。分支每次现读这个目录所在仓库的 HEAD（session-info 01，随 hc 事件重算、无定时器）。
  /// 非 agent 子终端不读会话文件、不读分支。
  /// 存在性检查只查 hc 终端表：不能走 ``snapshot``（那会为每条终端倒读会话、读 git HEAD）。
  public func hasTerminal(_ terminal: String) async -> Bool {
    await hc.get(terminal) != nil
  }

  private func agentView(_ t: HcTerminal) async -> Bridge_V1_Agent {
    guard t.isAgent else {
      return toAgent(t, hasTranscript: false)
    }
    var facts = await adapters.adapter(for: t).cardFacts(for: t)
    if t.status?.state == .blocked, let since = await pendingSince(t.address) {
      facts.tail.stateSince = since
    }
    // 读 HEAD 与倒读会话一样是同步磁盘 I/O：卸出 actor，别堵住 Watch 的事件扇出。
    let cwd = facts.cwd ?? t.sessionCwd
    let branch = await Self.readBranch(cwd: cwd)
    return toAgent(
      t, hasTranscript: facts.hasTranscript, tail: facts.tail, branch: branch, tools: facts.tools, cwd: cwd)
  }

  /// 同步读盘放到并发执行器上（与 ClaudeAdapter 的 nonisolated 读法一致）。
  nonisolated private static func readBranch(cwd: String) async -> String {
    readGitBranch(cwd: cwd)
  }

  /// 快照里的 agents：live agent 以及有 parent 的非 agent 子终端（HcTerminal.isListedInWatch）。
  private func agentsList(_ terminals: [HcTerminal]) async -> [Bridge_V1_Agent] {
    var agents: [Bridge_V1_Agent] = []
    for t in terminals where t.isListedInWatch {
      agents.append(await agentView(t))
    }
    return agents
  }

  private func onHcChange(_ addrs: [String], _ kind: HcClient.ChangeKind) async {
    let terminals = await hc.terminals()
    switch kind {
    case .snapshot:
      lastSpacesKey = spacesKey(terminals)
      broadcast(await makeSnapshotEvent(terminals))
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
        broadcast(await makeSnapshotEvent(terminals))
      }
      for addr in addrs {
        if let row = await hc.get(addr), row.isListedInWatch {
          broadcast(.updated(await agentView(row)))
        } else {
          // finished / removed / 不再符合入表条件 → 手机端移出列表
          broadcast(.gone(addr))
        }
      }
    }
  }

  private func onHcStateChange() async {
    broadcast(.status(await bridgeStatus()))
  }

  private func makeSnapshotEvent(_ terminals: [HcTerminal]) async -> Bridge_V1_AgentEvent.OneOf_Kind {
    let agents = await agentsList(terminals)
    return .snapshot(.with {
      $0.agents = agents
      $0.spaces = toSpaces(terminals)
    })
  }

  /// 空间视图的去重键（名字/计数/hottest 全编码）。
  private func spacesKey(_ terminals: [HcTerminal]) -> String {
    toSpaces(terminals)
      .map { "\($0.name)|\($0.terminals)|\($0.agents)|\($0.hottest)" }
      .joined(separator: ";")
  }

  private func broadcast(_ event: Bridge_V1_AgentEvent.OneOf_Kind) {
    for continuation in subscribers.values {
      continuation.yield(event)
    }
  }

  private func dropSubscriber(_ id: UUID) {
    subscribers[id] = nil
  }
}
