import GRPCCore
import HerdrBridgeKitProto

/// CommandsService 服务端：List → 终端 cwd → ``CommandCatalog``（TTL 缓存内建）。
/// workspace 由服务端按终端推导（stateless-bridge 08），不接受客户端传路径：
/// 未知终端 NOT_FOUND；cwd 为空 = 仅扫用户级。后端失败原样透传
/// （UNAVAILABLE/DEADLINE_EXCEEDED，UI 显示失败可重试）。
struct CommandsService: Bridge_V1_CommandsService.SimpleServiceProtocol {
  let agents: any AgentSource
  let catalog: CommandCatalog

  init(agents: any AgentSource, catalog: CommandCatalog) {
    self.agents = agents
    self.catalog = catalog
  }

  func list(
    request: Bridge_V1_ListCommandsRequest,
    context: ServerContext
  ) async throws -> Bridge_V1_ListCommandsReply {
    let view = await agents.snapshot()
    guard let agent = view.agents.first(where: { $0.terminal == request.terminal }) else {
      throw RPCError(code: .notFound, message: "未知终端：\(request.terminal)")
    }
    let workspace = agent.cwd.isEmpty ? nil : agent.cwd
    let commands = try await catalog.list(workspace: workspace)
    return .with {
      $0.commands = commands.map { command in
        .with {
          $0.name = command.name
          $0.description_p = command.description  // description 撞 CustomStringConvertible，生成器改名
          if let scope = command.scope { $0.scope = scope }
        }
      }
    }
  }
}
