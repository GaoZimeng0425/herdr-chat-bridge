import GRPCCore
import HerdrBridgeKitProto

/// CommandsService 服务端：List → ``CommandCatalog``（TTL 缓存内建）。
/// source 未指定按 claude_code（Agent.source 同惯例）；zcode 缺 workspace 在
/// ``SystemCommandLister`` 定性 INVALID_ARGUMENT，spawn/解析失败原样透传
/// （UNAVAILABLE/DEADLINE_EXCEEDED，UI 显示失败可重试）。
struct CommandsService: Bridge_V1_CommandsService.SimpleServiceProtocol {
  let catalog: CommandCatalog

  init(catalog: CommandCatalog) {
    self.catalog = catalog
  }

  func list(
    request: Bridge_V1_ListCommandsRequest,
    context: ServerContext
  ) async throws -> Bridge_V1_ListCommandsReply {
    let source: CatalogSource = request.source == .zcode ? .zcode : .claudeCode
    let workspace = request.workspacePath.isEmpty ? nil : request.workspacePath
    // 契约校验在服务层钉死（proto 注释），不依赖后端实现记得查
    if source == .zcode, workspace == nil {
      throw RPCError(
        code: .invalidArgument, message: "zcode 清单需要 workspace_path（skill 发现按 cwd）")
    }
    let commands = try await catalog.list(source: source, workspace: workspace)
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
