import Foundation
import Testing
@testable import HerdrBridgeKit

/// agent-adapters 05：omp 探头的安装器——落盘位置、入口配置、升级、卸载对称、语法检查，加「卸载过就不再自动装」的开关。
/// 假的 home 在沙箱里（`ProbeSandbox`）；语法检查用本机真的 bun（omp 自己的运行时），没有 bun 的用例跳过。
@Suite
struct ProbeInstallerTests {

  static let hasBun = JSRuntime.bun != nil
  static let token = "0123456789abcdef0123456789abcdef"
  /// 沙箱 home 里只放过 omp 自己的配置文件时的样子。
  static let untouchedHome = [".omp/agent/config.yml"]
  static let probeFiles = [
    ".omp/agent/config.yml", ".omp/agent/extensions/herdr-chat-bridge/index.js",
    ".omp/agent/extensions/herdr-chat-bridge/probe.json",
  ]

  /// 目录下全部文件的修改时间（相对路径 → 时刻）。
  func stamps(_ dir: URL) throws -> [String: Date] {
    var result: [String: Date] = [:]
    for file in ProbeSandbox.files(in: dir) {
      let attributes = try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent(file).path)
      result[file] = attributes[.modificationDate] as? Date
    }
    return result
  }

  func bytes(_ url: URL) -> Data? { try? Data(contentsOf: url) }

  func text(_ url: URL) -> String {
    bytes(url).map { String(decoding: $0, as: UTF8.self) } ?? ""
  }

  func lines(_ sandbox: ProbeSandbox, _ needle: String) -> Int {
    sandbox.log.lines.filter { $0.contains(needle) }.count
  }

  /// `body` 该抛错，错里带着 `needle`。
  func expectFailure(_ needle: String, _ body: () async throws -> Void) async {
    do {
      try await body()
      Issue.record("应失败：\(needle)")
    } catch {
      let text = "\(error)"
      #expect(text.contains(needle), "失败原因该带着「\(needle)」，实际：\(text)")
    }
  }

  // MARK: - 落盘

  /// 第一次装：打进 app 的每个文件原样落到 omp 的扩展发现目录下自己的子目录里；不碰 omp 的配置文件。
  @Test(.enabled(if: hasBun)) func installLandsTheProbeInOmpsDiscoveryDir() async throws {
    let sandbox = try ProbeSandbox()
    let outcome = try await sandbox.installer.ensureInstalled()
    #expect(outcome == .installed)
    #expect(ProbeSandbox.files(in: sandbox.home) == Self.probeFiles)
    for file in ProbeSandbox.probeFiles {
      let installed = bytes(sandbox.destination.appendingPathComponent(file))
      let bundled = bytes(sandbox.source.appendingPathComponent(file))
      #expect(installed == bundled, "\(file) 应与打进 app 的那份逐字节相同")
    }
    let status = sandbox.installer.status()
    #expect(status == ProbeInstaller.Status(installed: true, version: "0.4.0", filesStale: false, bundledVersion: "0.4.0"))
    #expect(
      text(sandbox.ompAgentDir.appendingPathComponent("config.yml")) == "# 用户的 omp 配置\n", "不写 omp 的配置文件")
    #expect(lines(sandbox, "omp 安装器：已装进 omp（探头 0.4.0）") == 1, "\(sandbox.log.lines)")
  }

  /// 上报配置（入口地址与口令）是 bridge 起上报入口时写进探头目录的：写对、只给本用户读；安装器自己不写它、也不动它。
  @Test(.enabled(if: hasBun)) func theBridgeOwnsTheEndpointConfig() async throws {
    let sandbox = try ProbeSandbox()
    _ = try await sandbox.installer.ensureInstalled()
    #expect(bytes(sandbox.installer.endpointConfigURL) == nil, "安装器不写上报配置")

    try sandbox.writeEndpoint(port: 43210, token: Self.token)

    let config = try ModsEndpointConfig.read(from: sandbox.installer.endpointConfigURL)
    #expect(config == ModsEndpointConfig(port: 43210, token: Self.token))
    #expect(config.url == "http://127.0.0.1:43210/report")
    let attributes = try FileManager.default.attributesOfItem(atPath: sandbox.installer.endpointConfigURL.path)
    let mode = (attributes[.posixPermissions] as? NSNumber)?.intValue ?? 0
    #expect(mode & 0o777 == 0o600, "里面是口令：只给本用户读")

    // 再跑一次安装：bridge 写的这份不动
    let before = bytes(sandbox.installer.endpointConfigURL)
    let outcome = try await sandbox.installer.ensureInstalled()
    #expect(outcome == .unchanged)
    #expect(bytes(sandbox.installer.endpointConfigURL) == before)
  }

  /// 已经是最新：什么都不写（文件时间不变）。
  @Test(.enabled(if: hasBun)) func aSecondRunChangesNothing() async throws {
    let sandbox = try ProbeSandbox()
    _ = try await sandbox.installer.ensureInstalled()
    let before = try stamps(sandbox.destination)
    let outcome = try await sandbox.installer.ensureInstalled()
    #expect(outcome == .unchanged)
    let after = try stamps(sandbox.destination)
    #expect(after == before)
  }

  /// 打进 app 的那份换了版本：落盘的文件原地更新（已开着的 omp 会话重启后生效）。
  @Test(.enabled(if: hasBun)) func aNewerBundledVersionIsUpdatedInPlace() async throws {
    let sandbox = try ProbeSandbox()
    _ = try await sandbox.installer.ensureInstalled()
    let manifest = sandbox.source.appendingPathComponent("probe.json")
    try text(manifest).replacingOccurrences(of: "0.4.0", with: "0.5.0")
      .write(to: manifest, atomically: true, encoding: .utf8)
    let script = sandbox.source.appendingPathComponent("index.js")
    try ("// 0.5.0\n" + text(script)).write(to: script, atomically: true, encoding: .utf8)
    #expect(sandbox.installer.status().filesStale, "落盘的还是旧的")

    let outcome = try await sandbox.installer.ensureInstalled()

    #expect(outcome == .updated)
    let status = sandbox.installer.status()
    #expect(status == ProbeInstaller.Status(installed: true, version: "0.5.0", filesStale: false, bundledVersion: "0.5.0"))
    #expect(text(sandbox.destination.appendingPathComponent("index.js")).hasPrefix("// 0.5.0\n"))
    #expect(lines(sandbox, "探头已更新到 0.5.0") == 1, "\(sandbox.log.lines)")
  }

  /// 语法检查：坏了的脚本一个字节都不落盘，原因如实报出来。
  @Test(.enabled(if: hasBun)) func aBrokenScriptIsRefusedBeforeAnythingIsWritten() async throws {
    let sandbox = try ProbeSandbox()
    let script = sandbox.source.appendingPathComponent("index.js")
    try (text(script) + "\nexport default function (pi) { pi.on( , }\n")
      .write(to: script, atomically: true, encoding: .utf8)

    await expectFailure("没过语法检查") { _ = try await sandbox.installer.ensureInstalled() }

    #expect(ProbeSandbox.files(in: sandbox.home) == Self.untouchedHome, "坏脚本不落盘")
    #expect(sandbox.installer.status().installed == false)
  }

  /// 找不到运行时（没装 bun 也就没装 omp）：报错，不静默、不落盘。
  @Test func aMissingRuntimeIsReportedNotSwallowed() async throws {
    let sandbox = try ProbeSandbox()
    let installer = ProbeInstaller(
      kind: "omp", source: sandbox.source, destination: sandbox.destination, runtime: "/nonexistent/bun")

    await expectFailure("找不到 agent 的运行时") { _ = try await installer.ensureInstalled() }

    #expect(ProbeSandbox.files(in: sandbox.home) == Self.untouchedHome)
  }

  // MARK: - 卸载

  /// 卸载对称：探头的文件、bridge 写的上报配置、因此空出来的目录都收走，回到安装前的样子；装得回去。
  @Test(.enabled(if: hasBun)) func uninstallTakesTheProbeTheEndpointConfigAndTheEmptyDirsAway() async throws {
    let sandbox = try ProbeSandbox()
    _ = try await sandbox.installer.ensureInstalled()
    try sandbox.writeEndpoint(port: 43210, token: Self.token)

    try await sandbox.installer.uninstall()

    #expect(ProbeSandbox.files(in: sandbox.home) == Self.untouchedHome, "回到安装前的样子")
    #expect(
      sandbox.installer.status() == ProbeInstaller.Status(installed: false, version: nil, filesStale: false, bundledVersion: "0.4.0"))
    #expect(lines(sandbox, "omp 安装器：已从 omp 卸载") == 1, "\(sandbox.log.lines)")
    let again = try await sandbox.installer.ensureInstalled()
    #expect(again == .installed)
  }

  /// 扩展目录里别人的扩展不碰。
  @Test(.enabled(if: hasBun)) func uninstallLeavesNeighbouringExtensionsAlone() async throws {
    let sandbox = try ProbeSandbox()
    _ = try await sandbox.installer.ensureInstalled()
    let other = sandbox.destination.deletingLastPathComponent().appendingPathComponent("other-extension.js")
    try "export default function () {};\n".write(to: other, atomically: true, encoding: .utf8)

    try await sandbox.installer.uninstall()

    #expect(
      ProbeSandbox.files(in: sandbox.home) == [".omp/agent/config.yml", ".omp/agent/extensions/other-extension.js"])
  }

  // MARK: - 自动装的开关

  /// 卸载过就不再自动装；各家各记各的，Mods 沿用它一直在用的键。
  @Test func autoInstallIsOffOnceUninstalledAndSeparatePerAgent() throws {
    // 名字用绝对路径，落在本检出的 .build/tmp：普通名字固定写进 ~/Library/Preferences，
    // 而 removePersistentDomain 只清空内容，空 plist 会永久留在那里。
    let tmp = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .appendingPathComponent("../../.build/tmp").standardizedFileURL
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    let suite = tmp.appendingPathComponent("probe-auto-install-\(UUID().uuidString)").path
    let defaults = UserDefaults(suiteName: suite)!
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(atPath: suite + ".plist")
    }
    #expect(ProbeAutoInstall.isEnabled("omp", defaults: defaults), "没设过 = 开")

    ProbeAutoInstall.setEnabled(false, for: "omp", defaults: defaults)

    #expect(!ProbeAutoInstall.isEnabled("omp", defaults: defaults), "卸载过就不再自动装")
    #expect(ProbeAutoInstall.isEnabled("claude-code", defaults: defaults), "各家各记各的")
    #expect(defaults.object(forKey: "modsAutoInstall") == nil, "omp 的开关不动 Mods 的键")
    ProbeAutoInstall.setEnabled(false, for: "claude-code", defaults: defaults)
    #expect(defaults.object(forKey: "modsAutoInstall") as? Bool == false, "Mods 沿用它一直在用的键（老设置不丢）")
  }
}
