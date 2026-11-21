import Darwin
import Foundation
import GRPCCore

// zcode-agent 票 04：写路径 = per-turn spawn（spike 01/02 结论）。
// `zcode.cjs --resume <sid> -p "<text>" --output-format stream-json`（参数序陷阱：
// `-p` 的值必须紧跟其后，旗标别插中间）；四 env 由 ``ZcodeTurnEnvFactory`` 装配。
// 回复内容不在这里转发——CLI 写库，03 票的增量轮询把它推回手机；本模块管回合
// 生命周期（受理/聚合/终态/usage）、失败可见（配置性失败同步打回 send）、
// 嗅探禁用与打断（自己的回合 = 信号终止子进程；Desktop 驱动的回合无手柄，见 04 结论文档）。

// MARK: - stream-json 帧（samples/02 事件族）

/// 一个回合的 token 用量（result/turn.completed 帧的 usage 摘要）。
public struct ZcUsage: Equatable, Sendable {
  public var inputTokens: Int64
  public var outputTokens: Int64
  public var totalTokens: Int64

  public init(inputTokens: Int64, outputTokens: Int64, totalTokens: Int64) {
    self.inputTokens = inputTokens
    self.outputTokens = outputTokens
    self.totalTokens = totalTokens
  }
}

/// stream-json 一行的归一化。坏行 nil（易碎纪律：CLI 加新事件类型不炸，落 .other）。
public enum ZcStreamFrame: Equatable, Sendable {
  case resumed(messageCount: Int)
  case turnStarted
  case streaming(messageId: String, delta: String, done: Bool)
  case turnCompleted(response: String)
  case result(response: String, usage: ZcUsage?)
  case other(type: String)

  public static func parse(_ line: Data) -> ZcStreamFrame? {
    guard let json = HcJSON.parse(line), let type = json["type"]?.string else { return nil }
    let payload = json["payload"]?.object ?? [:]
    switch type {
    case "session.resumed":
      return .resumed(messageCount: Int(payload["messageCount"]?.int64 ?? 0))
    case "turn.started":
      return .turnStarted
    case "model.streaming":
      return .streaming(
        messageId: payload["assistantMessageId"]?.string ?? "",
        delta: payload["delta"]?.string ?? "",
        done: payload["done"]?.bool ?? false
      )
    case "turn.completed":
      return .turnCompleted(response: payload["response"]?.string ?? "")
    case "result":
      return .result(response: json["response"]?.string ?? "", usage: ZcUsage(json["usage"]))
    default:
      return .other(type: type)
    }
  }
}

extension ZcUsage {
  init?(_ json: HcJSON?) {
    guard let total = json?["totalTokens"]?.int64 else { return nil }
    self.init(
      inputTokens: json?["inputTokens"]?.int64 ?? 0,
      outputTokens: json?["outputTokens"]?.int64 ?? 0,
      totalTokens: total
    )
  }
}

/// NDJSON 跨 chunk 行拆分器（半行留在缓冲，stdout/stderr 两路共用同型逻辑）。
struct NDJSONLines {
  private var buffer = Data()

  mutating func push(_ chunk: Data) -> [Data] {
    buffer.append(chunk)
    var lines: [Data] = []
    while let nl = buffer.firstIndex(of: UInt8(ascii: "\n")) {
      var line = buffer[buffer.startIndex..<nl]
      buffer.removeSubrange(buffer.startIndex...nl)
      if line.last == UInt8(ascii: "\r") { line = line.dropLast() }
      if !line.isEmpty { lines.append(Data(line)) }
    }
    return lines
  }
}

/// 一个回合的观测事件（测试消费；生产侧目前只用于日志）。
public enum ZcodeTurnEvent: Equatable, Sendable {
  case assistantText(messageId: String, text: String)  // 块级追加的聚合运行文本
  case completed(response: String, usage: ZcUsage?)
  case failed(reason: String)
  case exited(code: Int32)  // 信号终止 = -1
}

/// send() 的受理产物：回合事件流（exited 收尾后 finish）。
public struct ZcodeTurnHandle: Sendable {
  public let sessionId: String
  public let events: AsyncStream<ZcodeTurnEvent>
}

// MARK: - writer

public actor ZcodeWriter {

  public struct Config: Sendable {
    /// CLI 命令前缀（[node, zcode.cjs]；测试换成假 CLI 解释器脚本）。
    public var command: [String]
    public var envFactory: ZcodeTurnEnvFactory?
    /// 受理窗口：spawn 后等第一帧（session.resumed）的上限，超时杀进程。
    public var acceptTimeout: Duration
    /// interrupt 的 SIGTERM→SIGKILL 升级宽限。
    public var killGrace: Duration
    /// 叠加 env（测试编排假 CLI 用）。
    public var extraEnv: [String: String]
    public var log: @Sendable (String) -> Void

    public init(
      command: [String],
      envFactory: ZcodeTurnEnvFactory? = nil,
      acceptTimeout: Duration = .seconds(30),
      killGrace: Duration = .seconds(5),
      extraEnv: [String: String] = [:],
      log: @escaping @Sendable (String) -> Void = { _ in }
    ) {
      precondition(!command.isEmpty, "command 不能为空（[node, zcode.cjs]）")
      self.command = command
      self.envFactory = envFactory
      self.acceptTimeout = acceptTimeout
      self.killGrace = killGrace
      self.extraEnv = extraEnv
      self.log = log
    }
  }

  /// 在途回合的全部簿记（stdout/stderr 排干 + 进程收尸三条件都齐才 finalize——
  /// 失败定性要吃全 stderr，早定性会把 "Select a model" 之类的文案漏掉）。
  private struct Turn {
    let process: Process
    let prepared: ZcodeTurnEnvFactory.Prepared
    let accept: AsyncStream<Result<Void, RPCError>>.Continuation
    let events: AsyncStream<ZcodeTurnEvent>.Continuation
    var accepted = false
    var drained = false
    var stderrDrained = false
    var reaped = false
    var finalized = false
    var reportedResult = false
    var interrupted = false  // 我方 interrupt() 发过信号（收尾文案区分「已打断」vs 异常）
    var exitCode: Int32 = 0
    var stderrTail: [String] = []
    var timeoutTask: Task<Void, Never>?
    var killTask: Task<Void, Never>?
  }

  public private(set) var disabledReason: String?
  private let config: Config
  private var turns: [String: Turn] = [:]
  private var onDisabled: (@Sendable (String) -> Void)?

  public init(config: Config) {
    self.config = config
  }

  private func log(_ line: String) {
    config.log(line)
  }

  public func setOnDisabled(_ callback: @escaping @Sendable (String) -> Void) {
    onDisabled = callback
  }

  public func isBusy(_ sessionId: String) -> Bool {
    turns[sessionId] != nil
  }

  /// 发一句续推：spawn → 等第一帧受理（配置性失败/超时同步打回），受理后立即
  /// 返回，回合余下部分后台跑（内容走 db 增量，终态/异常走事件流与日志）。
  public func send(sessionId: String, directory: String, text: String) async throws -> ZcodeTurnHandle {
    if let disabledReason {
      throw RPCError(code: .unavailable, message: "zcode 写路径已禁用: \(disabledReason)")
    }
    guard turns[sessionId] == nil else {
      throw RPCError(code: .failedPrecondition, message: "上一回合仍在进行，等它收尾或打断")
    }
    guard let envFactory = config.envFactory else {
      throw RPCError(code: .unavailable, message: "zcode 写路径未配置（凭据工厂缺位）")
    }
    let prepared: ZcodeTurnEnvFactory.Prepared
    do {
      prepared = try await envFactory.prepare()
    } catch {
      disable("环境装配失败: \(error)")
      throw RPCError(code: .unavailable, message: "zcode 写路径已禁用: \(error)")
    }

    let process = Process()
    process.executableURL = URL(fileURLWithPath: config.command[0])
    process.arguments = Array(config.command.dropFirst()) + [
      "--resume", sessionId, "-p", text, "--output-format", "stream-json",
    ]
    if FileManager.default.fileExists(atPath: directory) {
      process.currentDirectoryURL = URL(fileURLWithPath: directory)
    }
    process.environment = ProcessInfo.processInfo.environment
      .merging(prepared.env) { _, new in new }
      .merging(config.extraEnv) { _, new in new }
    let stdoutPipe = Pipe()
    let stderrPipe = Pipe()
    process.standardOutput = stdoutPipe
    process.standardError = stderrPipe

    let (acceptStream, acceptCont) = AsyncStream.makeStream(of: Result<Void, RPCError>.self)
    // 无人消费时只留最近 256 条（受理后失败的 .failed/.exited 恒在尾部，不丢；
    // 长回合的 delta 事件不无限堆内存——P3：unbounded 会按回复长度涨到 MB 级）
    let (eventStream, eventCont) = AsyncStream.makeStream(
      of: ZcodeTurnEvent.self, bufferingPolicy: .bufferingNewest(256)
    )
    turns[sessionId] = Turn(
      process: process,
      prepared: prepared,
      accept: acceptCont,
      events: eventCont
    )

    process.terminationHandler = { [weak self] proc in
      let code: Int32
      if proc.terminationReason == .exit {
        code = proc.terminationStatus
      } else {
        code = -1  // 信号终止（SIGTERM/SIGKILL），Process 不给信号号
      }
      Task { await self?.turnReaped(sessionId, code: code) }
    }
    do {
      try process.run()
    } catch {
      finalize(sessionId, preAcceptFailure: RPCError(
        code: .failedPrecondition, message: "zcode CLI 拉起失败: \(config.command.first ?? "")"
      ))
      throw RPCError(code: .failedPrecondition, message: "zcode CLI 拉起失败: \(error)")
    }

    if var turn = turns[sessionId] {
      turn.timeoutTask = Task { [weak self] in
        try? await Task.sleep(for: self?.config.acceptTimeout ?? .seconds(30))
        await self?.acceptTimedOut(sessionId)
      }
      turns[sessionId] = turn
    }
    Task { await self.runTurn(sessionId: sessionId, source: chunks(of: stdoutPipe.fileHandleForReading)) }
    Task { await self.consumeStderr(sessionId, source: chunks(of: stderrPipe.fileHandleForReading)) }

    guard let verdict = await acceptStream.first(where: { _ in true }) else {
      // 理论不可达（超时/收尸路径总会 yield）；防御：按超时善后
      finalize(sessionId, preAcceptFailure: RPCError(
        code: .internalError, message: "zcode 受理等待流意外关闭"
      ))
      throw RPCError(code: .internalError, message: "zcode 受理等待流意外关闭")
    }
    switch verdict {
    case .success:
      return ZcodeTurnHandle(sessionId: sessionId, events: eventStream)
    case .failure(let error):
      throw error
    }
  }

  /// 打断自己 spawn 的在途回合（SIGTERM → 宽限后 SIGKILL）。
  /// 无自产回合 = false（Desktop 驱动的回合无手柄，调用方据此回 UI）。
  public func interrupt(sessionId: String) async -> Bool {
    guard var turn = turns[sessionId] else { return false }
    let pid = turn.process.processIdentifier
    guard pid != 0 else { return false }
    kill(pid, SIGTERM)
    turn.interrupted = true
    turn.killTask = Task { [weak self] in
      try? await Task.sleep(for: self?.config.killGrace ?? .seconds(5))
      await self?.escalateKill(sessionId)
    }
    turns[sessionId] = turn
    log("zcode 打断: SIGTERM → \(sessionId) (pid \(pid))")
    return true
  }

  // MARK: - 内部：帧循环与收尸

  /// chunk 源（readabilityHandler 版：FileHandle.bytes 会被 actor 睡眠任务饿死，
  /// 02 票 HcConnection 的排障结论，照搬）。
  private nonisolated func chunks(of handle: FileHandle) -> AsyncStream<Data> {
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

  private func runTurn(sessionId: String, source: AsyncStream<Data>) async {
    var splitter = NDJSONLines()
    for await chunk in source {
      for line in splitter.push(chunk) {
        handleFrame(sessionId, line: line)
      }
    }
    if var turn = turns[sessionId] {
      turn.drained = true
      turns[sessionId] = turn
      tryFinalize(sessionId)
    }
  }

  private func handleFrame(_ sessionId: String, line: Data) {
    guard var turn = turns[sessionId], let frame = ZcStreamFrame.parse(line) else { return }
    if !turn.accepted {
      turn.accepted = true
      turn.timeoutTask?.cancel()
      turn.accept.yield(.success(()))
    }
    switch frame {
    case .streaming(let messageId, let delta, _):
      // 块级追加：按 assistantMessageId 聚合成运行文本（spike 02 派生要点）
      let aggregated = (aggregations[sessionId]?[messageId] ?? "") + delta
      aggregations[sessionId, default: [:]][messageId] = aggregated
      turn.events.yield(.assistantText(messageId: messageId, text: aggregated))
    case .result(let response, let usage):
      if !turn.reportedResult {
        turn.reportedResult = true
        turn.events.yield(.completed(response: response, usage: usage))
        log("zcode 回合完成: \(sessionId) tokens=\(usage?.totalTokens.description ?? "?")")
      }
    default:
      break
    }
    turns[sessionId] = turn
  }

  /// 帧聚合文本（keyed by session；finalize 时清）。
  private var aggregations: [String: [String: String]] = [:]

  private func consumeStderr(_ sessionId: String, source: AsyncStream<Data>) async {
    var splitter = NDJSONLines()
    for await chunk in source {
      for line in splitter.push(chunk) {
        let text = String(data: line, encoding: .utf8) ?? ""
        guard var turn = turns[sessionId] else { return }
        turn.stderrTail.append(text)
        if turn.stderrTail.count > 20 { turn.stderrTail.removeFirst(turn.stderrTail.count - 20) }
        turns[sessionId] = turn
      }
    }
    if var turn = turns[sessionId] {
      turn.stderrDrained = true
      turns[sessionId] = turn
      tryFinalize(sessionId)
    }
  }

  private func turnReaped(_ sessionId: String, code: Int32) {
    guard var turn = turns[sessionId] else { return }
    turn.reaped = true
    turn.exitCode = code
    turns[sessionId] = turn
    tryFinalize(sessionId)
  }

  /// stdout/stderr 排干 + 进程收尸都齐 → 收尾（只跑一次）。
  private func tryFinalize(_ sessionId: String) {
    guard var turn = turns[sessionId], turn.drained, turn.stderrDrained, turn.reaped,
      !turn.finalized
    else { return }
    turn.finalized = true
    turn.timeoutTask?.cancel()
    turn.killTask?.cancel()
    turns[sessionId] = nil
    aggregations[sessionId] = nil
    turn.prepared.cleanup()

    let stderr = turn.stderrTail.joined(separator: "\n")
    if !turn.accepted {
      // 受理前失败：配置性错误原文带回 send（手机端失败可见），识别出的结构性失效禁用
      turn.accept.yield(.failure(RPCError(
        code: .failedPrecondition, message: "zcode 发送失败: \(firstLine(of: stderr)) (exit \(turn.exitCode))"
      )))
      if let reason = ZcCliFailureRecognizer.disableReason(stderr: stderr, exitCode: turn.exitCode) {
        disable(reason)
      }
    } else if turn.exitCode != 0 {
      // 我方打断的信号死 ≠ 异常（P3：live 日志把主动打断误记成异常终止）
      let reason = turn.interrupted
        ? "已打断（信号终止 exit \(turn.exitCode)）"
        : "回合异常终止 (exit \(turn.exitCode)): \(firstLine(of: stderr))"
      turn.events.yield(.failed(reason: reason))
      log("zcode \(reason) [\(sessionId)]")
    }
    turn.events.yield(.exited(code: turn.exitCode))
    turn.events.finish()
  }

  /// spawn 失败等不需要等收尸的直接善后（已 spawn 的进程就地 SIGKILL，不留孤儿）。
  private func finalize(_ sessionId: String, preAcceptFailure: RPCError) {
    guard var turn = turns[sessionId], !turn.finalized else { return }
    turn.finalized = true
    turn.timeoutTask?.cancel()
    turn.killTask?.cancel()
    turns[sessionId] = nil
    aggregations[sessionId] = nil
    turn.prepared.cleanup()
    let pid = turn.process.processIdentifier
    if pid != 0, turn.process.isRunning { kill(pid, SIGKILL) }
    turn.accept.yield(.failure(preAcceptFailure))
    turn.events.yield(.failed(reason: preAcceptFailure.message))
    turn.events.finish()
  }

  private func acceptTimedOut(_ sessionId: String) {
    guard var turn = turns[sessionId], !turn.accepted else { return }
    turn.timeoutTask = nil
    turns[sessionId] = turn
    let pid = turn.process.processIdentifier
    if pid != 0 { kill(pid, SIGKILL) }
    turn.accept.yield(.failure(RPCError(
      code: .deadlineExceeded,
      message: "zcode CLI 受理超时（\(config.acceptTimeout) 无输出，已终止）"
    )))
    log("zcode 受理超时: SIGKILL \(sessionId) (pid \(pid))")
  }

  private func escalateKill(_ sessionId: String) {
    guard let turn = turns[sessionId] else { return }
    let pid = turn.process.processIdentifier
    if pid != 0 {
      kill(pid, SIGKILL)
      log("zcode 打断升级: SIGKILL \(sessionId) (pid \(pid))")
    }
  }

  private func disable(_ reason: String) {
    guard disabledReason == nil else { return }  // 一次性；恢复靠重启 bridge（升级/重登后）
    disabledReason = reason
    log("zcode 写路径已禁用: \(reason)")
    onDisabled?(reason)
  }

  private func firstLine(of text: String) -> String {
    String(text.split(separator: "\n").first ?? "")
  }
}

/// stderr/退出码 → 是否结构性失效（嗅探守卫的禁用条件，samples/01 实测文案族）。
public enum ZcCliFailureRecognizer {
  public static func disableReason(stderr: String, exitCode: Int32) -> String? {
    let structural = [
      "Select a model",  // 四 env 缺一/keyId 失配
      "Unknown option",  // CLI 版本变了，--output-format 消失等
      "Bundled", "Built-in",  // builtin release 缺失/损坏
      "credential", "Credential",  // 凭据店/密钥读不出
    ]
    guard let hit = structural.first(where: { stderr.contains($0) }) else { return nil }
    return "CLI 配置性失效（\(hit)…）: \(stderr.prefix(200))"
  }
}

/// 真环境的命令定位。node 优先稳定路径（fnm 版本目录是持久的；PATH 里的 fnm
/// multishell 符号链接随 shell 会话过期，长驻 bridge 不靠它），CLI 固定在
/// ZCode.app bundle 内（spike 01 实测路径）。
public enum ZcodeCliLocator {

  public static let cliPath = "/Applications/ZCode.app/Contents/Resources/glm/zcode.cjs"

  public static func nodePath(
    home: URL = FileManager.default.homeDirectoryForCurrentUser,
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) -> String? {
    if let override = environment["HERDR_ZCODE_NODE"],
      FileManager.default.isExecutableFile(atPath: override)
    {
      return override
    }
    // fnm 版本目录取最新（v24.22.1 形如）
    let fnm = home.appendingPathComponent(".local/share/fnm/node-versions", isDirectory: true)
    let versions = ((try? FileManager.default.contentsOfDirectory(atPath: fnm.path)) ?? [])
      .filter { $0.hasPrefix("v") }
      .sorted { lhs, rhs in  // 版本号降序，取头 = 最新
        let a = versionParts(lhs), b = versionParts(rhs)
        for (x, y) in zip(a, b) where x != y { return x > y }
        return a.count > b.count
      }
    if let newest = versions.first {
      let node = fnm.appendingPathComponent(newest)
        .appendingPathComponent("installation/bin/node").path
      if FileManager.default.isExecutableFile(atPath: node) { return node }
    }
    for candidate in [
      "/opt/homebrew/bin/node", "/usr/local/bin/node",
      "/usr/bin/node",
    ] {
      if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
    }
    // 最后才 PATH（可能含 fnm multishell 短命符号链接）
    for dir in (environment["PATH"] ?? "").split(separator: ":") {
      let candidate = "\(dir)/node"
      if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
    }
    return nil
  }

  private static func versionParts(_ s: String) -> [Int] {
    s.dropFirst().split(separator: ".").compactMap { Int($0) }
  }
}
