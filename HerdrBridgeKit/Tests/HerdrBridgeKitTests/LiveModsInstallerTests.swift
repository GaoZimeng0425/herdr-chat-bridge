import Foundation
import Testing
@testable import HerdrBridgeKit

/// mods-live-channel 04 验收：真的 Claude Code CLI 对安装器的反应——首次安装、重复执行、原地更新、卸载无残留。
/// 配置目录用 `CLAUDE_CONFIG_DIR` 指到一个临时目录，不碰用户的 `~/.claude`。默认跳过，
/// `MODS_LIVE=1 swift test --filter LiveModsInstallerTests` 才跑（要本机装着 Claude Code）。
@Suite(.enabled(if: ProcessInfo.processInfo.environment["MODS_LIVE"] == "1"))
struct LiveModsInstallerTests {

  static let claude = NSHomeDirectory() + "/.bun/bin/claude"

  func list(_ env: [String: String]) async throws -> String {
    let result = try await ModsInstaller.run([Self.claude, "plugin", "list", "--json"], environment: env, timeout: .seconds(120))
    try #require(result.code == 0, "claude plugin list 退出码 \(result.code)：\(result.err)")
    return result.out
  }

  /// 目录下内容里提到我们的文件。
  func filesMentioningUs(_ dir: URL) -> [String] {
    guard let walker = FileManager.default.enumerator(atPath: dir.path) else { return [] }
    var found: [String] = []
    for case let relative as String in walker {
      var isDirectory: ObjCBool = false
      let path = dir.appendingPathComponent(relative).path
      guard !FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) || !isDirectory.boolValue,
            let text = try? String(contentsOf: URL(fileURLWithPath: path), encoding: .utf8),
            text.contains(ModsInstaller.marketplaceName)
      else { continue }
      found.append(relative)
    }
    return found
  }

  @Test func realClaudeCodeInstallsUpdatesAndUninstallsCleanly() async throws {
    guard FileManager.default.isExecutableFile(atPath: Self.claude) else {
      Issue.record("本机没有 \(Self.claude)")
      return
    }
    let s = try ModsInstallerTests.Sandbox()
    let env = ["CLAUDE_CONFIG_DIR": s.claudeDir.path]
    let installer = s.installer(environment: env, command: [Self.claude])
    var report: [String] = []
    defer { print("── 真机记录（LiveModsInstallerTests）──\n" + report.joined(separator: "\n")) }

    // 首次安装
    var started = Date()
    let first = try await installer.ensureInstalled()
    report.append("首次安装：\(first)，\(Int(Date().timeIntervalSince(started) * 1000)) 毫秒，\(s.cliCalls().count) 次 claude 调用")
    let listed = try await list(env)
    report.append("claude plugin list --json：\(listed.prefix(700))")
    #expect(listed.contains(ModsInstaller.pluginId), "Claude Code 自己的清单里没有它：\(listed)")
    #expect(installer.status().installed)
    let ours = filesMentioningUs(s.claudeDir).sorted()
    report.append("安装后配置目录里提到我们的文件：\(ours)")
    for name in ["settings.json", "plugins/known_marketplaces.json", "plugins/installed_plugins.json"] {
      report.append("  \(name)：\((try? String(contentsOf: s.claudeDir.appendingPathComponent(name), encoding: .utf8)) ?? "<没有>")")
    }

    // 重复执行不变
    let before = try s.stamps()
    let callsBefore = s.cliCalls().count
    let again = try await installer.ensureInstalled()
    #expect(again == .unchanged)
    #expect(try s.stamps() == before, "重复执行改写了文件")
    #expect(s.cliCalls().count == callsBefore, "重复执行又跑了 claude plugin …")

    // 原地更新（app 升级带了新版本）
    try s.shipNewerVersion("0.3.0", marker: "0.3.0 的改动")
    started = Date()
    let updated = try await installer.ensureInstalled()
    report.append("原地更新：\(updated)，\(Int(Date().timeIntervalSince(started) * 1000)) 毫秒")
    #expect(updated == .updated)
    #expect(installer.status().version == "0.3.0")
    #expect(installer.status().installed)

    // 卸载
    started = Date()
    try await installer.uninstall()
    report.append("卸载：\(Int(Date().timeIntervalSince(started) * 1000)) 毫秒")
    let after = try await list(env)
    #expect(!after.contains(ModsInstaller.pluginId), "卸载后 Claude Code 的清单里还有它：\(after)")
    let residue = filesMentioningUs(s.claudeDir).sorted()
    report.append("卸载后配置目录里还提到我们的文件：\(residue)")
    // Claude Code 自己在卸载时往它的全局状态文件里记一条「用户拒装过」（declinedPlugins）——那是它对运行中的
    // 会话也在随时改写的文件，安装器不手改；除此之外不许有任何残留
    #expect(residue == [".claude.json"], "卸载后 Claude Code 配置里留了东西：\(residue)")
    report.append("卸载后 .claude.json 里的 declinedPlugins：\(try declined(s))")
    #expect(!installer.status().installed)

    // 卸载之后装回去：那一条「拒装过」不许挡路
    started = Date()
    let back = try await installer.ensureInstalled()
    report.append("卸载后装回去：\(back)，\(Int(Date().timeIntervalSince(started) * 1000)) 毫秒；装回后 declinedPlugins：\(try declined(s))")
    let relisted = try await list(env)
    #expect(back == .installed)
    #expect(relisted.contains(ModsInstaller.pluginId), "装回去之后 Claude Code 的清单里没有它：\(relisted)")
    try await installer.uninstall()
  }

  func declined(_ s: ModsInstallerTests.Sandbox) throws -> String {
    let url = s.claudeDir.appendingPathComponent(".claude.json")
    guard let data = try? Data(contentsOf: url),
      let state = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return "<没有 .claude.json>" }
    return String(describing: state["declinedPlugins"] ?? "nil")
  }
}
