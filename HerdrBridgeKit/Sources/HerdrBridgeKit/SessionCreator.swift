import Darwin
import Foundation

/// 新建会话的下游缝（new-space-and-session 01）：bridge 只开这一条新缝——
/// 结构操作（建空间 / 建标签页）全交给 Mac 上的 Herdr 窗口程序，不经 hc。
/// 唯一真实现是 ``HerdrAppSessionCreator``；测试注入假的记参数、按脚本回结果。
public protocol SessionCreator: Sendable {
  func create(_ session: NewSession) async throws -> CreatedSession
}

/// 新建会话的输入（bridge 自己的类型，不透 proto）：放进现有空间，或连空间一起建。
public enum NewSession: Sendable {
  case inSpace(id: String, firstMessage: String?)
  case newSpace(folder: String, name: String, firstMessage: String?)
}

/// 新会话的终端地址（拿 terminal 调 ChatService.OpenProjected；space / tab 是 Herdr 的身份）。
public struct CreatedSession: Sendable {
  public let terminal: String
  public let space: String
  public let tab: String

  public init(terminal: String, space: String, tab: String) {
    self.terminal = terminal
    self.space = space
    self.tab = tab
  }
}

/// 新建失败的原因：每种都带一句能给人看的话（CustomStringConvertible，经 provider
/// 前缀 `create_session_failed: ` 原样回给手机）。调用方不区分种类重试。
public enum SessionCreatorError: Error, CustomStringConvertible, Sendable {
  /// 找不到可执行文件 / 起不来。
  case notInstalled
  /// Herdr 窗口进程不在（套接字没人听）。
  case herdrNotRunning(detail: String)
  /// Herdr 在，但没把会话建出来（非零退出 / 回复不合法 / 它自己报了错）。
  case failed(detail: String)
  /// 超过限时（子进程已被杀掉，不留孤儿）。
  case timedOut

  public var description: String {
    switch self {
    case .notInstalled: return "这台 Mac 上找不到 Herdr 窗口程序（herdr-app）"
    case .herdrNotRunning(let detail): return "Mac 上的 Herdr 没开（\(detail)）"
    case .failed(let detail): return "Herdr 没能把新会话建出来（\(detail)）"
    case .timedOut: return "Herdr 建会话超时（超过限时没回复，子进程已杀掉）"
    }
  }
}

/// 调 Mac 上的 Herdr 窗口程序新建会话（new-space-and-session 01）。
/// 新建 = 起一个 `herdr-app do space.new|tab.new '<一个 JSON 对象>'` 的一次性子进程
/// （对象整体序列化成一个参数，不拼 --key value、不经 shell），从 stdout 读回
/// `{space, tab, terminal}`。「窗口进程不在」的判定靠对它的 Unix 域套接字做一次连接探测
/// （实测套接字的监听者只有窗口进程），不靠匹配命令的输出文本；不在时如实报错，
/// 不拉起 Herdr、不改用 hc 起终端。
public struct HerdrAppSessionCreator: SessionCreator {
  /// 命令的可执行文件路径（配置解析后的绝对路径，或字面 "herdr-app"）。
  public let executable: String
  /// Herdr 窗口进程监听的 Unix 域套接字。
  public let socketPath: String
  /// 子进程限时（实测 55–153 毫秒返回；超时把子进程杀掉）。
  public let timeout: Duration

  public init(
    executable: String,
    socketPath: String = NSString(string: "~/.config/herdr-app/herdr-app.sock").expandingTildeInPath,
    timeout: Duration = .seconds(10)
  ) {
    self.executable = executable
    self.socketPath = socketPath
    self.timeout = timeout
  }

  public func create(_ session: NewSession) async throws -> CreatedSession {
    // 请求 → 命令：现有空间 tab.new（指定空间 id）、新空间 space.new；整个对象序列化成
    // 一个参数（不经 shell），argv/focus 恒定，名字与第一句空了就不带键
    let commandName: String
    var fields: [String: HcJSON] = ["argv": .array([.string("claude")]), "focus": false]
    switch session {
    case .inSpace(let id, let firstMessage):
      commandName = "tab.new"
      fields["space"] = .string(id)
    case .newSpace(let folder, let name, let firstMessage):
      commandName = "space.new"
      fields["folder"] = .string(folder)
      if !name.isEmpty { fields["name"] = .string(name) }
    }
    if let task = firstMessage(of: session), !task.isEmpty {
      fields["task"] = .string(task)
    }
    let json = String(decoding: HcJSON.object(fields).encoded(), as: UTF8.self)

    let outcome = await Self.run([executable, "do", commandName, json], timeout: timeout)
    switch outcome {
    case .spawnFailed(let reason):
      throw SessionCreatorError.notInstalled
    case .timedOut:
      throw SessionCreatorError.timedOut
    case .succeeded(let stdout, let stderr):
      guard let created = Self.readReply(stdout) else {
        throw await classify(reported: nil, stderr: stderr)
      }
      return created
    case .exited(_, let stdout, let stderr):
      // 它自己报了错（{"error": …}）优先；没有就 stderr 最后一行。定因走套接字探测
      let reported = HcJSON.parse(Data(stdout.utf8))?["error"]?.string
      throw await classify(reported: reported, stderr: stderr)
    }
  }

  private func firstMessage(of session: NewSession) -> String? {
    switch session {
    case .inSpace(_, let firstMessage), .newSpace(_, _, let firstMessage): firstMessage
    }
  }

  /// 成功回复的三个字段都要在（stdout 是带缩进的多行 JSON，整体解析），缺了算失败。
  static func readReply(_ stdout: String) -> CreatedSession? {
    guard let json = HcJSON.parse(Data(stdout.utf8)),
      let terminal = json["terminal"]?.string,
      let space = json["space"]?.string,
      let tab = json["tab"]?.string
    else { return nil }
    return CreatedSession(terminal: terminal, space: space, tab: tab)
  }

  /// 非零退出 / 回复不合法 → 对套接字做一次连接探测定因（实测套接字的监听者只有窗口进程，
  /// 不靠匹配命令的输出文本）：连不上 = 窗口进程不在；连得上 = Herdr 在，但没把会话建出来。
  private func classify(reported: String?, stderr: String) async -> SessionCreatorError {
    guard await Self.socketReachable(socketPath) else {
      return .herdrNotRunning(detail: "herdr-app 的套接字没人听（\(socketPath)）")
    }
    let lastStderr = stderr
      .split(separator: "\n", omittingEmptySubsequences: true).last
      .map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
    let reason = reported ?? String(lastStderr.prefix(300))
    return .failed(detail: reason.isEmpty ? "herdr-app 非零退出，没给出原因" : reason)
  }

  // MARK: - 一次性子进程

  enum Outcome: Sendable {
    case succeeded(stdout: String, stderr: String)
    case spawnFailed(String)
    case timedOut
    case exited(code: Int32, stdout: String, stderr: String)
  }

  /// 跑一个一次性子进程拿两路输出；超过限时把子进程杀掉（不留孤儿）。
  /// stderr 落临时文件：两路都用管道的话，一路没读、另一路写满会互相卡住（ModsInstaller 同款）。
  static func run(_ command: [String], timeout: Duration) async -> Outcome {
    await withCheckedContinuation { continuation in
      DispatchQueue.global(qos: .userInitiated).async {
        continuation.resume(returning: Self.runSync(command, timeout: timeout))
      }
    }
  }

  private static func runSync(_ command: [String], timeout: Duration) -> Outcome {
    guard let executable = command.first else { return .spawnFailed("命令为空") }
    guard FileManager.default.isExecutableFile(atPath: executable) else {
      return .spawnFailed("\(executable) 不存在或不可执行")
    }
    let fm = FileManager.default
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = Array(command.dropFirst())
    let out = Pipe()
    process.standardOutput = out
    let errURL = fm.temporaryDirectory
      .appendingPathComponent("herdr-session-stderr-\(UUID().uuidString).txt")
    guard fm.createFile(atPath: errURL.path, contents: nil),
      let errHandle = FileHandle(forWritingAtPath: errURL.path)
    else {
      return .spawnFailed("建 stderr 临时文件失败")
    }
    defer {
      try? errHandle.close()
      try? fm.removeItem(at: errURL)
    }
    process.standardError = errHandle
    do {
      try process.run()
    } catch {
      return .spawnFailed(error.localizedDescription)
    }
    let killed = KillFlag()
    let watchdog = DispatchWorkItem {
      guard process.isRunning else { return }
      killed.set()
      process.terminate()
      // 子进程可能不理温和终止（吞了 SIGTERM）：再等一小会儿强杀，别让等它的线程陪它挂到天荒地老
      DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(2)) {
        if process.isRunning, process.processIdentifier > 0 {
          kill(process.processIdentifier, SIGKILL)
        }
      }
    }
    let milliseconds = Int(
      (Double(timeout.components.seconds) * 1_000_000_000 + Double(timeout.components.attoseconds) / 1_000_000_000) / 1_000_000)
    DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(milliseconds), execute: watchdog)
    let data = out.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    watchdog.cancel()
    let stderr = (try? String(contentsOf: errURL, encoding: .utf8)) ?? ""
    if killed.get() { return .timedOut }
    let stdout = String(decoding: data, as: UTF8.self)
    return process.terminationStatus == 0
      ? .succeeded(stdout: stdout, stderr: stderr)
      : .exited(code: process.terminationStatus, stdout: stdout, stderr: stderr)
  }

  /// 超时杀进程的标志（watchdog 线程置位、等待线程读）。
  private final class KillFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() {
      lock.lock()
      value = true
      lock.unlock()
    }
    func get() -> Bool {
      lock.lock()
      defer { lock.unlock() }
      return value
    }
  }

  // MARK: - 套接字探测

  /// Unix 域套接字连接探测：连上就立刻关，总时限 1 秒。路径可注入，测试里指到
  /// 自己监听的路径 / 不存在的路径。
  static func socketReachable(_ path: String) async -> Bool {
    await withCheckedContinuation { continuation in
      DispatchQueue.global(qos: .userInitiated).async {
        continuation.resume(returning: Self.connectProbe(path, limitMs: 1_000))
      }
    }
  }

  private static func connectProbe(_ path: String, limitMs: Int32) -> Bool {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return false }
    defer { close(fd) }
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { return false }
    withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: bytes) }
    let flags = fcntl(fd, F_GETFL, 0)
    guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else { return false }
    let connected = withUnsafePointer(to: &addr) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
        connect(fd, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    if connected == 0 { return true }
    guard errno == EINPROGRESS else { return false }
    var pending = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
    guard poll(&pending, 1, limitMs) > 0 else { return false }
    var failure: Int32 = 0
    var length = socklen_t(MemoryLayout<Int32>.size)
    getsockopt(fd, SOL_SOCKET, SO_ERROR, &failure, &length)
    return failure == 0
  }
}
