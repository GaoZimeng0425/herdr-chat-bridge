import Foundation
import GRPCCore
import HerdrBridgeKitProto
import SwiftProtobuf

/// AgentsService 服务端：Watch 流「首条 = 全量快照」契约在这里钉住。
struct AgentsService: Bridge_V1_AgentsService.SimpleServiceProtocol {
  let source: any AgentSource
  /// 账户用量板（session-info 03）；nil = 不推用量（测试不关心时省事）。
  let usage: AccountUsageBoard?
  /// 新建会话的下游（new-space-and-session 01）；nil = 这台 Mac 上没有配 Herdr，新建一律回 FAILED_PRECONDITION。
  let sessionCreator: (any SessionCreator)?
  /// 关标签页的下游；nil = 这台 Mac 上没有配 Herdr。
  let tabCloser: (any TabCloser)?
  /// 新建会话的日志出口（每次新建一行，不带第一句内容）；nil = 不记。
  let log: (@Sendable (String) -> Void)?
  /// 建成的终端记在这里，打开它时等它就绪。
  let fresh: FreshSessions?
  private let folders = FolderLister()

  init(
    source: any AgentSource,
    usage: AccountUsageBoard? = nil,
    sessionCreator: (any SessionCreator)? = nil,
    tabCloser: (any TabCloser)? = nil,
    log: (@Sendable (String) -> Void)? = nil,
    fresh: FreshSessions? = nil
  ) {
    self.source = source
    self.usage = usage
    self.sessionCreator = sessionCreator
    self.tabCloser = tabCloser
    self.log = log
    self.fresh = fresh
  }

  func watch(
    request: Bridge_V1_WatchRequest,
    response: RPCWriter<Bridge_V1_AgentEvent>,
    context: ServerContext
  ) async throws {
    // 先订阅再取快照：订阅后的增量进 AsyncStream 缓冲，
    // 快照必为首条且不丢事件（快照与事件可能重叠应用，updated 幂等）。
    let updates = await source.subscribe()
    // 用量也先订阅再取当前读数：两步之间到的新读数可能推两遍（整份替换，无害），不会漏
    let usageUpdates = await usage?.subscribe()
    let view = await source.snapshot()
    try await response.write(
      .with {
        $0.snapshot = .with {
          $0.agents = view.agents
          $0.spaces = view.spaces
        }
      }
    )
    // 第二条恒为连接状态：hc 未连时手机据此提示「hc 未连接」（而非误判 Mac 离线）
    let status = await source.bridgeStatus()
    try await response.write(.with { $0.status = status })
    // 第三条：手上有读数时推当前账户用量；没有就不推（客户端不显示）
    if let reading = await usage?.current() {
      try await response.write(.with { $0.usage = Bridge_V1_AccountUsage(reading) })
    }
    // 客户端关流、断线、bridge 停机都会取消 RPC：事件流随之结束，订阅者才会从广播名单里退订
    // （否则每个 hc 事件都往没人读的流里再塞一份）
    try await merged(updates, usageUpdates: usageUpdates).relay(to: response, context: context) { event in
      .with { $0.kind = event }
    }
  }

  func label(
    request: Bridge_V1_LabelRequest,
    context: ServerContext
  ) async throws -> Google_Protobuf_Empty {
    do {
      guard
        try await source.setLabel(terminal: request.terminal, labels: request.labels) != nil
      else {
        throw RPCError(code: .notFound, message: "no_such_terminal: \(request.terminal)")
      }
    } catch ChatSourceError.notAnAgent(let terminal) {
      throw RPCError(code: .failedPrecondition, message: "not_an_agent: \(terminal)")
    }
    return Google_Protobuf_Empty()
  }

  /// 新建会话（new-space-and-session 01）：校验 → 交给注入的下游（调 Herdr 窗口程序）→
  /// 回终端地址。参数不合法 INVALID_ARGUMENT（bad_request 前缀，对齐 03 票惯例）；
  /// 下游失败一律 FAILED_PRECONDITION（create_session_failed 前缀，proto 头注释已写）。
  /// 没配下游（nil）时新建一律 FAILED_PRECONDITION，不拉起、不换起法。
  func createSession(
    request: Bridge_V1_CreateSessionRequest,
    context: ServerContext
  ) async throws -> Bridge_V1_CreateSessionReply {
    guard let creator = sessionCreator else {
      throw RPCError(
        code: .failedPrecondition,
        message: "create_session_failed: 这台 Mac 上没有配 Herdr，建不了新会话")
    }
    let newSession = try Self.validate(request)
    do {
      let created = try await creator.create(newSession)
      await fresh?.note(created.terminal)
      log?("新建会话：\(Self.describe(newSession)) → terminal=\(created.terminal)（space=\(created.space) tab=\(created.tab)）")
      return .with {
        $0.terminal = created.terminal
        $0.space = created.space
        $0.tab = created.tab
      }
    } catch let error as SessionCreatorError {
      log?("新建会话失败：\(Self.describe(newSession)) → \(error)")
      throw RPCError(code: .failedPrecondition, message: "create_session_failed: \(error)")
    }
  }

  /// 看 Mac 上一个文件夹里的子文件夹（folder-picker）；空路径 = 个人文件夹。
  func listFolders(
    request: Bridge_V1_ListFoldersRequest,
    context: ServerContext
  ) async throws -> Bridge_V1_ListFoldersReply {
    let path = try Self.absoluteFolder(request.path.isEmpty ? "~" : request.path, what: "文件夹")
    do {
      let listing = try await folders.list(path)
      return .with {
        $0.path = listing.path
        $0.parent = listing.parent
        $0.home = FileManager.default.homeDirectoryForCurrentUser.path
        $0.folders = listing.folders
        $0.truncated = listing.truncated
      }
    } catch let error as FolderListerError {
      switch error {
      case .notFound: throw RPCError(code: .notFound, message: "no_folder: \(error)")
      case .unreadable: throw RPCError(code: .failedPrecondition, message: "folder_unreadable: \(error)")
      case .timedOut: throw RPCError(code: .deadlineExceeded, message: "folder_timeout: \(error)")
      }
    }
  }

  func inspectTab(
    request: Bridge_V1_InspectTabRequest,
    context: ServerContext
  ) async throws -> Bridge_V1_TabInfo {
    let closer = try requireTabCloser()
    do {
      let tab = try await closer.inspect(terminal: request.terminal)
      return .with {
        $0.tab = tab.tab
        $0.tabName = tab.tabName
        $0.spaceName = tab.spaceName
        $0.subAgents = Int32(tab.subAgents)
        $0.closesSpace = tab.closesSpace
        $0.terminals = tab.terminals.map { row in
          .with {
            $0.terminal = row.terminal
            $0.app = row.app
            $0.status = row.status
          }
        }
      }
    } catch let error as TabCloserError {
      throw Self.tabError(error)
    }
  }

  func closeTab(
    request: Bridge_V1_CloseTabRequest,
    context: ServerContext
  ) async throws -> Google_Protobuf_Empty {
    let closer = try requireTabCloser()
    // 空的 id 绝不往下传：Herdr 会把「没给」当成 Mac 上当前那个标签页
    guard !request.tab.isEmpty else {
      throw RPCError(code: .invalidArgument, message: "bad_request: 没说关哪个标签页")
    }
    do {
      try await closer.close(
        terminal: request.terminal,
        confirmed: TabConfirmation(
          tab: request.tab, terminals: Set(request.terminals), closesSpace: request.closesSpace))
      log?("关标签页：terminal=\(request.terminal) tab=\(request.tab)")
    } catch let error as TabCloserError {
      log?("关标签页失败：terminal=\(request.terminal) → \(error)")
      throw Self.tabError(error)
    }
    return Google_Protobuf_Empty()
  }

  private func requireTabCloser() throws -> any TabCloser {
    guard let tabCloser else {
      throw RPCError(code: .failedPrecondition, message: "close_tab_failed: 这台 Mac 上没有配 Herdr，关不了标签页")
    }
    return tabCloser
  }

  private static func tabError(_ error: TabCloserError) -> RPCError {
    switch error {
    case .noTab: RPCError(code: .notFound, message: "no_tab: \(error)")
    case .changed: RPCError(code: .failedPrecondition, message: "tab_changed: \(error)")
    case .unconfirmed: RPCError(code: .unavailable, message: "close_tab_unconfirmed: \(error)")
    default: RPCError(code: .failedPrecondition, message: "close_tab_failed: \(error)")
    }
  }

  /// 请求 → 下游输入：名字、目录、第一句先去掉首尾空白，第一句去完为空就当没给；
  /// 目录以 ~ 开头展开成绝对路径；超长（名字 > 200、目录 > 4096、第一句 > 20000 字符）拒绝。
  static func validate(_ request: Bridge_V1_CreateSessionRequest) throws -> NewSession {
    func trimmed(_ text: String) -> String? {
      let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
      return trimmed.isEmpty ? nil : trimmed
    }
    let firstMessage = trimmed(request.firstMessage)
    guard (firstMessage?.count ?? 0) <= 20_000 else {
      throw invalid("第一句太长（> 20000 字）")
    }
    switch request.place {
    case .space(let id):
      // 空的身份不能往下传：Herdr 可能把「没给」当成 Mac 上当前选中的空间
      guard let id = trimmed(id) else { throw invalid("要选放进哪：现有空间的身份是空的") }
      return .inSpace(id: id, firstMessage: firstMessage)
    case .newSpace(let newSpace):
      let folder = trimmed(newSpace.folder) ?? ""
      let name = trimmed(newSpace.name) ?? ""
      guard !folder.isEmpty else { throw invalid("新空间要给目录") }
      let expanded = try absoluteFolder(folder, what: "新空间目录")
      guard name.count <= 200 else { throw invalid("空间名太长（> 200 字）") }
      return .newSpace(folder: expanded, name: name, firstMessage: firstMessage)
    case nil:
      throw invalid("要选放进哪：现有空间或新空间")
    }
  }

  /// 手机给的文件夹路径 → 绝对路径：~ 展开，不是绝对路径或超长（> 4096 字符）拒绝。
  private static func absoluteFolder(_ folder: String, what: String) throws -> String {
    guard folder.hasPrefix("/") || folder.hasPrefix("~") else {
      throw invalid("\(what)要以 / 或 ~ 开头（Mac 上的绝对路径）：\(folder)")
    }
    guard folder.count <= 4096 else { throw invalid("\(what)太长（> 4096 字）") }
    return folder.hasPrefix("~") ? (folder as NSString).expandingTildeInPath : folder
  }

  private static func invalid(_ reason: String) -> RPCError {
    RPCError(code: .invalidArgument, message: "bad_request: \(reason)")
  }

  /// 日志里的人话位置（不记第一句内容）。
  static func describe(_ session: NewSession) -> String {
    switch session {
    case .inSpace(let id, _): return "放进空间 \(id)"
    case .newSpace(let folder, let name, _):
      return name.isEmpty ? "新空间 \(folder)" : "新空间 \(folder)（\(name)）"
    }
  }

  /// 把用量读数并进 agent 增量流：任何一路结束（退订、源停止）整条结束，两路一起清理。
  /// 每条快照之后补发手上的读数：客户端把快照当全量替换、会清掉读数，重推的快照（hc 重建、空间聚合
  /// 变化）不补的话用量要等到下一次 Mods 上报才回来。
  private func merged(
    _ agents: CancellableEventStream<Bridge_V1_AgentEvent.OneOf_Kind>,
    usageUpdates: CancellableEventStream<AccountUsageReading>?
  ) -> CancellableEventStream<Bridge_V1_AgentEvent.OneOf_Kind> {
    guard let usageUpdates else { return agents }
    let board = usage
    let (stream, continuation) = AsyncStream.makeStream(of: Bridge_V1_AgentEvent.OneOf_Kind.self)
    let push: @Sendable (AccountUsageReading) -> Void = { continuation.yield(.usage(Bridge_V1_AccountUsage($0))) }
    let forwardAgents = Task {
      for await event in agents.stream {
        continuation.yield(event)
        if case .snapshot = event, let board { await board.withCurrent(push) }
      }
      continuation.finish()
    }
    let forwardUsage = Task {
      for await reading in usageUpdates.stream { push(reading) }
      continuation.finish()
    }
    continuation.onTermination = { _ in
      agents.cancel()
      usageUpdates.cancel()
      forwardAgents.cancel()
      forwardUsage.cancel()
    }
    return CancellableEventStream(stream: stream) { continuation.finish() }
  }
}

extension Bridge_V1_AccountUsage {
  /// 读数 → 线上形态：时刻换成 Unix 毫秒，重置时刻未知记 0。
  init(_ reading: AccountUsageReading) {
    self.init()
    measuredAtMs = Int64((reading.measuredAt.timeIntervalSince1970 * 1000).rounded())
    windows = reading.windows.map { window in
      .with {
        $0.kind = window.kind
        $0.percentUsed = window.percentUsed
        $0.resetsAtMs = window.resetsAt.map { Int64(($0.timeIntervalSince1970 * 1000).rounded()) } ?? 0
      }
    }
  }
}
