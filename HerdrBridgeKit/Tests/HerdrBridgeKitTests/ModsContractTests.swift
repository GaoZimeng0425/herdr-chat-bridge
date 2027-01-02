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

  /// 脚本报到时自报的版本与插件清单（安装器、`claude plugin list` 读它）一致——05 票合并后部署才发现只改了脚本那一处。
  @Test func pluginVersionMatchesTheManifest() throws {
    let manifest = URL(fileURLWithPath: Self.repoRoot + "/mods/herdr-chat-bridge/.claude-plugin/plugin.json")
    let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as? [String: Any])
    #expect(constant("PLUGIN_VERSION") == json["version"] as? String)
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
    // 子代理的片段 / 工具 / 输入与 hello 的块各自带 agentId（0.11.0，message-model 09）：信封那一处之外还得有写点
    #expect(
      Self.script.components(separatedBy: "agentId:").count - 1 >= 3,
      "Mods 只在信封里写 agentId：片段、工具、输入、hello 的块都要带上它")
    // 事件里的字段
    for field in [
      "step", "turn", "index", "block", "kind", "text", "uuid", "message", "aborted", "queued",
      "plugin", "blocks",  // hello（04 票：心跳与失败后的补报带着进行中的各块）
      "tool", "id", "name", "input",  // 工具卡片（06 票）
      "door", "origin", "clipped",  // 原样转发的行（message-model 03）
      "commands", "description", "source",  // 斜杠命令清单（$.command.list()）
      "model", "effort", "level", "at",  // 当前模型与 effort（model-effort-picker 01，跟着 hello）
      "limits", "percentUsed", "resetsAt",  // 账户用量（session-info 03，session.measure 的 rateLimits）
    ] {
      #expect(Self.script.contains("\(field):"), "Mods 的上报里找不到字段 \(field)")
    }
  }

  /// 账户用量靠 Mods 订 session.measure（引擎在限额窗口挪动整 1 个点时推送），不另起定时器。
  @Test func usageIsPushedBySessionMeasure() {
    #expect(Self.script.contains("on('session.measure'"), "Mods 没订 session.measure：账户用量不会更新")
    #expect(Self.script.contains("$.session.usage()"), "Mods 补报（bridge 重启后）要读 $.session.usage()")
  }

  /// 心跳间隔（毫秒）：bridge 重启后开着的会话最迟一个间隔重新被认出，票面「一分钟内」按它算。
  @Test func heartbeatIsWellUnderAMinute() {
    guard let heartbeat = constant("HEARTBEAT_MS").flatMap({ Int($0) }) else {
      Issue.record("Mods 里找不到 HEARTBEAT_MS")
      return
    }
    #expect(heartbeat > 0 && heartbeat <= 15_000, "\(heartbeat)")
  }

  /// 脚本里发出去的事件名，bridge 的解析都认得。
  @Test func everyEventTheModsSendsIsParsed() {
    let names = ["hello", "delta", "prompt", "tool", "turn_done", "row", "commands", "usage"]
    for name in names {
      let sent = Self.script.contains("envelope('\(name)'") || Self.script.contains("report($, '\(name)'")
      #expect(sent, "Mods 不再发 \(name) 了？bridge 这边的解析和实时会话台要跟着改")
    }
    // 两种写点都算：直接入队的 `envelope('<名>'`，和走统一入口（先补报 hello）的 `report($, '<名>'`
    let sent = ["envelope('", "report($, '"].flatMap { opener in
      Self.script.components(separatedBy: opener).dropFirst().compactMap { piece -> String? in
        guard let end = piece.firstIndex(of: "'") else { return nil }
        return String(piece[..<end])
      }
    }
    #expect(Set(sent) == Set(names), "Mods 发的事件种类变了：\(Set(sent))")
  }
}