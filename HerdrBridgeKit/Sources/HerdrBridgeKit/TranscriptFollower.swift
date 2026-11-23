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

/// 私有推送游标产出的事件。reset 自带新会话全量，由这条流按自己的 limit 截断。
enum FollowEvent: Sendable {
  case append(ChatMsg)
  case update(ChatMsg)
  case reset(fresh: [ChatMsg])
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
  private struct Attachment {
    var sessionId: String?
    var reader: TranscriptReader?
    var fileWatcher: FileVNodeWatcher?

    init(_ session: ResolvedSession?, terminal: String, onWrite: @escaping @Sendable () -> Void) {
      sessionId = session?.sessionId
      reader = session?.transcriptPath.map { TranscriptReader(filePath: $0.path, terminal: terminal) }
      fileWatcher = session?.transcriptPath.flatMap { FileVNodeWatcher(path: $0.path, handler: onWrite) }
    }

    /// 已经跟着这个会话（或者它还没落盘、没什么可跟）就不用重挂。
    func covers(_ session: ResolvedSession) -> Bool {
      session.sessionId == sessionId && (reader != nil || session.transcriptPath == nil)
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
  ) async -> (messages: [ChatMsg], follower: TranscriptFollower) {
    let (stream, signals) = AsyncStream.makeStream(of: Signal.self)
    let (firstPage, firstPageSink) = AsyncStream.makeStream(of: [ChatMsg].self)
    let onWrite: @Sendable () -> Void = { signals.yield(.fileChanged) }
    let task = Task {
      var current = Attachment(initial, terminal: terminal, onWrite: onWrite)
      firstPageSink.yield(current.reader?.readAll() ?? [])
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
        switch signal {
        case .fileChanged:
          guard let delta = current.reader?.poll() else { continue }
          if delta.reset {
            emit(.reset(fresh: current.reader?.currentMessages ?? []))  // 截断重写：整份重来
            continue
          }
          delta.appended.forEach { emit(.append($0)) }
          delta.updated.forEach { emit(.update($0)) }
        case .session(let resolved):
          // pid 文件暂缺（Claude 重启的间隙）不算切换，等新会话出现
          guard let resolved, !current.covers(resolved) else { continue }
          let showingOldContent = current.reader != nil
          current.fileWatcher?.stop()
          current = Attachment(resolved, terminal: terminal, onWrite: onWrite)
          let fresh = current.reader?.readAll() ?? []
          if showingOldContent {
            options.log?("chat: \(terminal) 会话切换 → \(resolved.sessionId.prefix(8))")
            emit(.reset(fresh: fresh))
          } else {
            fresh.forEach { emit(.append($0)) }  // 未落盘 → 落盘：接着空快照往下推
          }
        }
      }
    }
    var messages: [ChatMsg] = []
    for await page in firstPage { messages = page }
    return (messages, TranscriptFollower(task: task, signals: signals))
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

/// 当场读一个会话的全量归一化消息，算完即弃（查询无副作用）。
func readTranscript(_ path: URL, terminal: String) -> [ChatMsg] {
  TranscriptReader(filePath: path.path, terminal: terminal).readAll()
}
