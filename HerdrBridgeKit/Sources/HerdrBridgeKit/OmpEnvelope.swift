import Foundation

/// omp 探头一封上报的信封（实时内容、审批都是这个样子；报到的信封不限定 agent 种类，另算）：版本对、agent 是 omp、事件名对、
/// 会话号非空才算认得；终端号与进程号可以缺。
struct OmpEnvelope: Sendable {
  let sessionId: String
  let terminal: String?
  let pid: Int32?
  /// 信封里的其余字段，各种上报各取所需。
  let fields: [String: HcJSON]

  /// 信封里说的那一条的编号（`id`，如审批号）；缺或空 = nil。
  var id: String? { fields["id"]?.string.flatMap { $0.isEmpty ? nil : $0 } }

  /// 信封认得才给出它。
  static func parse(_ json: HcJSON, ev: String) -> OmpEnvelope? {
    guard
      let envelope = json.object,
      envelope["v"]?.int64 == Int64(ModsReport.version),
      envelope["agent"]?.string == "omp",
      envelope["ev"]?.string == ev,
      let sid = envelope["sid"]?.string, !sid.isEmpty
    else { return nil }
    return OmpEnvelope(
      sessionId: sid,
      terminal: envelope["term"]?.string.flatMap { $0.isEmpty ? nil : $0 },
      pid: envelope["pid"]?.int64.flatMap { Int32(exactly: $0) },
      fields: envelope)
  }
}
