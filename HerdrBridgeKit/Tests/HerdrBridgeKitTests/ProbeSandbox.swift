import Foundation
@testable import HerdrBridgeKit

/// 本机的 JS 运行时：bun（omp 自己就跑在它上面）。按固定位置找；都没有 = nil，依赖它的用例跳过。
enum JSRuntime {
  static let bun: String? = [
    "/opt/homebrew/bin/bun", NSHomeDirectory() + "/.bun/bin/bun", "/usr/local/bin/bun",
  ].first { FileManager.default.isExecutableFile(atPath: $0) }
}

/// 沙箱里装的是哪个 agent 的探头：各自的发现目录、入口文件、用户自己的配置文件（agent-adapters 05 omp、10 opencode）。
enum ProbeAgent {
  case omp
  case opencode

  var kind: String {
    switch self {
    case .omp: "omp"
    case .opencode: "opencode"
    }
  }

  /// 仓里与打进 app 的那份的目录名（`probes/<agent>`）。
  var bundled: String { kind }

  /// 探头自己的文件（打进 app 的那几份）。
  var files: [String] {
    switch self {
    case .omp: ["index.js", "probe.json"]
    case .opencode: ["index.js", "probe.json", "tui.js"]
    }
  }

  /// 用户自己的配置文件（安装器不许碰）：假 home 里的位置与内容。
  var userConfig: (path: String, content: String) {
    switch self {
    case .omp: (".omp/agent/config.yml", "# 用户的 omp 配置\n")
    case .opencode: (".config/opencode/opencode.json", "{\n  \"model\": \"用户的模型\"\n}\n")
    }
  }

  /// 落点：agent 的发现目录 + 探头名（与真安装器的 `.omp` / `.opencode` 同一个相对位置）。
  func destination(home: URL) -> URL {
    let discovery: String
    switch self {
    case .omp: discovery = ".omp/agent/extensions"
    case .opencode: discovery = ".config/opencode/plugins"
    }
    return home.appendingPathComponent("\(discovery)/\(ProbeInstaller.probeName)")
  }

  /// 这个 agent 的安装器（落点换进沙箱；运行时与日志由沙箱给）。
  func installer(source: URL, home: URL, runtime: String, log: @escaping @Sendable (String) -> Void) -> ProbeInstaller {
    switch self {
    case .omp: .omp(source: source, runtime: runtime, log: log).relocated(to: destination(home: home))
    case .opencode: .opencode(source: source, runtime: runtime, log: log).relocated(to: destination(home: home))
    }
  }
}

/// 探头用例的沙箱（agent-adapters 05、10）：假的 home（agent 的发现目录在里面）、打进 app 的那份探头（仓里的副本，可以改）、
/// 给 omp 探头用的假的宿主包 `@oh-my-pi/pi-utils`（真 omp 把这个导入改道到它自带的那份；这里放一份假的让它解析得到）、
/// 公用的日志盒。缺省是 omp 的；opencode 的用例传 `agent: .opencode`。
final class ProbeSandbox: @unchecked Sendable {

  static let testsDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
  static let harness = testsDir.appendingPathComponent("Fixtures/omp_probe_harness.mjs")
  static let repoProbes = URL(
    fileURLWithPath: "/" + URL(fileURLWithPath: #filePath).pathComponents
      .dropFirst().prefix(while: { $0 != "HerdrBridgeKit" }).joined(separator: "/") + "/probes")
  /// omp 探头自己的文件（打进 app 的那几份）。
  static let probeFiles = ["index.js", "probe.json"]

  let agent: ProbeAgent
  let root = FileManager.default.temporaryDirectory.appendingPathComponent("probe-sandbox-\(UUID().uuidString)")
  let log = LogBox()
  private var harnessCount = 0

  var source: URL { root.appendingPathComponent("bundled/\(agent.bundled)") }
  var home: URL { root.appendingPathComponent("home") }
  var ompAgentDir: URL { home.appendingPathComponent(".omp/agent") }
  var destination: URL { agent.destination(home: home) }
  var installer: ProbeInstaller {
    agent.installer(
      source: source, home: home, runtime: JSRuntime.bun ?? "/nonexistent/bun", log: { [log] in log.record($0) })
  }

  init(agent: ProbeAgent = .omp) throws {
    self.agent = agent
    let fm = FileManager.default
    try fm.createDirectory(at: source, withIntermediateDirectories: true)
    for file in agent.files {
      try fm.copyItem(at: Self.repoProbes.appendingPathComponent("\(agent.bundled)/\(file)"), to: source.appendingPathComponent(file))
    }
    // agent 的配置文件原样放一份：安装器不许碰它
    let config = home.appendingPathComponent(agent.userConfig.path)
    try fm.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
    try agent.userConfig.content.write(to: config, atomically: true, encoding: .utf8)
    guard agent == .omp else { return }
    // 假的宿主包：探头的动态导入从这里解析得到（从探头文件所在目录往上找 node_modules）
    let host = root.appendingPathComponent("node_modules/@oh-my-pi/pi-utils")
    try fm.createDirectory(at: host, withIntermediateDirectories: true)
    try #"{"name":"@oh-my-pi/pi-utils","version":"19.4.3","type":"module","exports":"./index.js"}"#.write(
      to: host.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
    try "export const VERSION = \"19.4.3\";\n".write(
      to: host.appendingPathComponent("index.js"), atomically: true, encoding: .utf8)
  }

  /// bridge 起上报入口后写给探头的配置（口令在里面）。
  func writeEndpoint(port: Int, token: String) throws {
    try ModsEndpointConfig(port: port, token: token).write(to: installer.endpointConfigURL)
  }

  /// 目录下全部普通文件的相对路径（按路径排序）；目录不在为空。
  static func files(in dir: URL) -> [String] {
    guard let walker = FileManager.default.enumerator(atPath: dir.path) else { return [] }
    var result: [String] = []
    for case let relative as String in walker {
      var isDirectory: ObjCBool = false
      if FileManager.default.fileExists(
        atPath: dir.appendingPathComponent(relative).path, isDirectory: &isDirectory), !isDirectory.boolValue
      {
        result.append(relative)
      }
    }
    return result.sorted()
  }

  /// 起实验台（缺省是 omp 探头的那个：把装好的探头当 omp 那样加载、用假的 pi 驱动；opencode 的用例传它自己的实验台脚本）。
  func makeHarness(script: URL = ProbeSandbox.harness) throws -> Harness {
    harnessCount += 1
    return try Harness(
      bun: JSRuntime.bun ?? "", script: script, probeDir: destination,
      stderr: root.appendingPathComponent("harness-stderr-\(harnessCount).txt"))
  }
}

/// 探头实验台的 Swift 一侧：起进程、发命令、按行收它交出的观察。
final class Harness: @unchecked Sendable {

  let process = Process()
  private let lock = NSLock()
  private var lines: [[String: HcJSON]] = []
  private var buffer = Data()
  private var input: FileHandle?
  /// 实验台进程的进程号（探头上报的 pid 该与它相同）。
  private(set) var pid: Int32 = 0

  init(bun: String, script: URL, probeDir: URL, stderr: URL) throws {
    let inputPipe = Pipe()
    let outputPipe = Pipe()
    process.executableURL = URL(fileURLWithPath: bun)
    process.arguments = [script.path, probeDir.path]
    process.standardInput = inputPipe
    process.standardOutput = outputPipe
    FileManager.default.createFile(atPath: stderr.path, contents: nil)
    process.standardError = FileHandle(forWritingAtPath: stderr.path)
    try process.run()
    pid = process.processIdentifier
    input = inputPipe.fileHandleForWriting
    outputPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
      self?.drain(handle.availableData)
    }
  }

  private func drain(_ data: Data) {
    guard !data.isEmpty else { return }
    lock.lock()
    defer { lock.unlock() }
    buffer.append(data)
    while let newline = buffer.firstIndex(of: 0x0A) {
      let line = Data(buffer[buffer.startIndex..<newline])
      buffer.removeSubrange(buffer.startIndex...newline)
      if let json = HcJSON.parse(line)?.object { lines.append(json) }
    }
  }

  func send(_ command: [String: HcJSON]) {
    input?.write(HcJSON.object(command).encoded() + Data([0x0A]))
  }

  func all(_ out: String) -> [[String: HcJSON]] {
    lock.lock()
    defer { lock.unlock() }
    return lines.filter { $0["out"]?.string == out }
  }

  /// 第 n 条（从 1 数）`out` 观察；一直不来 = nil。
  func nth(_ out: String, _ n: Int) async -> [String: HcJSON]? {
    _ = await awaitUntil { self.all(out).count >= n }
    let hits = all(out)
    return hits.count >= n ? hits[n - 1] : nil
  }

  func quit() async {
    send(["cmd": .string("quit")])
    let exited = await awaitUntil(timeout: .seconds(5)) { self.process.isRunning == false }
    if !exited { process.terminate() }
    input?.closeFile()
  }
}
