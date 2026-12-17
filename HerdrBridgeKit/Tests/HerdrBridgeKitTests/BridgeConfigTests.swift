import Foundation
import HerdrBridgeKit
import Testing

/// BridgeConfig——bun config.json 的兼容读取（05 票：mac app 复用既有配置文件，
/// 手机端/用户无需改配置；historyLimit 在 Swift 版由服务层固定 50，忽略该键）。
@Suite
struct BridgeConfigTests {

  func tempConfig(_ json: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("cfg-\(UUID().uuidString).json")
    try json.write(to: url, atomically: true, encoding: .utf8)
    return url
  }

  @Test func missingFileGivesDefaults() throws {
    // hcDefaultPath 指到不存在的路径 → 保持字面默认（存在时会替换成绝对路径，
    // 由 defaultListenResolvesHcToAbsolutePathWhenPresent 钉住）
    let config = BridgeConfig.load(
      path: FileManager.default.temporaryDirectory.appendingPathComponent("nope-\(UUID()).json"),
      hcDefaultPath: "/nonexistent/hc-for-test"
    )
    #expect(config.listenHost == nil)
    #expect(config.listenPort == 7790)
    #expect(config.tailnetUser == nil)
    #expect(config.hcCommand == ["hc", "connect"])
  }

  @Test func parsesBunCompatFields() throws {
    let url = try tempConfig(
      """
      {"listen":"100.64.0.1:7001","tailnetUser":"gao@example.com","historyLimit":50,
       "hcCommand":["/opt/hc","connect","--verbose"]}
      """
    )
    let config = BridgeConfig.load(path: url)
    #expect(config.listenHost == "100.64.0.1")
    #expect(config.listenPort == 7001)
    #expect(config.tailnetUser == "gao@example.com")
    #expect(config.hcCommand == ["/opt/hc", "connect", "--verbose"])
  }

  /// 只写端口（`":7001"`）：主机留空 = 自动判定绑哪个地址
  @Test func aListenWithoutAHostLeavesTheHostAutomatic() throws {
    let config = BridgeConfig.load(path: try tempConfig(#"{"listen":":7001"}"#), hcDefaultPath: "/nonexistent/hc-for-test")
    #expect(config.listenHost == nil)
    #expect(config.listenPort == 7001)
  }

  @Test func badJsonFallsBackToDefaults() throws {
    let config = BridgeConfig.load(path: try tempConfig("{not json"))
    #expect(config.listenPort == 7790)
    #expect(config.listenHost == nil)
  }

  @Test func shortHcCommandFallsBackToDefault() throws {
    // 只配 ["hc"]（缺 "connect" 参数）静默落默认——runProcess 要完整命令行
    let config = BridgeConfig.load(path: try tempConfig(#"{"hcCommand":["hc"]}"#), hcDefaultPath: "/nonexistent/hc-for-test")
    #expect(config.hcCommand == ["hc", "connect"])
  }

  @Test func defaultListenResolvesHcToAbsolutePathWhenPresent() throws {
    // bun 默认 ["hc","connect"] 依赖 PATH；GUI app 的 PATH 很短（launchd），
    // 默认命令解析成 ~/.local/bin/hc 绝对路径（存在时）
    let home = FileManager.default.homeDirectoryForCurrentUser
    let exists = FileManager.default.isExecutableFile(
      atPath: home.appendingPathComponent(".local/bin/hc").path
    )
    let config = BridgeConfig.load(
      path: FileManager.default.temporaryDirectory.appendingPathComponent("nope-\(UUID()).json"),
      hcDefaultPath: home.appendingPathComponent(".local/bin/hc").path
    )
    if exists {
      #expect(config.hcCommand == [home.appendingPathComponent(".local/bin/hc").path, "connect"])
    } else {
      #expect(config.hcCommand == ["hc", "connect"])
    }
  }

  // MARK: - herdrAppCommand（new-space-and-session 01：可执行文件定位与 hc 同一套）

  @Test func herdrAppCommandDefaultsToBareNameWhenNoCandidateExists() throws {
    let config = BridgeConfig.load(
      path: FileManager.default.temporaryDirectory.appendingPathComponent("nope-\(UUID()).json"),
      hcDefaultPath: "/nonexistent/hc-for-test",
      herdrAppDefaultPaths: ["/nonexistent/Herdr", "/nonexistent/herdr-app"]
    )
    #expect(config.herdrAppCommand == ["herdr-app"])
  }

  @Test func herdrAppCommandResolvesToFirstExistingCandidate() throws {
    let fake = FileManager.default.temporaryDirectory
      .appendingPathComponent("herdr-app-fake-\(UUID().uuidString)")
    try "#!/bin/sh\nexit 0\n".write(to: fake, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
    defer { try? FileManager.default.removeItem(at: fake) }
    let config = BridgeConfig.load(
      path: FileManager.default.temporaryDirectory.appendingPathComponent("nope-\(UUID()).json"),
      hcDefaultPath: "/nonexistent/hc-for-test",
      herdrAppDefaultPaths: ["/nonexistent/Herdr", fake.path]
    )
    #expect(config.herdrAppCommand == [fake.path])
  }

  @Test func configuredHerdrAppCommandOverridesResolution() throws {
    let url = try tempConfig(#"{"herdrAppCommand":["/opt/herdr-app"]}"#)
    let config = BridgeConfig.load(
      path: url, hcDefaultPath: "/nonexistent/hc-for-test", herdrAppDefaultPaths: [])
    #expect(config.herdrAppCommand == ["/opt/herdr-app"])
  }
}
