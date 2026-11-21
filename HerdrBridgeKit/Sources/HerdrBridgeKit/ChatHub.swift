import Foundation

/// ChatHub 推给订阅者的事件（作用域已按 terminal 区分）。
/// reset 自带新会话全量消息——订阅方免回查（消灭「广播 reset 后再取快照」
/// 之间的挂起点，防并发事件插队）。
public enum HubEvent: Sendable {
  case append(ChatMsg)
  case update(ChatMsg)
  case reset(fresh: [ChatMsg])
}

public struct ChatPage: Sendable, Equatable {
  public var messages: [ChatMsg]
  public var hasMore: Bool

  public init(messages: [ChatMsg], hasMore: Bool) {
    self.messages = messages
    self.hasMore = hasMore
  }
}

/// 单个 jsonl 的 vnode 写事件监听（fs.watch 的对应物；失败由轮询兜底）。
final class FileVNodeWatcher: @unchecked Sendable {
  private let source: DispatchSourceFileSystemObject?
  private let fd: Int32

  init?(path: String, handler: @escaping @Sendable () -> Void) {
    fd = open(path, O_EVTONLY)
    guard fd >= 0 else { return nil }
    source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write], queue: .global())
    source?.setEventHandler(handler: handler)
    source?.setCancelHandler { [fd] in close(fd) }
    source?.resume()
  }

  func stop() {
    source?.cancel()
  }
}

/// 每个终端一份会话资源（reader + 会话切换监听 + 增量轮询），多连接共享，
/// 最后一个订阅者退订时拆除（移植 bridge/src/ws/chatHub.ts；技术方案 §4.3/§5：
/// fs.watch + 2s 轮询兜底，bridge 不为单连接存状态）。
public actor ChatHub {

  public struct Options: Sendable {
    public var claudeDir: URL?
    /// fs.watch 之外的轮询兜底。
    public var pollInterval: Duration
    /// 会话切换（sessions/<pid>.json）的轮询间隔。
    public var watchInterval: Duration
    public var log: (@Sendable (String) -> Void)?

    public init(
      claudeDir: URL? = nil,
      pollInterval: Duration = .seconds(2),
      watchInterval: Duration = .milliseconds(500),
      log: (@Sendable (String) -> Void)? = nil
    ) {
      self.claudeDir = claudeDir
      self.pollInterval = pollInterval
      self.watchInterval = watchInterval
      self.log = log
    }
  }

  private struct Entry {
    let pid: Int32
    var sessionId: String
    var reader: TranscriptReader?
    var transcriptPath: URL?
    var listeners: [UUID: @Sendable (HubEvent) async -> Void]
    var sessionWatcher: SessionWatcher?
    var fileWatcher: FileVNodeWatcher?
    var pollTask: Task<Void, Never>?
  }

  private let opts: Options
  private var entries: [String: Entry] = [:]

  public init(options: Options = Options()) {
    self.opts = options
  }

  /// 打开（或复用）某终端的会话；返回最近 limit 条。无会话文件时 nil。
  public func open(terminal: String, pid: Int32, limit: Int) -> ChatPage? {
    if entries[terminal]?.pid != pid {
      teardown(terminal)
      guard
        let resolved = resolveSession(pid: pid, claudeDir: opts.claudeDir),
        let transcriptPath = resolved.transcriptPath
      else {
        return nil  // 没起完 / 不是 Claude / jsonl 未落盘
      }
      entries[terminal] = Entry(
        pid: pid,
        sessionId: resolved.sessionId,
        reader: TranscriptReader(filePath: transcriptPath.path, terminal: terminal),
        transcriptPath: transcriptPath,
        listeners: [:]
      )
      watchForChanges(terminal)
      opts.log?("hub: \(terminal) 会话 \(resolved.sessionId.prefix(8))")
    }
    let all = entries[terminal]?.reader?.readAll() ?? []
    let taken = limit > 0 ? all.suffix(limit) : all[...]
    return ChatPage(messages: Array(taken), hasMore: taken.count < all.count)
  }

  /// 该会话当前全量消息（reset 事件后取新快照用）。
  public func currentMessages(terminal: String) -> [ChatMsg]? {
    entries[terminal]?.reader?.readAll()
  }

  /// 往前翻页：before 之前的 limit 条。
  public func history(terminal: String, before: String, limit: Int) -> ChatPage? {
    guard let entry = entries[terminal], entry.reader != nil else { return nil }
    let all = entry.reader!.readAll()
    guard let idx = all.firstIndex(where: { $0.id == before }), idx > 0 else {
      return ChatPage(messages: [], hasMore: false)
    }
    // 负 limit 直接归零（bun slice 同输入给空页；裸 Range 会崩）
    let limit = max(limit, 0)
    let start = max(0, idx - limit)
    return ChatPage(messages: Array(all[start..<idx]), hasMore: start > 0)
  }

  /// 该 pid 是否有已落盘的会话文件（Agent.hasTranscript 的数据源）。
  public func hasTranscript(pid: Int32) -> Bool {
    resolveSession(pid: pid, claudeDir: opts.claudeDir)?.transcriptPath != nil
  }

  /// 订阅增量；返回退订句柄，最后一个订阅者离开即拆 reader 等资源。
  @discardableResult
  public func subscribe(
    terminal: String,
    listener: @escaping @Sendable (HubEvent) async -> Void
  ) -> @Sendable () async -> Void {
    let id = UUID()
    guard entries[terminal] != nil else { return {} }
    entries[terminal]?.listeners[id] = listener
    return { [weak self] in
      await self?.dropListener(terminal: terminal, id: id)
    }
  }

  /// 原子「取快照 + 订阅」（ChatSource 契约）：建 entry、readAll、注册 listener
  /// 在单次 actor 调用内完成——open 与 subscribe 分两跳的间隙里 poll 到的增量
  /// 会 emit 给零个 listener，之后永不再推（订阅者缺一条直到重开）。
  public func openAndSubscribe(
    terminal: String,
    pid: Int32,
    limit: Int,
    listener: @escaping @Sendable (HubEvent) async -> Void
  ) async -> (page: ChatPage, drop: @Sendable () async -> Void)? {
    guard let page = open(terminal: terminal, pid: pid, limit: limit) else { return nil }
    let drop = await subscribe(terminal: terminal, listener: listener)
    return (page, drop)
  }

  /// 打开的会话数（排障/测试用）。
  public var openEntryCount: Int {
    entries.count
  }

  public func stop() {
    for terminal in Array(entries.keys) {
      teardown(terminal)
    }
  }

  // MARK: - 内部

  private func watchForChanges(_ terminal: String) {
    guard let entry = entries[terminal] else { return }
    // 会话切换：sessionId 变了 → reset + 换 reader（Open 流上推 reset + 新快照）
    entries[terminal]?.sessionWatcher = watchSession(
      pid: entry.pid,
      claudeDir: opts.claudeDir,
      interval: opts.watchInterval
    ) { [weak self] resolved in
      await self?.handleSessionChange(terminal: terminal, resolved: resolved)
    }
    watchFile(terminal)
    let interval = opts.pollInterval
    entries[terminal]?.pollTask = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: interval)
        await self?.poll(terminal)
      }
    }
  }

  private func watchFile(_ terminal: String) {
    guard let path = entries[terminal]?.transcriptPath?.path else { return }
    entries[terminal]?.fileWatcher = FileVNodeWatcher(path: path) { [weak self] in
      Task { await self?.poll(terminal) }  // 触发用 Task；emit 顺序化在 poll 内部
    }
  }

  private func handleSessionChange(terminal: String, resolved: ResolvedSession?) async {
    guard let resolved else { return }  // pid 文件没了（claude 退了）：保留已有内容
    guard resolved.sessionId != entries[terminal]?.sessionId else { return }
    guard let transcriptPath = resolved.transcriptPath else { return }
    entries[terminal]?.sessionId = resolved.sessionId
    entries[terminal]?.fileWatcher?.stop()
    entries[terminal]?.transcriptPath = transcriptPath
    let newReader = TranscriptReader(filePath: transcriptPath.path, terminal: terminal)
    entries[terminal]?.reader = newReader
    watchFile(terminal)
    opts.log?("hub: \(terminal) 会话切换 → \(resolved.sessionId.prefix(8))，已推 reset")
    let fresh = newReader.readAll()
    await emit(terminal, .reset(fresh: fresh))
  }

  /// poll 内 emit 逐事件顺序 await（02 票纪律：spawn Task 无顺序保证）；
  /// vnode watcher 与轮询定时器可能并发触发 poll，actor 串行化后 delta 间
  /// 由 emit 链上的 await 保序。
  private func poll(_ terminal: String) async {
    guard let reader = entries[terminal]?.reader else { return }
    let delta = reader.poll()
    if delta.reset {
      await emit(terminal, .reset(fresh: reader.currentMessages))
    }
    for m in delta.appended {
      await emit(terminal, .append(m))
    }
    for m in delta.updated {
      await emit(terminal, .update(m))
    }
  }

  private func emit(_ terminal: String, _ event: HubEvent) async {
    for listener in entries[terminal]?.listeners.values ?? [:].values {
      await listener(event)
    }
  }

  private func dropListener(terminal: String, id: UUID) {
    entries[terminal]?.listeners[id] = nil
    if entries[terminal]?.listeners.isEmpty == true {
      teardown(terminal)
    }
  }

  private func teardown(_ terminal: String) {
    entries[terminal]?.sessionWatcher?.stop()
    entries[terminal]?.fileWatcher?.stop()
    entries[terminal]?.pollTask?.cancel()
    entries[terminal] = nil
  }
}
