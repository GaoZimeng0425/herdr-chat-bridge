import Foundation
import GRPCCore

/// hc 连接状态（菜单栏 app 等宿主要用）：订阅成功 up，断开/判死 down；不重复发。
public enum HcState: String, Sendable {
  case up
  case down
}

public struct HcClientStoppedError: Error, CustomStringConvertible, Sendable {
  public var description: String { "hc client stopped" }
  public init() {}
}

public struct HcRequestConnNotReadyError: Error, CustomStringConvertible, Sendable {
  public var description: String { "hc request connection not ready" }
  public init() {}
}

/// hc 的 bridge 侧客户端（移植 bridge/src/hc/hcClient.ts）：两条 `hc connect` 子进程——
/// 一条 hello + events.subscribe 只收通知（plain 模式订阅后不能发普通请求），
/// 一条 hello 后专发普通请求。各自带监督循环：死亡/心跳超时 → 指数退避重启，
/// 事件连接重启后重新订阅拿新快照。
public actor HcClient {

  public enum ChangeKind: Sendable {
    case snapshot
    case event
  }

  public struct Options: Sendable {
    /// 子进程命令，如 ["hc","connect"] 或测试里的 python 假件。
    public var command: [String]
    public var env: [String: String]?
    /// 超过这么久没有任何 hc 通知（含心跳）就判死重连，默认 45s（心跳 15s×3）。
    public var heartbeatTimeout: Duration
    public var backoffBase: Duration
    public var backoffMax: Duration
    public var requestTimeout: Duration
    public var log: (@Sendable (String) -> Void)?

    public init(
      command: [String],
      env: [String: String]? = nil,
      heartbeatTimeout: Duration = .seconds(45),
      backoffBase: Duration = .seconds(1),
      backoffMax: Duration = .seconds(30),
      requestTimeout: Duration = .seconds(10),
      log: (@Sendable (String) -> Void)? = nil
    ) {
      self.command = command
      self.env = env
      self.heartbeatTimeout = heartbeatTimeout
      self.backoffBase = backoffBase
      self.backoffMax = backoffMax
      self.requestTimeout = requestTimeout
      self.log = log
    }
  }

  private let opts: Options
  private var table = TerminalTable()
  private var listeners: [UUID: @Sendable ([String], ChangeKind) async -> Void] = [:]
  private var stateListeners: [UUID: @Sendable (HcState) async -> Void] = [:]
  private var hcState: HcState?
  private var running = false
  private var supervisors: [Task<Void, Never>] = []
  private var eventsConn: HcConnection?
  private var requestConn: HcConnection?
  private var coreVersion: String?
  private var backoff: Duration
  private var eventsLastAlive: ContinuousClock.Instant?
  private var startWaiter: CheckedContinuation<Void, Never>?
  /// 订阅快照落地闸门 + 排队中的早到通知（保序，见 handleNotification）。
  private var eventsSubscribed = false
  private var pendingDuringSubscribe: [(method: String, params: HcJSON)] = []

  public init(options: Options) {
    self.opts = options
    self.backoff = options.backoffBase
  }

  /// 起两条连接的监督循环后立即返回（不等 hc 连上；stateless-bridge 07 先监听再连 hc）。
  /// 同步在 actor 内登记 running 与监督任务：随后的 stop() 一定能收得到。重复调用幂等。
  public func launch() {
    guard !running else { return }
    running = true
    supervisors.append(Task { await self.superviseEvents() })
    supervisors.append(Task { await self.superviseRequests() })
  }

  /// 启动两条连接；事件连接完成首次订阅后返回（stop() 也会放行）。
  public func start() async {
    launch()
    guard hcState == nil, startWaiter == nil else { return }
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      startWaiter = continuation
    }
  }

  public func stop() async {
    guard running else { return }
    running = false
    startWaiter?.resume()
    startWaiter = nil
    // 先取消监督任务（睡眠立刻醒），再杀两条连接让 exited/读循环尽快收尾
    for task in supervisors { task.cancel() }
    await requestConn?.kill()
    await eventsConn?.kill()
    for task in supervisors { await task.value }
    supervisors = []
  }

  public func terminals() -> [HcTerminal] {
    table.list()
  }

  public func get(_ address: String) -> HcTerminal? {
    table.get(address)
  }

  /// 当前 hc 连接状态：nil = 从未连上过（首连重试期）。
  public func state() -> HcState? {
    hcState
  }

  /// hc 版本（hello 结果），版本回传用；还没握手成功时为空串。
  public func hcVersion() -> String {
    coreVersion ?? ""
  }

  /// 当前两条子进程的 pid（live 排障/杀进程用）；未起或已死的不含。
  public func childPIDs() async -> [Int32] {
    var pids: [Int32] = []
    for conn in [eventsConn, requestConn].compactMap({ $0 }) {
      if let pid = await conn.pid() { pids.append(pid) }
    }
    return pids
  }

  /// 回调是 async 且按到达顺序 await——变更/状态事件严格保序
  /// （spawn Task 逐条跳 actor 没有顺序保证）。
  @discardableResult
  public func onChange(
    _ callback: @escaping @Sendable ([String], ChangeKind) async -> Void
  ) -> @Sendable () async -> Void {
    let id = UUID()
    listeners[id] = callback
    return { [weak self] in await self?.dropListener(id) }
  }

  @discardableResult
  public func onHcState(
    _ callback: @escaping @Sendable (HcState) async -> Void
  ) -> @Sendable () async -> Void {
    let id = UUID()
    stateListeners[id] = callback
    return { [weak self] in await self?.dropStateListener(id) }
  }

  /// 普通请求（terminal.send/keys/read/…），走请求连接。
  public func request(_ method: String, params: HcJSON = [:], timeout: Duration? = nil) async throws -> HcJSON {
    let deadline = ContinuousClock.now + opts.requestTimeout
    while running {
      if let conn = requestConn, await conn.isAlive() {
        return try await conn.request(method, params: params, timeout: timeout)
      }
      if ContinuousClock.now >= deadline {
        throw HcRequestConnNotReadyError()
      }
      try await Task.sleep(for: .milliseconds(50))
    }
    throw HcClientStoppedError()
  }

  // MARK: - 监督循环

  private func superviseEvents() async {
    while running {
      // 每轮重连重置订阅闸门：快照落地前的通知先排队（见 handleNotification）
      eventsSubscribed = false
      pendingDuringSubscribe = []
      let conn = await HcConnection.start(
        command: opts.command,
        options: connOptions(),
        onSpawn: { [weak self] conn in
          Task { await self?.adoptEvents(conn) }  // spawn 即登记：stop 不留监督空窗
        }
      )
      eventsConn = conn
      do {
        let hello = try await conn.request("hello", params: ["generation": 1])
        if let version = hello["version"]?.string { coreVersion = version }
        let sub = HcSnapshot(json: try await conn.request("events.subscribe", params: [:]))
        backoff = opts.backoffBase
        eventsLastAlive = .now
        await conn.onNotification { [weak self] method, params in
          await self?.handleNotification(method: method, params: params)
        }
        await applySnapshotAndOpen(sub)
        await emitState(.up)
        startWaiter?.resume()
        startWaiter = nil
        opts.log?("hc 事件连接已订阅 seq=\(sub.seq)，终端 \(sub.terminals.count) 个")
        try await watchAlive(conn)
      } catch {
        opts.log?("hc 事件连接断开: \(String(describing: error))")
      }
      await conn.kill()
      eventsConn = nil
      if !running { break }
      await emitState(.down)
      let wait = takeBackoff()
      opts.log?("hc 事件连接 \(wait) 后重连")
      try? await Task.sleep(for: wait)
    }
  }

  private func superviseRequests() async {
    while running {
      let conn = await HcConnection.start(
        command: opts.command,
        options: connOptions(),
        onSpawn: { [weak self] conn in
          Task { await self?.adoptRequest(conn) }  // spawn 即登记：stop 不留监督空窗
        }
      )
      requestConn = conn
      do {
        _ = try await conn.request("hello", params: ["generation": 1])
        opts.log?("hc 请求连接就绪")
        await conn.exited
      } catch {
        opts.log?("hc 请求连接断开: \(String(describing: error))")
      }
      requestConn = nil
      await conn.kill()
      if !running { break }
      let wait = takeBackoff()
      try? await Task.sleep(for: wait)
    }
  }

  private func adoptEvents(_ conn: HcConnection) {
    eventsConn = conn
  }

  private func adoptRequest(_ conn: HcConnection) {
    requestConn = conn
  }

  /// 心跳判死：周期检查 eventsLastAlive，超时由调用方 kill；睡眠响应取消（stop 立刻醒）。
  /// 进程已死（被杀/自然退出）也立刻判死——不必等满心跳窗口（比 bun 版更快恢复）。
  private func watchAlive(_ conn: HcConnection) async throws {
    let interval = max(opts.heartbeatTimeout / 3, .milliseconds(50))
    while running {
      if !(await conn.isAlive()) {
        opts.log?("hc 事件连接进程已退出，判死重连")
        return
      }
      if let last = eventsLastAlive, ContinuousClock.now - last > opts.heartbeatTimeout {
        opts.log?("hc 心跳超时，判死重连")
        return
      }
      try await Task.sleep(for: interval)
    }
  }

  private func handleNotification(method: String, params: HcJSON) async {
    eventsLastAlive = .now
    // 订阅快照落地前先排队：装上通知回调与快照应用之间有 await 间隙，
    // 早到的事件若先行应用会被旧快照整表覆盖且 lastSeq 回退（seq 门槛静默丢弃后续）。
    guard eventsSubscribed else {
      pendingDuringSubscribe.append((method, params))
      return
    }
    await processNotification(method: method, params: params)
  }

  private func processNotification(method: String, params: HcJSON) async {
    switch method {
    case "event":
      guard let seq = params["seq"]?.int64, let type = params["type"]?.string else {
        opts.log?("hc 事件解析失败已跳过")
        return
      }
      // 文档级事件（Herdr 的 doc：布局版本号变了，不涉及任何终端）静默跳过
      guard let terminal = params["terminal"]?.string else { return }
      let changed = table.applyEvent(
        HcEvent(seq: seq, terminal: terminal, type: type, data: params["data"] ?? .object([:])),
        now: Int64((Date().timeIntervalSince1970 * 1000).rounded()))
      await emit(changed, .event)
    case "missed":
      await applySnapshot(HcSnapshot(json: params))
    default:
      break  // heartbeat 与未知通知：只作活性证明（handleNotification 已刷新 eventsLastAlive）
    }
  }

  /// 首订阅快照落地 + 开闸放行排队中的通知（保序）。
  private func applySnapshotAndOpen(_ snapshot: HcSnapshot) async {
    let changed = table.applySnapshot(seq: snapshot.seq, terminals: snapshot.terminals)
    eventsSubscribed = true
    await emit(changed, .snapshot)
    let queued = pendingDuringSubscribe
    pendingDuringSubscribe = []
    for (method, params) in queued {
      await processNotification(method: method, params: params)
    }
  }

  private func applySnapshot(_ snapshot: HcSnapshot) async {
    let changed = table.applySnapshot(seq: snapshot.seq, terminals: snapshot.terminals)
    await emit(changed, .snapshot)
  }

  private func emit(_ changed: [String], _ kind: ChangeKind) async {
    // snapshot 事件即使没有变化也要广播（missed 重建后客户端需要全量刷新信号）；
    // 增量事件没有变化就不打扰。
    if changed.isEmpty && kind != .snapshot { return }
    for callback in listeners.values {
      await callback(changed, kind)
    }
  }

  private func emitState(_ state: HcState) async {
    // 没起来过就不广播 down：首连重试期的抖动不算「断连」，
    // up/down 只表达真实的连上→掉线迁移（宿主初始按 down 渲染）。
    if state == .down && hcState == nil { return }
    guard hcState != state else { return }
    hcState = state
    for callback in stateListeners.values {
      await callback(state)
    }
  }

  private func takeBackoff() -> Duration {
    let wait = backoff
    backoff = min(backoff * 2, opts.backoffMax)
    return wait
  }

  private func connOptions() -> HcConnection.Options {
    HcConnection.Options(
      env: opts.env,
      requestTimeout: opts.requestTimeout,
      log: opts.log
    )
  }

  private func dropListener(_ id: UUID) {
    listeners[id] = nil
  }

  private func dropStateListener(_ id: UUID) {
    stateListeners[id] = nil
  }
}

extension HcClient {

  /// 写路径透传（terminal.send/interrupt/keys/label 共用）：失败归一 UNAVAILABLE
  /// （04 票合并档——断线、请求超时、JSON-RPC 错误都算 hc 不可达；message 前缀带
  /// 方法来源如 "hc send: …"）。任务取消原样重抛，不伪装成 hc 故障。
  func passthrough(_ method: String, params: HcJSON, failPrefix: String, timeout: Duration? = nil) async throws {
    do {
      _ = try await request(method, params: params, timeout: timeout)
    } catch let cancelled as CancellationError {
      throw cancelled  // 调用方取消（客户端断开/超时）不是 hc 的错
    } catch {
      throw RPCError(code: .unavailable, message: "\(failPrefix): \(error)")
    }
  }
}
