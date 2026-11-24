import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix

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
  private let channel: any Channel

  private init(socketURL: URL, channel: any Channel) {
    self.socketURL = socketURL
    self.channel = channel
  }

  /// 起端点：所在目录收紧到 700，残留的旧套接字文件先清掉再绑，套接字本身 600。
  /// `secret` 每个请求现取（安装/重装后无需重启），nil = 拒绝一切。
  public static func start(
    socketURL: URL,
    secret: @escaping @Sendable () -> String?,
    handler: @escaping Handler
  ) async throws -> HookEndpoint {
    let fm = FileManager.default
    let dir = socketURL.deletingLastPathComponent()
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
    let channel = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
      .childChannelInitializer { child in
        child.eventLoop.makeCompletedFuture {
          // 不要 pipelining 辅助：它在响应发出前压住 read，挂起期间就读不到对端关闭（EOF），
          // 打断时的 cancelled 信号会丢。一请求一连接，本就不需要它。
          try child.pipeline.syncOperations.configureHTTPServerPipeline(withPipeliningAssistance: false)
          try child.pipeline.syncOperations.addHandler(
            HookHTTPHandler(secret: secret, handler: handler)
          )
        }
      }
      .bind(unixDomainSocketPath: socketURL.path, cleanupExistingSocketFile: true)
      .get()
    do {
      try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: socketURL.path)
    } catch {
      try? await channel.close()  // 权限收不紧就不对外开放
      throw error
    }
    return HookEndpoint(socketURL: socketURL, channel: channel)
  }

  /// 停机并删掉套接字文件（之后脚本 connect 立即失败、不给 decision）。
  public func stop() async {
    try? await channel.close()
    try? FileManager.default.removeItem(at: socketURL)
  }
}

private final class HookHTTPHandler: ChannelInboundHandler, RemovableChannelHandler {
  typealias InboundIn = HTTPServerRequestPart
  typealias OutboundOut = HTTPServerResponsePart

  private let secret: @Sendable () -> String?
  private let handler: HookEndpoint.Handler
  private var head: HTTPRequestHead?
  private var body = ByteBuffer()
  private var tooLarge = false
  private var inflight: Task<Void, Never>?

  init(secret: @escaping @Sendable () -> String?, handler: @escaping HookEndpoint.Handler) {
    self.secret = secret
    self.handler = handler
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    switch unwrapInboundIn(data) {
    case .head(let requestHead):
      head = requestHead
      body.clear()
      tooLarge = false
    case .body(var chunk):
      if body.readableBytes + chunk.readableBytes > HookEndpoint.maxBodyBytes {
        tooLarge = true
      } else {
        body.writeBuffer(&chunk)
      }
    case .end:
      guard let head else { return }
      self.head = nil
      route(head: head, context: context)
    }
  }

  private func route(head: HTTPRequestHead, context: ChannelHandlerContext) {
    guard head.method == .POST, head.uri == HookEndpoint.permissionRequestPath else {
      return write(.init(status: 404), version: head.version, context: context)
    }
    guard
      let expected = secret(),
      let presented = head.headers.first(name: HookSecret.header),
      constantTimeEqual(presented, expected)
    else {
      return write(.init(status: 401), version: head.version, context: context)
    }
    guard !tooLarge else {
      return write(.init(status: 413), version: head.version, context: context)
    }
    let payload = Data(body.readableBytesView)
    let handler = self.handler
    let promise = context.eventLoop.makePromise(of: HookEndpoint.Response.self)
    inflight = Task { promise.succeed(await handler(payload)) }
    promise.futureResult.assumeIsolated().whenSuccess { response in
      self.inflight = nil
      self.write(response, version: head.version, context: context)
    }
  }

  /// 对端（hook 里的 curl）走了：还在等结果的 handler 随之取消。
  func channelInactive(context: ChannelHandlerContext) {
    inflight?.cancel()
    inflight = nil
    context.fireChannelInactive()
  }

  private func write(_ response: HookEndpoint.Response, version: HTTPVersion, context: ChannelHandlerContext) {
    var headers = HTTPHeaders()
    headers.add(name: "Content-Type", value: "application/json")
    headers.add(name: "Content-Length", value: "\(response.body.count)")
    headers.add(name: "Connection", value: "close")
    let responseHead = HTTPResponseHead(
      version: version, status: HTTPResponseStatus(statusCode: response.status), headers: headers
    )
    context.write(wrapOutboundOut(.head(responseHead)), promise: nil)
    if !response.body.isEmpty {
      context.write(wrapOutboundOut(.body(.byteBuffer(ByteBuffer(bytes: response.body)))), promise: nil)
    }
    context.writeAndFlush(wrapOutboundOut(.end(nil))).assumeIsolated().whenComplete { _ in
      context.close(promise: nil)
    }
  }
}

/// 逐字节比较且不提前退出（密钥比对不泄露前缀命中长度）。
func constantTimeEqual(_ a: String, _ b: String) -> Bool {
  let x = Array(a.utf8)
  let y = Array(b.utf8)
  guard x.count == y.count else { return false }
  var diff: UInt8 = 0
  for i in 0..<x.count { diff |= x[i] ^ y[i] }
  return diff == 0
}
