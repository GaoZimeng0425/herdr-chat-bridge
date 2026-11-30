import Foundation
import NIOHTTP1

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
public final class ModsIngestEndpoint: Sendable {

  public static let reportPath = "/report"
  public static let tokenHeader = "X-Herdr-Mods-Token"
  public static let maxBodyBytes = 4 * 1024 * 1024

  public typealias Sink = @Sendable (ModsReport) async -> Void

  private static let loopbackHost = "127.0.0.1"

  /// 实际监听的地址：只绑回环，所以恒为 127.0.0.1（取自监听结果，不是写死的字面量）。
  public let host: String
  public let port: Int

  private let server: HTTP1Server

  /// `token` 每个请求现取（重新生成口令后无需重启），nil 或空串 = 拒绝一切。
  public static func start(
    port: Int = 0,
    token: @escaping @Sendable () -> String?,
    log: @escaping @Sendable (String) -> Void = { _ in },
    sink: @escaping Sink
  ) async throws -> ModsIngestEndpoint {
    let server = try await HTTP1Server.start(
      .loopback(host: loopbackHost, port: port), maxBodyBytes: maxBodyBytes
    ) { head, body in
      guard head.method == .POST, head.uri == reportPath else { return HTTP1Reply(status: 404) }
      guard
        let expected = token(), !expected.isEmpty,
        let presented = head.headers.first(name: tokenHeader),
        constantTimeEqual(presented, expected)
      else {
        log("mods: 拒绝一条上报：口令缺失或不对")
        return HTTP1Reply(status: 401)
      }
      guard let body else {
        log("mods: 拒绝一条上报：超过 \(maxBodyBytes) 字节（413）")
        return HTTP1Reply(status: 413)
      }
      guard let json = HcJSON.parse(body), json.object != nil else {
        log("mods: 拒绝一条上报：不是 JSON 对象（400）")
        return HTTP1Reply(status: 400)
      }
      guard let report = ModsReport.parse(json) else {
        log("mods: 认不出的上报已跳过（422）：形状 \(ModsReport.shape(json))")
        return HTTP1Reply(status: 422)
      }
      await sink(report)
      return HTTP1Reply(status: 200)
    }
    return ModsIngestEndpoint(
      host: server.boundHost ?? ModsIngestEndpoint.loopbackHost, port: server.port ?? 0, server: server)
  }

  private init(host: String, port: Int, server: HTTP1Server) {
    self.host = host
    self.port = port
    self.server = server
  }

  public func stop() async {
    await server.close()
  }
}
