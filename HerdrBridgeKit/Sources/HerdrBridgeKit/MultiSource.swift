import Foundation
import HerdrBridgeKitProto

/// 多源复合的 AgentSource（zcode-agent 票 02 起 BridgeServer 挂的就是它）：
/// snapshot 合并两侧（agents 拼接、spaces 按名归并对齐 hc 的空间=目录心智）；
/// 事件扇入并转出。关键点：子源的 snapshot 事件是「整表替换」语义，直转会把
/// 手机端另一侧的行洗掉——必须拦下重合并再发。updated/gone 只动本侧行，原样转发。
/// 子订阅全组共享一份（首个订阅者建立、最后一个退订拆除），forward 任务跑在本
/// actor 上，视图缓存与转发放大天然串行。
public actor MultiAgentSource: AgentSource {

  private let primary: any AgentSource
  private let secondary: any AgentSource

  private var subscribers: [UUID: AsyncStream<Herdr_Chat_V1_AgentEvent.OneOf_Kind>.Continuation] = [:]
  private var primaryView = AgentView(agents: [], spaces: [])
  private var secondaryView = AgentView(agents: [], spaces: [])
  private var childCancels: [@Sendable () -> Void] = []
  private var forwarding = false

  public init(primary: any AgentSource, secondary: any AgentSource) {
    self.primary = primary
    self.secondary = secondary
  }

  public func snapshot() async -> AgentView {
    let p = await primary.snapshot()
    let s = await secondary.snapshot()
    primaryView = p
    secondaryView = s
    return AgentView(
      agents: p.agents + s.agents,
      spaces: mergeSpaces(p.spaces, s.spaces)
    )
  }

  public func subscribe() async -> CancellableEventStream<Herdr_Chat_V1_AgentEvent.OneOf_Kind> {
    let id = UUID()
    let (stream, continuation) = AsyncStream.makeStream(
      of: Herdr_Chat_V1_AgentEvent.OneOf_Kind.self
    )
    continuation.onTermination = { [weak self] _ in
      Task { await self?.drop(id) }
    }
    subscribers[id] = continuation
    if !forwarding {
      forwarding = true
      let streams = [await primary.subscribe(), await secondary.subscribe()]
      childCancels = streams.map { $0.cancel }
      for (index, child) in streams.enumerated() {
        let side = index == 0
        Task { await self.forward(child.stream, primary: side) }
      }
    }
    return CancellableEventStream(stream: stream) { continuation.finish() }
  }

  public func setLabel(
    terminal: String, labels: [String: String]
  ) async throws -> Herdr_Chat_V1_Agent? {
    if let agent = try await primary.setLabel(terminal: terminal, labels: labels) {
      return agent
    }
    return try await secondary.setLabel(terminal: terminal, labels: labels)
  }

  // MARK: - 内部

  private func forward(
    _ stream: AsyncStream<Herdr_Chat_V1_AgentEvent.OneOf_Kind>, primary side: Bool
  ) async {
    for await event in stream {
      switch event {
      case .snapshot(let snap):
        let view = AgentView(agents: snap.agents, spaces: snap.spaces)
        if side { primaryView = view } else { secondaryView = view }
        broadcast(
          .snapshot(.with {
            $0.agents = primaryView.agents + secondaryView.agents
            $0.spaces = mergeSpaces(primaryView.spaces, secondaryView.spaces)
          })
        )
      case .updated(let agent):
        apply(agent, primary: side)
        broadcast(.updated(agent))
      case .gone(let terminal):
        remove(terminal, primary: side)
        broadcast(.gone(terminal))
      }
    }
  }

  private func apply(_ agent: Herdr_Chat_V1_Agent, primary side: Bool) {
    if side {
      primaryView = upsert(agent, in: primaryView)
    } else {
      secondaryView = upsert(agent, in: secondaryView)
    }
  }

  private func upsert(_ agent: Herdr_Chat_V1_Agent, in view: AgentView) -> AgentView {
    var agents = view.agents
    if let index = agents.firstIndex(where: { $0.terminal == agent.terminal }) {
      agents[index] = agent
    } else {
      agents.append(agent)
    }
    return AgentView(agents: agents, spaces: view.spaces)
  }

  private func remove(_ terminal: String, primary side: Bool) {
    if side {
      primaryView = AgentView(
        agents: primaryView.agents.filter { $0.terminal != terminal },
        spaces: primaryView.spaces
      )
    } else {
      secondaryView = AgentView(
        agents: secondaryView.agents.filter { $0.terminal != terminal },
        spaces: secondaryView.spaces
      )
    }
  }

  private func broadcast(_ event: Herdr_Chat_V1_AgentEvent.OneOf_Kind) {
    for continuation in subscribers.values {
      continuation.yield(event)
    }
  }

  private func drop(_ id: UUID) {
    subscribers[id] = nil
    if subscribers.isEmpty, forwarding {
      forwarding = false
      for cancel in childCancels { cancel() }
      childCancels = []
    }
  }
}

/// 多源路由的 ChatSource：hc 先问（nil = 不认识该终端再问 zcode；终端 id 空间
/// 不相交——hc 地址 vs sess_<uuid>）。hc 抛 notAnAgent 说明终端在 hc 表里，
/// 原样上抛不落到 zcode。写路径同理路由：hc 报 noSuchTerminal 才转 zcode。
public actor MultiChatSource: ChatSource {

  private let primary: any ChatSource
  private let secondary: any ChatSource

  public init(primary: any ChatSource, secondary: any ChatSource) {
    self.primary = primary
    self.secondary = secondary
  }

  public func open(terminal: String, limit: Int) async throws -> ChatSubscription? {
    if let opened = try await primary.open(terminal: terminal, limit: limit) {
      return opened
    }
    return try await secondary.open(terminal: terminal, limit: limit)
  }

  public func history(
    terminal: String, before: String, limit: Int
  ) async throws -> Herdr_Chat_V1_HistoryReply? {
    if let page = try await primary.history(terminal: terminal, before: before, limit: limit) {
      return page
    }
    return try await secondary.history(terminal: terminal, before: before, limit: limit)
  }

  public func send(terminal: String, text: String) async throws {
    do {
      try await primary.send(terminal: terminal, text: text)
    } catch ChatSourceError.noSuchTerminal {
      try await secondary.send(terminal: terminal, text: text)
    }
  }

  public func interrupt(terminal: String) async throws {
    do {
      try await primary.interrupt(terminal: terminal)
    } catch ChatSourceError.noSuchTerminal {
      try await secondary.interrupt(terminal: terminal)
    }
  }

  public func answerPrompt(terminal: String, keys: [String]) async throws {
    do {
      try await primary.answerPrompt(terminal: terminal, keys: keys)
    } catch ChatSourceError.noSuchTerminal {
      try await secondary.answerPrompt(terminal: terminal, keys: keys)
    }
  }
}
