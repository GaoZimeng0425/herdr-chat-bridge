import Foundation
import Testing
@testable import HerdrBridgeKit

/// agent-adapters 10：opencode 插件的安装器——落进 opencode 界面插件的发现位置（全局配置目录下 `plugins/` 里自己的子目录）、
/// 界面入口 `tui.js` 与给服务端看的空壳 `index.js` 都要过语法检查、不碰用户的 opencode 配置、升级、卸载对称。
/// 假的 home 在沙箱里（`ProbeSandbox`，agent 是 opencode）；语法检查用本机真的 bun，没有 bun 的用例跳过。
@Suite
struct OpencodeInstallerTests {

  static let hasBun = JSRuntime.bun != nil
  /// 沙箱 home 里只放过用户自己的 opencode 配置时的样子。
  static let untouchedHome = [".config/opencode/opencode.json"]
  static let plugin = ".config/opencode/plugins/herdr-chat-bridge/"
  static let probeFiles = [
    ".config/opencode/opencode.json", plugin + "index.js", plugin + "probe.json", plugin + "tui.js",
  ]

  func bytes(_ url: URL) -> Data? { try? Data(contentsOf: url) }
  func text(_ url: URL) -> String { bytes(url).map { String(decoding: $0, as: UTF8.self) } ?? "" }

  func lines(_ sandbox: ProbeSandbox, _ needle: String) -> Int {
    sandbox.log.lines.filter { $0.contains(needle) }.count
  }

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

  /// 真安装器的落点（工厂方法里写死的那条路径）：opencode 的界面只扫全局配置目录下 `plugins/` 的子目录——装到别处它看不到。
  @Test func theRealInstallerTargetsTheDirectoryOpencodeScans() {
    let installer = ProbeInstaller.opencode(source: URL(fileURLWithPath: "/nonexistent"), runtime: "/nonexistent/bun")
    #expect(installer.destination.path == NSHomeDirectory() + "/.config/opencode/plugins/herdr-chat-bridge")
    #expect(installer.entryNames == ["index.js", "tui.js"])
  }

  /// 第一次装：打进 app 的每个文件原样落到 opencode 界面插件的发现位置里自己的子目录（界面入口 `tui.js`、服务端空壳 `index.js`、
  /// 清单 `probe.json`）；不碰用户的 opencode 配置文件。
  @Test(.enabled(if: hasBun)) func installLandsThePluginInOpencodesDiscoveryDir() async throws {
    let sandbox = try ProbeSandbox(agent: .opencode)
    let outcome = try await sandbox.installer.ensureInstalled()
    #expect(outcome == .installed)
    #expect(ProbeSandbox.files(in: sandbox.home) == Self.probeFiles)
    for file in ProbeAgent.opencode.files {
      let installed = bytes(sandbox.destination.appendingPathComponent(file))
      let bundled = bytes(sandbox.source.appendingPathComponent(file))
      #expect(installed == bundled, "\(file) 应与打进 app 的那份逐字节相同")
    }
    let status = sandbox.installer.status()
    #expect(status == ProbeInstaller.Status(installed: true, version: "0.1.0", filesStale: false, bundledVersion: "0.1.0"))
    #expect(
      text(sandbox.home.appendingPathComponent(".config/opencode/opencode.json"))
        == ProbeAgent.opencode.userConfig.content, "不写 opencode 的配置文件")
    #expect(lines(sandbox, "opencode 安装器：已装进 opencode（插件 0.1.0）") == 1, "\(sandbox.log.lines)")
  }

  // MARK: - 语法检查

  /// 两个入口脚本哪一个坏了都不落盘：界面入口坏了 opencode 的界面要报插件失败，服务端空壳坏了它的服务端要报加载失败。
  @Test(.enabled(if: hasBun), arguments: ["tui.js", "index.js"])
  func aBrokenEntryIsRefusedBeforeAnythingIsWritten(entry: String) async throws {
    let sandbox = try ProbeSandbox(agent: .opencode)
    let script = sandbox.source.appendingPathComponent(entry)
    try (text(script) + "\nexport default function ( { }\n").write(to: script, atomically: true, encoding: .utf8)

    await expectFailure("没过语法检查") { _ = try await sandbox.installer.ensureInstalled() }

    #expect(ProbeSandbox.files(in: sandbox.home) == Self.untouchedHome, "坏脚本不落盘")
    #expect(sandbox.installer.status().installed == false)
  }

  // MARK: - 升级

  /// 打进 app 的那份换了版本：落盘的文件原地更新。opencode 监听着插件目录，已开着的 opencode 不用重启——日志里这么说。
  @Test(.enabled(if: hasBun)) func aNewerBundledVersionIsUpdatedInPlace() async throws {
    let sandbox = try ProbeSandbox(agent: .opencode)
    _ = try await sandbox.installer.ensureInstalled()
    let manifest = sandbox.source.appendingPathComponent("probe.json")
    try text(manifest).replacingOccurrences(of: "0.1.0", with: "0.2.0")
      .write(to: manifest, atomically: true, encoding: .utf8)
    let script = sandbox.source.appendingPathComponent("tui.js")
    try ("// 0.2.0\n" + text(script)).write(to: script, atomically: true, encoding: .utf8)
    #expect(sandbox.installer.status().filesStale, "落盘的还是旧的")

    let outcome = try await sandbox.installer.ensureInstalled()

    #expect(outcome == .updated)
    #expect(sandbox.installer.status().version == "0.2.0")
    #expect(text(sandbox.destination.appendingPathComponent("tui.js")).hasPrefix("// 0.2.0\n"))
    #expect(lines(sandbox, "插件已更新到 0.2.0（已开着的 opencode 不用重启") == 1, "\(sandbox.log.lines)")
  }

  // MARK: - 卸载

  /// 卸载对称：插件文件、bridge 写的上报配置、因此空出来的 `plugins/` 目录都收走，用户的 opencode 配置不动；装得回去。
  @Test(.enabled(if: hasBun)) func uninstallTakesThePluginAndTheEmptyPluginsDirAway() async throws {
    let sandbox = try ProbeSandbox(agent: .opencode)
    _ = try await sandbox.installer.ensureInstalled()
    try ModsEndpointConfig(port: 43210, token: "0123456789abcdef0123456789abcdef")
      .write(to: sandbox.installer.endpointConfigURL)

    try await sandbox.installer.uninstall()

    #expect(ProbeSandbox.files(in: sandbox.home) == Self.untouchedHome, "回到安装前的样子")
    #expect(
      sandbox.installer.status()
        == ProbeInstaller.Status(installed: false, version: nil, filesStale: false, bundledVersion: "0.1.0"))
    #expect(lines(sandbox, "opencode 安装器：已从 opencode 卸载") == 1, "\(sandbox.log.lines)")
    let again = try await sandbox.installer.ensureInstalled()
    #expect(again == .installed)
  }

  /// `plugins/` 目录里别人的插件不碰（卸载后那个目录留着）。
  @Test(.enabled(if: hasBun)) func uninstallLeavesOtherPluginsAlone() async throws {
    let sandbox = try ProbeSandbox(agent: .opencode)
    _ = try await sandbox.installer.ensureInstalled()
    let other = sandbox.destination.deletingLastPathComponent().appendingPathComponent("someone-else/index.js")
    try FileManager.default.createDirectory(at: other.deletingLastPathComponent(), withIntermediateDirectories: true)
    try "export default { id: \"someone-else\", setup() {} };\n".write(to: other, atomically: true, encoding: .utf8)

    try await sandbox.installer.uninstall()

    #expect(ProbeSandbox.files(in: sandbox.home) == Self.untouchedHome + [".config/opencode/plugins/someone-else/index.js"])
  }
}
