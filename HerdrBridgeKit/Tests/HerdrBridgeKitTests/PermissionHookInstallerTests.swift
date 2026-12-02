import Foundation
import HerdrBridgeKit
import Testing

/// 09 票：安装器落盘纪律（全在临时目录，绝不碰真实 ~/.claude）。
@Suite
struct PermissionHookInstallerTests {

  // 用户自己的格式：四格缩进、键不排序、带转义——卸载后必须一字不差回来
  let original = Data("""
  {
      "model": "opus",
      "hooks": {
          "PermissionRequest": [
              {"matcher": "", "hooks": [{"type": "command", "command": "~/.NemoNotch/hooks/hook-sender.sh"}]}
          ]
      },
      "env": {"GREETING": "caf\\u00e9"}
  }

  """.utf8)

  func makeInstaller(settings: Data?) throws -> PermissionHookInstaller {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("hook-installer-\(UUID().uuidString)")
    let claude = root.appendingPathComponent(".claude")
    try FileManager.default.createDirectory(at: claude, withIntermediateDirectories: true)
    let settingsURL = claude.appendingPathComponent("settings.json")
    if let settings { try settings.write(to: settingsURL) }
    return PermissionHookInstaller(
      settingsURL: settingsURL, supportDir: root.appendingPathComponent("support")
    )
  }

  func permissions(_ url: URL) -> Int? {
    (try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions] as? Int
  }

  @Test func installBacksUpThenUninstallRestoresBytesExactly() throws {
    let installer = try makeInstaller(settings: original)
    try installer.install()

    #expect(installer.isInstalled())
    #expect(try Data(contentsOf: installer.backupURL) == original)
    #expect(permissions(installer.scriptURL) == 0o700)
    #expect(permissions(installer.secretURL) == 0o600)
    #expect(HookSecret.load(from: installer.secretURL)?.count == 64)
    let script = try String(contentsOf: installer.scriptURL, encoding: .utf8)
    #expect(script.contains("--unix-socket '\(installer.socketURL.path)'"))
    #expect(permissions(installer.supportDir) == 0o700)
    // 他人 hook 还在
    let settings = try #require(HcJSON.parse(Data(contentsOf: installer.settingsURL)))
    #expect(settings["hooks"]?["PermissionRequest"]?.array?.count == 2)

    try installer.uninstall()
    #expect(!installer.isInstalled())
    #expect(try Data(contentsOf: installer.settingsURL) == original)
    for leftover in [installer.scriptURL, installer.secretURL, installer.pristineURL] {
      #expect(!FileManager.default.fileExists(atPath: leftover.path))
    }
  }

  @Test func reinstallDoesNotRewriteOrDuplicate() throws {
    let installer = try makeInstaller(settings: original)
    try installer.install()
    let first = try Data(contentsOf: installer.settingsURL)
    let secret = HookSecret.load(from: installer.secretURL)
    try installer.install()
    #expect(try Data(contentsOf: installer.settingsURL) == first)
    #expect(HookSecret.load(from: installer.secretURL) == secret)
    // 快照仍是安装前的原文件（第二次安装没把装好的版本当成原样）
    #expect(try Data(contentsOf: installer.pristineURL) == original)
    try installer.uninstall()
    #expect(try Data(contentsOf: installer.settingsURL) == original)
  }

  @Test func uninstallWhenNotInstalledLeavesFileUntouched() throws {
    let installer = try makeInstaller(settings: original)
    try installer.uninstall()
    #expect(try Data(contentsOf: installer.settingsURL) == original)
    #expect(!FileManager.default.fileExists(atPath: installer.backupURL.path))
  }

  @Test func malformedSettingsAreNeverOverwritten() throws {
    let broken = Data("{ \"model\": ".utf8)
    let installer = try makeInstaller(settings: broken)
    #expect(throws: PermissionHookSettings.Malformed.self) { try installer.install() }
    #expect(try Data(contentsOf: installer.settingsURL) == broken)
  }

  @Test func installWithoutSettingsFileCreatesIt() throws {
    let installer = try makeInstaller(settings: nil)
    try installer.install()
    #expect(installer.isInstalled())
    try installer.uninstall()
    // 安装前没有这个文件 → 卸载后也没有（「回到安装前」）
    #expect(!FileManager.default.fileExists(atPath: installer.settingsURL.path))
  }

  /// 升级后 bridge 启动时刷新已安装的脚本与 settings 条目（旧版脚本漏 trap、旧版 timeout 1800s）；
  /// 没装就什么都不写；已是最新时 settings.json 一字不动；旧版 timeout 会升级到当前值且保留 pristine 与他人 hook。
  @Test func refreshRewritesStaleScriptAndSettingsOnlyWhenInstalled() throws {
    let installer = try makeInstaller(settings: original)
    try installer.refreshIfInstalled()
    #expect(!FileManager.default.fileExists(atPath: installer.scriptURL.path))
    #expect(try Data(contentsOf: installer.settingsURL) == original)

    try installer.install()
    let pristineBefore = try Data(contentsOf: installer.pristineURL)
    let settingsBefore = try Data(contentsOf: installer.settingsURL)
    try Data("#!/bin/sh\nexit 0\n".utf8).write(to: installer.scriptURL)
    try installer.refreshIfInstalled()
    let script = try String(contentsOf: installer.scriptURL, encoding: .utf8)
    #expect(script == PermissionHookScript.render(
      socketPath: installer.socketURL.path, secretPath: installer.secretURL.path
    ))
    #expect(permissions(installer.scriptURL) == 0o700)
    #expect(try Data(contentsOf: installer.settingsURL) == settingsBefore)

    // 模拟升级前的老配置（timeout: 1800）：刷新后升到当前值，保留原 pristine 与他人 hook
    let legacyText = try String(contentsOf: installer.settingsURL, encoding: .utf8)
      .replacingOccurrences(of: "\(PermissionHookSettings.timeoutSeconds)", with: "1800")
    try Data(legacyText.utf8).write(to: installer.settingsURL)
    try installer.refreshIfInstalled()
    let upgraded = try #require(HcJSON.parse(try Data(contentsOf: installer.settingsURL)))
    let ourEntries = (upgraded["hooks"]?["PermissionRequest"]?.array ?? [])
      .flatMap { $0["hooks"]?.array ?? [] }
      .filter { $0["command"]?.string == installer.command }
    #expect(ourEntries.count == 1)
    #expect(ourEntries.first?["timeout"]?.int64 == PermissionHookSettings.timeoutSeconds)
    #expect(try Data(contentsOf: installer.pristineURL) == pristineBefore)
    // 卸载仍能精确回到最初的 original
    try installer.uninstall()
    #expect(try Data(contentsOf: installer.settingsURL) == original)
  }
}
