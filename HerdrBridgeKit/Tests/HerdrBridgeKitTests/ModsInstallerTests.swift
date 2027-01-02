import Foundation
import Testing
@testable import HerdrBridgeKit

/// mods-live-channel 04：Mods 安装器——把打进 app 的 Mods 装进 Claude Code（本地 marketplace + 插件安装），幂等、
/// 可更新、可对称卸载。Claude Code 用假 claude（`Fixtures/fake_claude.py`）代替：登记文件的位置与写法照票 00 实测。
@Suite
struct ModsInstallerTests {

  static let fakeClaude = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures/fake_claude.py").path
  static let repoMods = URL(fileURLWithPath: #filePath).pathComponents
    .prefix(while: { $0 != "HerdrBridgeKit" })
    .joined(separator: "/") + "/mods/herdr-chat-bridge"
  /// 仓里这份 Mods 的全部文件（Claude Code 加载时往插件目录里写的类型声明不算）。
  static let modsFiles = [".claude-plugin/plugin.json", "hooks/hooks.json", "hooks/register.js"]
  static let id = ModsInstaller.pluginId
  static let market = ModsInstaller.marketplaceName

  /// 一次测试的沙箱：假的 `~/.claude`、假的 bridge 配置目录、打进 app 的那份 Mods（仓里的副本，可以改）、调用记录。
  final class Sandbox: @unchecked Sendable {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("mods-installer-\(UUID().uuidString)")
    var claudeDir: URL { root.appendingPathComponent("claude") }
    var location: ModsLocation {
      ModsLocation(root: root.appendingPathComponent("bridge/mods"), tokenURL: root.appendingPathComponent("bridge/mods-token"))
    }
    var source: URL { root.appendingPathComponent("bundled/herdr-chat-bridge") }
    var calls: URL { root.appendingPathComponent("calls.jsonl") }
    private let lock = NSLock()
    private var logged: [String] = []

    var settings: URL { claudeDir.appendingPathComponent("settings.json") }
    var known: URL { claudeDir.appendingPathComponent("plugins/known_marketplaces.json") }
    var installed: URL { claudeDir.appendingPathComponent("plugins/installed_plugins.json") }
    var cache: URL { claudeDir.appendingPathComponent("plugins/cache/\(ModsInstaller.marketplaceName)") }
    var pluginDir: URL { location.pluginDir }
    var marketplaceFile: URL { location.root.appendingPathComponent(".claude-plugin/marketplace.json") }

    init() throws {
      let fm = FileManager.default
      try fm.createDirectory(at: claudeDir, withIntermediateDirectories: true)
      try fm.createDirectory(at: root.appendingPathComponent("bridge"), withIntermediateDirectories: true)
      for file in ModsInstallerTests.modsFiles {
        let to = source.appendingPathComponent(file)
        try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: URL(fileURLWithPath: ModsInstallerTests.repoMods + "/" + file), to: to)
      }
      fm.createFile(atPath: calls.path, contents: nil)
    }

    func installer(environment extra: [String: String] = [:], command: [String]? = nil) -> ModsInstaller {
      var environment = ["FAKE_CLAUDE_DIR": claudeDir.path, "FAKE_CLAUDE_CALLS": calls.path]
      for (key, value) in extra { environment[key] = value }
      let lock = self.lock
      return ModsInstaller(
        location: location, source: source, claudeCommand: command ?? ["/usr/bin/python3", ModsInstallerTests.fakeClaude],
        claudeDir: claudeDir, environment: environment,
        log: { line in self.record(line) })
    }

    /// 假 claude 被调过的参数（每次一行）。
    func callsMade() -> [[String]] {
      let text = (try? String(contentsOf: calls, encoding: .utf8)) ?? ""
      return text.split(separator: "\n").compactMap { line in
        (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String]
      }
    }

    func cliCalls() -> [[String]] { callsMade().filter { $0.first == "plugin" } }

    private func record(_ line: String) {
      lock.lock()
      logged.append(line)
      lock.unlock()
    }

    func logLines() -> [String] {
      lock.lock()
      defer { lock.unlock() }
      return logged
    }

    func json(_ url: URL) -> HcJSON? {
      guard let data = try? Data(contentsOf: url) else { return nil }
      return HcJSON.parse(data)
    }

    func bytes(_ url: URL) -> Data? { try? Data(contentsOf: url) }

    /// 沙箱里全部文件的相对路径 → 修改时间（假 claude 的调用记录除外：每次调用都会写它）。
    /// 按相对路径记：临时目录经符号链接到达，枚举器交回的是解析后的路径。
    func stamps() throws -> [String: Date] {
      var result: [String: Date] = [:]
      let fm = FileManager.default
      guard let walker = fm.enumerator(atPath: root.path) else { return result }
      for case let relative as String in walker {
        var isDirectory: ObjCBool = false
        let path = root.appendingPathComponent(relative).path
        guard fm.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue, relative != "calls.jsonl"
        else { continue }
        result[relative] = try fm.attributesOfItem(atPath: path)[.modificationDate] as? Date
      }
      return result
    }

    /// 把「打进 app 的那份」换成新版本：plugin.json 的版本号改掉、脚本开头多一行注释（脚本得还是一份合法的 Mods，
    /// 否则官方校验会把更新拦下来）。
    func shipNewerVersion(_ version: String, marker: String) throws {
      let manifest = source.appendingPathComponent(".claude-plugin/plugin.json")
      var json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as? [String: Any])
      json["version"] = version
      try JSONSerialization.data(withJSONObject: json).write(to: manifest, options: .atomic)
      let script = source.appendingPathComponent("hooks/register.js")
      let body = try String(contentsOf: script, encoding: .utf8)
      try ("// \(marker)\n" + body).write(to: script, atomically: true, encoding: .utf8)
    }
  }

  func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String = "", sourceLine: Int = #line) {
    #expect(
      actual == expected, "\(message)实际：\(actual)\n期望：\(expected)",
      sourceLocation: SourceLocation(fileID: #fileID, filePath: #filePath, line: sourceLine, column: 1))
  }

  /// 这一份文件与「打进 app 的那份」逐字节相同。
  func expectInstalledFilesMatch(_ sandbox: Sandbox, sourceLine: Int = #line) {
    for file in Self.modsFiles {
      let actual = sandbox.bytes(sandbox.pluginDir.appendingPathComponent(file)).map { String(decoding: $0, as: UTF8.self) }
      let expected = sandbox.bytes(sandbox.source.appendingPathComponent(file)).map { String(decoding: $0, as: UTF8.self) }
      #expect(
        actual == expected && expected != nil, "\(file) 的内容与打进 app 的那份不同",
        sourceLocation: SourceLocation(fileID: #fileID, filePath: #filePath, line: sourceLine, column: 1))
    }
  }

  // MARK: - 首次安装

  @Test func firstInstallRegistersTheMarketplaceAndThePlugin() async throws {
    let s = try Sandbox()
    let outcome = try await s.installer().ensureInstalled()
    expectEqual(outcome, .installed)
    // Claude Code 的三处登记
    expectEqual(s.json(s.installed)?["plugins"]?[Self.id]?["version"]?.string, "0.15.0")
    expectEqual(s.json(s.known)?[Self.market]?["source"]?.string, s.location.root.path)
    expectEqual(s.json(s.settings)?["enabledPlugins"]?[Self.id]?.bool, true)
    expectEqual(s.json(s.settings)?["extraKnownMarketplaces"]?[Self.market]?.bool, true)
    // 安装时 Claude Code 在 cache 里放的那份副本
    var isDirectory: ObjCBool = false
    #expect(FileManager.default.fileExists(atPath: s.cache.path, isDirectory: &isDirectory) && isDirectory.boolValue)
    // marketplace 目录：清单 + Mods 文件（原地加载的就是这一份）
    let manifest = try #require(s.json(s.marketplaceFile))
    expectEqual(manifest["name"]?.string, Self.market)
    expectEqual(manifest["plugins"]?.array?.first?["source"]?.string, "./plugins/\(ModsLocation.pluginName)")
    expectInstalledFilesMatch(s)
    // 调用次序：查版本 → 校验 → 加 marketplace → 安装
    expectEqual(s.cliCalls().map { $0.prefix(2).joined(separator: " ") }, ["plugin validate", "plugin marketplace", "plugin install"])
  }

  @Test func secondRunChangesNothing() async throws {
    let s = try Sandbox()
    let installer = s.installer()
    _ = try await installer.ensureInstalled()
    let before = try s.stamps()
    let callsBefore = s.callsMade().count

    expectEqual(try await installer.ensureInstalled(), .unchanged)

    expectEqual(try s.stamps().count, before.count)
    for (path, date) in before {
      #expect(try s.stamps()[path] == date, "\(path) 被重写了", sourceLocation: SourceLocation(fileID: #fileID, filePath: #filePath, line: #line, column: 1))
    }
    // 只查了一次版本，没有再校验、再加 marketplace、再安装
    let added = Array(s.callsMade().dropFirst(callsBefore))
    expectEqual(added, [["--version"]])
  }

  /// app 升级带了新版本的 Mods：原地更新文件（Mods 是原地加载的，新开的会话立刻生效），不用重新安装。
  @Test func newerBundledFilesAreWrittenInPlaceWithoutReinstalling() async throws {
    let s = try Sandbox()
    let installer = s.installer()
    _ = try await installer.ensureInstalled()
    let callsBefore = s.cliCalls().count
    try s.shipNewerVersion("0.3.0", marker: "0.3.0 的改动")
    expectEqual(installer.status().filesStale, true)

    expectEqual(try await installer.ensureInstalled(), .updated)

    expectInstalledFilesMatch(s)
    expectEqual(installer.status().version, "0.3.0")
    expectEqual(installer.status().filesStale, false)
    // 更新 = 校验一次；登记没动，没有 add / install
    let added = Array(s.cliCalls().dropFirst(callsBefore)).map { $0.prefix(2).joined(separator: " ") }
    expectEqual(added, ["plugin validate"])
    expectEqual(installer.status().installed, true)
  }

  /// 插件目录里还有别人写的文件：bridge 写的 endpoint.json、Claude Code 加载时写的类型声明。更新与卸载都不碰前者。
  @Test func filesOthersWriteIntoThePluginDirAreLeftAlone() async throws {
    let s = try Sandbox()
    let fm = FileManager.default
    try fm.createDirectory(at: s.pluginDir.appendingPathComponent(".claude-plugin/types"), withIntermediateDirectories: true)
    let endpoint = s.pluginDir.appendingPathComponent("endpoint.json")
    let types = s.pluginDir.appendingPathComponent(".claude-plugin/types/index.d.ts")
    let tsconfig = s.pluginDir.appendingPathComponent("tsconfig.json")
    try Data("{\"v\":1,\"url\":\"http://127.0.0.1:1/report\",\"token\":\"SECRET-TOKEN-7f3a\"}\n".utf8).write(to: endpoint)
    try Data("export {};\n".utf8).write(to: types)
    try Data("{}\n".utf8).write(to: tsconfig)
    let endpointBefore = try fm.attributesOfItem(atPath: endpoint.path)[.modificationDate]

    let installer = s.installer()
    _ = try await installer.ensureInstalled()
    try s.shipNewerVersion("0.3.0", marker: "0.3.0 的改动")
    _ = try await installer.ensureInstalled()
    expectEqual(try fm.attributesOfItem(atPath: endpoint.path)[.modificationDate] as? Date, endpointBefore as? Date)
    #expect(s.bytes(types) == Data("export {};\n".utf8))
    #expect(s.bytes(tsconfig) == Data("{}\n".utf8))
    expectInstalledFilesMatch(s)

    try await installer.uninstall()
    // bridge 写的配置留着（它每次启动都会重写）；安装器自己的文件与 Claude Code 的类型声明都收走
    #expect(s.bytes(endpoint) != nil, "endpoint.json 是 bridge 的，不该被卸载器删掉")
    #expect(!fm.fileExists(atPath: types.path), "插件目录里的 Claude Code 生成物随目录一起收走")
    #expect(!fm.fileExists(atPath: s.pluginDir.appendingPathComponent("hooks").path))
    #expect(!fm.fileExists(atPath: s.marketplaceFile.path))
  }

  // MARK: - 卸载

  /// 之前没有任何插件登记：卸载后这三份登记文件都不该留（安装时是 Claude Code 新建的），cache 里的副本也收走。
  @Test func uninstallLeavesNoTraceWhenThereWasNothingBefore() async throws {
    let s = try Sandbox()
    let installer = s.installer()
    _ = try await installer.ensureInstalled()
    #expect(FileManager.default.fileExists(atPath: s.cache.path))

    try await installer.uninstall()

    let fm = FileManager.default
    #expect(!fm.fileExists(atPath: s.installed.path), "installed_plugins.json 是安装时新建的，卸载后不该留")
    #expect(!fm.fileExists(atPath: s.known.path), "known_marketplaces.json 是安装时新建的，卸载后不该留")
    #expect(!fm.fileExists(atPath: s.settings.path), "settings.json 是安装时新建的，卸载后不该留")
    #expect(!fm.fileExists(atPath: s.cache.path), "cache 里的副本 Claude Code 不当场删，卸载器要自己收走")
    expectEqual(installer.status().installed, false)
    expectEqual(installer.status().version, nil)
  }

  /// 原本就有 settings.json（别的设置在用）：卸载后与安装前逐字节相同，哪怕 CLI 留下了我们那一条。
  @Test func uninstallRestoresTheSettingsByteForByteEvenIfTheCliLeavesAKeyBehind() async throws {
    let s = try Sandbox()
    let original = Data("{\n  \"model\": \"opus\"\n}\n".utf8)
    try original.write(to: s.settings)
    let installer = s.installer(environment: ["FAKE_CLAUDE_LEAVE_RESIDUE": "1"])
    _ = try await installer.ensureInstalled()
    #expect(s.json(s.settings)?["extraKnownMarketplaces"]?[Self.market]?.bool == true)

    try await installer.uninstall()

    expectEqual(s.bytes(s.settings), original)
    #expect(s.json(s.settings)?["enabledPlugins"] == nil)
  }

  /// Claude Code 卸载时在它的全局状态文件（`.claude.json`）的 `declinedPlugins` 里记一条；卸载器把这一条去掉，
  /// 文件其余部分逐字节不变（键的顺序、缩进、权限都是 Claude Code 自己的）。
  @Test func uninstallAlsoForgetsTheDeclineClaudeCodeRecords() async throws {
    let s = try Sandbox()
    let state = s.claudeDir.appendingPathComponent(".claude.json")
    // 与假 claude（Python json.dump indent=2）写出来的格式一致，好逐字节比
    let original = Data("{\n  \"numStartups\": 3,\n  \"declinedPlugins\": [\n    \"other@x\"\n  ],\n  \"theme\": \"dark\"\n}\n".utf8)
    try original.write(to: state)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: state.path)
    let installer = s.installer()
    _ = try await installer.ensureInstalled()

    try await installer.uninstall()

    expectEqual(s.bytes(state), original)
    #expect(try FileManager.default.attributesOfItem(atPath: state.path)[.posixPermissions] as? Int == 0o600)
  }

  /// 只在原文里去掉那一个元素：单行、多行、只剩它一个、根本没有它，各自的结果。
  @Test func declineIsRemovedFromTheTextWithoutTouchingAnythingElse() {
    let id = "\"\(Self.id)\""
    expectEqual(
      ModsInstaller.removingDecline(from: "{\"a\": 1, \"declinedPlugins\": [\"x@y\", \(id)], \"b\": [2]}"),
      "{\"a\": 1, \"declinedPlugins\": [\"x@y\"], \"b\": [2]}")
    expectEqual(
      ModsInstaller.removingDecline(from: "{\n  \"declinedPlugins\": [\n    \(id),\n    \"x@y\"\n  ]\n}\n"),
      "{\n  \"declinedPlugins\": [\n    \"x@y\"\n  ]\n}\n")
    expectEqual(
      ModsInstaller.removingDecline(from: "{\n  \"declinedPlugins\": [\n    \(id)\n  ],\n  \"z\": 0\n}"),
      "{\n  \"declinedPlugins\": [],\n  \"z\": 0\n}")
    expectEqual(
      ModsInstaller.removingDecline(from: "{\"declinedPlugins\": [\"a@b\", \(id), \"c@d\"]}"),
      "{\"declinedPlugins\": [\"a@b\", \"c@d\"]}")
    expectEqual(ModsInstaller.removingDecline(from: "{\"declinedPlugins\": [\"x@y\"]}"), nil)
    expectEqual(ModsInstaller.removingDecline(from: "{\"other\": [\(id)]}"), nil)
  }

  @Test func uninstallWhenNotInstalledOnlySweepsOurOwnFiles() async throws {
    let s = try Sandbox()
    let original = Data("{\"model\": \"opus\"}\n".utf8)
    try original.write(to: s.settings)
    try FileManager.default.createDirectory(at: s.marketplaceFile.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("{}\n".utf8).write(to: s.marketplaceFile)

    try await s.installer().uninstall()

    expectEqual(s.bytes(s.settings), original)
    #expect(!FileManager.default.fileExists(atPath: s.marketplaceFile.path))
    // 没装过就不去惊动 Claude Code
    expectEqual(s.cliCalls(), [])
  }

  // MARK: - 报错，不静默

  @Test func unwritableTargetIsReportedAndNothingIsRegistered() async throws {
    let s = try Sandbox()
    let bridge = s.root.appendingPathComponent("bridge")
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: bridge.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: bridge.path) }

    await #expect(throws: ModsInstaller.Failure.self) {
      _ = try await s.installer().ensureInstalled()
    }
    // 先落盘再惊动 Claude Code：落不下去就不该校验、登记
    expectEqual(s.cliCalls(), [])
    #expect(s.json(s.installed) == nil)
  }

  @Test func tooOldClaudeCodeIsReportedBeforeAnythingIsWritten() async throws {
    let s = try Sandbox()
    let installer = s.installer(environment: ["FAKE_CLAUDE_VERSION": "2.1.286"])

    let failure = await #expect(throws: ModsInstaller.Failure.self) { _ = try await installer.ensureInstalled() }

    let text = String(describing: failure)
    #expect(text.contains("2.1.286") && text.contains(ModsInstaller.minimumClaudeVersion), "\(text)")
    expectEqual(s.callsMade(), [["--version"]])
    #expect(!FileManager.default.fileExists(atPath: s.location.root.path))
  }

  @Test func missingClaudeBinaryIsReported() async throws {
    let s = try Sandbox()
    let installer = s.installer(command: ["/nonexistent/claude"])

    let failure = await #expect(throws: ModsInstaller.Failure.self) { _ = try await installer.ensureInstalled() }

    #expect(String(describing: failure).contains("/nonexistent/claude"), "\(failure)")
    #expect(!FileManager.default.fileExists(atPath: s.location.root.path))
  }

  /// 生成的 marketplace 过不了官方校验：到此为止，不去登记；错误原样带给菜单。
  @Test func failedValidationStopsBeforeRegistering() async throws {
    let s = try Sandbox()
    let installer = s.installer(environment: ["FAKE_CLAUDE_FAIL": "validate"])

    let failure = await #expect(throws: ModsInstaller.Failure.self) { _ = try await installer.ensureInstalled() }

    #expect(String(describing: failure).contains("校验"), "\(failure)")
    #expect(s.cliCalls().map { $0.prefix(2).joined(separator: " ") } == ["plugin validate"], "\(s.cliCalls())")
    #expect(s.json(s.installed) == nil && s.json(s.known) == nil)
  }

  /// 安装那一步失败（比如用户拒绝、磁盘满）：报错；下一次启动接着把它装完，不重复加 marketplace。
  @Test func failedInstallIsReportedAndFinishedOnTheNextRun() async throws {
    let s = try Sandbox()
    let failing = s.installer(environment: ["FAKE_CLAUDE_FAIL": "install"])
    let failure = await #expect(throws: ModsInstaller.Failure.self) { _ = try await failing.ensureInstalled() }
    #expect(String(describing: failure).contains("simulated failure at install"), "\(failure)")
    #expect(s.json(s.installed)?["plugins"]?[Self.id] == nil)

    expectEqual(try await s.installer().ensureInstalled(), .installed)
    // 按子命令名数（别用子串：沙箱路径里就带着 mods-installer）
    let subcommands = s.cliCalls().filter { $0.count > 2 }.map { "\($0[1]) \($0[2])" }
    expectEqual(subcommands.filter { $0 == "marketplace add" }.count, 1, "marketplace 只加一次")
    expectEqual(s.cliCalls().filter { $0.count > 1 && $0[1] == "install" }.count, 2, "install 跑了两次（第一次失败）")
    expectEqual(s.installer().status().installed, true)
  }

  @Test func failedUninstallIsReported() async throws {
    let s = try Sandbox()
    let installer = s.installer()
    _ = try await installer.ensureInstalled()

    let failure = await #expect(throws: ModsInstaller.Failure.self) {
      try await s.installer(environment: ["FAKE_CLAUDE_FAIL": "uninstall"]).uninstall()
    }

    #expect(String(describing: failure).contains("simulated failure at uninstall"), "\(failure)")
  }

  // MARK: - 备份与口令

  /// 第一次动 Claude Code 的登记之前，三份登记文件各留一份安装前的样子（没有的记成空文件），只给本用户读。
  @Test func pristineCopiesAreTakenBeforeTheFirstInstallAndArePrivate() async throws {
    let s = try Sandbox()
    let original = Data("{\n  \"model\": \"opus\"\n}\n".utf8)
    try original.write(to: s.settings)
    let installer = s.installer()

    _ = try await installer.ensureInstalled()

    let backup = installer.backupDir
    let fm = FileManager.default
    expectEqual(try Data(contentsOf: backup.appendingPathComponent("settings.json")), original)
    for name in ["known_marketplaces.json", "installed_plugins.json"] {
      let url = backup.appendingPathComponent(name)
      #expect(try Data(contentsOf: url).isEmpty, "\(name) 安装前不存在，应记成空文件")
      #expect(try fm.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int == 0o600, "\(name)")
    }
    expectEqual(installer.status().installed, true)
    try await installer.uninstall()
    #expect(!fm.fileExists(atPath: backup.path), "卸载干净之后备份不再需要")
  }

  /// 日志里不出现口令：安装、更新、卸载全程的日志与假 claude 的调用记录里都找不到它。
  @Test func logsNeverContainTheToken() async throws {
    let s = try Sandbox()
    let secret = "SECRET-TOKEN-7f3a9c"
    try FileManager.default.createDirectory(at: s.pluginDir, withIntermediateDirectories: true)
    try Data("{\"v\":1,\"url\":\"http://127.0.0.1:1/report\",\"token\":\"\(secret)\"}\n".utf8)
      .write(to: s.pluginDir.appendingPathComponent("endpoint.json"))
    let installer = s.installer()
    _ = try await installer.ensureInstalled()
    try s.shipNewerVersion("0.3.0", marker: "0.3.0 的改动")
    _ = try await installer.ensureInstalled()
    try await installer.uninstall()

    #expect(!s.logLines().isEmpty, "全程该有日志")
    #expect(s.logLines().allSatisfy { !$0.contains(secret) }, "日志里出现了口令：\(s.logLines())")
    #expect(!s.callsMade().flatMap { $0 }.contains { $0.contains(secret) }, "口令不该经命令行参数传给任何进程")
  }

  // MARK: - 版本与登记文件的边界

  /// 三段与四段的版本号放在同一个量级上比：「2.1.100.0」低于「2.1.287」，「2.1.287.1」不低于。
  @Test func versionsOfDifferentLengthCompareByTheirParts() {
    let minimum = ModsInstaller.versionNumber("2.1.287")
    #expect(ModsInstaller.versionNumber("2.1.100.0")! < minimum!)
    #expect(ModsInstaller.versionNumber("2.1.287.1")! >= minimum!)
    #expect(ModsInstaller.versionNumber("2.2")! > minimum!)
    #expect(ModsInstaller.versionNumber("2.1.287") == ModsInstaller.versionNumber("2.1.287.0"))
  }

  @Test func fourPartVersionBelowTheMinimumIsReported() async throws {
    let s = try Sandbox()
    let installer = s.installer(environment: ["FAKE_CLAUDE_VERSION": "2.1.100.0"])

    await #expect(throws: ModsInstaller.Failure.self) { _ = try await installer.ensureInstalled() }

    expectEqual(s.callsMade(), [["--version"]])
  }

  /// 三份登记文件哪一份坏了（不是合法 JSON）：都报错，不交给 CLI 去改写它。
  @Test(arguments: ["settings.json", "plugins/known_marketplaces.json", "plugins/installed_plugins.json"])
  func corruptRegistryIsReportedBeforeTheCliTouchesIt(_ relative: String) async throws {
    let s = try Sandbox()
    let target = s.claudeDir.appendingPathComponent(relative)
    try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
    let garbage = Data("{ not json".utf8)
    try garbage.write(to: target)

    let failure = await #expect(throws: ModsInstaller.Failure.self) { _ = try await s.installer().ensureInstalled() }

    let name = target.lastPathComponent
    #expect(String(describing: failure).contains(name), "\(String(describing: failure))")
    #expect(!s.cliCalls().contains { $0.count > 1 && ($0[1] == "install" || $0[1] == "marketplace") }, "\(s.cliCalls())")
    expectEqual(s.bytes(target), garbage)
  }

  /// 登记文件在、却读不了（权限）：报错，不当成「原本没有」去备份、去登记。
  @Test func unreadableRegistryIsNotMistakenForAMissingOne() async throws {
    let s = try Sandbox()
    try Data("{\"model\": \"opus\"}\n".utf8).write(to: s.settings)
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: s.settings.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: s.settings.path) }
    let installer = s.installer()

    let failure = await #expect(throws: ModsInstaller.Failure.self) { _ = try await installer.ensureInstalled() }

    #expect(String(describing: failure).contains("settings.json"), "\(String(describing: failure))")
    #expect(!FileManager.default.fileExists(atPath: installer.backupDir.appendingPathComponent("settings.json").path))
    #expect(!s.cliCalls().contains { $0.count > 1 && $0[1] == "install" }, "\(s.cliCalls())")
  }

  // MARK: - 状态

  @Test func statusTellsWhetherInstalledAndWhichVersion() throws {
    let s = try Sandbox()
    let installer = s.installer()
    expectEqual(installer.status(), ModsInstaller.Status(installed: false, version: nil, filesStale: false, bundledVersion: "0.15.0"))
    // 登记里有、文件却落后了（上一次启动没更新完）
    try FileManager.default.createDirectory(at: s.installed.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("{\"plugins\":{\"\(Self.id)\":{\"version\":\"0.1.0\"}}}".utf8).write(to: s.installed)
    expectEqual(installer.status(), ModsInstaller.Status(installed: true, version: nil, filesStale: true, bundledVersion: "0.15.0"))
  }

  /// 生成出来的 marketplace 目录过得了官方的 `claude plugin validate`（本机没装 Claude Code 就跳过）。
  @Test(.enabled(if: ModsInstallerTests.realClaude != nil))
  func generatedMarketplacePassesTheOfficialValidate() async throws {
    let claude = try #require(Self.realClaude)
    let s = try Sandbox()
    let installer = s.installer(command: [claude])
    _ = try await installer.materialize()
    let result = try await ModsInstaller.run(
      [claude, "plugin", "validate", s.location.root.path, "--json"], environment: [:], timeout: .seconds(120))
    #expect(result.code == 0, "validate 退出码 \(result.code)：\(result.out) \(result.err)")
  }

  static let realClaude: String? = [
    NSHomeDirectory() + "/.bun/bin/claude", "/usr/local/bin/claude", "/opt/homebrew/bin/claude",
  ].first { FileManager.default.isExecutableFile(atPath: $0) }
}
