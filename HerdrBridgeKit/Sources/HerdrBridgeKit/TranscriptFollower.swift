import Foundation

/// 会话读取参数（Open 流的私有推送游标与 History 的当场查询共用）。
public struct TranscriptOptions: Sendable {
  public var claudeDir: URL?
  /// vnode 写事件之外的轮询兜底。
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

/// 私有推送游标产出的事件。reset 自带新会话全量（带偏移与 sessionId，供快照的翻历史游标），
/// 由这条流按自己的 limit 截断。
enum FollowEvent: Sendable {
  case append(ChatMsg)
  case update(ChatMsg)
  case reset(fresh: IndexedTranscript, sessionId: String)
}

/// 单个 jsonl 的 vnode 写事件监听（失败或文件被原子替换时由轮询兜底）。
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

/// 一条 Open 流私有的推送游标（stateless-bridge 03/04）。
///
/// 自己的 reader、自己的文件与会话监听、自己的串行循环：首页与推送起点出自同一次
/// 读（读到文件末尾即起点，中间无缝），之后只读新增字节；事件经 emit 同步交给这条流，
/// 不经任何共享 actor（无重入、无乱序）。别的流、别的查询都碰不到它。stop 即销毁。
///
/// 跟随的是终端而不是某个 pid：`locate` 每次现查「终端 → foreground.pid → 会话」，
/// 所以 sessionId 变化（/clear、/resume）与 pid 变化（Claude 重启）是同一条路——
/// 显示着旧会话内容时推 reset + 新全量；会话文件未落盘时 reader 为空，文件出现后
/// 当前内容逐条 append（这条流此前显示的是空快照）。
final class TranscriptFollower: Sendable {

  private enum Signal: Sendable {
    case fileChanged
    case session(ResolvedSession?)
  }

  /// 循环内的可变跟随状态：当前会话、它的 reader 与 vnode 监听。
  /// 两个 mutating 入口把信号翻译成这条流该推的事件，循环只管 emit。
  private struct Attachment {
    let terminal: String
    let onWrite: @Sendable () -> Void
    private(set) var sessionId: String?
    private(set) var reader: TranscriptReader?
    private(set) var fileWatcher: FileVNodeWatcher?

    init(terminal: String, onWrite: @escaping @Sendable () -> Void) {
      self.terminal = terminal
      self.onWrite = onWrite
    }

    /// 挂到某个会话（nil = 还不存在），返回它当前的全量（带各消息首条记录偏移）。
    mutating func attach(_ session: ResolvedSession?) -> IndexedTranscript {
      fileWatcher?.stop()
      sessionId = session?.sessionId
      reader = session?.transcriptPath.map { TranscriptReader(filePath: $0.path, terminal: terminal) }
      fileWatcher = session?.transcriptPath.flatMap { FileVNodeWatcher(path: $0.path, handler: onWrite) }
      _ = reader?.readAll()
      return reader?.currentTranscript ?? .empty
    }

    /// 文件有变化：只读新增字节。
    mutating func poll() -> [FollowEvent] {
      guard let delta = reader?.poll() else { return [] }
      if delta.reset {
        // 截断重写：整份重来
        return [.reset(fresh: reader?.currentTranscript ?? .empty, sessionId: sessionId ?? "")]
      }
      return delta.appended.map(FollowEvent.append) + delta.updated.map(FollowEvent.update)
    }

    /// 会话位置变化：sessionId 变或 pid 变都走这里。
    mutating func follow(_ resolved: ResolvedSession?) -> [FollowEvent] {
      // pid 文件暂缺（Claude 重启的间隙）不算切换，等新会话出现；
      // 已经跟着这个会话（或它还没落盘、没什么可跟）也不用重挂
      guard
        let resolved,
        resolved.sessionId != sessionId || (reader == nil && resolved.transcriptPath != nil)
      else { return [] }
      let showingOldContent = reader != nil
      let fresh = attach(resolved)
      // 显示着旧会话 → reset + 新全量；此前是空快照（未落盘）→ 接着往下 append
      return showingOldContent
        ? [.reset(fresh: fresh, sessionId: resolved.sessionId)] : fresh.messages.map(FollowEvent.append)
    }
  }

  private let task: Task<Void, Never>
  private let signals: AsyncStream<Signal>.Continuation

  /// 读首页并开始跟随。会话（或其文件）还不存在时首页为空，流照常跟随、等它出现。
  static func start(
    terminal: String,
    initial: ResolvedSession?,
    locate: @escaping @Sendable () async -> ResolvedSession?,
    options: TranscriptOptions,
    emit: @escaping @Sendable (FollowEvent) -> Void
  ) async -> (transcript: IndexedTranscript, follower: TranscriptFollower) {
    let (stream, signals) = AsyncStream.makeStream(of: Signal.self)
    let (firstPage, firstPageSink) = AsyncStream.makeStream(of: IndexedTranscript.self)
    let task = Task {
      var current = Attachment(terminal: terminal) { signals.yield(.fileChanged) }
      firstPageSink.yield(current.attach(initial))
      firstPageSink.finish()
      let ticker = Task {
        while !Task.isCancelled {
          try? await Task.sleep(for: options.pollInterval)
          signals.yield(.fileChanged)
        }
      }
      let sessionWatcher = watchSession(interval: options.watchInterval, locate: locate) {
        signals.yield(.session($0))
      }
      defer {
        ticker.cancel()
        sessionWatcher.stop()
        current.fileWatcher?.stop()
      }
      for await signal in stream {
        let events: [FollowEvent]
        switch signal {
        case .fileChanged:
          events = current.poll()
        case .session(let resolved):
          let before = current.sessionId
          events = current.follow(resolved)
          if current.sessionId != before, let id = current.sessionId {
            options.log?("chat: \(terminal) 会话切换 → \(id.prefix(8))")
          }
        }
        events.forEach(emit)
      }
    }
    var transcript = IndexedTranscript.empty
    for await page in firstPage { transcript = page }
    return (transcript, TranscriptFollower(task: task, signals: signals))
  }

  private init(task: Task<Void, Never>, signals: AsyncStream<Signal>.Continuation) {
    self.task = task
    self.signals = signals
  }

  func stop() {
    signals.finish()
    task.cancel()
  }
}
