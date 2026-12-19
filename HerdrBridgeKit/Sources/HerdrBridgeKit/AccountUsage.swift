import Foundation

/// 账户的一个限额窗口（session-info 03）：Claude Code Mods `session.measure` / `$.session.usage()` 的
/// `rateLimits` 一项原样——与状态栏同一份数，来自最近一次 API 响应的限额头。
public struct UsageWindow: Sendable, Equatable {
  /// `five_hour` / `seven_day` / 网关的 `spend_limit`；原样透传，客户端只显示认得的。
  public var kind: String
  /// 已用百分比，0–100 一位小数；超额的 spend_limit 可过 100。
  public var percentUsed: Double
  /// 窗口重置时刻；Mods 没给就是 nil。
  public var resetsAt: Date?

  public init(kind: String, percentUsed: Double, resetsAt: Date?) {
    self.kind = kind
    self.percentUsed = percentUsed
    self.resetsAt = resetsAt
  }
}

/// 一份账户用量读数：各窗口 + Mods 测得它的时刻（上报信封的 `t`）。
public struct AccountUsageReading: Sendable, Equatable {
  public var windows: [UsageWindow]
  public var measuredAt: Date

  public init(windows: [UsageWindow], measuredAt: Date) {
    self.windows = windows
    self.measuredAt = measuredAt
  }
}

/// 账户用量板：各会话的 Mods 报的是同一个账户，只留最新一份（内存，不落盘——bridge 重启后
/// 等任一会话下次报到时补上）。不加任何定时器：读数何时更新全看 Mods 何时测到。
///
/// - 比手上那份旧的读数（别的会话晚到的）不收；空读数（非订阅会话、还没测到）不清掉已有的。
/// - 收下的每一份都推给订阅者（Watch 流）。
public actor AccountUsageBoard {
  private var reading: AccountUsageReading?
  private var subscribers: [UUID: AsyncStream<AccountUsageReading>.Continuation] = [:]

  public init() {}

  public func current() -> AccountUsageReading? {
    reading
  }

  /// 对手上的读数做一件事（Watch 流在每条快照之后补发用）。与 `record` 排在同一个 actor 上：
  /// 做的一定是此刻最新的那份，不会把已经推给订阅者的新读数用旧的盖回去。没有读数不做。
  public func withCurrent(_ body: @Sendable (AccountUsageReading) -> Void) {
    guard let reading else { return }
    body(reading)
  }

  public func record(_ windows: [UsageWindow], at time: Date) {
    guard !windows.isEmpty else { return }
    if let reading, time < reading.measuredAt { return }
    let next = AccountUsageReading(windows: windows, measuredAt: time)
    reading = next
    for continuation in subscribers.values { continuation.yield(next) }
  }

  /// 订阅之后收下的读数（不含订阅前那份：要的话先 `current()`）。释放流或 cancel() = 退订。
  public func subscribe() -> CancellableEventStream<AccountUsageReading> {
    let id = UUID()
    let (stream, continuation) = AsyncStream.makeStream(of: AccountUsageReading.self)
    continuation.onTermination = { [weak self] _ in
      Task { await self?.drop(id) }
    }
    subscribers[id] = continuation
    return CancellableEventStream(stream: stream) { continuation.finish() }
  }

  private func drop(_ id: UUID) {
    subscribers[id] = nil
  }
}

/// Mods 上报的分流：账户用量进用量板，别的（会话内容、命令清单）照旧进实时会话台。
public enum ModsRouting {
  public static func sink(
    usage board: AccountUsageBoard, live: @escaping ModsIngestEndpoint.Sink
  ) -> ModsIngestEndpoint.Sink {
    { report in
      if case .usage(let windows) = report.event {
        await board.record(windows, at: report.time)
      } else {
        await live(report)
      }
    }
  }
}
