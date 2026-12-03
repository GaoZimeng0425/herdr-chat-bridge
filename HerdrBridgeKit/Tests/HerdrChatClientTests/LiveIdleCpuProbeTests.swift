import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
import HerdrBridgeKitProto
import Testing

/// mods-live-channel 10 验收第 3 条：对**已部署**的 bridge 量「开着一条会话、Claude 没在说话」时 30 秒窗口的
/// CPU 累计时间增量。默认跳过，`CPU_PROBE=1 APP_TERMINAL=<空闲的 claude 终端> swift test --filter LiveIdleCpuProbeTests`
/// 才跑。先量一段不开流的基线，再开流量一段；数字打进日志（票面记录要的是开流那一段）。
/// bridge 进程按 /Applications 里的可执行文件找；CPU 时间取 `ps -o time=`（百分之一秒精度）。
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CPU_PROBE"] == "1"))
struct LiveIdleCpuProbeTests {

  static var target: String { ProcessInfo.processInfo.environment["APP_TARGET"] ?? "100.119.43.15:7790" }
  static var terminal: String { ProcessInfo.processInfo.environment["APP_TERMINAL"] ?? "" }
  static var window: Duration { .seconds(Int(ProcessInfo.processInfo.environment["CPU_WINDOW"] ?? "") ?? 30) }

  static var token: String {
    let path = NSString(string: "~/.config/herdr-chat-bridge/token").expandingTildeInPath
    return (try? String(contentsOfFile: path, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
  }

  /// 跑一条命令、交出标准输出。
  static func run(_ argv: [String]) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: argv[0])
    process.arguments = Array(argv.dropFirst())
    let pipe = Pipe()
    process.standardOutput = pipe
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  static func bridgePid() throws -> String {
    let pid = try run(["/usr/bin/pgrep", "-f", "/Applications/HerdrChatBridge.app/Contents/MacOS/HerdrChatBridge"])
      .split(separator: "\n").first.map(String.init) ?? ""
    try #require(!pid.isEmpty, "没找到已部署的 bridge 进程")
    return pid
  }

  /// `ps -o time=` 的 [[hh:]mm:]ss.cc → 秒。
  static func cpuSeconds(_ pid: String) throws -> Double {
    let text = try run(["/bin/ps", "-o", "time=", "-p", pid])
    return text.split(separator: ":").reduce(0.0) { $0 * 60 + (Double($1) ?? 0) }
  }

  static func measure(_ pid: String) async throws -> Double {
    let before = try cpuSeconds(pid)
    try await Task.sleep(for: window)
    return try cpuSeconds(pid) - before
  }

  @Test func idleOpenStreamCostsNoCpu() async throws {
    try #require(!Self.terminal.isEmpty, "要给 APP_TERMINAL（一个空闲的 claude 终端）")
    let pid = try Self.bridgePid()
    let baseline = try await Self.measure(pid)
    let parts = Self.target.split(separator: ":")
    let count = Counter()
    let measured = try await withGRPCClient(
      transport: .http2NIOPosix(
        target: .ipv4(host: String(parts[0]), port: Int(parts[1]) ?? 7790), transportSecurity: .plaintext)
    ) { grpc in
      let chat = Bridge_V1_ChatService.Client(wrapping: grpc)
      var metadata = Metadata()
      metadata.addString(Self.token, forKey: "authorization")
      let stream = Task {
        try? await chat.openProjected(
          request: ClientRequest(message: .with { $0.terminal = Self.terminal }, metadata: metadata)
        ) { s in
          for try await _ in s.messages { await count.bump() }
        }
      }
      // 等整串到了、挂起的确认卡补推完，再开始量
      for _ in 0..<50 where await count.value == 0 { try await Task.sleep(for: .milliseconds(100)) }
      try await Task.sleep(for: .seconds(2))
      let settled = await count.value
      let delta = try await Self.measure(pid)
      let during = await count.value - settled
      stream.cancel()
      return (delta, settled, during)
    }
    print(
      "CPU_PROBE bridge pid=\(pid) 窗口=\(Self.window) 基线（不开流）增量=\(String(format: "%.2f", baseline))s "
        + "开流（\(Self.terminal)）增量=\(String(format: "%.2f", measured.0))s "
        + "开流前收到 \(measured.1) 条事件、窗口内 \(measured.2) 条")
    #expect(measured.1 >= 1, "开流后应先收到整串")
  }

  actor Counter {
    var value = 0
    func bump() { value += 1 }
  }
}
