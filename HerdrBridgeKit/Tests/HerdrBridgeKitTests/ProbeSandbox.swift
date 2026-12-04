import Foundation
@testable import HerdrBridgeKit

/// 本机的 JS 运行时：bun（omp 自己就跑在它上面）。按固定位置找；都没有 = nil，依赖它的用例跳过。
enum JSRuntime {
  static let bun: String? = [
    "/opt/homebrew/bin/bun", NSHomeDirectory() + "/.bun/bin/bun", "/usr/local/bin/bun",
  ].first { FileManager.default.isExecutableFile(atPath: $0) }
}

/// omp 探头用例的沙箱（agent-adapters 05）：假的 home（`~/.omp/agent/` 在里面）、打进 app 的那份探头（仓里的副本，可以改）、
/// 给探头用的假的宿主包 `@oh-my-pi/pi-utils`（真 omp 把这个导入改道到它自带的那份；这里放一份假的让它解析得到）、
/// 公用的日志盒。
final class ProbeSandbox: @unchecked Sendable {

  static let testsDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
  static let harness = testsDir.appendingPathComponent("Fixtures/omp_probe_harness.mjs")
  static let repoProbe = URL(
    fileURLWithPath: "/" + URL(fileURLWithPath: #filePath).pathComponents
      .dropFirst().prefix(while: { $0 != "HerdrBridgeKit" }).joined(separator: "/") + "/probes/omp")
  /// 探头自己的文件（打进 app 的那几份）。
  static let probeFiles = ["index.js", "probe.json"]

  let root = FileManager.default.temporaryDirectory.appendingPathComponent("probe-sandbox-\(UUID().uuidString)")
  let log = LogBox()
  private var harnessCount = 0

  var source: URL { root.appendingPathComponent("bundled/omp") }
  var home: URL { root.appendingPathComponent("home") }
  var ompAgentDir: URL { home.appendingPathComponent(".omp/agent") }
  var destination: URL { ompAgentDir.appendingPathComponent("extensions/\(ProbeInstaller.probeName)") }
  var installer: ProbeInstaller {
    ProbeInstaller(
      kind: "omp", source: source, destination: destination, runtime: JSRuntime.bun ?? "/nonexistent/bun",
      log: { [log] in log.record($0) })
  }

  init() throws {
    let fm = FileManager.default
    try fm.createDirectory(at: source, withIntermediateDirectories: true)
    for file in Self.probeFiles {
      try fm.copyItem(at: Self.repoProbe.appendingPathComponent(file), to: source.appendingPathComponent(file))
    }
    // omp 的配置文件原样放一份：安装器不许碰它
    try fm.createDirectory(at: ompAgentDir, withIntermediateDirectories: true)
    try "# 用户的 omp 配置\n".write(
      to: ompAgentDir.appendingPathComponent("config.yml"), atomically: true, encoding: .utf8)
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

  /// 起实验台：把装好的探头当 omp 那样加载、用假的 pi 驱动。
  func makeHarness() throws -> Harness {
    harnessCount += 1
    return try Harness(
      bun: JSRuntime.bun ?? "", script: Self.harness, probeDir: destination,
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
