import GRPCCore
import HerdrBridgeKitProto

/// CommandsService 服务端：List → 校验终端存在 → ``CommandSource`` 取该终端由 Mods 上报的命令清单。
/// 未知终端 NOT_FOUND；Mods 未报到时返回空列表；后端失败原样透传（UNAVAILABLE/DEADLINE_EXCEEDED）。
struct CommandsService: Bridge_V1_CommandsService.SimpleServiceProtocol {
  let agents: any AgentSource
  let commands: any CommandSource

  init(agents: any AgentSource, commands: any CommandSource) {
    self.agents = agents
    self.commands = commands
  }

  func list(
    request: Bridge_V1_ListCommandsRequest,
    context: ServerContext
  ) async throws -> Bridge_V1_ListCommandsReply {
    let view = await agents.snapshot()
    guard view.agents.contains(where: { $0.terminal == request.terminal }) else {
      throw RPCError(code: .notFound, message: "未知终端：\(request.terminal)")
    }
    let items = try await commands.commands(for: request.terminal)
    return .with {
      $0.commands = items.map { command in
        .with {
          $0.name = command.name
          $0.description_p = command.description  // description 撞 CustomStringConvertible，生成器改名
          if let scope = command.scope { $0.scope = scope }
        }
      }
    }
  }
}
