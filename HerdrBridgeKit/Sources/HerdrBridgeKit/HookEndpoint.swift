import Foundation
import NIOHTTP1
import RemoteLinkCore

/// bridge 的本机 hook 端点（09 票）：Unix 域套接字上的 HTTP/1，hook 脚本把
/// PermissionRequest 负载 POST 上来，响应体原样成为 hook 的 stdout（空 = 不给 decision）。
///
/// 为什么不用 TCP 回环（用户拍板）：bridge 不在时本机任何进程都能抢占回环端口，
/// 收走密钥并回伪造的 allow。套接字放在属主独占（700）的目录里，别人既抢不到也连不上。
/// 防伪造另一层：每个请求都要带 `HookSecret.header`，值与安装时生成的密钥逐字节相等；
/// 密钥缺失、头缺失、值不对一律 401，不进 handler。一请求一连接（`Connection: close`）。
/// handler 可以一直阻塞（10 票挂起审批）；hook 进程被杀、连接关闭时 handler 所在任务被取消。
public final class HookEndpoint: Sendable {

  public static let permissionRequestPath = "/permission-request"
  public static let maxBodyBytes = 4 * 1024 * 1024

  public struct Response: Sendable, Equatable {
    public var status: Int
    public var body: Data

    public init(status: Int, body: Data = Data()) {
      self.status = status
      self.body = body
    }

    /// 放行：不给 decision，Claude 走自己的终端提问框。
    public static let passThrough = Response(status: 200)
  }

  public typealias Handler = @Sendable (Data) async -> Response

  public let socketURL: URL
  private let server: HTTP1Server

  /// 起端点。`secret` 每个请求现取（安装/重装后无需重启），nil = 拒绝一切。
  public static func start(
    socketURL: URL,
    secret: @escaping @Sendable () -> String?,
    handler: @escaping Handler
  ) async throws -> HookEndpoint {
    let server = try await HTTP1Server.start(.unixSocket(socketURL), maxBodyBytes: maxBodyBytes) { head, body in
      guard head.method == .POST, head.uri == permissionRequestPath else {
        return HTTP1Reply(status: 404)
      }
      guard
        let expected = secret(),
        let presented = head.headers.first(name: HookSecret.header),
        AccessToken.matches(presented, expected)
      else {
        return HTTP1Reply(status: 401)
      }
      guard let body else { return HTTP1Reply(status: 413) }
      let reply = await handler(body)
      return HTTP1Reply(status: reply.status, body: reply.body)
    }
    return HookEndpoint(socketURL: socketURL, server: server)
  }

  private init(socketURL: URL, server: HTTP1Server) {
    self.socketURL = socketURL
    self.server = server
  }

  /// 停机并删掉套接字文件（之后脚本 connect 立即失败、不给 decision）。
  public func stop() async {
    await server.close()
    try? FileManager.default.removeItem(at: socketURL)
  }
}
