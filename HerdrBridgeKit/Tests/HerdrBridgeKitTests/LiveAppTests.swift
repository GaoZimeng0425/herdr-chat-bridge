import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
import HerdrBridgeKit
import HerdrBridgeKitProto
import RemoteLinkHost
import Testing

/// 05 票验收：对**已部署运行的 mac app**（/Applications 的单进程版）做外连验证。
/// 默认跳过；`APP_LIVE=1 APP_HOST=<菜单栏里的地址> swift test --filter LiveAppTests` 才跑。与 LiveChatTests
/// 的差别：不自起服务端，连的就是菜单栏 app 监听的地址——鉴权 / 准入 / 端口绑定全部走真路径
/// （对端 IP = 本机连过去的那个地址，非回环 → 按 bridge 所在的网准入，Tailscale 下另跑 whois）。
@Suite(.enabled(if: ProcessInfo.processInfo.environment["APP_LIVE"] == "1"))
struct LiveAppTests {

  /// 连接目标：环境变量可覆盖（APP_HOST/APP_PORT），缺省 = 回环（部署后按 Mac 菜单里显示的地址传 APP_HOST：
  /// 飞连的隧道地址、局域网地址或 Tailscale 地址）。
  static var host: String {
    ProcessInfo.processInfo.environment["APP_HOST"] ?? "127.0.0.1"
  }

  static var port: Int {
    Int(ProcessInfo.processInfo.environment["APP_PORT"] ?? "") ?? 7790
  }

  static var token: String {
    (try? FileTokenStore(url: BridgeConfig.defaultTokenPath()).load()) ?? ""
  }

  /// token 放进请求 metadata（对齐手机端：每 RPC 带 authorization）。
  static func authedRequest() -> GRPCCore.ClientRequest<Bridge_V1_WatchRequest> {
    var metadata = Metadata()
    metadata.addString(Self.token, forKey: "authorization")
    return GRPCCore.ClientRequest(message: Bridge_V1_WatchRequest(), metadata: metadata)
  }

  @Test func watchAgainstRunningAppDeliversSnapshot() async throws {
    try await withGRPCClient(
      transport: .http2NIOPosix(
        target: .ipv4(host: Self.host, port: Self.port), transportSecurity: .plaintext
      )
    ) { grpc in
      let agents = Bridge_V1_AgentsService.Client(wrapping: grpc)
      let first: Bridge_V1_AgentEvent? = try await agents.watch(
        request: Self.authedRequest()
      ) { stream in
        // 首条必为全量快照；流意外先结束则返回 nil（由下方 guard 记 issue）
        for try await event in stream.messages { return event }
        return nil
      }
      guard case .snapshot(let snap) = first?.kind else {
        Issue.record("首条应为 snapshot（对真 app 的 Watch），实际：\(String(describing: first))")
        return
      }
      #expect(!snap.spaces.isEmpty)
      print("LIVE-APP Watch 快照：\(snap.agents.count) agents / \(snap.spaces.count) spaces")
    }
  }

  /// 关标签页之前的那次查询（只读：Herdr 的 `ls`）：真 Herdr 打印的树认得出来，每条会话都找得到自己的标签页。
  /// 只查不关——不要在这里发 CloseTab。
  @Test func inspectTabFindsEverySessionsTab() async throws {
    try await withGRPCClient(
      transport: .http2NIOPosix(
        target: .ipv4(host: Self.host, port: Self.port), transportSecurity: .plaintext
      )
    ) { grpc in
      let agents = Bridge_V1_AgentsService.Client(wrapping: grpc)
      let first: Bridge_V1_AgentEvent? = try await agents.watch(request: Self.authedRequest()) { stream in
        for try await event in stream.messages { return event }
        return nil
      }
      let sessions = (first?.snapshot.agents ?? []).filter { $0.isAgent && $0.parent.isEmpty }
      #expect(!sessions.isEmpty)
      var metadata = Metadata()
      metadata.addString(Self.token, forKey: "authorization")
      var shared = 0
      for session in sessions {
        let info = try await agents.inspectTab(
          request: .init(message: .with { $0.terminal = session.terminal }, metadata: metadata))
        #expect(!info.tab.isEmpty)
        #expect(info.terminals.contains { $0.terminal == session.terminal })
        if info.terminals.count > 1 { shared += 1 }
      }
      print("LIVE-APP 查标签页：\(sessions.count) 条会话都找到了，其中 \(shared) 条所在的标签页里不止一个终端")
    }
  }

  @Test func wrongTokenIsUnauthenticated() async throws {
    var metadata = Metadata()
    metadata.addString("not-the-token", forKey: "authorization")
    let bad = GRPCCore.ClientRequest<Bridge_V1_WatchRequest>(
      message: .init(), metadata: metadata
    )
    try await withGRPCClient(
      transport: .http2NIOPosix(
        target: .ipv4(host: Self.host, port: Self.port), transportSecurity: .plaintext
      )
    ) { grpc in
      let agents = Bridge_V1_AgentsService.Client(wrapping: grpc)
      do {
        _ = try await agents.watch(request: bad) { stream in
          for try await _ in stream.messages {}
        }
        Issue.record("错 token 应被 UNAUTHENTICATED 拒")
      } catch let error as RPCError {
        #expect(error.code == .unauthenticated, "实际：\(error)")
      }
    }
  }
}
