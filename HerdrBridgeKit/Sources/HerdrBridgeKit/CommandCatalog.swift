import Foundation
import GRPCCore

// command-palette 01：命令清单的数据层。清单口径 = 只列 skills（spec 决策 1）：
// Claude = 目录扫描（``ClaudeSkillScanner``）。
// zcode 清单源（ZcodeSkillLister）已随 zcode 支持整体移除（2026-11-23 用户拍板）。
// ``CommandCatalog`` 在外面套 per 工作目录 TTL 缓存（spec 决策 2）：
// 目录扫描便宜但也没必要每开一次会话扫一遍。失败不进缓存——
// UI 的「清单拉取失败可重试」要真的会重试。

/// 面板命令条目（proto CommandInfo 的 kit 侧形态）。
public struct CatalogCommand: Equatable, Sendable {
  public var name: String
  public var description: String
  /// "project" | "user" | "system"
  public var scope: String?

  public init(name: String, description: String, scope: String? = nil) {
    self.name = name
    self.description = description
    self.scope = scope
  }
}

/// 清单提供方（``CommandCatalog`` 的后端；测试注入计数假件）。
/// workspace = 工作目录（服务端按终端 cwd 推导）；nil = 仅扫用户级。
public protocol CommandLister: Sendable {
  func list(workspace: String?) async throws -> [CatalogCommand]
}

/// Claude 清单门面（扫描器自足）。home 注入测试假家目录。
public struct SystemCommandLister: CommandLister {
  private let home: URL

  public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
    self.home = home
  }

  public func list(workspace: String?) async throws -> [CatalogCommand] {
    ClaudeSkillScanner().scan(workspacePath: workspace ?? "", home: home)
  }
}

/// per 工作目录 TTL 内存缓存；同 key 并发请求合并为一次后端调用。
/// 条目数有上限（工作目录来自终端 cwd，长跑不该无界增长）：超限挤掉最早写入的。
public actor CommandCatalog {

  private struct Entry {
    let expiresAt: ContinuousClock.Instant
    let commands: [CatalogCommand]
  }

  private let lister: any CommandLister
  private let ttl: Duration
  private let capacity: Int
  /// key = 工作目录（nil 归一为 ""）
  private var cache: [String: Entry] = [:]
  /// 写入序（最早在前），超限按序挤出
  private var insertionOrder: [String] = []
  private var inFlight: [String: Task<[CatalogCommand], Error>] = [:]

  public init(lister: any CommandLister, ttl: Duration = .seconds(60), capacity: Int = 32) {
    self.lister = lister
    self.ttl = ttl
    self.capacity = max(1, capacity)
  }

  /// 当前缓存条目数（测试观测上限）。
  public var cachedCount: Int { cache.count }

  public func list(workspace: String?) async throws -> [CatalogCommand] {
    let key = workspace ?? ""
    if let hit = cache[key], hit.expiresAt > ContinuousClock.now {
      return hit.commands
    }
    if let running = inFlight[key] {
      return try await running.value  // 并发合并：等同一趟后端调用
    }
    let task = Task { try await lister.list(workspace: workspace) }
    inFlight[key] = task
    defer { inFlight[key] = nil }
    let commands = try await task.value
    store(key, Entry(expiresAt: ContinuousClock.now.advanced(by: ttl), commands: commands))
    return commands
    // 失败不缓存（throw 自然穿透），TTL 过期自动重拉
  }

  private func store(_ key: String, _ entry: Entry) {
    insertionOrder.removeAll { $0 == key }
    insertionOrder.append(key)
    cache[key] = entry
    while insertionOrder.count > capacity {
      cache[insertionOrder.removeFirst()] = nil
    }
  }
}
