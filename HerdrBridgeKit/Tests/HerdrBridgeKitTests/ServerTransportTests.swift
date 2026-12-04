import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// 服务端传输参数（05 票验收）：max message size 显式配置、keepalive 黑洞判死。
/// 对照 bun test/ws/server.test.ts 的「心跳 ping/pong」组移植。
@Suite
struct ServerTransportTests {

  /// 裸 socket 测试与 NIO 服务端同进程：任何写到已关 fd 的残写都不许杀测试进程
  /// （SO_NOSIGPIPE 只盖我们自己的 fd，这里进程级兜底——NIO 官方测试同款）
  static let ignoreSigpipe: Void = {
    signal(SIGPIPE, SIG_IGN)
  }()

  var options: CallOptions {
    var options = CallOptions.defaults
    options.timeout = .seconds(15)
    // >4MB 消息两端都要显式放宽（spec Further Notes #4；06/07 票手机端同款）
    options.maxRequestMessageBytes = 64 * 1024 * 1024
    options.maxResponseMessageBytes = 64 * 1024 * 1024
    return options
  }

  @Test func oversizedSnapshotAndSendPassWithRaisedLimits() async throws {
    // 默认 ~4MB 收方向会被掐：服务端显式 32MiB + 客户端 call options 放宽后，
    // 9MB 整串（服务端→客户端）与 5MB 发送（客户端→服务端）都要原样过
    let fake = InMemoryChatSource()
    let big = String(repeating: "字", count: 3 * 1024 * 1024)  // UTF-8 下 9MB
    await fake.seed(
      terminal: "t1",
      entries: [
        .with {
          $0.id = "m1"
          $0.ts = "2026-11-21T12:00:00Z"
          $0.user = .with { $0.text = big }
        }
      ]
    )
    let server = try await BridgeServer.start(agents: InMemoryAgentSource(), chat: fake)
    defer { server.stop() }
    try await withGRPCClient(
      transport: .http2NIOPosix(
        target: .ipv4(host: server.host, port: server.port),
        transportSecurity: .plaintext
      )
    ) { grpc in
      let chat = Bridge_V1_ChatService.Client(wrapping: grpc)
      let list = try await chat.openProjected(
        request: .init(message: .with { $0.terminal = "t1" }), options: options
      ) { stream -> Bridge_V1_ProjectedList? in
        for try await event in stream.messages {
          if case .list(let first) = event.kind { return first }
        }
        return nil
      }
      var text: String?
      if let entry = list?.entries.first, case .user(let u) = entry.kind { text = u.text }
      #expect(text?.count == big.count)
      #expect(text == big)

      // 客户端 → 服务端 5MB+ 文本同样要过（Send 收方向走 maxRequestPayloadSize）
      let sent = String(repeating: "a", count: 5 * 1024 * 1024)
      _ = try await chat.send(
        .with { $0.terminal = "t1"; $0.text = sent }, options: options
      )
      #expect(await fake.sentTexts["t1"] == [sent])
    }
  }

  @Test func inboundLimitIsEnforced() async throws {
    // 旋钮真生效：把上限压到 1KB，1KB+ 的 Send 必须被拒（不是形同虚设）
    let fake = InMemoryChatSource()
    await fake.seed(terminal: "t1", entries: [])
    let server = try await BridgeServer.start(
      agents: InMemoryAgentSource(),
      chat: fake,
      config: BridgeServer.Config(maxRequestPayloadBytes: 1024)
    )
    defer { server.stop() }
    try await withGRPCClient(
      transport: .http2NIOPosix(
        target: .ipv4(host: server.host, port: server.port),
        transportSecurity: .plaintext
      )
    ) { grpc in
      let chat = Bridge_V1_ChatService.Client(wrapping: grpc)
      do {
        _ = try await chat.send(
          .with { $0.terminal = "t1"; $0.text = String(repeating: "a", count: 2048) },
          options: options
        )
        Issue.record("超上限的请求应被拒")
      } catch let error as RPCError {
        // grpc-swift-2 服务端对超限请求以 RST_STREAM(cancel) 掐流，客户端侧呈现
        // UNAVAILABLE（非 RESOURCE_EXHAUSTED）——记录在案，06/07 端同语义
        #expect(error.code == .unavailable, "实际：\(error)")
      }
      // 小请求不受影响（同连接同配置）；贴着上限的请求也不连坐（proto 头 ~15B 内）
      _ = try await chat.send(.with { $0.terminal = "t1"; $0.text = "ok" }, options: options)
      _ = try await chat.send(
        .with { $0.terminal = "t1"; $0.text = String(repeating: "a", count: 900) }, options: options
      )
    }
  }

  /// min ping time 放宽的正反两面（验收第 7 条：手机端 15s keepalive 不触发断连
  /// churn）。合规 = 按不小于 minClientPingInterval 的间隔主动 PING（且自动 ACK
  /// 服务端 PING），连接应活着且无 GOAWAY；超频 = 比最小间隔还密地 PING，应吃
  /// enhance-your-calm 的 GOAWAY（grpc-swift-2 里唯一硬关路径）。
  @Test func compliantClientPingsDoNotTriggerGoaway() async throws {
    let server = try await BridgeServer.start(
      agents: InMemoryAgentSource(),
      chat: InMemoryChatSource(),
      config: BridgeServer.Config(
        keepalive: .init(
          pingInterval: .seconds(60),  // 窗口内服务端不主动 PING，聚焦客户端行为
          minClientPingInterval: .milliseconds(300)
        )
      )
    )
    defer { server.stop() }
    let (received, gotEOF) = try rawPingProbe(
      server: server, pingEvery: .milliseconds(400), window: .milliseconds(2_400)
    )
    #expect(!gotEOF, "合规 keepalive 的连接应保持存活")
    #expect(!firstFrame(of: 0x07, in: received), "合规间隔（400ms ≥ min 300ms）的 PING 不应触发 GOAWAY")
  }

  @Test func abusiveClientPingsAreGoawayd() async throws {
    let server = try await BridgeServer.start(
      agents: InMemoryAgentSource(),
      chat: InMemoryChatSource(),
      config: BridgeServer.Config(
        keepalive: .init(minClientPingInterval: .milliseconds(300))
      )
    )
    defer { server.stop() }
    let (received, gotEOF) = try rawPingProbe(
      server: server, pingEvery: .milliseconds(40), window: .seconds(5)
    )
    #expect(
      gotEOF || firstFrame(of: 0x07, in: received),
      "超频 PING（40ms < min 300ms）应被 enhance-your-calm GOAWAY/关闭"
    )
  }

  /// 裸 TCP 黑洞连接（h2 握手完成后不应答任何 PING）：两个 keepalive 周期内
  /// 服务端必须已判死（对照 bun「两个周期没 pong 的僵尸连接被 terminate」——
  /// grpc-swift-2 的判死信号是 GOAWAY 而非 TCP terminate：所有超时路径都走
  /// 「GOAWAY + 等关停 PING ACK」，黑洞回不了 ACK 不会硬关 TCP。残留代价与
  /// 兜底见 05 票工单记录：无流黑洞只挂 socket；带流黑洞由下一次写入的 TCP
  /// 失败触发订阅清理）。顺带钉「空闲连接会收到 ping」（对照 bun 同名用例）。
  @Test func blackHoleConnectionGetsPingedThenGoaway() async throws {
    let server = try await BridgeServer.start(
      agents: InMemoryAgentSource(),
      chat: InMemoryChatSource(),
      config: BridgeServer.Config(
        keepalive: .init(pingInterval: .milliseconds(400), pingTimeout: .milliseconds(400))
      )
    )
    defer { server.stop() }

    // BSD socket 直连：完成 h2 握手（preface + SETTINGS + 回服务端 SETTINGS 的 ACK），
    // 之后只收不应——等价 bun 版「WS 握手完成后静默」的黑洞（TCP 活着、应用死了）
    let fd = try rawConnect(host: server.host, port: server.port)
    defer { close(fd) }
    var preface = Data("PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n".utf8)
    preface.append(Data([0, 0, 0, 0x04, 0, 0, 0, 0, 0]))  // 空 SETTINGS 帧
    _ = preface.withUnsafeBytes { raw in
      send(fd, raw.baseAddress, raw.count, 0)
    }
    // 等服务端 SETTINGS 到达 → 回 ACK，握手完成
    var received = Data()
    var handshakeAcked = false
    let startedAt = ContinuousClock.now
    var goawayAt: ContinuousClock.Instant?
    let deadline = startedAt + .seconds(8)
    outer: while ContinuousClock.now < deadline {
      var buffer = [UInt8](repeating: 0, count: 4096)
      let n = buffer.withUnsafeMutableBytes { raw in
        recv(fd, raw.baseAddress, raw.count, 0)
      }
      if n == 0 { break }  // EOF（库若将来硬关也算判死到手）
      if n < 0 { continue }  // EAGAIN（SO_RCVTIMEO 到点）：继续等到 deadline
      received.append(contentsOf: buffer[0..<n])
      if firstFrame(of: 0x04, in: received), !handshakeAcked {
        // 服务端 SETTINGS 已到：回 ACK 完成握手，从这一刻起做黑洞
        _ = Data([0, 0, 0, 0x04, 1, 0, 0, 0, 0]).withUnsafeBytes { raw in  // SETTINGS ACK
          send(fd, raw.baseAddress, raw.count, 0)
        }
        handshakeAcked = true
      }
      if firstFrame(of: 0x07, in: received) {
        goawayAt = ContinuousClock.now  // 耗时断言用：钉住「两个周期内」的量级
        break outer
      }
    }
    #expect(firstFrame(of: 0x04, in: received), "h2 握手应完成（收到服务端 SETTINGS）")
    #expect(containsPingFrame(received), "判死前应收到服务端 PING 帧（空闲连接会收到 ping）")
    #expect(firstFrame(of: 0x07, in: received), "黑洞连接应在两个 keepalive 周期内被判死（GOAWAY）")
    if let goawayAt {
      #expect(goawayAt - startedAt < .seconds(2), "判死应在约两个周期（800ms）量级内完成")
    }
  }

  // MARK: - 内部

  /// 裸 h2 keepalive 探针：完成握手（回 SETTINGS ACK）、自动 ACK 服务端 PING、
  /// 按 pingEvery 间隔主动发 PING，跑满 window。返回（收到的全部字节, 是否 EOF）。
  /// recv 超时随 ping 间隔收紧——ping 节奏由循环时钟驱动，不能被 recv 的
  /// 阻塞时长钳住（否则想发 40ms 超频 ping 实际只发得出 500ms 的合规节奏）。
  func rawPingProbe(
    server: BridgeServer, pingEvery: Duration?, window: Duration
  ) throws -> (received: Data, gotEOF: Bool) {
    let fd = try rawConnect(
      host: server.host, port: server.port,
      recvTimeout: min(pingEvery ?? .milliseconds(500), .milliseconds(200))
    )
    defer { close(fd) }
    var preface = Data("PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n".utf8)
    preface.append(Data([0, 0, 0, 0x04, 0, 0, 0, 0, 0]))  // 空 SETTINGS
    _ = preface.withUnsafeBytes { raw in send(fd, raw.baseAddress, raw.count, 0) }

    var received = Data()
    var handshakeAcked = false
    var pingScanOffset = 0
    var pingCounter: UInt64 = 0
    var lastPing = ContinuousClock.now
    let deadline = ContinuousClock.now + window
    while ContinuousClock.now < deadline {
      var buffer = [UInt8](repeating: 0, count: 4096)
      let n = buffer.withUnsafeMutableBytes { raw in
        recv(fd, raw.baseAddress, raw.count, 0)
      }
      if n == 0 { return (received, true) }
      if n > 0 { received.append(contentsOf: buffer[0..<n]) }

      if !handshakeAcked, firstFrame(of: 0x04, in: received) {
        _ = Data([0, 0, 0, 0x04, 1, 0, 0, 0, 0]).withUnsafeBytes { raw in
          send(fd, raw.baseAddress, raw.count, 0)  // SETTINGS ACK
        }
        handshakeAcked = true
      }
      // 服务端 PING → ACK（同一个 payload 原样带回，flags 置 1）
      let bytes = [UInt8](received)
      var i = pingScanOffset
      while i + 9 + 8 <= bytes.count {
        let length = Int(bytes[i]) << 16 | Int(bytes[i + 1]) << 8 | Int(bytes[i + 2])
        if i + 9 + length > bytes.count { break }
        if bytes[i + 3] == 0x06, bytes[i + 4] == 0 {
          var ack = Data([0, 0, 8, 0x06, 1, 0, 0, 0, 0])
          ack.append(contentsOf: bytes[(i + 9)..<(i + 9 + 8)])
          _ = ack.withUnsafeBytes { raw in send(fd, raw.baseAddress, raw.count, 0) }
        }
        i += 9 + length
      }
      pingScanOffset = i

      if let every = pingEvery, handshakeAcked, ContinuousClock.now - lastPing >= every {
        pingCounter &+= 1
        var ping = Data([0, 0, 8, 0x06, 0, 0, 0, 0, 0])
        for shift in stride(from: 56, through: 0, by: -8) {
          ping.append(UInt8((pingCounter >> UInt64(shift)) & 0xff))
        }
        _ = ping.withUnsafeBytes { raw in send(fd, raw.baseAddress, raw.count, 0) }
        lastPing = ContinuousClock.now
      }
    }
    return (received, false)
  }

  func rawConnect(
    host: String, port: Int, recvTimeout: Duration = .milliseconds(500)
  ) throws -> Int32 {
    _ = Self.ignoreSigpipe  // 惰性静态首次触碰时安装进程级兜底
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EFAULT) }
    // 裸 socket 不设会 SIGPIPE 杀进程：服务端 stop 时的 GOAWAY 可能写到
    // 我们已 close 的 fd 上（测试 defer 顺序 server.stop 晚于 close(fd)）
    var nosigpipe: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &nosigpipe, socklen_t(MemoryLayout<Int32>.size))
    var addr = sockaddr_in()
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = UInt16(port).bigEndian
    guard inet_pton(AF_INET, host, &addr.sin_addr) == 1 else {
      close(fd)
      throw POSIXError(.EINVAL)
    }
    let ok = withUnsafePointer(to: &addr) {
      connect(fd, UnsafeRawPointer($0).assumingMemoryBound(to: sockaddr.self), socklen_t(MemoryLayout<sockaddr_in>.size))
    }
    guard ok == 0 else {
      close(fd)
      throw POSIXError(.init(rawValue: errno) ?? .EFAULT)
    }
    // 接收超时：recv 不长阻塞，靠外层 deadline 收口（探针按需收紧以驱动 ping 节奏）
    let comps = recvTimeout.components
    let microseconds = Int(
      Double(comps.seconds) * 1_000_000 + Double(comps.attoseconds) / 1e12
    )
    var tv = timeval(tv_sec: microseconds / 1_000_000, tv_usec: suseconds_t(microseconds % 1_000_000))
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    return fd
  }

  /// 扫 HTTP/2 帧（帧头 9 字节：24 位长度 + 类型 + flags + 31 位流 id）里有没有 PING(0x6)。
  func containsPingFrame(_ data: Data) -> Bool {
    firstFrame(of: 0x06, in: data)
  }

  /// 缓冲里是否已到指定类型的完整帧（半帧不算，握手判断用）。
  func firstFrame(of type: UInt8, in data: Data) -> Bool {
    let bytes = [UInt8](data)
    var i = 0
    while i + 9 <= bytes.count {
      let length = Int(bytes[i]) << 16 | Int(bytes[i + 1]) << 8 | Int(bytes[i + 2])
      guard i + 9 + length <= bytes.count else { return false }  // 半帧：等下一批
      if bytes[i + 3] == type { return true }
      i += 9 + length
    }
    return false
  }
}
