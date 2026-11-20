import GRPCCore
import GRPCNIOTransportHTTP2
import HerdrBridgeKit
import HerdrBridgeKitProto
import SwiftProtobuf
import Testing

/// 临时诊断：分段打印定位挂死点（定案后删除）
@Suite
struct DiagTests {
  var options: CallOptions {
    var o = CallOptions.defaults
    o.timeout = .seconds(10)
    return o
  }

  @Test func diagUnaryOnly() async throws {
    let fake = InMemoryAgentSource(agents: [Herdr_Chat_V1_Agent.with { $0.terminal = "t1" }])
    let server = try await BridgeServer.start(agents: fake, chat: InMemoryChatSource())
    print("D1 SRV UP \(server.host):\(server.port)")
    try await withGRPCClient(
      transport: .http2NIOPosix(target: .ipv4(host: server.host, port: server.port), transportSecurity: .plaintext)
    ) { (client: GRPCClient<HTTP2ClientTransport.Posix>) in
      let agents = Herdr_Chat_V1_AgentsService.Client(wrapping: client)
      print("D2 CLIENT MADE")
      _ = try await agents.label(.with { $0.terminal = "t1"; $0.labels["index"] = "x" }, options: options)
      print("D3 UNARY OK")
    }
    print("D4 CLIENT CLOSED")
    await server.stop()
    print("D5 STOP OK")
  }

  @Test func diagWatchSnapshotOnly() async throws {
    let fake = InMemoryAgentSource(agents: [Herdr_Chat_V1_Agent.with { $0.terminal = "t1" }])
    let server = try await BridgeServer.start(agents: fake, chat: InMemoryChatSource())
    print("E1 SRV UP")
    try await withGRPCClient(
      transport: .http2NIOPosix(target: .ipv4(host: server.host, port: server.port), transportSecurity: .plaintext)
    ) { (client: GRPCClient<HTTP2ClientTransport.Posix>) in
      let agents = Herdr_Chat_V1_AgentsService.Client(wrapping: client)
      print("E2 CLIENT MADE")
      let first = try await agents.watch(.init(), options: options) { stream in
        print("E3 STREAM OPEN")
        var got: Herdr_Chat_V1_AgentEvent?
        for try await event in stream.messages {
          got = event
          print("E4 GOT EVENT \(event)")
          break
        }
        print("E5 BREAK DONE")
        return got
      }
      print("E6 CALL RETURNED \(String(describing: first?.kind))")
    }
    print("E7 CLIENT CLOSED")
    await server.stop()
    print("E8 STOP OK")
  }
}
