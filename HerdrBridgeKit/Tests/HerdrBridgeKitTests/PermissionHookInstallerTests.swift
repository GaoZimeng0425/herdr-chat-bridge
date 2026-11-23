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

  /// 升级后 bridge 启动时刷新已安装的脚本（旧版脚本漏 trap，打断收不到 cancelled）；
  /// 没装就什么都不写，settings.json 一字不动。
  @Test func refreshScriptRewritesStaleScriptOnlyWhenInstalled() throws {
    let installer = try makeInstaller(settings: original)
    try installer.refreshScriptIfInstalled()
    #expect(!FileManager.default.fileExists(atPath: installer.scriptURL.path))

    try installer.install()
    let settingsBefore = try Data(contentsOf: installer.settingsURL)
    try Data("#!/bin/sh\nexit 0\n".utf8).write(to: installer.scriptURL)
    try installer.refreshScriptIfInstalled()
    let script = try String(contentsOf: installer.scriptURL, encoding: .utf8)
    #expect(script == PermissionHookScript.render(
      socketPath: installer.socketURL.path, secretPath: installer.secretURL.path
    ))
    #expect(permissions(installer.scriptURL) == 0o700)
    #expect(try Data(contentsOf: installer.settingsURL) == settingsBefore)
  }
}
