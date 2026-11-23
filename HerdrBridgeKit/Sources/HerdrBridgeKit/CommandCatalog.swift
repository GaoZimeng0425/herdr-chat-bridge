import Foundation
import GRPCCore

// command-palette 01：命令清单的数据层。清单口径 = 只列 skills（spec 决策 1）：
// Claude = 目录扫描（``ClaudeSkillScanner``）。
// zcode 清单源（ZcodeSkillLister）已随 zcode 支持整体移除（2026-11-23 用户拍板）。
// ``CommandCatalog`` 在外面套 per (source, workspace) TTL 缓存（spec 决策 2）：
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

/// 清单来源（proto Source 的 kit 侧形态；现仅 Claude）。
public enum CatalogSource: Equatable, Hashable, Sendable {
  case claudeCode
}

/// 清单提供方（``CommandCatalog`` 的后端；测试注入计数假件）。
public protocol CommandLister: Sendable {
  func list(source: CatalogSource, workspace: String?) async throws -> [CatalogCommand]
}

/// Claude 清单门面（扫描器自足）。
public struct SystemCommandLister: CommandLister {
  public init() {}

  public func list(source: CatalogSource, workspace: String?) async throws -> [CatalogCommand] {
    switch source {
    case .claudeCode:
      return ClaudeSkillScanner().scan(workspacePath: workspace ?? "")
    }
  }
}

/// per (source, workspace) TTL 内存缓存；同 key 并发请求合并为一次后端调用。
public actor CommandCatalog {

  private struct Entry {
    let expiresAt: ContinuousClock.Instant
    let commands: [CatalogCommand]
  }

  private struct Key: Hashable {
    let source: CatalogSource
    let workspace: String  // nil 归一为 ""

    init(source: CatalogSource, workspace: String?) {
      self.source = source
      self.workspace = workspace ?? ""
    }
  }

  private let lister: any CommandLister
  private let ttl: Duration
  private var cache: [Key: Entry] = [:]
  private var inFlight: [Key: Task<[CatalogCommand], Error>] = [:]

  public init(lister: any CommandLister, ttl: Duration = .seconds(60)) {
    self.lister = lister
    self.ttl = ttl
  }

  public func list(source: CatalogSource, workspace: String?) async throws -> [CatalogCommand] {
    let key = Key(source: source, workspace: workspace)
    if let hit = cache[key], hit.expiresAt > ContinuousClock.now {
      return hit.commands
    }
    if let running = inFlight[key] {
      return try await running.value  // 并发合并：等同一趟后端调用
    }
    let task = Task { try await lister.list(source: source, workspace: workspace) }
    inFlight[key] = task
    defer { inFlight[key] = nil }
    let commands = try await task.value
    cache[key] = Entry(expiresAt: ContinuousClock.now.advanced(by: ttl), commands: commands)
    return commands
    // 失败不缓存（throw 自然穿透），TTL 过期自动重拉
  }
}
