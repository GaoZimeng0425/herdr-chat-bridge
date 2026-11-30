import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix

/// 本机 HTTP/1 端点的骨架（09 票的 PermissionRequest hook 端点走 Unix 域套接字、
/// mods-live-channel 02 的上报入口走回环端口，两家共用这一份）：收齐请求体后交给 route 决定回什么。
///
/// 一请求一连接（`Connection: close`）。route 可以一直阻塞（hook 等设备作答）；对端走了
/// （hook 进程被杀、连接关闭）route 所在任务被取消。请求体超过 `maxBodyBytes` 时不再攒，
/// 交给 route 的 body 是 nil，由 route 决定怎么回。
struct HTTP1Reply: Sendable {
  var status: Int
  var body: Data = Data()

  init(status: Int, body: Data = Data()) {
    self.status = status
    self.body = body
  }
}

enum HTTP1Target: Sendable {
  /// Unix 域套接字：所在目录收紧到 700，残留的旧套接字文件先清掉再绑，套接字本身 600——
  /// 别人既抢不到也连不上（bridge 不在时本机任何进程都能抢占回环端口）。
  case unixSocket(URL)
  case loopback(host: String, port: Int)
}

final class HTTP1Server: Sendable {

  let channel: any Channel

  /// 实际监听的地址与端口（port 传 0 时由内核分配）。
  var boundHost: String? { channel.localAddress?.ipAddress }
  var port: Int? { channel.localAddress?.port }

  static func start(
    _ target: HTTP1Target,
    maxBodyBytes: Int,
    route: @escaping @Sendable (HTTPRequestHead, Data?) async -> HTTP1Reply
  ) async throws -> HTTP1Server {
    let bootstrap = ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
      .childChannelInitializer { child in
        child.eventLoop.makeCompletedFuture {
          // 不要 pipelining 辅助：它在响应发出前压住 read，挂起期间就读不到对端关闭（EOF），
          // 打断时的 cancelled 信号会丢。一请求一连接，本就不需要它。
          try child.pipeline.syncOperations.configureHTTPServerPipeline(withPipeliningAssistance: false)
          try child.pipeline.syncOperations.addHandler(HTTP1Handler(maxBodyBytes: maxBodyBytes, route: route))
        }
      }
    switch target {
    case .unixSocket(let url):
      let fm = FileManager.default
      let dir = url.deletingLastPathComponent()
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
      try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
      let channel = try await bootstrap.bind(unixDomainSocketPath: url.path, cleanupExistingSocketFile: true).get()
      do {
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
      } catch {
        try? await channel.close()  // 权限收不紧就不对外开放
        throw error
      }
      return HTTP1Server(channel: channel)
    case .loopback(let host, let port):
      let channel = try await bootstrap.bind(host: host, port: port).get()
      return HTTP1Server(channel: channel)
    }
  }

  private init(channel: any Channel) {
    self.channel = channel
  }

  /// 关监听（之后连不上）；已经接进来的连接由各自的 route 收尾。
  func close() async {
    try? await channel.close()
  }
}

private final class HTTP1Handler: ChannelInboundHandler, RemovableChannelHandler {
  typealias InboundIn = HTTPServerRequestPart
  typealias OutboundOut = HTTPServerResponsePart

  private let maxBodyBytes: Int
  private let route: @Sendable (HTTPRequestHead, Data?) async -> HTTP1Reply
  private var head: HTTPRequestHead?
  private var body = ByteBuffer()
  private var tooLarge = false
  private var inflight: Task<Void, Never>?

  init(
    maxBodyBytes: Int,
    route: @escaping @Sendable (HTTPRequestHead, Data?) async -> HTTP1Reply
  ) {
    self.maxBodyBytes = maxBodyBytes
    self.route = route
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    switch unwrapInboundIn(data) {
    case .head(let requestHead):
      head = requestHead
      body.clear()
      tooLarge = false
    case .body(var chunk):
      if body.readableBytes + chunk.readableBytes > maxBodyBytes {
        tooLarge = true
      } else {
        body.writeBuffer(&chunk)
      }
    case .end:
      guard let head else { return }
      self.head = nil
      let payload = tooLarge ? nil : Data(body.readableBytesView)
      let promise = context.eventLoop.makePromise(of: HTTP1Reply.self)
      let route = self.route  // 任务里只带这个闭包，不带 handler 自己
      inflight = Task { promise.succeed(await route(head, payload)) }
      promise.futureResult.assumeIsolated().whenSuccess { reply in
        self.inflight = nil
        self.write(reply, version: head.version, context: context)
      }
    }
  }

  /// 对端走了：还在等结果的 route 随之取消。
  func channelInactive(context: ChannelHandlerContext) {
    inflight?.cancel()
    inflight = nil
    context.fireChannelInactive()
  }

  private func write(_ reply: HTTP1Reply, version: HTTPVersion, context: ChannelHandlerContext) {
    var headers = HTTPHeaders()
    headers.add(name: "Content-Type", value: "application/json")
    headers.add(name: "Content-Length", value: "\(reply.body.count)")
    headers.add(name: "Connection", value: "close")
    let responseHead = HTTPResponseHead(
      version: version, status: HTTPResponseStatus(statusCode: reply.status), headers: headers
    )
    context.write(wrapOutboundOut(.head(responseHead)), promise: nil)
    if !reply.body.isEmpty {
      context.write(wrapOutboundOut(.body(.byteBuffer(ByteBuffer(bytes: reply.body)))), promise: nil)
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
