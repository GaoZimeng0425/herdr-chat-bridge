import Foundation
import HerdrBridgeKitProto

/// omp 探头的审批上报（agent-adapters 08）：omp 要审批一次工具调用时，探头把这个终端上这条会话里的审批送来，请求一直挂着
/// 等手机的作答；之后它再报这条审批的两件事。解析后的形态在这里，线上格式只到得了这里与 omp 适配器。
///
/// 线上格式（v1，与报到同一个上报入口、同一套口令）：
/// ```
/// {"v":1,"agent":"omp","ev":"approval","term":"t1rk","pid":4711,"sid":"<会话号>",
///  "id":"c497f86c-97f3-435f-8655-5be8e4529edf","call":"toolu_bench_1","tool":"bash",
///  "prompt":"Allow tool: bash\nCommand: echo bench-ok","t":1764498300000}
/// {"v":1,"agent":"omp","ev":"approval_gone","term":"t1rk","pid":4711,"sid":"<会话号>","id":"…","aborted":false,"t":…}
/// {"v":1,"agent":"omp","ev":"approval_result","term":"t1rk","pid":4711,"sid":"<会话号>","id":"…","ok":true,"t":…}
/// ```
/// - `approval`：挂着等作答的请求。`id` 是 omp 给这条审批的号（确认卡的 `request_id` 就是它）；`call` 是这次工具调用的号；
///   `tool` 是工具名；`prompt` 是 omp 给这次审批渲染的提示——第一行「Allow tool: bash」，后面是它要执行的内容，与 Mac 上
///   原生框里的字相同。bridge 回 `200 {"answer":"once"}`（批准这一次）或 `200 {"answer":"deny"}`（拒绝）= 手机的作答；
///   回 `200 {}` = 这条审批没经手机就结束了，探头什么都不用做。
/// - `approval_gone`：这条审批在 omp 那头结束了、没经手机（在 Mac 上答了、按 Esc 拒绝了）。`aborted` = 是这一轮被打断带走的。
/// - `approval_result`：手机的作答 omp 收下了没有（`ok`；没收下 = omp 那头这次审批已经不在了）。
/// - `term` / `pid` / `sid` 与实时上报同义（``OmpLiveReport``）；`t` 是探头的钟（毫秒）。
struct OmpApprovalOpen: Sendable, Equatable {
  var terminal: String?
  var pid: Int32?
  var sessionId: String
  /// omp 给这条审批的号。
  var id: String
  /// omp 给这次工具调用的号。
  var call: String?
  var tool: String
  /// omp 给这次审批渲染的提示。
  var prompt: String
}

/// 探头后来报的、关于一条挂过的审批的两件事之一。
struct OmpApprovalSignal: Sendable, Equatable {
  enum Kind: Sendable, Equatable {
    /// 这条审批在 omp 那头结束了、没经手机；`aborted` = 是这一轮被打断带走的。
    case gone(aborted: Bool)
    /// 手机的作答 omp 收下了没有。
    case result(ok: Bool)
  }

  var terminal: String?
  var pid: Int32?
  var sessionId: String
  /// omp 给这条审批的号。
  var id: String
  var kind: Kind
}

extension OmpApprovalOpen {

  /// 信封与字段都认得才给出对象；缺必填字段、版本不对、事件不是 approval 都是 nil。
  static func parse(_ json: HcJSON) -> OmpApprovalOpen? {
    guard let envelope = envelope(json, ev: "approval"),
      let id = envelope["id"]?.string, !id.isEmpty,
      let tool = envelope["tool"]?.string, !tool.isEmpty,
      let prompt = envelope["prompt"]?.string
    else { return nil }
    return OmpApprovalOpen(
      terminal: terminal(of: envelope), pid: pid(of: envelope), sessionId: sid(of: envelope),
      id: id, call: envelope["call"]?.string.flatMap { $0.isEmpty ? nil : $0 }, tool: tool, prompt: prompt)
  }

  /// 信封认得（版本、agent 种类、事件名、非空的会话号）才给出它。
  static func envelope(_ json: HcJSON, ev: String) -> [String: HcJSON]? {
    guard
      let envelope = json.object,
      envelope["v"]?.int64 == Int64(ModsReport.version),
      envelope["agent"]?.string == "omp",
      envelope["ev"]?.string == ev,
      let sid = envelope["sid"]?.string, !sid.isEmpty
    else { return nil }
    return envelope
  }

  static func terminal(of envelope: [String: HcJSON]) -> String? {
    envelope["term"]?.string.flatMap { $0.isEmpty ? nil : $0 }
  }

  static func pid(of envelope: [String: HcJSON]) -> Int32? {
    envelope["pid"]?.int64.flatMap { Int32(exactly: $0) }
  }

  private static func sid(of envelope: [String: HcJSON]) -> String {
    envelope["sid"]?.string ?? ""
  }

  /// 确认卡：工具名 + omp 给这次审批写的提示。omp 的提示第一行是「Allow tool: bash」——卡上标题已经写了工具名，
  /// 这一行不重复，只留后面它要执行的内容；不是这个形状的提示整段照给。
  func chatPrompt(now: Date = Date()) -> Bridge_V1_ChatPrompt {
    .with {
      $0.requestID = id
      $0.createdAt = Int64((now.timeIntervalSince1970 * 1000).rounded())
      $0.content = .permission(.with {
        $0.toolName = tool
        $0.summary = Self.summary(of: prompt, tool: tool)
      })
    }
  }

  static func summary(of prompt: String, tool: String) -> String {
    let lines = prompt.split(separator: "\n", omittingEmptySubsequences: false)
    guard lines.count > 1, lines[0] == "Allow tool: \(tool)" else { return prompt }
    return lines.dropFirst().joined(separator: "\n")
  }

  /// bridge 回给探头的作答：批准 → `once`，拒绝 → `deny`；nil（没经手机就结束了）→ 空对象。
  static func answerBody(_ decision: PermissionDecision?) -> Data {
    let answer: HcJSON = switch decision {
    case .allow: ["answer": "once"]
    case .deny: ["answer": "deny"]
    case nil, .allowWithInput: [:]
    }
    return answer.encoded()
  }
}

extension OmpApprovalSignal {

  static func parse(_ json: HcJSON) -> OmpApprovalSignal? {
    guard let envelope = OmpApprovalOpen.envelope(json, ev: "approval_gone"),
      let id = envelope["id"]?.string, !id.isEmpty
    else { return parseResult(json) }
    return OmpApprovalSignal(
      terminal: OmpApprovalOpen.terminal(of: envelope), pid: OmpApprovalOpen.pid(of: envelope),
      sessionId: envelope["sid"]?.string ?? "", id: id, kind: .gone(aborted: envelope["aborted"]?.bool == true))
  }

  private static func parseResult(_ json: HcJSON) -> OmpApprovalSignal? {
    guard let envelope = OmpApprovalOpen.envelope(json, ev: "approval_result"),
      let id = envelope["id"]?.string, !id.isEmpty
    else { return nil }
    return OmpApprovalSignal(
      terminal: OmpApprovalOpen.terminal(of: envelope), pid: OmpApprovalOpen.pid(of: envelope),
      sessionId: envelope["sid"]?.string ?? "", id: id, kind: .result(ok: envelope["ok"]?.bool == true))
  }
}
