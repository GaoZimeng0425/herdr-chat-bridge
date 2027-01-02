import Foundation
import NIOHTTP1
import RemoteLinkCore

/// Mods 上报入口（mods-live-channel 02）：`127.0.0.1` 回环端口上的 HTTP/1，收 Claude Code 里 Mods 的上报。
/// 解析成功的交给 sink（真实现是实时会话台）；测试从解析之后那个口直接喂，HTTP 这一层只在
/// 状态码、日志和 sink 收到的对象上做断言。
///
/// 只绑回环地址。每个请求都要带 `tokenHeader`，值与本地口令逐字节相等——口令不对或缺失一律 401
/// 并记日志（既防冒充又便于排查）。只收 POST `reportPath`。
///
/// 回给 Mods 的状态码：401 口令、413 超过 `maxBodyBytes`（与 Mods 那一侧的单次上限同为 4 MiB）、
/// 400 不是 JSON 对象、422 认不出（版本不对、事件不认识、缺必填字段）、404 路径或方法不对、200 收下。
/// 认不出的只跳过这一条——不影响后面的事件——并把它的大致形状记进日志。
///
/// 探头的上报（agent-adapters 05 报到、07 实时内容、08 审批）也走这个入口：信封里带 `agent` 种类的按种类查 `probes`、把整份信封交给
/// 对应适配器那一路（是报到、实时内容还是审批，由认得那种格式的它自己看）；没有这一种（没接的 agent）与 Mods 的上报
/// （不带这个字段，照旧交给 `sink`）不同，按认不出处理（422）。那一路的回话见 ``ProbeAck``：
/// 回「先不认」是 409，探头按「没送到」处理、早点再报——心跳本来就会重报，这只是让对得上的那一拍来得更快。
/// 回「带着这句话」是 200 加一份回话（08：探头挂着等手机的审批作答），这一条请求在适配器里等到有话才回。
public final class ModsIngestEndpoint: Sendable {

  public static let reportPath = "/report"
  public static let tokenHeader = "X-Herdr-Mods-Token"
  /// 换模型的两个钩子走这里（model-effort-picker 03）：请求体是钩子的标准输入，回话体原样成为钩子的输出。
  public static let modelSwitchPath = "/model-switch"
  public static let terminalHeader = "X-Herdr-Terminal"
  public static let maxBodyBytes = 4 * 1024 * 1024

  public typealias Sink = @Sendable (ModsReport) async -> Void
  /// 收探头的上报（信封原样，口令已核过）；交出怎么回它。
  public typealias ProbeSink = @Sendable (HcJSON) async -> ProbeAck
  public typealias ModelSwitchSink = @Sendable (ModelSwitchHook) async -> Data

  private static let loopbackHost = "127.0.0.1"

  /// 实际监听的地址：只绑回环，所以恒为 127.0.0.1（取自监听结果，不是写死的字面量）。
  public let host: String
  public let port: Int

  private let server: HTTP1Server
  /// 「认不出的上报」的限速账本（本 endpoint 一本）。
  private let rejections: RejectionLedger

  /// `token` 每个请求现取（重新生成口令后无需重启），nil 或空串 = 拒绝一切。
  /// `probes`：agent 种类（hc `status.app` 的原值）→ 收它探头的报到那一路。
  public static func start(
    port: Int = 0,
    token: @escaping @Sendable () -> String?,
    log: @escaping @Sendable (String) -> Void = { _ in },
    sink: @escaping Sink,
    probes: [String: ProbeSink] = [:],
    modelSwitch: @escaping ModelSwitchSink = { _ in Data() }
  ) async throws -> ModsIngestEndpoint {
    let rejections = RejectionLedger()
    let server = try await HTTP1Server.start(
      .loopback(host: loopbackHost, port: port), maxBodyBytes: maxBodyBytes
    ) { head, body in
      guard head.method == .POST, head.uri == reportPath || head.uri == modelSwitchPath else {
        return HTTP1Reply(status: 404)
      }
      guard
        let expected = token(), !expected.isEmpty,
        let presented = head.headers.first(name: tokenHeader),
        AccessToken.matches(presented, expected)
      else {
        log("mods: 拒绝一条上报：口令缺失或不对")
        return HTTP1Reply(status: 401)
      }
      guard let body else {
        log("mods: 拒绝一条上报：超过 \(maxBodyBytes) 字节（413）")
        return HTTP1Reply(status: 413)
      }
      if head.uri == modelSwitchPath {
        let terminal = head.headers.first(name: terminalHeader) ?? ""
        guard let hook = ModelSwitchHook.parse(body, terminal: terminal) else { return HTTP1Reply(status: 422) }
        return HTTP1Reply(status: 200, body: await modelSwitch(hook))
      }
      guard let json = HcJSON.parse(body), let envelope = json.object else {
        log("mods: 拒绝一条上报：不是 JSON 对象（400）")
        return HTTP1Reply(status: 400)
      }
      // 带 agent 种类的是探头的上报，不带的是 Mods 的上报（0.11.0 及更早都不带）
      if let agent = envelope["agent"]?.string {
        let shape = ModsReport.shape(json)
        guard let route = probes[agent] else {
          log("mods: 认不出的上报已跳过（422）：agent \(agent.prefix(40)) 没有接，形状 \(shape)")
          return HTTP1Reply(status: 422)
        }
        switch await route(json) {
        case .accepted: return HTTP1Reply(status: 200)
        case .notAccepted: return HTTP1Reply(status: 409)
        case .unrecognized:
          log("mods: 认不出的上报已跳过（422）：agent \(agent.prefix(40))，形状 \(shape)")
          return HTTP1Reply(status: 422)
        case .answered(let body): return HTTP1Reply(status: 200, body: body)
        }
      }
      guard let report = ModsReport.parse(json) else {
        // 旧版 Mods 的落盘行每条都会到这儿（append 认不出）：按「会话 + 事件」限速，首条必记、之后每满 100 条
        // 记一条并带累计数——两天刷出近七百行的教训。会话号取自原始对象（解析没成，报告里没有它）
        let sid = envelope["sid"]?.string ?? ""
        let ev = envelope["ev"]?.string ?? ""
        if let total = await rejections.note(sid: sid, ev: ev) {
          let shown = sid.prefix(8)
          let counted = total == 1 ? "" : " 已累计 \(total) 条"
          log(
            "mods: 认不出的上报已跳过（422）：会话 \(shown.isEmpty ? "（没有会话号）" : String(shown))"
              + " ev=\(ev.prefix(40))\(counted)，形状 \(ModsReport.shape(json))")
        }
        return HTTP1Reply(status: 422)
      }
      await sink(report)
      return HTTP1Reply(status: 200)
    }
    return ModsIngestEndpoint(
      host: server.boundHost ?? ModsIngestEndpoint.loopbackHost, port: server.port ?? 0, server: server,
      rejections: rejections)
  }

  private init(host: String, port: Int, server: HTTP1Server, rejections: RejectionLedger) {
    self.host = host
    self.port = port
    self.server = server
    self.rejections = rejections
  }

  public func stop() async {
    await server.close()
  }
}

/// 探头那一路对一条上报的回话。
public enum ProbeAck: Sendable, Equatable {
  /// 认下了。
  case accepted
  /// 认得这种上报，但这一声先不认下（认不出终端、这条会话还没报到）：探头当它没送到、先报一声到再送。
  case notAccepted
  /// 认不出（不是这个 agent 的上报、缺必填字段）：探头不必再送它。
  case unrecognized
  /// 挂着的那条请求等到了手机的作答（omp 的审批，agent-adapters 08）：`body` 是回给探头的作答；空 = 没经手机就结束了。
  case answered(Data)
}

/// 「认不出的上报」日志的限速账本：按「会话号 + 事件名」记账，首条必记、之后每满 100 条记一条。
/// 键数有上限（超了整表清空）：这条路径只该偶尔出现，涨满上限说明对端在疯发，清了重记首条也无妨。
private actor RejectionLedger {
  private var counts: [String: Int] = [:]
  private static let keyLimit = 256

  /// 记一笔；要记日志时交出累计条数（首条必记；此后每再满 100 条——第 101、201…条——交一次）。
  func note(sid: String, ev: String) -> Int? {
    let key = "\(sid)\u{1f}\(ev)"
    if counts[key] == nil, counts.count >= Self.keyLimit { counts.removeAll() }
    counts[key, default: 0] += 1
    let total = counts[key]!
    return total == 1 || (total - 1) % 100 == 0 ? total : nil
  }
}
