import Foundation
import Testing
@testable import HerdrBridgeKit

/// mods-live-channel 02：Mods 的落点、本地口令、写给 Mods 的上报配置。
@Suite
struct ModsInstallTests {

  func tempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mods-install-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  func permissions(_ url: URL) throws -> Int {
    try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as! Int
  }

  func modified(at url: URL) throws -> Date {
    try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as! Date
  }

  @Test func tokenIsGeneratedOnceAndKeptPrivate() throws {
    let url = try tempDir().appendingPathComponent("mods-token")
    let first = try ModsToken.ensure(at: url)
    let again = try ModsToken.ensure(at: url)
    let stored = try String(contentsOf: url, encoding: .utf8)
    #expect(first == again)
    #expect(first.count == 64)
    let hexOnly = first.allSatisfy(\.isHexDigit)
    #expect(hexOnly, "\(first)")
    #expect(stored == first)
    #expect(try permissions(url) == 0o600)
  }

  @Test func configPointsModsAtTheIngestEndpoint() throws {
    let config = ModsEndpointConfig(port: 51845, token: "abc123")
    let url = try tempDir().appendingPathComponent("plugins/herdr-chat-bridge/endpoint.json")
    try config.write(to: url)  // 目录不存在：一路建出来
    let read = try ModsEndpointConfig.read(from: url)
    #expect(read == config)
    #expect(config.url == "http://127.0.0.1:51845/report")
    #expect(try permissions(url) == 0o600, "里面是口令")
  }

  @Test func configIsRewrittenOnlyWhenItChanges() throws {
    let url = try tempDir().appendingPathComponent("endpoint.json")
    try ModsEndpointConfig(port: 1, token: "t").write(to: url)
    let written = try modified(at: url)
    // bridge 重启、端口没变：不重写
    try ModsEndpointConfig(port: 1, token: "t").write(to: url)
    #expect(try modified(at: url) == written)
    try ModsEndpointConfig(port: 2, token: "t").write(to: url)
    let rewritten = try modified(at: url)
    #expect(rewritten > written)
    #expect(try ModsEndpointConfig.read(from: url).url == "http://127.0.0.1:2/report")
  }

  /// 权限被放宽过（比如旧版本写的）：内容没变也照旧收紧。
  @Test func loosenedPermissionsAreTightenedBack() throws {
    let url = try tempDir().appendingPathComponent("endpoint.json")
    let config = ModsEndpointConfig(port: 1, token: "t")
    try config.write(to: url)
    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
    try config.write(to: url)
    #expect(try permissions(url) == 0o600)
  }

  @Test func standardLocationSitsNextToTheOtherBridgeFiles() {
    let location = ModsLocation.standard()
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    #expect(location.root.path == home + "/.config/herdr-chat-bridge/mods")
    #expect(location.tokenURL.path == home + "/.config/herdr-chat-bridge/mods-token")
    #expect(location.endpointConfigURL.path == home + "/.config/herdr-chat-bridge/mods/plugins/herdr-chat-bridge/endpoint.json")
  }
}
