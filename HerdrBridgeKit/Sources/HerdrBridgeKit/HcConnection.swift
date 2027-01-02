import Foundation

/// JSON-RPC 请求/响应错误（hc 侧 {code, message}）。
public struct HcRpcError: Error, CustomStringConvertible, Sendable {
  public let code: Int64
  public let message: String

  public var description: String { "hc rpc \(code): \(message)" }
}

/// 一条 `hc connect` 子进程连接（移植 bridge/src/hc/hcConnection.ts）：
/// stdin 写 NDJSON 请求，stdout 读响应与通知。响应按 id 配对；
/// 非响应帧（有 method 无 id）走 onNotification。坏行跳过不崩——
/// hc 侧加新消息类型不能让 bridge 死。
///
/// 进程级副作用（宿主须知）：首个连接启动会把本进程的 SIGPIPE 处置置为忽略
/// （09 票）——子进程死亡窗口期的 stdin 写会触发 write(2) 的默认终止动作，
/// Darwin 管道无 per-fd 选项，进程级 SIG_IGN 是 libuv/Python 同款标准姿势；
/// 置位后写已死管道转为 EPIPE 错误走善后。宿主若依赖 SIGPIPE 默认行为需自知。
public actor HcConnection {

  public struct Options: Sendable {
    public var env: [String: String]?
    /// 单请求超时（缺省 10s）。
    public var requestTimeout: Duration
    public var log: (@Sendable (String) -> Void)?

    public init(
      env: [String: String]? = nil,
      requestTimeout: Duration = .seconds(10),
      log: (@Sendable (String) -> Void)? = nil
    ) {
      self.env = env
      self.requestTimeout = requestTimeout
      self.log = log
    }
  }

  struct Pending {
    /// AsyncStream 的 yield（幂等，先到先得）：响应/超时/死亡三方竞争，
    /// 消费方只取第一个元素——结构上不可能双重 resume。
    let respond: @Sendable (Result<HcJSON, Error>) -> Void
    let timeoutTask: Task<Void, Never>
  }

  public let command: [String]
  private let options: Options
  private let process: Process
  private let stdinPipe = Pipe()
  private let stdoutPipe = Pipe()
  private let stderrPipe = Pipe()
  private var nextId: Int64 = 1
  private var pending: [Int64: Pending] = [:]
  private var notificationHandler: (@Sendable (String, HcJSON) async -> Void)?
  private var dead = false
  private var exitedResolved = false
  private var exitWaiters: [CheckedContinuation<Void, Never>] = []

  private init(command: [String], options: Options) {
    self.command = command
    self.options = options
    self.process = Process()
  }

  /// 进程级忽略 SIGPIPE（幂等，每次连接启动置一次，开销=一次廉价 syscall）：
  /// writeLine 写已死子进程的 stdin 时 write(2) 默认动作是杀掉本进程——曾把整个
  /// 测试 helper（signal 13）与生产 bridge 炸死；置 SIG_IGN 后转为 EPIPE 错误，
  /// 走 writeLine catch 的 finish 善后（09 票：Darwin write(2) 先投信号再谈
  /// errno，那个 catch 原本是死代码）。
  private static func ignoreSigpipe() { signal(SIGPIPE, SIG_IGN) }

  /// 起子进程并开始读管道（spawn 失败也返回连接：请求与 exited 走「已死」善后）。
  /// `onSpawn` 在进程真正 spawn 前同步回调——调用方（HcClient.stop）抢在
  /// hello 返回前也能登记并杀到这条连接，不留监督空窗。
  public static func start(
    command: [String],
    options: Options = Options(),
    onSpawn: (@Sendable (HcConnection) -> Void)? = nil
  ) async -> HcConnection {
    let conn = HcConnection(command: command, options: options)
    await conn.launch(onSpawn: onSpawn)
    return conn
  }

  private func launch(onSpawn: (@Sendable (HcConnection) -> Void)?) {
    onSpawn?(self)
    Self.ignoreSigpipe()
    process.executableURL = URL(fileURLWithPath: command[0])
    process.arguments = Array(command.dropFirst())
    if let env = options.env { process.environment = env }
    process.standardInput = stdinPipe
    process.standardOutput = stdoutPipe
    process.standardError = stderrPipe
    process.terminationHandler = { [weak self] _ in
      Task { await self?.finish() }
    }
    do {
      try process.run()
    } catch {
      finish()  // spawn 失败：让 exited 与挂起请求有人善后
    }
    Task { await self.consume(source: chunks(of: stdoutPipe.fileHandleForReading), isStderr: false) }
    Task { await self.consume(source: chunks(of: stderrPipe.fileHandleForReading), isStderr: true) }
  }

  /// chunk 源：readabilityHandler 把可用字节推进 AsyncStream，EOF 收流。
  /// 不用 FileHandle.bytes——实测其投递会被 actor 上的睡眠任务饿死到超时唤醒才到
  /// （02 票排障结论：响应与帧全部在超时时刻成批到达）。
  private func chunks(of handle: FileHandle) -> AsyncStream<Data> {
    AsyncStream { continuation in
      handle.readabilityHandler = { handle in
        let chunk = handle.availableData
        if chunk.isEmpty {
          handle.readabilityHandler = nil
          continuation.finish()
        } else {
          continuation.yield(chunk)
        }
      }
    }
  }

  private func consume(source: AsyncStream<Data>, isStderr: Bool) async {
    var buffer = Data()
    for await chunk in source {
      buffer.append(chunk)
      while let nlIndex = buffer.firstIndex(of: UInt8(ascii: "\n")) {
        var line = buffer[buffer.startIndex..<nlIndex]
        buffer.removeSubrange(buffer.startIndex...nlIndex)
        if line.last == UInt8(ascii: "\r") { line = line.dropLast() }
        guard !line.isEmpty else { continue }
        if isStderr {
          options.log?("hc stderr: \(String(data: Data(line), encoding: .utf8) ?? "")")
        } else {
          await handleLine(String(decoding: line, as: UTF8.self))
          if dead { return }
        }
      }
    }
  }

  /// 通知回调是 async 且由读循环顺序 await——通知严格按到达顺序交给消费方
  /// （spawn Task 逐条跳 actor 无顺序保证，旧事件会被 seq 门槛静默丢弃）。
  public func onNotification(_ handler: (@Sendable (String, HcJSON) async -> Void)?) {
    notificationHandler = handler
  }

  public func isAlive() -> Bool {
    !dead
  }

  /// 子进程 pid；未起或已死返回 nil（排障/杀进程用）。
  public func pid() -> Int32? {
    guard !dead, process.processIdentifier > 0 else { return nil }
    return process.processIdentifier
  }

  /// 进程退出（自然或被杀）后兑现。
  public var exited: Void {
    get async {
      if exitedResolved { return }
      await withCheckedContinuation { continuation in
        if exitedResolved {
          continuation.resume()
        } else {
          exitWaiters.append(continuation)
        }
      }
    }
  }

  /// 普通请求（hello / terminal.send / …）；错误抛 ``HcRpcError``，超时/死连接抛普通 Error。
  /// `timeout`：这一条的限时；不给用连接的缺省（`terminal.send` 可能要等 Mac 上没打完的草稿，得给长的）。
  public func request(_ method: String, params: HcJSON = [:], timeout: Duration? = nil) async throws -> HcJSON {
    if dead {
      throw ConnectionClosedError()
    }
    let id = nextId
    nextId += 1
    let (stream, continuation) = AsyncStream<Result<HcJSON, Error>>.makeStream(
      bufferingPolicy: .bufferingNewest(1)
    )
    let timeout = timeout ?? options.requestTimeout
    let timeoutTask = Task { [weak self] in
      try? await Task.sleep(for: timeout)
      await self?.respond(id: id, with: .failure(RequestTimeoutError(method: method)))
    }
    pending[id] = Pending(
      respond: { result in
        continuation.yield(result)
        continuation.finish()
      },
      timeoutTask: timeoutTask
    )
    writeLine(.object([
      "jsonrpc": .string("2.0"),
      "id": .number(Double(id)),
      "method": .string(method),
      "params": params,
    ]))
    // 响应、超时、连接死亡三方都只会往流里送一次结果；这里只取第一个
    guard let first = await stream.first(where: { _ in true }) else {
      throw ConnectionClosedError()
    }
    return try first.get()
  }

  /// 杀掉子进程并等退出（幂等）。SIGTERM 后限时等，子进程吞信号时升 SIGKILL。
  public func kill() async {
    if process.isRunning {
      process.terminate()
      let deadline = ContinuousClock.now + .seconds(3)
      while process.isRunning && ContinuousClock.now < deadline {
        try? await Task.sleep(for: .milliseconds(50))
      }
      if process.isRunning, process.processIdentifier > 0 {
        let forceKill = Process()
        forceKill.executableURL = URL(fileURLWithPath: "/bin/kill")
        forceKill.arguments = ["-9", String(process.processIdentifier)]
        try? forceKill.run()
      }
    }
    await exited
  }

  // MARK: - 内部

  private struct ConnectionClosedError: Error, CustomStringConvertible {
    var description: String { "hc connection closed" }
  }

  private struct RequestTimeoutError: Error, CustomStringConvertible {
    let method: String
    var description: String { "hc request timeout: \(method)" }
  }

  private func writeLine(_ json: HcJSON) {
    let data = json.encoded() + Data("\n".utf8)
    do {
      try stdinPipe.fileHandleForWriting.write(contentsOf: data)
    } catch {
      // 对端已关（EPIPE）：连接已死，走 finish 善后
      finish()
    }
  }

  private func handleLine(_ line: String) async {
    guard let msg = HcJSON.parse(Data(line.utf8)) else {
      options.log?("hc 非 JSON 行已跳过: \(String(line.prefix(120)))")
      return
    }
    if let method = msg["method"]?.string {
      await notificationHandler?(method, msg["params"] ?? .object([:]))
      return
    }
    guard let id = msg["id"]?.int64 else { return }
    if let error = msg["error"]?.object {
      respond(id: id, with: .failure(HcRpcError(
        code: error["code"]?.int64 ?? 0,
        message: error["message"]?.string ?? ""
      )))
    } else {
      respond(id: id, with: .success(msg["result"] ?? .null))
    }
  }

  /// 唯一的请求回填口：先删占位再回结果，后到的（超时/重复帧）自然作废。
  private func respond(id: Int64, with result: Result<HcJSON, Error>) {
    guard let p = pending[id] else { return }
    pending[id] = nil
    p.timeoutTask.cancel()
    p.respond(result)
  }

  /// 进程退出（或 spawn 失败/EPIPE）的唯一善后口：拒掉全部挂起请求、兑现 exited。
  private func finish() {
    guard !dead else {
      resolveExitIfNeeded()
      return
    }
    dead = true
    for (_, p) in pending {
      p.timeoutTask.cancel()
      p.respond(.failure(ConnectionClosedError()))
    }
    pending = [:]
    resolveExitIfNeeded()
  }

  private func resolveExitIfNeeded() {
    guard !exitedResolved else { return }
    exitedResolved = true
    for waiter in exitWaiters {
      waiter.resume()
    }
    exitWaiters = []
  }

}
