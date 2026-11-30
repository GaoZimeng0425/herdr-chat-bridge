import Foundation
import Testing
@testable import HerdrBridgeKit

/// Mods（`mods/herdr-chat-bridge/hooks/register.js`）和 bridge（Swift）各写了一遍的几样东西，用测试钉住：
/// 两边不一样了，上报会被悄悄拒掉（401 / 422）或 Mods 读不到配置——而两边的测试各自都还是绿的。
@Suite
struct ModsContractTests {

  static let repoRoot = URL(fileURLWithPath: #filePath).pathComponents
    .prefix(while: { $0 != "HerdrBridgeKit" })
    .joined(separator: "/")
  static let script: String = {
    guard let text = try? String(
      contentsOf: URL(fileURLWithPath: repoRoot + "/mods/herdr-chat-bridge/hooks/register.js"), encoding: .utf8)
    else {
      fatalError("读不到 Mods 的脚本：mods/herdr-chat-bridge/hooks/register.js")
    }
    return text
  }()

  /// 脚本里 `const <名字> = '值';` 或 `const <名字> = 数字;` 的值。
  func constant(_ name: String) -> String? {
    guard
      let range = Self.script.range(of: "const \(name) = ")
    else { return nil }
    var value = Self.script[range.upperBound...].prefix { $0 != ";" && $0 != "\n" }
    if value.hasPrefix("'"), value.hasSuffix("'") { value = value.dropFirst().dropLast() }
    return String(value)
  }

  @Test func tokenHeaderIsTheSameOnBothSides() {
    #expect(constant("TOKEN_HEADER") == ModsIngestEndpoint.tokenHeader)
  }

  @Test func reportVersionIsTheSameOnBothSides() {
    #expect(constant("REPORT_VERSION") == String(ModsReport.version))
  }

  @Test func configFileNameIsTheOneTheBridgeWrites() {
    #expect(constant("CONFIG_FILE") == ModsLocation.standard().endpointConfigURL.lastPathComponent)
  }

  /// bridge 写进配置文件的地址，落在上报入口真的在听的那条路径上。
  @Test func configUrlPointsAtTheIngestRoute() {
    #expect(ModsEndpointConfig(port: 1, token: "t").url.hasSuffix(ModsIngestEndpoint.reportPath))
  }

  /// bridge 的解析按这些字段名读。Mods 那头全局改名时这里会变红（否则上报会静默变成「认不出」）；
  /// 只改其中一处写点不一定抓得到——这是子串检查，不是逐个写点核对。
  @Test func fieldNamesTheParserReadsAreWhatTheModsWrites() {
    // 信封
    for field in ["v", "sid", "term", "agentId", "t", "ev"] {
      #expect(Self.script.contains("\(field):"), "Mods 的信封里找不到字段 \(field)")
    }
    // 事件里的字段
    for field in ["step", "turn", "index", "block", "kind", "text", "uuid", "message", "aborted"] {
      #expect(Self.script.contains("\(field):"), "Mods 的上报里找不到字段 \(field)")
    }
  }

  /// 脚本里发出去的四种事件名，bridge 的解析都认得。
  @Test func everyEventTheModsSendsIsParsed() {
    let names = ["hello", "delta", "append", "turn_done"]
    for name in names {
      #expect(Self.script.contains("envelope('\(name)'"), "Mods 不再发 \(name) 了？bridge 这边的解析和实时会话台要跟着改")
    }
    let sent = Self.script.components(separatedBy: "envelope('").dropFirst().compactMap { piece -> String? in
      guard let end = piece.firstIndex(of: "'") else { return nil }
      return String(piece[..<end])
    }
    #expect(Set(sent) == Set(names), "Mods 发的事件种类变了：\(Set(sent))")
  }
}
