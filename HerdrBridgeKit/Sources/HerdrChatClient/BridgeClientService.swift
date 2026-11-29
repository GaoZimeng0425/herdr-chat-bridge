import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
import HerdrBridgeKitProto

/// Open 流首事件超时（黑洞链路 15s 内出错误态；对齐 Android OpenTimeoutException）。
public struct OpenSessionTimeout: Error, Equatable {
  public let terminal: String
  public init(_ terminal: String) { self.terminal = terminal }
}

/// bridge 的 gRPC 客户端（07 票）。对应 Android GrpcBridgeClient，语义对齐：
/// 单 channel 卫生、unary 真 deadline 快败、流式 waitForReady 挂住等恢复、
/// loading/failed/reopen 由 VM 层的 ChatStore 承担。
///
/// **流恢复纪律（06 票真机踩坑的 iOS 复刻，实证见 ZombieFactsTests）**：
/// 早期 bridge 优雅停机后，在飞的流会僵尸挂死、不自行终止（FACT-1 记下的当时
/// 事实）；现在 bridge 停机时服务端以 UNAVAILABLE（`stream_cancelled`）结束在飞
/// 的流。本类的重开逻辑不依赖哪一种，仍按「出错和正常结束都能恢复」设计：出错走
/// 退避重开，正常结束交给上层（VM 判 loading，或 watch 恢复后 onReady 重开）。
/// 与 grpc-java 不同，**同一 client 上的新 RPC 会自发换新连接**（FACT-2）。因此
/// 无需 Android 的「channel 状态机驱动重启」与传输层重建，纪律拍板为：
/// ① Watch 流租约 [Config.watchLease] 到期即取消重发（僵尸场景新流落新连接，
///    agent 列表恢复；健康链路上重发只是同连接上换流，无 TCP churn）；
/// ② Open 流租约 [Config.chatLease] 同款重发（快照经 ChatStore 合并占位后
///    幂等）；③ 流自身终止/出错走退避重开；④ watch 从死亡中恢复（首事件
///    到达且上一轮失败过）→ onReady → VM 重开当前会话。
/// grpc-swift-2 的 connectivityState 是 package-internal（无公开状态 API），
/// 此为等价实现，勿改回「只等流自身终止」——链路黑洞时流不会自行终止，会永久卡死。
public actor BridgeClientService {

  public struct Config: Sendable {
    /// 客户端 keepalive：15s ping / 10s 判死（服务端已放宽 min ping 到 10s）。
    public var keepaliveTime: Duration = .seconds(15)
    public var keepaliveTimeout: Duration = .seconds(10)
    /// 收方向上限（长会话快照可超默认 4MB）。
    public var maxResponseBytes: Int = 32 * 1024 * 1024
    /// Watch 流租约：到期取消重发。僵尸恢复上界 = 租约时长。
    public var watchLease: Duration = .seconds(45)
    /// Open 流租约：同款重发（幂等快照合并占位，重发在服务层内部无缝——不经
    /// VM 的 open 清屏路径）。45s 与 watch 同参：菜单停/启的僵尸场景下会话流
    /// 恢复走 onReady 联动（典型十秒级）或至迟一个租约周期；**最坏对齐**（错误
    /// 退避主导时）＝退避帽 30s + 租约 45s（Standards 复审实测口径）。真要秒级
    /// 需等 grpc-swift-2 公开 connectivityState。代价＝会话打开期间每 45s 重取
    /// 一次快照（id 稳定 + 占位保留，UI 无感；用户翻历史深处时 more 页会重置）。
    public var chatLease: Duration = .seconds(45)
    /// Open 流首事件闸门（长寿流不吃真 deadline——会杀健康流；结构化超时等价
    /// deadline，超时级联取消 RPC）。
    public var openFirstEventTimeout: Duration = .seconds(15)
    /// unary deadline（Send/Label/Interrupt/AnswerPrompt）。
    public var unaryTimeout: Duration = .seconds(10)
    public var historyTimeout: Duration = .seconds(15)

    public init() {}
  }

  public typealias EventSink = @Sendable (BridgeEvent) async -> Void
  public typealias StateSink = @Sendable (BridgeState) async -> Void
  /// watch 从死亡中恢复（首事件到达且上一轮失败过）：上层重开当前会话
  /// （Android onReady 语义）。例常租约重发不触发。
  public typealias ReadySink = @Sendable () async -> Void
  /// 连接层异常回显（watch 失败轮次的原因一句话；ready 后上层自清）。
  public typealias NoticeSink = @Sendable (String) async -> Void

  private let config: Config
  private let onEvent: EventSink
  private let onState: StateSink
  private let onReady: ReadySink
  private let onNotice: NoticeSink

  private var host: String?
  private var port: Int?
  private var token: String = ""
  private var client: GRPCClient<HTTP2ClientTransport.TransportServices>?
  private var runTask: Task<Void, Error>?
  private var watchTask: Task<Void, Never>?
  private var openTask: Task<Void, Error>?

  /// 上一轮 watch 是否失败/断流过（区分「例常租约重发」与「从死亡中恢复」）。
  private var watchDegraded = false

  public init(
    config: Config = Config(),
    onEvent: @escaping EventSink,
    onState: @escaping StateSink,
    onReady: @escaping ReadySink = {},
    onNotice: @escaping NoticeSink = { _ in }
  ) {
    self.config = config
    self.onEvent = onEvent
    self.onState = onState
    self.onReady = onReady
    self.onNotice = onNotice
  }

  // MARK: 连接管理

  /// 连接（同 host+port+token 且在连 = 幂等 no-op）；换目标先拆旧 channel
  /// （单 channel 卫生：任何时刻只有一条传输）。
  public func connect(host: String, port: Int, token: String) async {
    if self.host == host, self.port == port, self.token == token, client != nil { return }
    self.host = host
    self.port = port
    self.token = token
    await teardown()
    do {
      let transport = try HTTP2ClientTransport.TransportServices(
        target: .ipv4(address: host, port: port),
        transportSecurity: .plaintext,
        config: .defaults { c in
          c.connection.keepalive = .init(
            time: config.keepaliveTime,
            timeout: config.keepaliveTimeout,
            allowWithoutCalls: true
          )
        }
      )
      let client = GRPCClient(transport: transport)
      self.client = client
      runTask = Task { try await client.runConnections() }
      await onState(.connecting)
      startWatch()
    } catch {
      await onState(.disconnected)
    }
  }

  public func disconnect() async {
    host = nil
    port = nil
    token = ""
    await teardown()
    await onState(.disconnected)
  }

  /// 只 cancel 不 await（记录在案的取舍）：短窗内旧传输的收尾事件可能与新一代
  /// 并存（快照幂等，影响限于一次多余事件）；await 会引入 teardown 死等风险。
  private func teardown() async {
    watchTask?.cancel()
    watchTask = nil
    openTask?.cancel()
    openTask = nil
    runTask?.cancel()  // 取消 run = 立拆 TCP（库文档：需要突然停就取消任务）
    runTask = nil
    client = nil
    watchDegraded = false
  }

  private func requireClient() throws -> GRPCClient<HTTP2ClientTransport.TransportServices> {
    guard let client else {
      throw RPCError(code: .unavailable, message: "未连接")
    }
    return client
  }

  // MARK: Watch（agent 列表）

  private func startWatch() {
    watchTask?.cancel()
    watchTask = Task { [weak self] in
      await self?.watchLoop()
    }
  }

  private func watchLoop() async {
    var attempt = 0
    while !Task.isCancelled {
      do {
        let recovered = try await watchOnce()
        if recovered { await onReady() }
        attempt = 0
        try? await Task.sleep(for: .milliseconds(200))  // 例常重发/正常收流的微间隔
      } catch is CancellationError {
        return
      } catch {
        attempt += 1
        watchDegraded = true
        if client != nil {
          await onState(.connecting)
          // 首轮失败即回显（错 token/不可达的「连接中」不再无声；后续轮次退避静默）
          if attempt == 1 { await onNotice("连接失败：\(error.localizedDescription)") }
        }
        try? await Task.sleep(for: .milliseconds(backoffMs(attempt)))
      }
    }
  }

  /// 一轮 Watch。返回值 = 本轮是否「从死亡中恢复」（首事件到达且此前降级过）。
  /// 出路三条：租约到期（例常重发）、服务端正常收流（微间隔重开）、出错（退避重开）。
  private enum WatchOutcome: Sendable {
    case rpcEnded
    case leaseExpired
  }

  private func watchOnce() async throws -> Bool {
    let client = try requireClient()
    let request = authedRequest(Bridge_V1_WatchRequest())
    let options = streamOptions()
    let lease = config.watchLease
    let recovery = RecoveryFlag()
    return try await withThrowingTaskGroup(of: WatchOutcome.self) { group in
      group.addTask {
        let agents = Bridge_V1_AgentsService.Client(wrapping: client)
        do {
          try await agents.watch(request: request, options: options) { stream in
            var first = true
            for try await event in stream.messages {
              if first {
                first = false
                await self.watchFirstEvent(recovery)
              }
              if let mapped = ProtoMapping.watchEvent(event) {
                await self.onEvent(mapped)
              }
            }
          }
        } catch is CancellationError {
          // 租约取消或 teardown 取消：不是失败
        }
        return .rpcEnded
      }
      group.addTask {
        do { try await Task.sleep(for: lease) } catch {}
        return .leaseExpired
      }
      // 先到者定局：租约到期 = 例常重发（取消 RPC，僵尸流一并清）；
      // RPC 先结束 = 服务端正常收流（微间隔重开）；RPC 出错从这里抛（退避）。
      // 已知盲区（记录）：租约先到而 RPC 恰同刻真失败时，未读子任务错误被
      // 结构化并发丢弃——本轮按例常重发处理，错误不回显（下轮自愈）。
      let outcome = try await group.next() ?? .leaseExpired
      group.cancelAll()
      // 僵尸判定（06 纪律的根因补全）：整轮零事件 = 流无声（健康流的每轮
      // 至少有自己的快照首事件）。置 degraded → 下轮拿到快照即触发恢复
      // → onReady → VM 重开会话（对齐 Android「脱离 READY 即重启流」时效）
      if outcome == .leaseExpired, !recovery.sawEvent {
        watchDegraded = true
      }
      return recovery.value
    }
  }

  /// watch 首事件：落就绪态；若上一轮死亡过 → 标记恢复（watchLoop 聚合回调）。
  /// actor 方法直排（不 fire-and-forget）：保证与 disconnect 的状态序不乱。
  private func watchFirstEvent(_ recovery: RecoveryFlag) async {
    recovery.sawEvent = true
    if watchDegraded {
      watchDegraded = false
      recovery.value = true
    }
    await onState(.ready)
  }

  // MARK: Open 流（会话）

  /// 打开会话流：首事件（快照）15s 内不到抛 [OpenSessionTimeout]，调用方转
  /// 错误态 + 重试入口。长寿：流断开才异常冒出；服务端正常收流则正常返回
  /// （VM 判 loading 补 markOpenFailed）。租约到期在内部幂等重发（快照合并
  /// 占位），调用方无感。
  public func openSession(terminal: String) async throws {
    openTask?.cancel()
    let task = Task { try await openLoop(terminal: terminal) }
    openTask = task
    do {
      try await task.value
    } catch {
      task.cancel()
      throw error
    }
  }

  public func closeSession() {
    openTask?.cancel()
    openTask = nil
  }

  /// 首开失败（从没拿到过快照）抛给调用方（错误态 + 重试入口）；拿到过快照后
  /// 流出错/首事件闸门超时走退避重开（纪律 ③）——租约重发落进 bridge 停→启空窗
  /// 时不能把会话流交给 onReady 碰运气：watch 的重发可能恰好避开空窗不触发 onReady
  /// （09 票实证：满载下 stopStart 间歇红的根因）。
  private func openLoop(terminal: String) async throws {
    let established = RecoveryFlag()  // sawEvent = 本会话拿到过首事件
    var attempt = 0
    while !Task.isCancelled {
      do {
        if case .rpcEnded = try await openAttempt(terminal: terminal, established: established) {
          return  // 服务端正常收流：交给上层（VM 判 loading 补错误态）
        }
        attempt = 0  // leaseExpired：幂等重发
      } catch {
        guard established.sawEvent, !Task.isCancelled else { throw error }
        attempt += 1
        try await Task.sleep(for: .milliseconds(backoffMs(attempt)))
      }
    }
  }

  private enum OpenOutcome: Sendable {
    case rpcEnded
    case leaseExpired
  }

  private func openAttempt(terminal: String, established: RecoveryFlag) async throws -> OpenOutcome {
    let client = try requireClient()
    let request = authedRequest(
      Bridge_V1_OpenRequest.with { $0.terminal = terminal; $0.limit = 50 })
    let options = streamOptions()
    let firstEventTimeout = config.openFirstEventTimeout
    let lease = config.chatLease
    let gate = FirstEventGate()
    return try await withThrowingTaskGroup(of: OpenOutcome.self) { group in
      group.addTask {
        let chat = Bridge_V1_ChatService.Client(wrapping: client)
        do {
          try await chat.open(request: request, options: options) { stream in
            var first = true
            for try await event in stream.messages {
              if first {
                first = false
                established.sawEvent = true
                gate.fire()
              }
              if let mapped = ProtoMapping.chatEvent(event, terminal: terminal) {
                await self.onEvent(mapped)
              }
            }
          }
        } catch is CancellationError {
          // 租约取消（外层读租约结果）或 closeSession/teardown 取消：不是失败
        }
        return .rpcEnded
      }
      group.addTask {
        // 首事件闸门：超时抛（级联取消 RPC——语义等同 deadline）
        guard await gate.wait(timeout: firstEventTimeout) else {
          throw OpenSessionTimeout(terminal)
        }
        // 闸过后挂租约：到点取消 RPC，外层幂等重发
        do { try await Task.sleep(for: lease) } catch {}
        return .leaseExpired
      }
      let first = try await group.next() ?? .rpcEnded
      group.cancelAll()
      return first
    }
  }

  // MARK: unary（快败：显式 deadline、不 waitForReady）

  /// 发一句话。成功 = hc 收下；canonical 消息经流上的 append 到达。
  public func sendText(terminal: String, text: String) async throws {
    let client = try requireClient()
    let chat = Bridge_V1_ChatService.Client(wrapping: client)
    _ = try await chat.send(
      request: authedRequest(
        .with { $0.terminal = terminal; $0.text = text }),
      options: unaryOptions(config.unaryTimeout)
    )
  }

  /// 往更早翻页（返回 HistoryPage 事件，由上层喂 store）。
  public func history(terminal: String, before: String, limit: Int = 30) async throws -> BridgeEvent {
    let client = try requireClient()
    let chat = Bridge_V1_ChatService.Client(wrapping: client)
    let reply = try await chat.history(
      request: authedRequest(
        .with { $0.terminal = terminal; $0.before = before; $0.limit = Int32(limit) }),
      options: unaryOptions(config.historyTimeout)
    )
    return ProtoMapping.historyPage(reply, terminal: terminal)
  }

  /// 打断。
  public func interrupt(terminal: String) async throws {
    let client = try requireClient()
    let chat = Bridge_V1_ChatService.Client(wrapping: client)
    _ = try await chat.interrupt(
      request: authedRequest(.with { $0.terminal = terminal }),
      options: unaryOptions(config.unaryTimeout)
    )
  }

  /// 回答工具权限确认（按 requestId；先答者生效，晚到的抛 ABORTED，见 ``isPromptResolved(_:)``）。
  public func answerPermission(terminal: String, requestId: String, allow: Bool) async throws {
    let client = try requireClient()
    let chat = Bridge_V1_ChatService.Client(wrapping: client)
    _ = try await chat.answerPrompt(
      request: authedRequest(.with {
        $0.terminal = terminal
        $0.requestID = requestId
        $0.permission = .with { $0.allow = allow }
      }),
      options: unaryOptions(config.unaryTimeout)
    )
  }

  /// 回答读屏兜底确认：选第 option 个选项（服务端重读屏幕核对后按键；屏幕已变抛 ABORTED）。
  public func answerScreen(terminal: String, requestId: String, option: Int) async throws {
    let client = try requireClient()
    let chat = Bridge_V1_ChatService.Client(wrapping: client)
    _ = try await chat.answerPrompt(
      request: authedRequest(.with {
        $0.terminal = terminal
        $0.requestID = requestId
        $0.screen = .with { $0.option = Int32(option) }
      }),
      options: unaryOptions(config.unaryTimeout)
    )
  }

  /// 回答选择题（每题一条：labels 或自由文本；按 requestId，晚到的抛 ABORTED）。
  public func answerQuestion(terminal: String, requestId: String, responses: [QuestionResponse]) async throws {
    let client = try requireClient()
    let chat = Bridge_V1_ChatService.Client(wrapping: client)
    _ = try await chat.answerPrompt(
      request: authedRequest(.with {
        $0.terminal = terminal
        $0.requestID = requestId
        $0.question = .with {
          $0.responses = responses.map { response in
            .with {
              $0.index = Int32(response.index)
              $0.labels = response.labels
              $0.text = response.text
            }
          }
        }
      }),
      options: unaryOptions(config.unaryTimeout)
    )
  }

  /// 看板分类（index 传 nil = 删除——labels 空串即 hc 的删除语义）。
  public func setIndex(terminal: String, index: String?) async throws {
    let client = try requireClient()
    let agents = Bridge_V1_AgentsService.Client(wrapping: client)
    _ = try await agents.label(
      request: authedRequest(
        .with { $0.terminal = terminal; $0.labels = ["index": index ?? ""] }),
      options: unaryOptions(config.unaryTimeout)
    )
  }

  // MARK: 请求装饰

  private func authedRequest<M: Sendable>(_ message: M) -> GRPCCore.ClientRequest<M> {
    var metadata = Metadata()
    metadata.addString(token, forKey: "authorization")
    return GRPCCore.ClientRequest(message: message, metadata: metadata)
  }

  /// 流式：waitForReady、无 deadline（断线挂住等恢复——长寿流不吃超时）。
  private func streamOptions() -> GRPCCore.CallOptions {
    var options = GRPCCore.CallOptions.defaults
    options.waitForReady = true
    widenPayload(&options)
    return options
  }

  /// unary：快败——显式 deadline、不 waitForReady（黑洞链路超时出错误）。
  private func unaryOptions(_ timeout: Duration) -> GRPCCore.CallOptions {
    var options = GRPCCore.CallOptions.defaults
    options.timeout = timeout
    widenPayload(&options)
    return options
  }

  /// 收方向上限调大。**库 quirk（grpc-swift-nio-transport 2.13）**：
  /// `maxResponseMessageBytes` 没接进传输层解帧器——客户端流处理器用
  /// `maxRequestMessageBytes ?? 4MB` 给双向共享的解帧器定限，响应大消息
  /// 实际被它掐。两个方向都给 32MiB（请求本身很小，无副作用）。
  private func widenPayload(_ options: inout GRPCCore.CallOptions) {
    options.maxResponseMessageBytes = config.maxResponseBytes
    options.maxRequestMessageBytes = config.maxResponseBytes
  }
}

/// watch 一轮的信号（RPC 子任务 → watchOnce 返回值）：sawEvent=本轮是否
/// 见过任何事件（零事件 = 僵尸嫌疑）；value=是否从死亡中恢复。
private final class RecoveryFlag: @unchecked Sendable {
  private let lock = NSLock()
  private var _value = false
  private var _sawEvent = false
  var value: Bool {
    get { lock.withLock { _value } }
    set { lock.withLock { _value = newValue } }
  }
  var sawEvent: Bool {
    get { lock.withLock { _sawEvent } }
    set { lock.withLock { _sawEvent = newValue } }
  }
}

/// 首事件闸门：openAttempt 里 RPC 任务与超时任务之间的「快照到了吗」握手。
/// 每次尝试新建（一次性）；线程安全（continuation + 取消即放行）。
final class FirstEventGate: @unchecked Sendable {
  private let lock = NSLock()
  private var continuation: CheckedContinuation<Void, Never>?
  private var fired = false
  /// 取消可能先于 continuation 安装到达（RPC 瞬间失败时）：记下来，安装时直接放行，
  /// 否则 onCancel 扑空、后装的 continuation 无人 resume，任务组退出永久挂起（09 票）。
  private var cancelled = false

  func fire() {
    lock.withLock {
      fired = true
      continuation?.resume()
      continuation = nil
    }
  }

  /// 返回 false = 超时。
  func wait(timeout: Duration) async -> Bool {
    await withTaskGroup(of: Bool.self) { group in
      group.addTask {
        await withTaskCancellationHandler {
          await withCheckedContinuation { c in
            self.lock.withLock {
              if self.fired || self.cancelled {
                c.resume()
              } else if self.continuation == nil {
                self.continuation = c
              } else {
                // 单 waiter 约定：重复等待按已到处理
                c.resume()
              }
            }
          }
        } onCancel: {
          self.lock.withLock {
            self.cancelled = true
            self.continuation?.resume()
            self.continuation = nil
          }
        }
        return true
      }
      group.addTask {
        try? await Task.sleep(for: timeout)
        return false
      }
      let first = await group.next() ?? false
      group.cancelAll()
      return first
    }
  }
}

/// 作答失败是不是「这个确认已被处理」（别的设备或电脑上先答、超时、被打断）：ABORTED。
public func isPromptResolved(_ error: any Error) -> Bool {
  (error as? RPCError)?.code == .aborted
}
