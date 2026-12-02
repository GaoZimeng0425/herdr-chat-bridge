import Foundation
import HerdrBridgeKit
import Testing

/// 09 票：hook 安装器的合并与撤回（纯函数，输入一份 settings 输出一份 settings）。
/// 他人 hook 的形状照抄用户全局配置里的 NemoNotch / Orca 条目（matcher "" 与 "*" 两种）。
@Suite
struct PermissionHookSettingsTests {

  let command = "'/Users/demo/.config/herdr-chat-bridge/herdr-chat-bridge-permission-hook.sh'"

  let othersHooks: HcJSON = [
    "PermissionRequest": [
      ["matcher": "", "hooks": [["type": "command", "command": "~/.NemoNotch/hooks/hook-sender.sh"]]],
      ["matcher": "*", "hooks": [["type": "command", "command": "/bin/sh ~/.orca/claude-hook.sh", "timeout": 130]]],
    ],
    "Stop": [["hooks": [["type": "command", "command": "say done"]]]],
  ]

  var userSettings: HcJSON {
    ["model": "opus", "permissions": ["allow": ["Bash(ls:*)"]], "hooks": othersHooks]
  }

  func ourEntries(_ settings: HcJSON) -> [HcJSON] {
    (settings["hooks"]?["PermissionRequest"]?.array ?? [])
      .flatMap { $0["hooks"]?.array ?? [] }
      .filter { $0["command"]?.string == command }
  }

  @Test func installAppendsOneBlockingEntryAlongsideOthers() throws {
    let installed = try PermissionHookSettings.install(into: userSettings, command: command)
    let entries = ourEntries(installed)
    #expect(entries.count == 1)
    #expect(entries.first?["type"]?.string == "command")
    #expect(entries.first?["timeout"]?.int64 == PermissionHookSettings.timeoutSeconds)
    let groups = installed["hooks"]?["PermissionRequest"]?.array ?? []
    #expect(groups.count == 3)
    #expect(Array(groups.prefix(2)) == othersHooks["PermissionRequest"]?.array)
    #expect(installed["hooks"]?["Stop"] == othersHooks["Stop"])
    #expect(installed["model"] == "opus")
    #expect(PermissionHookSettings.isInstalled(installed))
    #expect(!PermissionHookSettings.isInstalled(userSettings))
  }

  @Test func reinstallIsIdempotent() throws {
    let once = try PermissionHookSettings.install(into: userSettings, command: command)
    let twice = try PermissionHookSettings.install(into: once, command: command)
    #expect(twice == once)
    #expect(ourEntries(twice).count == 1)
  }

  @Test func reinstallWithNewCommandReplacesOurEntryOnly() throws {
    let old = try PermissionHookSettings.install(
      into: userSettings, command: "/old/path/herdr-chat-bridge-permission-hook.sh"
    )
    let updated = try PermissionHookSettings.install(into: old, command: command)
    #expect(ourEntries(updated).count == 1)
    #expect(updated["hooks"]?["PermissionRequest"]?.array?.count == 3)
  }

  @Test func uninstallRestoresOriginal() throws {
    let installed = try PermissionHookSettings.install(into: userSettings, command: command)
    #expect(try PermissionHookSettings.uninstall(from: installed) == userSettings)
  }

  @Test func uninstallWithoutOurEntryIsNoop() throws {
    #expect(try PermissionHookSettings.uninstall(from: userSettings) == userSettings)
    let empty: HcJSON = [:]
    #expect(try PermissionHookSettings.uninstall(from: empty) == empty)
  }

  @Test func installIntoEmptyThenUninstallLeavesEmpty() throws {
    let empty: HcJSON = [:]
    let installed = try PermissionHookSettings.install(into: empty, command: command)
    #expect(ourEntries(installed).count == 1)
    #expect(try PermissionHookSettings.uninstall(from: installed) == empty)
  }

  @Test func uninstallKeepsOthersSharingOurGroup() throws {
    // 别人（或用户手改）把自己的 hook 塞进了我们的组：只摘我们那条，组留着
    let installed = try PermissionHookSettings.install(into: userSettings, command: command)
    var groups = installed["hooks"]?["PermissionRequest"]?.array ?? []
    let foreign: HcJSON = ["type": "command", "command": "echo mine"]
    var ours = groups[2].object ?? [:]
    ours["hooks"] = .array((ours["hooks"]?.array ?? []) + [foreign])
    groups[2] = .object(ours)
    var hooks = installed["hooks"]?.object ?? [:]
    hooks["PermissionRequest"] = .array(groups)
    var settings = installed.object ?? [:]
    settings["hooks"] = .object(hooks)

    let uninstalled = try PermissionHookSettings.uninstall(from: .object(settings))
    let remaining = uninstalled["hooks"]?["PermissionRequest"]?.array ?? []
    #expect(remaining.count == 3)
    #expect(remaining[2]["hooks"]?.array == [foreign])
    #expect(ourEntries(uninstalled).isEmpty)
  }

  @Test func nonObjectSettingsAreRejected() {
    #expect(throws: PermissionHookSettings.Malformed.self) {
      try PermissionHookSettings.install(into: ["not", "an", "object"], command: command)
    }
    let badHooks: HcJSON = ["hooks": ["PermissionRequest": "oops"]]
    #expect(throws: PermissionHookSettings.Malformed.self) {
      try PermissionHookSettings.install(into: badHooks, command: command)
    }
  }

  // MARK: - 字节级复原

  @Test func uninstalledBytesReturnsPristineVerbatimWhenSemanticallyEqual() throws {
    // 原文件的缩进、键序、转义都是用户自己的：复原时原样还回去
    let pristine = Data("{\n    \"model\" : \"opus\",\n    \"env\": {\"A\": \"\\u00e9\"}\n}\n".utf8)
    let parsed = try #require(HcJSON.parse(pristine))
    let installed = PermissionHookSettings.render(try PermissionHookSettings.install(into: parsed, command: command))
    let restored = try PermissionHookSettings.uninstalledBytes(current: installed, pristine: .bytes(pristine))
    #expect(restored == pristine)
  }

  @Test func uninstalledBytesDeletesFileThatDidNotExistBeforeInstall() throws {
    let installed = PermissionHookSettings.render(try PermissionHookSettings.install(into: [:], command: command))
    #expect(try PermissionHookSettings.uninstalledBytes(current: installed, pristine: .absent) == nil)
  }

  @Test func uninstalledBytesKeepsFileCreatedByInstallWhenUserAddedSettings() throws {
    var edited = try PermissionHookSettings.install(into: [:], command: command).object ?? [:]
    edited["model"] = "opus"  // 装上之后用户往这个新文件里写了自己的设置
    let current = PermissionHookSettings.render(.object(edited))
    let restored = try PermissionHookSettings.uninstalledBytes(current: current, pristine: .absent)
    #expect(HcJSON.parse(try #require(restored)) == ["model": "opus"])
  }

  @Test func uninstalledBytesKeepsLaterUserEditsWhenPristineDiverged() throws {
    let pristine = Data("{\"model\":\"opus\"}".utf8)
    var edited = try PermissionHookSettings.install(into: ["model": "opus"], command: command).object ?? [:]
    edited["theme"] = "dark"  // 装上之后用户又改了别的
    let current = PermissionHookSettings.render(.object(edited))
    let restored = try PermissionHookSettings.uninstalledBytes(current: current, pristine: .bytes(pristine))
    #expect(HcJSON.parse(try #require(restored)) == ["model": "opus", "theme": "dark"])
  }

  @Test func renderRoundTripsAndIsPretty() throws {
    let installed = try PermissionHookSettings.install(into: userSettings, command: command)
    let bytes = PermissionHookSettings.render(installed)
    #expect(HcJSON.parse(bytes) == installed)
    let text = String(decoding: bytes, as: UTF8.self)
    #expect(text.contains("\n  \""))
    #expect(!text.contains("\\/"))
    #expect(text.hasSuffix("\n"))
  }
}
